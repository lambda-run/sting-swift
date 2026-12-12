import Foundation
import ZenLanguage

typealias Object = [String: Any]

struct CompilerDiagnostics {
    let executable: URL?

    init() {
        let env = ProcessInfo.processInfo.environment
        let paths: [String?] = [env["ZEN_COMPILER"], Bundle.main.executableURL?.deletingLastPathComponent()
            .appendingPathComponent("zen-compiler").path] +
            (env["PATH"] ?? "").split(separator: ":").map { String($0) + "/zen-compiler" }
        executable = paths.compactMap { $0 }.filter { $0.hasPrefix("/") }
            .first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    static func interfaceDirectories(for file: URL, root: URL?) -> [URL] {
        let folder = file.deletingLastPathComponent()
        var directories = [folder], ancestor = folder
        while ancestor.path != "/" {
            let standard = ancestor.appendingPathComponent("std")
            if FileManager.default.fileExists(atPath: standard.appendingPathComponent("mem.zh").path) {
                directories.append(standard)
                break
            }
            if ancestor == root { break }
            ancestor.deleteLastPathComponent()
        }
        return directories
    }

    func check(_ file: URL, document: ZenDocument, open: [URL: ZenDocument], root: URL?) -> [Object] {
        func issue(_ message: String, _ range: NSRange, severity: Int = 1) -> Object {
            ["range": document.location(range), "severity": severity, "source": "Zen", "message": message]
        }
        if !document.errors.isEmpty { return document.errors.map { issue("Invalid Zen syntax", $0) } }
        let start = NSRange(location: 0, length: 0)
        guard let executable else { return [issue("Install zen-compiler to enable compiler diagnostics.", start, severity: 2)] }
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: stage, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: stage) }
            // The compiler resolves transitive imports by module name in a single catalog.
            // Prefer neighboring interfaces and overlay any open editor buffers.
            for directory in Self.interfaceDirectories(for: file, root: root) {
                let files = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
                let unsaved = open.keys.filter { $0.deletingLastPathComponent().path == directory.path }
                for original in Set(files + unsaved) where original.pathExtension == "zh" {
                    let target = stage.appendingPathComponent(original.lastPathComponent)
                    guard !fm.fileExists(atPath: target.path) else { continue }
                    if let edited = open[original.standardizedFileURL] {
                        try Data(edited.source.utf8).write(to: target)
                    } else { try fm.createSymbolicLink(at: target, withDestinationURL: original) }
                }
            }
            let header = stage.appendingPathComponent(file.deletingPathExtension().lastPathComponent + ".zh")
            let checkingHeader = file.pathExtension == "zh"
            var input = document.source
            if checkingHeader {
                let siblings = ["z", "zen"].map { file.deletingPathExtension().appendingPathExtension($0) }
                guard let paired = siblings.first(where: { open[$0] != nil || fm.fileExists(atPath: $0.path) }) else { return [] }
                input = try open[paired]?.source ?? String(contentsOf: paired, encoding: .utf8)
            }
            let inputURL = stage.appendingPathComponent("stdin")
            let log = stage.appendingPathComponent("stderr")
            try Data(input.utf8).write(to: inputURL)
            try Data().write(to: log)
            let reader = try FileHandle(forReadingFrom: inputURL)
            let writer = try FileHandle(forWritingTo: log)
            defer { try? reader.close(); try? writer.close() }
            let process = Process()
            process.executableURL = executable
            process.arguments = ["--interfaces", stage.path] + (fm.fileExists(atPath: header.path) ? ["--header", header.path] : [])
            process.standardInput = reader
            process.standardError = writer
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus != 0 else { return [] }
            let output = try String(contentsOf: log, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            let expression = try NSRegularExpression(pattern: #"^(?:(.*):)?([0-9]+)-([0-9]+): (.+)$"#,
                options: .anchorsMatchLines)
            let message = output as NSString
            if let match = expression.firstMatch(in: output, range: NSRange(location: 0, length: message.length)) {
                let path = match.range(at: 1).location == NSNotFound ? "source" : message.substring(with: match.range(at: 1))
                let detail = message.substring(with: match.range(at: 4))
                if checkingHeader ? path == header.path : path == "source" {
                    guard let first = Int(message.substring(with: match.range(at: 2))),
                        let last = Int(message.substring(with: match.range(at: 3))) else { return [] }
                    return [issue(detail, document.byteRange(first, last))]
                }
                return [issue("\(URL(fileURLWithPath: path).lastPathComponent): \(detail)", start)]
            }
            return [issue(output.isEmpty ? "Zen compiler exited with status \(process.terminationStatus)." : output, start)]
        } catch { return [issue(error.localizedDescription, start, severity: 2)] }
    }
}
