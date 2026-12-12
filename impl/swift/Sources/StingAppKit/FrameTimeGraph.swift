import AppKit

@MainActor
final class FrameTimeGraph: NSView {
    static let bins = 120
    static let height = 70.0

    struct Trace: Equatable {
        let name: String
        let peaks: [Double]
    }
    private var traces: [Trace] = []
    private let colors: [NSColor] = [.systemTeal, .systemOrange, .systemPink, .systemYellow]

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(_ values: [Trace]) {
        guard values != traces else { return }
        traces = values
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.82).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        let plot = NSRect(x: 5, y: 5, width: max(0, bounds.width - 12), height: max(0, bounds.height - 24))
        let peak = traces.compactMap { $0.peaks.max() }.max() ?? 0
        let ceiling = max(1000.0 / 30, peak)
        let font = NSFont.monospacedSystemFont(ofSize: 9, weight: .medium)
        func label(_ text: String, x: CGFloat, y: CGFloat, color: NSColor) -> CGFloat {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let string = text as NSString
            string.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
            return string.size(withAttributes: attributes).width
        }

        var x = plot.minX
        for (index, trace) in traces.enumerated() {
            let color = colors[index % colors.count]
            x += label(trace.name, x: x, y: plot.maxY + 2, color: color) + 8
            let path = NSBezierPath()
            for (bin, value) in trace.peaks.enumerated() where value > 0 {
                let px = plot.minX + (CGFloat(bin) + 0.5) * plot.width / CGFloat(trace.peaks.count)
                path.move(to: NSPoint(x: px, y: plot.minY))
                path.line(to: NSPoint(x: px, y: plot.minY + plot.height * value / ceiling))
            }
            color.withAlphaComponent(0.8).setStroke()
            path.stroke()
        }
        _ = label(String(format: "5 s · peak %.1f ms", peak), x: x, y: plot.maxY + 2, color: .white)
        var previousY = CGFloat.infinity
        for refresh in [60.0, 120.0] {
            let budget = 1000 / refresh
            let y = plot.minY + plot.height * budget / ceiling
            NSColor.white.withAlphaComponent(refresh == 60 ? 0.48 : 0.25).setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: plot.minX, y: y), to: NSPoint(x: plot.maxX, y: y))
            if previousY - y >= 10 {
                _ = label(String(format: "%.1f ms", budget), x: plot.maxX - 48, y: y, color: .white)
                previousY = y
            }
        }
    }
}
