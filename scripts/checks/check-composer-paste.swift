import AppKit

@main enum ComposerPasteCheck {
    @MainActor static func main() throws {
        guard CommandLine.arguments.contains("--allow-desktop") else {
            FileHandle.standardError.write(
                Data(
                    "Desktop checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.\n"
                        .utf8))
            exit(2)
        }
        _ = NSApplication.shared
        let board = NSPasteboard(name: .init("sting.composer.check.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        func put(_ data: Data, _ type: NSPasteboard.PasteboardType) {
            board.clearContents()
            board.setData(data, forType: type)
        }
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let png = bitmap.representation(using: .png, properties: [:])!
        put(png, .png)
        precondition(ComposerPaste.content(board).files.first?.data == png)
        put(bitmap.tiffRepresentation!, .tiff)
        let tiff = ComposerPaste.content(board)
        precondition(tiff.files.count == 1 && tiff.files[0].name.hasSuffix(".png"))
        precondition(NSBitmapImageRep(data: tiff.files[0].data) != nil)
        let first = NSPasteboardItem(), second = NSPasteboardItem()
        first.setData(png, forType: .png)
        first.setData(bitmap.tiffRepresentation!, forType: .tiff)
        second.setData(png, forType: .png)
        board.clearContents()
        board.writeObjects([first, second])
        precondition(
            ComposerPaste.content(board).files.count == 2, "One file per item, not per format")
        let rich = NSMutableAttributedString(string: "Hello ")
        rich.append(
            NSAttributedString(
                string: "bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]))
        rich.append(
            NSAttributedString(
                string: " link", attributes: [.link: URL(string: "https://example.com")!]))
        put(
            try rich.data(
                from: NSRange(location: 0, length: rich.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]), .rtf)
        let formatted = ComposerPaste.content(board)
        precondition(formatted.text?.contains("**bold**") == true)
        precondition(formatted.text?.contains("https://example.com") == true)
        put(Data("<p>Hello <b>world</b></p>".utf8), .html)
        precondition(ComposerPaste.content(board).text?.contains("**world**") == true)
        let attachment = NSTextAttachment()
        let wrapper = FileWrapper(regularFileWithContents: png)
        wrapper.preferredFilename = "inline.png"
        attachment.fileWrapper = wrapper
        let rtfd = NSMutableAttributedString(string: "Caption ")
        rtfd.append(NSAttributedString(attachment: attachment))
        put(
            try rtfd.data(
                from: NSRange(location: 0, length: rtfd.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]), .rtfd)
        let embedded = ComposerPaste.content(board)
        precondition(embedded.text == "Caption " && embedded.files.count == 1)
        put(Data("plain 🐝".utf8), .string)
        precondition(ComposerPaste.content(board).text == "plain 🐝")
        put(Data("%PDF-fixture".utf8), .pdf)
        precondition(ComposerPaste.content(board).files.first?.name.hasSuffix(".pdf") == true)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try ComposerPaste.save(
            [.init(name: "../image.png", data: png), .init(name: "../image.png", data: png)],
            in: folder)
        precondition(urls.count == 2 && urls[0] != urls[1])
        let saved = try Data(contentsOf: urls[0])
        precondition(saved == png)
        print(
            "Composer paste passed: PNG, TIFF conversion, multiple items, RTF/HTML formatting, RTFD embedded images, text, PDF, and persistent unique files."
        )
    }
}
