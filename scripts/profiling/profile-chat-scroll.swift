import Foundation
import StingProtocol
import StingRender

@main enum ProfileChatScroll {
    static func main() async {
        let root = ResourceNode(id: "scroll-chat", title: "Scrolling", content: .conversation)
        let body = (0..<240).map {
            "Paragraph \($0): A readable response with **bold text**, an ordinary sentence, and `inline code`.\n\n"
        }.joined()
        let reply = ResourceNode(
            id: "scroll-reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: body))
        let snapshot = WorkspaceSnapshot(nodes: [root, reply])
        let notebook = await NotebookPreparer().prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 1000)
        var samples: [Double] = [], maximumLines = 0
        for index in 0..<240 {
            let start = ContinuousClock.now
            var list = DisplayList(width: 1000, height: 800)
            notebook.draw(
                snapshot: snapshot, in: Rect(0, 0, 1000, 800), scroll: Double(index) * 36,
                into: &list)
            let elapsed = start.duration(to: .now).components
            if index >= 20 {
                samples.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
            }
            maximumLines = max(maximumLines, list.textDocuments.reduce(0) { $0 + $1.lines.count })
        }
        samples.sort()
        print(
            String(
                format:
                    "Rich chat CPU layout, 220 warmed scroll frames: p50 %.3f ms; p95 %.3f ms; maximum %d visible lines",
                samples[samples.count / 2], samples[Int(Double(samples.count) * 0.95)], maximumLines
            ))
    }
}
