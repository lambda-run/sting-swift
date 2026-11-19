import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal

extension HeadlessCatalogRenderer {
    private struct MathRenderError: Error { let message: String }
    /// This fixture uses only shared package types for layout and drawing.
    @MainActor static func renderMath(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fixtures = [
            ("Fraction and root", #"\frac{-b\pm\sqrt{b^2-4ac}}{2a}"#),
            ("Boxed binomial", #"\binom{23}{2}=\frac{23\cdot22}{2}=\boxed{253}"#),
            (
                "Aligned matrix",
                #"\begin{aligned}A&=\begin{pmatrix}1&2\\3&4\end{pmatrix}\\b&=\frac{x^2+1}{y}\end{aligned}"#
            ),
            ("Literal fallback", #"\unsupported{x}"#),
        ].map { (title: $0.0, math: MathTypesetting($0.1, size: 20)) }
        var records: [[String: Any]] = []
        for width in [390.0, 900] {
            let rowHeights = fixtures.map { max(96, $0.math.height + 54) },
                height = 100 + rowHeights.reduce(0, +)
            var list = DrawingList<ControlAction>(width: width, height: height)
            list.fill(Rect(0, 0, width, height), .background)
            list.text("Native math", 24, 24, width - 48, size: 20)
            list.text("Shared layout and Metal drawing", 24, 54, width - 48, size: 12, ink: .muted)
            var y = 96.0
            for (index, fixture) in fixtures.enumerated() {
                let scale = min(1, (width - 48) / max(1, fixture.math.width))
                list.text(fixture.title, 24, y, width - 48, size: 12, ink: .muted)
                fixture.math.draw(x: 24, y: y + 25, scale: scale, into: &list)
                y += rowHeights[index]
            }
            guard list.hits.isEmpty, UIDrawingLayer.inspect(list.commands) != nil else {
                throw MathRenderError(message: "Invalid standalone math commands")
            }
            let renderer = try MetalRenderer(device: device, resolveInk: { $0 })
            renderer.commands = list.commands
            let image = try renderer.image(size: CGSize(width: width, height: height), scale: 2)
            let name = "shared-math-\(Int(width)).png"
            guard
                let destination = CGImageDestinationCreateWithURL(
                    output.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString,
                    1, nil)
            else { throw MathRenderError(message: "PNG destination") }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                throw MathRenderError(message: "PNG export")
            }
            records.append([
                "file": name, "width": width, "height": height, "commands": list.commands.count,
                "supported": fixtures.map { $0.math.supported }, "desktopExecution": false,
            ])
        }
        try JSONSerialization.data(
            withJSONObject: [
                "status": "passed", "count": records.count, "outputs": records,
                "desktopExecution": false, "drawingBuffer": "OneShotUI.DrawingList<ControlAction>",
            ], options: [.prettyPrinted, .sortedKeys]
        ).write(to: output.appendingPathComponent("proof.json"))
        print("Exported2 standalone math frames without desktop interaction.")
    }
}
