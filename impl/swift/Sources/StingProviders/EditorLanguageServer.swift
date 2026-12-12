import Foundation
import StingProtocol

package struct LanguageServerConfiguration {
    package let executable: URL
    package let arguments: [String]
    package let language: String
    package let root: URL

    private static let standardBinPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]

    var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = Self.executablePaths.joined(separator: ":")
        return environment
    }

    package static var executablePaths: [String] {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return path.components(separatedBy: ":").filter { $0.hasPrefix("/") } + standardBinPaths
    }

    package static func resolve(
        for file: URL, workspace: URL, override: LanguageServerOverride? = nil, preview: Bool = false,
        paths: [String] = executablePaths,
        bundledDirectory: URL? = Bundle.main.executableURL?.deletingLastPathComponent()
    ) -> Self? {
        let fm = FileManager.default
        if let override {
            guard override.enabled, let path = override.executable, let language = override.language,
                fm.isExecutableFile(atPath: path),
                (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false
            else { return nil }
            let executable = URL(fileURLWithPath: path)
            return Self(executable: executable, arguments: override.arguments, language: language,
                root: projectRoot(for: file, workspace: workspace, server: executable.lastPathComponent))
        }
        let name: String, language: String, arguments: [String]
        switch file.pathExtension.lowercased() {
        case "z", "zh", "zen": (name, language, arguments) = ("zen-lsp", "zen", [])
        case "json", "jsonc":
            language = file.pathExtension.lowercased()
            name = "vscode-json-language-server"
            arguments = ["--stdio"]
        case "swift": (name, language, arguments) = ("sourcekit-lsp", "swift", [])
        case "c", "h": (name, language, arguments) = ("clangd", "c", [])
        case "cpp", "cc", "cxx", "hpp", "hh", "hxx": (name, language, arguments) = ("clangd", "cpp", [])
        case "m": (name, language, arguments) = ("clangd", "objective-c", [])
        case "mm": (name, language, arguments) = ("clangd", "objective-cpp", [])
        case "rs": (name, language, arguments) = ("rust-analyzer", "rust", [])
        case "go": (name, language, arguments) = ("gopls", "go", [])
        case "py": (name, language, arguments) = ("pyright-langserver", "python", ["--stdio"])
        case "ts", "mts", "cts": (name, language, arguments) = ("typescript-language-server", "typescript", ["--stdio"])
        case "tsx": (name, language, arguments) = ("typescript-language-server", "typescriptreact", ["--stdio"])
        case "js", "mjs", "cjs": (name, language, arguments) = ("typescript-language-server", "javascript", ["--stdio"])
        case "jsx": (name, language, arguments) = ("typescript-language-server", "javascriptreact", ["--stdio"])
        case "sh", "bash": (name, language, arguments) = ("bash-language-server", "shellscript", ["start"])
        default: return nil
        }
        var candidates = paths.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
        if let bundledDirectory {
            if name == "zen-lsp" { candidates.insert(bundledDirectory.appendingPathComponent(name), at: 0) }
            if name == "vscode-json-language-server" {
                candidates.append(bundledDirectory.appendingPathComponent("sting-json-lsp"))
            }
        }
        guard let executable = candidates.first(where: { fm.isExecutableFile(atPath: $0.path) }) else { return nil }
        let syntaxOnly = preview && name == "zen-lsp" && executable == bundledDirectory?.appendingPathComponent(name)
        return Self(executable: executable, arguments: syntaxOnly ? ["--syntax-only"] : arguments, language: language,
            root: projectRoot(for: file, workspace: workspace, server: name))
    }

    package static func projectRoot(for file: URL, workspace: URL, server: String) -> URL {
        let markers: [String]
        switch server {
        case "clangd": markers = ["compile_commands.json", "build/compile_commands.json", "compile_flags.txt",
            ".clangd", "CMakeLists.txt", "Makefile"]
        case "typescript-language-server": markers = ["tsconfig.json", "jsconfig.json", "package.json"]
        case "sourcekit-lsp": markers = ["Package.swift", "compile_commands.json", "buildServer.json"]
        case "zen-lsp": markers = ["Package.z", "grammar.js"]
        case "rust-analyzer": markers = ["Cargo.toml", "rust-project.json"]
        case "gopls": markers = ["go.work", "go.mod"]
        case "pyright-langserver": markers = ["pyrightconfig.json", "pyproject.toml", "setup.py"]
        default: markers = []
        }
        let workspace = workspace.standardizedFileURL.resolvingSymlinksInPath()
        let parent = file.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent()
        let rootMarkers = markers + [".git"]
        var folder = parent
        var workspaceContainsFile = workspace.path == "/"
        while folder.path != "/" {
            if folder.path == workspace.path { workspaceContainsFile = true }
            if rootMarkers.contains(where: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }) {
                return folder
            }
            folder = folder.deletingLastPathComponent()
        }
        return workspaceContainsFile ? workspace : parent
    }
}

