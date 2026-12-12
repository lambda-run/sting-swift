import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingRender

@main enum PreviewModelControls {
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 2, let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Usage: preview-model-controls output-directory")
        }
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let controls = ModelControls(
            efforts: [.low, .medium, .high], speeds: [.standard, .fast],
            options: .init(effort: .high, speed: .standard))
        for theme in [ColorTheme.sting, .light, .paper] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            let width = 390.0, height = controls.height + 49
            var frame = DisplayList(width: width, height: height)
            frame.fill(Rect(0, 0, width, height), .panel)
            frame.text("Model", 20, 12, width - 60, size: 12, ink: .muted)
            controls.draw(width: width, into: &frame)
            frame.text("gpt-6.1-sol", 20, controls.height + 17, width - 60, size: 13)
            frame.commands.append(
                .icon(Rect(width - 34, controls.height + 17, 14, 14), .check, .text))
            renderer.frame = frame
            let image = try renderer.image(size: CGSize(width: width, height: height), scale: 2)
            let output = directory.appendingPathComponent(
                "sting-model-controls-\(theme.rawValue).png")
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                .write(to: output)
            print(output.path)
            let glassWidth = GlassControls.windowWidth, glassHeight = GlassControls.windowHeight
            var glassFrame = DisplayList(width: glassWidth, height: glassHeight)
            glassFrame.fill(Rect(0, 0, glassWidth, glassHeight), .background)
            glassFrame.fill(Rect(0, 0, glassWidth, 44), .panel)
            glassFrame.text(GlassControls.title, 20, 14, glassWidth - 84, size: 13)
            glassFrame.commands.append(.icon(Rect(glassWidth - 35, 14, 14, 14), .close, .text))
            GlassControls.draw(appearance, into: &glassFrame)
            glassFrame.text(
                "Tab switch · ← → adjust · ⇧ larger steps", 24, glassHeight - 27, glassWidth - 144,
                size: 9, ink: .muted)
            let reset = Rect(glassWidth - 112, glassHeight - 38, 88, 28)
            glassFrame.commands.append(.rounded(reset, 8, .raised))
            glassFrame.commands.append(.centerText(reset.inset(6), "Reset", 12, .text, false))
            renderer.frame = glassFrame
            let glassImage = try renderer.image(
                size: CGSize(width: glassWidth, height: glassHeight), scale: 2)
            let glassOutput = directory.appendingPathComponent(
                "sting-glass-slider-\(theme.rawValue).png")
            try NSBitmapImageRep(cgImage: glassImage).representation(using: .png, properties: [:])!
                .write(to: glassOutput)
            print(glassOutput.path)
        }
    }
}
