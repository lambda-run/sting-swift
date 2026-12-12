import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import StingProtocol
import OneShotUI
import OneShotUIMetal
import StingRender

extension HeadlessCatalogRenderer {
    private struct ModelControlsRenderError: Error { let message: String }
    @MainActor static func renderModelControls(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var records: [[String: Any]] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [160.0, 390] {
                for selected in [false, true] {
                    let controls = ModelControls(
                        efforts: [.low, .medium, .high], speeds: [.standard, .fast],
                        options: selected ? .init(effort: .high, speed: .fast) : .init())
                    let height = controls.height + 12, focus: HitAction? = selected ? .effort : nil
                    var state = ModelControlSliders(controls)
                    state.advance(controls, at: 1, focused: focus, reducedMotion: true)
                    var list = DisplayList(width: width, height: height)
                    list.commands.append(.rounded(Rect(0, 0, width, height), 14, .panel))
                    list.commands.append(
                        .roundedStroke(Rect(0.5, 0.5, width - 1, height - 1), 14, 0.5, .line))
                    list.text("Model settings", 16, 12, width - 32, size: 12, ink: .muted)
                    state.draw(
                        controls, width: width, focused: focus, at: 1, reducedMotion: true,
                        into: &list)
                    guard list.hits.count == 2,
                        list.hits.allSatisfy({
                            $0.slider != nil && $0.accessibility.valueDescription != nil
                        }), UIDrawingLayer.inspect(list.commands) != nil
                    else {
                        throw ModelControlsRenderError(
                            message: "Invalid model slider geometry or AX metadata")
                    }
                    renderer.commands = list.commands
                    let image = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 2)
                    let name =
                        "model-controls-\(selected ? "high-fast":"auto")-\(theme.rawValue)-\(Int(width)).png"
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            output.appendingPathComponent(name) as CFURL,
                            UTType.png.identifier as CFString, 1, nil)
                    else { throw ModelControlsRenderError(message: "PNG destination") }
                    CGImageDestinationAddImage(destination, image, nil)
                    guard CGImageDestinationFinalize(destination) else {
                        throw ModelControlsRenderError(message: "PNG export")
                    }
                    records.append([
                        "file": name, "width": width, "height": height, "theme": theme.rawValue,
                        "sliderValues": list.hits.compactMap { $0.slider?.value },
                        "desktopExecution": false,
                    ])
                }
            }
        }
        try JSONSerialization.data(
            withJSONObject: [
                "status": "passed", "count": records.count, "outputs": records,
                "desktopExecution": false,
            ], options: [.prettyPrinted, .sortedKeys]
        ).write(to: output.appendingPathComponent("proof.json"))
        print("Exported12 production model-control frames without desktop interaction.")
    }
}
