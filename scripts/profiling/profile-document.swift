import Foundation
import StingProtocol
import StingRender

// CPU-only synthetic rich documents. No files, windows, clipboard or providers.
@main enum ProfileDocument {
    static func main() async {
        let section =
            "### Reading notes\nA paragraph with **emphasis**, café 👩🏽‍💻 and a [reference](https://example.invalid/guide).\n\n```swift\nlet value = 42\n```\n\n| Name | Value |\n| --- | --- |\n| Result | Ready |\n\n"
        for count in [50, 500] {
            let text = "# " + UUID().uuidString + "\n\n" + String(repeating: section, count: count)
            let
                node = ResourceNode(
                    id: "profile", title: "Reading notes", content: .note(body: text)),
                snapshot = WorkspaceSnapshot(nodes: [node])
            let registry = RendererRegistry(), start = Date()
            var frame = DisplayList(width: 800, height: 600)
            registry.draw(
                node, snapshot: snapshot, in: Rect(0, 0, 800, 600), scroll: 0, into: &frame)
            print(
                "sections=\(count) bytes=\(text.utf8.count) cold_ms=\(Date().timeIntervalSince(start)*1000) commands=\(frame.commands.count)"
            )
            let warm = Date()
            for _ in 0..<30 {
                frame = DisplayList(width: 800, height: 600)
                registry.draw(
                    node, snapshot: snapshot, in: Rect(0, 0, 800, 600), scroll: 0, into: &frame)
            }
            print("sections=\(count) warm_frame_ms=\(Date().timeIntervalSince(warm)*1000/30)")
            let deferredText =
                "# " + UUID().uuidString + "\n\n" + String(repeating: section, count: count)
            let deferredNode = ResourceNode(
                id: "deferred", title: "Reading notes", content: .note(body: deferredText))
            let first = Date()
            frame = DisplayList(width: 800, height: 600)
            registry.draw(
                deferredNode, snapshot: snapshot, in: Rect(0, 0, 800, 600), scroll: 0,
                defersDocumentPreparation: true, into: &frame)
            print(
                "sections=\(count) deferred_first_frame_ms=\(Date().timeIntervalSince(first)*1000) requests=\(frame.documentPreparations?.count ?? 0)"
            )
            let preparing = Date()
            guard let prepared = await DocumentPreparer().prepare(source: deferredText, width: 800)
            else { fatalError("The profiling task was cancelled") }
            print(
                "sections=\(count) background_preparation_ms=\(Date().timeIntervalSince(preparing)*1000)"
            )
            let ready = Date()
            for _ in 0..<30 {
                frame = DisplayList(width: 800, height: 600)
                registry.draw(
                    deferredNode, snapshot: snapshot, in: Rect(0, 0, 800, 600), scroll: 0,
                    preparedDocuments: ["deferred": prepared], defersDocumentPreparation: true,
                    into: &frame)
            }
            print(
                "sections=\(count) owned_prepared_frame_ms=\(Date().timeIntervalSince(ready)*1000/30)"
            )
        }
    }
}
