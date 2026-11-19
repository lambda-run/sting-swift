import StingAppKit
import Foundation
import MetalKit
import StingProtocol
import StingRender

@main enum ProfileMetal {
    @MainActor static func main() throws {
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
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        let renderer = try MetalBackend(device: device)
        var samples: [Double] = []
        for i in 0..<31 {
            state.treeScroll = Double(i) * 32
            let start = ContinuousClock.now
            renderer.frame = WorkspaceLayout().draw(
                snapshot: snapshot, state: state, width: 1200, height: 800, frames: [:],
                index: index, projection: projection)
            _ = try renderer.image(size: CGSize(width: 1200, height: 800), scale: 1)
            let parts = start.duration(to: .now).components
            let ms = Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
            if i == 0 {
                print("Cold frame (glyph rasterization): \(String(format:"%.3f",ms)) ms")
            } else {
                samples.append(ms)
            }
        }
        samples.sort()
        print(
            "100000 resources, 1200×800 Metal + CPU layout + synchronous image readback: p50 \(String(format:"%.3f",samples[15])) / p95 \(String(format:"%.3f",samples[28])) ms (30 scrolling frames)"
        )
    }
}
