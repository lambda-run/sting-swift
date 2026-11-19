import StingAppKit
import AppKit
import UniformTypeIdentifiers

/// Decode clipboard representations before the plain-text editor discards them.
@MainActor
enum ComposerPaste {
    struct File {
        var name: String
        var data: Data
    }
    struct Content {
        var text: String?
        var files: [File] = []
    }

    static func content(_ board: NSPasteboard) -> Content {
        var result = Content()
        for item in board.pasteboardItems ?? [] {
            // Prefer the original image bytes, and never add multiple representations
            // (for example both PNG and TIFF) of the same clipboard item.
            if let data = item.data(forType: .png) {
                result.files.append(File(name: "Pasted image.png", data: data))
                continue
            }
            if let data = item.data(forType: .tiff),
                let bitmap = NSBitmapImageRep(data: data),
                let png = bitmap.representation(using: .png, properties: [:])
            {
                result.files.append(File(name: "Pasted image.png", data: png))
                continue
            }
            if let type = item.types.first(where: {
                UTType($0.rawValue)?.conforms(to: .image) == true
            }),
                let data = item.data(forType: type),
                let suffix = UTType(type.rawValue)?.preferredFilenameExtension
            {
                result.files.append(File(name: "Pasted image." + suffix, data: data))
                continue
            }
            if let data = item.data(forType: .pdf) {
                result.files.append(File(name: "Pasted document.pdf", data: data))
                continue
            }
            var rich: NSAttributedString?
            for (type, format) in [
                (NSPasteboard.PasteboardType.rtfd, NSAttributedString.DocumentType.rtfd),
                (.rtf, .rtf), (.html, .html),
            ] {
                if let data = item.data(forType: type),
                    let decoded = try? NSAttributedString(
                        data: data, options: [.documentType: format], documentAttributes: nil)
                {
                    rich = decoded
                    break
                }
            }
            var text = item.string(forType: .string)
            if let rich {
                var markdown = ""
                rich.enumerateAttributes(in: NSRange(location: 0, length: rich.length)) {
                    attributes, range, _ in
                    if let attachment = attributes[.attachment] as? NSTextAttachment,
                        let wrapper = attachment.fileWrapper, let data = wrapper.regularFileContents
                    {
                        result.files.append(
                            File(
                                name: wrapper.preferredFilename ?? wrapper.filename
                                    ?? "Pasted attachment", data: data))
                        return
                    }
                    var run = (rich.string as NSString).substring(with: range).replacingOccurrences(
                        of: "\u{FFFC}", with: "")
                    if let font = attributes[.font] as? NSFont,
                        !run.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    {
                        let traits = NSFontManager.shared.traits(of: font)
                        if traits.contains(.italicFontMask) { run = "*" + run + "*" }
                        if traits.contains(.boldFontMask) { run = "**" + run + "**" }
                    }
                    if let link = attributes[.link] {
                        run = "[" + run + "](" + String(describing: link) + ")"
                    }
                    markdown += run
                }
                text = markdown
            }
            if let text, !text.isEmpty {
                result.text = [result.text, text].compactMap { $0 }.joined(separator: "\n")
            }
        }
        return result
    }

    /// Clipboard files must outlive the draft and app restart: resources retain
    /// these paths instead of copying their contents into the conversation.
    static func save(_ files: [File], in directory: URL) throws -> [URL] {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            return try files.enumerated().map { index, file in
                let name = URL(fileURLWithPath: file.name).lastPathComponent
                let url = folder.appendingPathComponent("\(index + 1)-\(name)")
                try file.data.write(to: url, options: .atomic)
                return url
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}
