import StingAppKit
import Foundation
import AppKit
import MetalKit
import StingProtocol
import StingRender

@main enum InteractionCheck {
    @MainActor static func main() throws {
        let source = "let value = 42\n\tprint(value)\n"
        let node = ResourceNode(
            id: "source", title: "Example.swift",
            content: .textFile(path: "Example.swift", body: source))
        var frame = DisplayList(width: 640, height: 180)
        frame.fill(Rect(0, 0, 640, 180), .background)
        RendererRegistry().draw(
            node, snapshot: .init(nodes: [node]), in: Rect(8, 8, 624, 160), scroll: 0, into: &frame)
        let first = frame.textDocuments[0].lines[0]
        let selection = RenderedTextSelection()
        precondition(
            selection.begin(
                at: CGPoint(x: first.rect.x, y: first.rect.y + 8), in: frame, clicks: 1,
                extend: false))
        selection.drag(to: CGPoint(x: 600, y: first.rect.y + 8), in: frame)
        precondition(selection.selection?.selectedText == "let value = 42")
        selection.end()
        selection.selectAll(in: frame)
        precondition(
            selection.selection?.selectedText == source, "Copy must preserve the original tab")
        selection.decorate(&frame)
        let highlights = frame.commands.filter {
            if case .fill(_, let ink) = $0 { return ink.a == 0.28 }
            return false
        }
        precondition(highlights.count == 2)
        precondition(
            selection.begin(
                at: CGPoint(x: first.rect.x + 35, y: first.rect.y + 8), in: frame, clicks: 2,
                extend: false))
        precondition(selection.selection?.selectedText == "value")
        selection.end()
        precondition(
            selection.begin(
                at: CGPoint(x: first.rect.x + 35, y: first.rect.y + 8), in: frame, clicks: 3,
                extend: false))
        precondition(selection.selection?.selectedText == "let value = 42\n")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("ordinary text", forType: .string)
        precondition(ContextDrop.payload(board).count == 0)
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString("source", forType: .stingResource)
        item.setString("file:///tmp/example.swift", forType: .fileURL)
        board.writeObjects([item])
        let payload = ContextDrop.payload(board)
        precondition(
            payload.ids == ["source"] && payload.urls.isEmpty,
            "Internal file drags must not attach twice")
        board.clearContents()
        let group = NSPasteboardItem()
        group.setString("source", forType: .stingResource)
        group.setData(try JSONEncoder().encode(["source", "other"]), forType: .stingResources)
        board.writeObjects([group])
        precondition(ContextDrop.payload(board).ids == ["other", "source"])
        board.clearContents()
        board.writeObjects([URL(fileURLWithPath: "/tmp/example.swift") as NSURL])
        precondition(ContextDrop.payload(board).urls.count == 1)
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        let renderer = try MetalBackend(device: device)
        renderer.frame = frame
        let image = try renderer.image(size: CGSize(width: 640, height: 180), scale: 2)
        try FileManager.default.createDirectory(
            atPath: "dist/previews", withIntermediateDirectories: true)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: "dist/previews/sting-text-selection.png"))
        var button = DisplayList(width: 214, height: 60)
        button.fill(Rect(0, 0, 214, 60), Ink(0.07, 0.08, 0.10))
        button.commands.append(.rounded(Rect(40, 15, 134, 30), 8, Ink(0.15, 0.16, 0.19)))
        button.commands.append(
            .centerText(Rect(46, 21, 122, 18), "Mark all read", 12, Ink(1, 1, 1), false))
        renderer.frame = button
        let buttonImage = try renderer.image(size: CGSize(width: 214, height: 60), scale: 2)
        let bitmap = NSBitmapImageRep(cgImage: buttonImage)
        var xs: [Int] = [], ys: [Int] = []
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                if let c = bitmap.colorAt(x: x, y: y), c.redComponent > 0.8, c.greenComponent > 0.8,
                    c.blueComponent > 0.8
                {
                    xs.append(x)
                    ys.append(y)
                }
            }
        }
        precondition(!xs.isEmpty)
        let centerX = Double(xs.min()! + xs.max()!) / 4, centerY = Double(ys.min()! + ys.max()!) / 4
        precondition(
            abs(centerX - 107) < 1.5 && abs(centerY - 30) < 3, "Button glyphs are not centered")
        try bitmap.representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: "dist/previews/sting-centered-button.png"))
        print(
            "Native interaction checks passed: drag selection, word/line selection, tab-preserving copy, valid drops and resource/file deduplication"
        )
        print("Native button center: \(centerX), \(centerY); target 107, 30")
    }
}
