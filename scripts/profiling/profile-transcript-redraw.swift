import Foundation
import StingProtocol
import StingRender

/// Rebuilds an unchanged resource transcript, matching the live sampled path.
@main enum ProfileTranscriptRedraw {
    static func main() {
        let root = ResourceNode(id: "chat", title: "Redraw profile", content: .conversation)
        let nodes = (0..<20).map { index in
            ResourceNode(
                id: "m\(index)", parentID: root.id, title: "Message \(index)",
                content: .message(
                    role: .assistant,
                    body: """
                        ## Result \(index)
                        A paragraph with **emphasis**, `inline code`, and a [reference](https://example.com).

                        | Host | State | Detail |
                        | --- | --- | --- |
                        | alpha-\(index) | Ready | Reachable over the configured connection |
                        | beta-\(index) | Timeout | Requires verification |

                        - First finding with additional text for wrapping across the viewport.
                        - Second finding with **bold content** and `values`.

                        ```sh
                        ls -la
                        echo result-\(index)
                        ```
                        """))
        }
        let snapshot = WorkspaceSnapshot(nodes: [root] + nodes)
        var samples: [Double] = [], commands = 0, selected = ""
        for frame in 0..<41 {
            let start = ProcessInfo.processInfo.systemUptime
            var list = DisplayList(width: 1000, height: 800)
            Notebook(root: root, snapshot: snapshot).draw(
                snapshot: snapshot, in: Rect(0, 0, 1000, 800), scroll: Double(frame % 10) * 80,
                into: &list)
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
            commands += list.commands.count
            if frame == 0 {
                selected = list.textDocuments.map(\.text).joined(separator: "\n")
                print(String(format: "Cold redraw: %.3f ms", elapsed))
            } else {
                samples.append(elapsed)
            }
        }
        samples.sort()
        print(
            String(
                format:
                    "Unchanged transcript (20 rich messages): redraw p50 %.3f / p95 %.3f ms; %d emitted commands across 41 frames; %d selectable characters",
                samples[20], samples[38], commands, selected.count))
    }
}
