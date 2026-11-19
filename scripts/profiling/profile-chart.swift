import Foundation
import StingProtocol
import StingRender

// CPU-only fixture with synthetic data: no windows, providers or clipboard.
@main enum ProfileChart {
    static func main() throws {
        for count in [100, 20_000] {
            let plot = Plot(
                title: "Chart profile", xLabel: "Sample", yLabel: "Value",
                series: [
                    .init(
                        "Signal",
                        points: (0..<count).map { .init(Double($0), sin(Double($0) / 32) * 100) })
                ])
            let text = String(decoding: try JSONEncoder().encode(plot), as: UTF8.self)
            let
                node = ResourceNode(
                    id: "profile", title: "Chart profile", content: .note(body: text)),
                snapshot = WorkspaceSnapshot(nodes: [node])
            let registry = RendererRegistry()
            var motion = UIChartMotion()
            let cold = Date()
            var frame = DisplayList(width: 800, height: 500)
            registry.draw(
                node, snapshot: snapshot, in: Rect(0, 0, 800, 500), scroll: 0, view: .chart,
                into: &frame)
            motion.apply(to: &frame, at: 0)
            print(
                "points=\(count) cold_ms=\(Date().timeIntervalSince(cold)*1000) commands=\(frame.commands.count)"
            )
            let start = Date()
            for index in 0..<30 {
                let width = 300 + Double(index % 15) * 24
                frame = DisplayList(width: width, height: 500)
                registry.draw(
                    node, snapshot: snapshot, in: Rect(0, 0, width, 500), scroll: 0, view: .chart,
                    into: &frame)
                motion.apply(to: &frame, at: Double(index) / 60)
            }
            print("points=\(count) resized_frame_ms=\(Date().timeIntervalSince(start)*1000/30)")
            var changed = plot
            changed.series[0].points = plot.series[0].points.map {
                .init($0.x, $0.y * 0.7 + cos($0.x / 23) * 10)
            }
            let changedNode = ResourceNode(
                id: "profile", title: "Chart profile",
                content: .note(
                    body: String(decoding: try JSONEncoder().encode(changed), as: UTF8.self)))
            var warm = DisplayList(width: 800, height: 500)
            registry.draw(
                changedNode, snapshot: snapshot, in: Rect(0, 0, 800, 500), scroll: 0, view: .chart,
                into: &warm)
            motion.reset()
            frame = DisplayList(width: 800, height: 500)
            registry.draw(
                node, snapshot: snapshot, in: Rect(0, 0, 800, 500), scroll: 0, view: .chart,
                into: &frame)
            motion.apply(to: &frame, at: 0)
            let moving = Date()
            var animated = 0
            for index in 0..<30 {
                frame = DisplayList(width: 800, height: 500)
                registry.draw(
                    changedNode, snapshot: snapshot, in: Rect(0, 0, 800, 500), scroll: 0,
                    view: .chart, into: &frame)
                motion.apply(to: &frame, at: 1 + Double(index) / 60)
                if motion.isAnimating { animated += 1 }
            }
            print(
                "points=\(count) moving_frame_ms=\(Date().timeIntervalSince(moving)*1000/30) animated_frames=\(animated)"
            )
        }
    }
}
