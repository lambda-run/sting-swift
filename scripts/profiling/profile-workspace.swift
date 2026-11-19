import Foundation
import StingProtocol
import StingRender
import Darwin

@main enum ProfileWorkspace {
    static func main() throws {
        let counts = CommandLine.arguments.dropFirst().compactMap(Int.init)
        for count in counts.isEmpty ? [1_000, 10_000, 100_000] : counts {
            var nodes = [ResourceNode(id: "root", title: "Workspace", content: .workspace)]
            for i in 0..<count {
                nodes.append(
                    ResourceNode(
                        id: "n\(i)", parentID: "root", title: "Resource \(i)",
                        content: .message(role: .assistant, body: "Measured content"),
                        metrics: Metrics(tokens: i % 100, memoryBytes: 1024)))
            }
            let snapshot = WorkspaceSnapshot(nodes: nodes)
            var state = CanvasState()
            state.sidebar = false
            state.selectedID = "n0"
            state.panes = .leaf(Pane(id: "tree", content: .tree))
            func measure(_ body: () -> Void) -> Double {
                let start = ContinuousClock.now
                body()
                let parts = start.duration(to: .now).components
                return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
            }
            var index = WorkspaceIndex(WorkspaceSnapshot()), projection = TreeProjection(rows: [])
            let indexMS = measure { index = WorkspaceIndex(snapshot) }
            let projectionMS = measure {
                projection = TreeProjection(
                    rows: WorkspaceLayout().rows(snapshot: snapshot, state: state, index: index))
            }
            var list = DisplayList(width: 1200, height: 800), samples: [Double] = []
            for frame in 0..<120 {
                state.treeScroll = Double(frame % 60) * 32
                samples.append(
                    measure {
                        list = WorkspaceLayout().draw(
                            snapshot: snapshot, state: state, width: 1200, height: 800, frames: [:],
                            index: index, projection: projection)
                    })
            }
            samples.sort()
            let validationMS = measure { try! snapshot.validate() }
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            print(
                "\(count) resources: index \(String(format:"%.2f",indexMS)) ms, projection \(String(format:"%.2f",projectionMS)) ms, cached frame p50 \(String(format:"%.3f",samples[60])) / p95 \(String(format:"%.3f",samples[114])) ms, validate \(String(format:"%.2f",validationMS)) ms, peak RSS \(usage.ru_maxrss/1_048_576) MiB, \(list.commands.count) commands, \(list.hits.count) hit regions"
            )
            fflush(stdout)
        }
    }
}
