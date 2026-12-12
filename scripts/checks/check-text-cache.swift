import StingAppKit
import AppKit
import MetalKit
import StingRender

/// Scroll beyond the texture budget while keeping most visible rows unchanged.
@main enum TextCacheCheck {
    @MainActor static func main() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        let renderer = try MetalBackend(device: device, appearance: Appearance())
        var maximumMisses = 0
        for step in 0..<120 {
            var frame = DisplayList(width: 500, height: 600)
            frame.commands.append(.icon(Rect(470, 8, 16, 16), .close, .text))
            for row in 0..<30 {
                frame.text(
                    "Chat line \(step*10+row)", 12, Double(row) * 20, 440, size: 12, ink: .text)
            }
            renderer.frame = frame
            let before = renderer.textRasterizationCount
            _ = try renderer.image(size: CGSize(width: 500, height: 600), scale: 1)
            let misses = renderer.textRasterizationCount - before
            if step > 0 {
                maximumMisses = max(maximumMisses, misses)
                precondition(
                    misses == 10,
                    "Scrolling evicted visible text or the persistent icon: \(misses) rasterizations"
                )
            }
        }
        let before = renderer.textRasterizationCount
        _ = try renderer.image(size: CGSize(width: 500, height: 600), scale: 1)
        precondition(
            renderer.textRasterizationCount == before, "An unchanged frame rasterized text")
        print(
            "Text cache passed: 1,220 distinct chat lines, at most \(maximumMisses) new rasterizations per scrolling frame, zero on repeat; visible rows and icons survive eviction."
        )
        try checkResizing(renderer)
    }

    @MainActor private static func checkResizing(_ renderer: MetalBackend) throws {
        let size = CGSize(width: 400, height: 48)
        func render(labelWidth: Double) throws -> Data {
            var frame = DisplayList(width: size.width, height: size.height)
            frame.text("Window resize text", 12, 12, labelWidth, size: 14, ink: .text)
            renderer.frame = frame
            let image = try renderer.image(size: size, scale: 2)
            return image.dataProvider!.data! as Data
        }

        let before = renderer.textRasterizationCount
        let narrow = try render(labelWidth: 60)
        let wider = try render(labelWidth: 90)
        let full = try render(labelWidth: 160)
        precondition(narrow != wider && wider != full, "Text did not truncate to each width")
        for width in 161...280 {
            let output = try render(labelWidth: Double(width))
            precondition(output == full, "Resizing changed pixels while the full label fits")
        }
        let cachedNarrow = try render(labelWidth: 60)
        precondition(cachedNarrow == narrow, "Reusing the full text changed truncated output")
        let rasterizations = renderer.textRasterizationCount - before
        precondition(rasterizations == 3, "Resize sweep rasterized \(rasterizations) textures instead of 3")
        print("Resize cache passed: one full-label texture across 121 widths, plus two truncations.")
    }
}
