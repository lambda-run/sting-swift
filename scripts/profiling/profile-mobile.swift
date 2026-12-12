import Foundation
import StingProtocol
import StingRender
@main enum Benchmark {
    static func main() throws {
        var nodes = [ResourceNode(id: "root", title: "Workspace", content: .workspace)]
        let projects = CommandLine.arguments.dropFirst().first.flatMap(Int.init) ?? 50
        for p in 0..<max(1, projects) {
            nodes.append(
                ResourceNode(
                    id: "p\(p)", parentID: "root", title: "Project \(p)",
                    content: .project(path: "/tmp/p\(p)")))
            for a in 0..<20 {
                nodes.append(
                    ResourceNode(
                        id: "a\(p)-\(a)", parentID: "p\(p)", title: "Agent \(a)",
                        content: .agent(provider: "Test")))
            }
        }
        let snapshot = WorkspaceSnapshot(nodes: nodes)
        var times: [Double] = []
        for i in 0..<8 {
            var state = MobileWorkspaceState()
            state.scrollOffset = Double(i) * 100
            let start = ProcessInfo.processInfo.systemUptime
            let frame = MobileWorkspaceLayout().draw(
                snapshot: snapshot, state: state, width: 440, height: 956,
                insets: MobileInsets(top: 62, bottom: 34), nativeEditor: true)
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            if frame.displayList.commands.isEmpty { fatalError() }
        }
        let result: [String: Any] = [
            "nodes": nodes.count, "layout_ms": times,
            "mean_ms": times.reduce(0, +) / Double(times.count), "max_ms": times.max()!,
        ]
        let data = try JSONSerialization.data(
            withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }
}
