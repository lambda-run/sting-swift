import StingAppKit
import Foundation
import MetalKit
import StingProtocol
import StingRender

@main enum ProfileMetal {
    enum ProfileError: Error { case invalidScale, metalUnavailable }

    static func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }

    @MainActor static func main() throws {
        // Fixed appearance and textures only. No window, display or live desktop state.
        guard CommandLine.arguments.count <= 2,
            let scale = Double(CommandLine.arguments.dropFirst().first ?? "1"), scale == 1 || scale == 2
        else { throw ProfileError.invalidScale }
        let count = 100_000
        var nodes = [ResourceNode(id: "root", title: "Workspace", content: .workspace)]
        for i in 0..<count {
            nodes.append(
                ResourceNode(
                    id: "n\(i)", parentID: "root", title: "Resource \(i)",
                    content: .message(role: .assistant, body: "Measured content"),
                    metrics: Metrics(tokens: i % 100, memoryBytes: 1024)))
        }
        let snapshot = WorkspaceSnapshot(nodes: nodes), index = WorkspaceIndex(snapshot)
        var state = CanvasState()
        state.sidebar = false
        state.selectedID = "n0"
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        let projection = TreeProjection(
            rows: WorkspaceLayout().rows(snapshot: snapshot, state: state, index: index))
        guard let device = MTLCreateSystemDefaultDevice() else { throw ProfileError.metalUnavailable }
        let renderer = try MetalBackend(device: device, appearance: Appearance())
        print("100000 resources at 1200×800 points, \(Int(scale))×, offscreen with synchronous readback")
        var samples: [Double] = []
        for i in 0..<31 {
            state.treeScroll = Double(i) * 32
            let start = ContinuousClock.now
            renderer.frame = WorkspaceLayout().draw(
                snapshot: snapshot, state: state, width: 1200, height: 800, frames: [:],
                index: index, projection: projection)
            let prepared = ContinuousClock.now
            _ = try renderer.image(size: CGSize(width: 1200, height: 800), scale: scale)
            let end = ContinuousClock.now
            let total = milliseconds(start.duration(to: end))
            if i == 0 {
                let layout = milliseconds(start.duration(to: prepared))
                let draw = milliseconds(prepared.duration(to: end))
                print(String(format: "Cold layout %.3f ms, render and readback %.3f ms, total %.3f ms", layout, draw, total))
            } else {
                samples.append(total)
            }
        }
        samples.sort()
        let p95 = Int(ceil(Double(samples.count) * 0.95)) - 1
        let median = (samples[14] + samples[15]) * 0.5
        print(String(format: "30 scrolling frames, median %.3f ms, p95 %.3f ms", median, samples[p95]))
    }
}
