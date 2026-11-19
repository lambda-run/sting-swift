import Foundation
import StingProtocol
import StingRender

@main enum ProfileNotebook {
    static func main() async {
        let root = ResourceNode(id: "chat", title: "Profile", content: .conversation)
        var command = ResourceNode(
            id: "command", parentID: root.id, title: "Output",
            content: .process(command: "generate"))
        command.output = (0..<100_000).map { "line \($0): command output" }.joined(separator: "\n")
        var snapshot = WorkspaceSnapshot(nodes: [root, command])
        let preparer = NotebookPreparer()
        let coldStart = ContinuousClock.now
        let notebook = await preparer.prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 1000)
        let cold = coldStart.duration(to: .now).components
        print(
            String(
                format: "Cold preparation: %.3f ms",
                Double(cold.seconds) * 1000 + Double(cold.attoseconds) / 1e15))
        var updateSamples: [Double] = []
        for revision in 1...120 {
            snapshot.revision = revision
            snapshot.nodes[1].metrics.tokens = revision
            let start = ContinuousClock.now
            _ = await preparer.prepare(
                root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 1000)
            let elapsed = start.duration(to: .now).components
            updateSamples.append(
                Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
        }
        updateSamples.sort()
        let preparations = await preparer.preparationCount
        print(
            String(
                format: "120 metric updates: %d total preparations; update p95 %.3f ms",
                preparations, updateSamples[114]))
        precondition(preparations == 1, "Metric changes rebuilt notebook content")
        var visible = DisplayList(width: 1000, height: 800)
        notebook.draw(snapshot: snapshot, in: Rect(0, 0, 1000, 800), scroll: 0, into: &visible)
        precondition(
            visible.textDocuments.contains { $0.text.contains("line 0: command output") },
            "The measured notebook must render its expected output")
        var samples: [Double] = [], maximumLines = 0
        for frame in 0..<120 {
            let start = ContinuousClock.now
            var list = DisplayList(width: 1000, height: 800)
            notebook.draw(
                snapshot: snapshot, in: Rect(0, 0, 1000, 800), scroll: Double(frame) * 10_000,
                into: &list)
            maximumLines = max(maximumLines, list.textDocuments.reduce(0) { $0 + $1.lines.count })
            let duration = start.duration(to: .now).components
            samples.append(Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15)
        }
        samples.sort()
        print(
            String(
                format:
                    "100,000 output lines; cached CPU frame p50 %.3f ms, p95 %.3f ms; at most %d selectable lines/frame",
                samples[60], samples[114], maximumLines))
        precondition(maximumLines <= 42, "Offscreen text reached the renderer")
    }
}
