import StingAppKit
import AppKit
import MetalKit
import StingRender

@main enum TextRenderingCheck {
    @MainActor static func main() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        var appearance = Appearance()
        appearance.theme = .light
        let renderer = try MetalBackend(device: device, appearance: appearance)
        let size = CGSize(width: 800, height: 300)
        func frame(offset: Double) -> DisplayList {
            var list = DisplayList(width: size.width, height: size.height)
            list.fill(Rect(0, 0, size.width, size.height), .background)
            list.commands += [
                .text(
                    Rect(20 + offset, 20 + offset, 500, 30), "My workspace · Lyndon’s MacBook Pro",
                    13, .text, false),
                .styledText(
                    Rect(20 + offset, 60 + offset, 500, 30),
                    [StyledTextRun("ChatGPT request blocked", .text, style: TextStyle(bold: true))],
                    13, false),
                .rightText(
                    Rect(20 + offset, 100 + offset, 500, 30), "Manage ChatGPT usage", 12, .accent,
                    false),
                .centerText(
                    Rect(20 + offset, 140 + offset, 500, 30), "Write a follow-up", 12, .text, false),
                .text(
                    Rect(20 + offset, 190 + offset, 500, 30), "let message = \"Hello, world\"", 12,
                    .text, true),
            ]
            MarkdownRenderer().draw(
                markdown:
                    "I checked your configuration and verified `~/.ssh/config` and tested all 14 aliases.",
                in: Rect(20, 230, 760, 60), into: &list)
            // Give code glyphs a distinct color so the GPU output can be checked
            // against the background geometry measured by the Markdown layout.
            list.commands = list.commands.map { command in
                guard case .styledText(let box, let runs, let size, let mono) = command else {
                    return command
                }
                return .styledText(
                    box,
                    runs.map { run in
                        var run = run
                        if run.style?.code == true { run.ink = Ink(1, 0, 1) }
                        return run
                    }, size, mono)
            }
            return list
        }
        let exportOnly = CommandLine.arguments.contains("--export-only")
        let output =
            CommandLine.arguments.last.flatMap { $0.hasSuffix(".png") ? $0 : nil }
            ?? "dist/previews/text-rendering.png"
        for scale in [1.0, 1.5, 2.0, 2.5, 3.0, 4.0] {
            renderer.frame = frame(offset: 0)
            let aligned = try renderer.image(size: size, scale: scale)
            renderer.frame = frame(offset: 0.2 / scale)
            let fractional = try renderer.image(size: size, scale: scale)
            if !exportOnly {
                precondition(
                    (aligned.dataProvider!.data! as Data)
                        == (fractional.dataProvider!.data! as Data),
                    "Fractional placement resampled text at scale \(scale)")
                let background = renderer.frame.commands.compactMap { command -> Rect? in
                    if case .rounded(let rect, 3, .raised) = command { return rect }
                    return nil
                }.last!
                let bitmap = NSBitmapImageRep(cgImage: fractional)
                var left = bitmap.pixelsWide, right = 0
                for y in Int(
                    background.y * scale)..<min(
                        bitmap.pixelsHigh, Int(ceil((background.y + background.height) * scale)))
                {
                    for x in 0..<bitmap.pixelsWide {
                        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                        else { continue }
                        if color.redComponent > 0.7 && color.blueComponent > 0.7
                            && color.greenComponent < 0.3
                        {
                            left = min(left, x)
                            right = max(right, x)
                        }
                    }
                }
                precondition(
                    right > left && abs(Double(left) / scale - background.x) < 3
                        && abs(Double(right) / scale - (background.x + background.width)) < 3,
                    "Inline code glyphs drifted from their highlight at scale \(scale)")
            }
            if scale == 2 {
                try FileManager.default.createDirectory(
                    at: URL(fileURLWithPath: output).deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try NSBitmapImageRep(cgImage: fractional).representation(
                    using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
            }
        }
        print(
            exportOnly
                ? "Exported text sample: \(output)"
                : "Text rendering passed: plain, styled, right-aligned, centered, monospace and inline code highlight alignment at six display/zoom scales"
        )
    }
}