/// One stdio connection owns a document's lifetime and orders edits before queries.
@MainActor package final class EditorLanguageServer {
    package typealias Object = [String: Any]
    package let file: URL
    private let config: LanguageServerConfiguration
    private let process = Process()
    private var writer: AsyncPipeWriter?
    private var reader: AsyncPipeReader?
    private var buffer = Data()
    private static let frameLimit = 16 * 1024 * 1024
    private var nextID = 0
    @MainActor private struct Reply { let value: Any }
    private var pending: [Int: CheckedContinuation<Reply, Error>] = [:]
    private var opened = false
    private var closing = false
    private var syncKind = 1
    private var sentText = ""
    package private(set) var version = 0
    package var messageRequest: ((String, [String], @escaping (Int?) -> Void) -> Void)?
    package var diagnostics: ((Int?, [Object]) -> Void)?
    package private(set) var capabilities: Object = [:]
    private var identifier: Object { ["uri": file.absoluteString] }
    private var workspaceFolder: Object { ["uri": config.root.absoluteString, "name": config.root.lastPathComponent] }

    package init(file: URL, config: LanguageServerConfiguration) {
        self.file = file.standardizedFileURL.resolvingSymlinksInPath()
        self.config = config
    }

    package func open(text: String) async throws {
        guard !closing, reader == nil else { throw AsyncPipeError.closed }
        let input = Pipe(), output = Pipe()
        let writer = try AsyncPipeWriter(input.fileHandleForWriting)
        let reader = try AsyncPipeReader(output.fileHandleForReading)
        process.executableURL = config.executable
        process.arguments = config.arguments
        process.currentDirectoryURL = config.root
        process.environment = config.environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        for handle in [input.fileHandleForWriting, input.fileHandleForReading, output.fileHandleForWriting, output.fileHandleForReading] {
            try? handle.close()
        }
        self.writer = writer
        self.reader = reader
        Task { [weak self] in
            do {
                while let chunk = try await reader.read() {
                    guard let self else { break }
                    try await self.receive(chunk)
                }
            } catch {
                self?.disconnect(error: error)
                return
            }
            self?.disconnect()
        }
        do {
            let result = try await request("initialize", [
                "processId": ProcessInfo.processInfo.processIdentifier,
                "rootUri": config.root.absoluteString, "clientInfo": ["name": "Sting"],
                "workspaceFolders": [workspaceFolder],
                "capabilities": ["general": ["positionEncodings": ["utf-16"]],
                    "workspace": ["workspaceFolders": true],
                    "textDocument": ["hover": ["contentFormat": ["plaintext", "markdown"]],
                        "semanticTokens": ["requests": ["full": true],
                            "tokenTypes": EditorSemanticToken.supportedTypes, "tokenModifiers": [] as [String],
                            "formats": ["relative"], "overlappingTokenSupport": false,
                            "multilineTokenSupport": false, "augmentsSyntaxTokens": false],
                        "publishDiagnostics": ["versionSupport": true]]]
            ]) as? Object
            guard !closing, let capabilities = result?["capabilities"] as? Object else { throw AsyncPipeError.closed }
            self.capabilities = capabilities
            if let encoding = capabilities["positionEncoding"] as? String, encoding != "utf-16" {
                throw WorkspaceError.unsupportedPositionEncoding(encoding)
            }
            let sync = capabilities["textDocumentSync"]
            syncKind = (sync as? Object)?["change"] as? Int ?? (sync as? Int) ?? 0
            try await notify("initialized", [:])
            version = 1
            sentText = text
            try await notify("textDocument/didOpen", ["textDocument": ["uri": file.absoluteString,
                "languageId": config.language, "version": version, "text": text]])
            opened = true
        } catch {
            disconnect()
            throw error
        }
    }

    package func synchronize(_ text: String) async throws {
        guard opened, !closing else { throw AsyncPipeError.closed }
        guard text != sentText else { return }
        guard syncKind != 0 else { throw WorkspaceError.unsavedEditsUnsupported }
        var change: Object = ["text": text]
        if syncKind == 2 {
            change["range"] = ["start": ["line": 0, "character": 0],
                "end": Self.position(in: sentText, offset: sentText.utf16.count)]
        }
        sentText = text
        version += 1
        try await notify("textDocument/didChange", ["textDocument": ["uri": file.absoluteString, "version": version],
            "contentChanges": [change]])
    }

    package func matches(_ text: String) -> Bool { text == sentText }

    package func represents(_ url: URL) -> Bool {
        url.isFileURL && url.standardizedFileURL.resolvingSymlinksInPath().path == file.path
    }

    package static func position(in text: String, offset: Int) -> Object {
        let position = DocumentTextPosition(text: text, utf16Offset: offset)
        return ["line": position.line, "character": position.column]
    }

    package func didSave(_ text: String) async throws {
        guard let sync = capabilities["textDocumentSync"] as? Object, let save = sync["save"],
            (save as? Bool) == true || save is Object else { return }
        var parameters: Object = ["textDocument": identifier]
        if (save as? Object)?["includeText"] as? Bool == true { parameters["text"] = text }
        try await notify("textDocument/didSave", parameters)
    }

    package func query(_ method: String, text: String, offset: Int) async throws -> Any {
        try await synchronize(text)
        return try await request("textDocument/" + method,
            ["textDocument": identifier, "position": Self.position(in: text, offset: offset)])
    }

    package func semanticTokens(for source: String) async throws -> [EditorSemanticToken] {
        guard let provider = capabilities["semanticTokensProvider"] as? Object,
            (provider["full"] as? Bool == true || provider["full"] is Object),
            let legend = (provider["legend"] as? Object)?["tokenTypes"] as? [String]
        else { return [] }
        try await synchronize(source)
        let revision = version
        let response = try await request("textDocument/semanticTokens/full", ["textDocument": identifier])
        guard !Task.isCancelled, revision == version, let data = (response as? Object)?["data"] as? [Int]
        else { return [] }
        return await Task.detached(priority: .utility) {
            EditorSemanticToken.decode(data, legend: legend, source: source)
        }.value
    }

    private func send(_ message: Object) async throws {
        guard let writer else { throw AsyncPipeError.closed }
        let body = try JSONSerialization.data(withJSONObject: message)
        guard body.count <= Self.frameLimit else { throw AsyncPipeError.frameTooLarge }
        var frame = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
        frame.append(body)
        do { try await writer.write(frame) }
        catch { disconnect(error: error); throw error }
    }

    private func notify(_ method: String, _ params: Object? = nil) async throws {
        var message: Object = ["jsonrpc": "2.0", "method": method]
        message["params"] = params
        try await send(message)
    }

    private func request(_ method: String, _ params: Object?) async throws -> Any {
        guard writer != nil else { throw AsyncPipeError.closed }
        nextID += 1
        let id = nextID
        let timer = Task {
            try await Task.sleep(for: .seconds(method == "shutdown" ? 1 : 20))
            pending.removeValue(forKey: id)?.resume(throwing: WorkspaceError.languageServerTimedOut)
        }
        defer { timer.cancel() }
        let reply: Reply = try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task {
                var message: Object = ["jsonrpc": "2.0", "id": id, "method": method]
                message["params"] = params
                do { try await send(message) }
                catch { pending.removeValue(forKey: id)?.resume(throwing: error) }
            }
        }
        return reply.value
    }

    private func receive(_ chunk: Data) async throws {
        buffer.append(chunk)
        let delimiter = Data("\r\n\r\n".utf8)
        while let end = buffer.range(of: delimiter) {
            guard end.lowerBound - buffer.startIndex <= 8192,
                let header = String(data: buffer[..<end.lowerBound], encoding: .ascii),
                let field = header.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("content-length:") }),
                let size = Int(field.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)),
                (0...Self.frameLimit).contains(size) else { throw AsyncPipeError.frameTooLarge }
            let start = end.upperBound
            guard buffer.endIndex - start >= size else { return }
            let value = try JSONSerialization.jsonObject(with: buffer[start..<(start + size)])
            buffer.removeSubrange(..<(start + size))
            guard let message = value as? Object else { throw WorkspaceError.invalidLanguageServerMessage }
            try await dispatch(message)
        }
        if buffer.count > 8192 { throw AsyncPipeError.frameTooLarge }
    }

    private func dispatch(_ message: Object) async throws {
        guard let method = message["method"] as? String else {
            guard let id = message["id"] as? Int, let callback = pending.removeValue(forKey: id) else { return }
            if let error = message["error"] as? Object {
                callback.resume(throwing: WorkspaceError.languageServerFailure(error["message"] as? String))
            } else {
                callback.resume(returning: Reply(value: message["result"] ?? NSNull()))
            }
            return
        }

        let params = message["params"] as? Object
        guard let id = message["id"] else {
            guard method == "textDocument/publishDiagnostics", let uri = params?["uri"] as? String,
                let url = URL(string: uri), represents(url) else { return }
            diagnostics?(params?["version"] as? Int, params?["diagnostics"] as? [Object] ?? [])
            return
        }

        var reply: Object = ["jsonrpc": "2.0", "id": id]
        switch method {
        case "window/showMessageRequest":
            let actions = params?["actions"] as? [Object] ?? []
            guard let messageRequest, let text = params?["message"] as? String, !actions.isEmpty else {
                reply["result"] = NSNull()
                break
            }
            messageRequest(text, actions.map { $0["title"] as? String ?? "" }) { [weak self] index in
                let selected = index.flatMap { actions.indices.contains($0) ? actions[$0] : nil }
                Task { @MainActor in
                    try? await self?.send(["jsonrpc": "2.0", "id": id, "result": selected as Any? ?? NSNull()])
                }
            }
            return
        case "workspace/configuration":
            reply["result"] = Array(repeating: NSNull(), count: (params?["items"] as? [Any])?.count ?? 0)
        case "workspace/workspaceFolders":
            reply["result"] = [workspaceFolder]
        default:
            reply["error"] = ["code": -32601, "message": "Unsupported client method"]
        }
        try await send(reply)
    }

    package func close() async {
        guard !closing else { return }
        closing = true
        if opened {
            try? await notify("textDocument/didClose", ["textDocument": identifier])
            _ = try? await request("shutdown", nil)
            try? await notify("exit")
        }
        disconnect()
    }

    private func disconnect(error: Error? = nil) {
        opened = false
        reader?.cancel()
        writer?.cancel()
        reader = nil
        writer = nil
        for callback in pending.values { callback.resume(throwing: error ?? WorkspaceError.languageServerDisconnected(config.executable.lastPathComponent)) }
        pending.removeAll()
        if process.isRunning { process.terminate() }
    }
}
