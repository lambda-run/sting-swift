import StingAppKit
import AppKit
import MetalKit
import StingRender

/// Reproduce a composer moved out of GlassHost with autoResizeDrawable disabled.
@main enum ComposerSurfaceCheck {
    @MainActor static func main() throws {
        guard CommandLine.arguments.contains("--allow-desktop") else {
            FileHandle.standardError.write(
                Data(
                    "Desktop checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.\n"
                        .utf8))
            exit(2)
        }
        _ = NSApplication.shared
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        let renderer = try MetalBackend(device: device, appearance: Appearance())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: [.borderless],
            backing: .buffered, defer: false)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
        window.contentView = host
        let view = MTKView(frame: NSRect(x: 0, y: 0, width: 600, height: 184), device: device)
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 600, height: 184)
        host.addSubview(view)
        for scale in [1.0, 1.25, 1.5] {
            host.bounds = NSRect(x: 0, y: 0, width: 1000 / scale, height: 600 / scale)
            for suggestions in [0, 6, 0] {
                let height = ComposerContentLayout.preferredHeight(
                    width: 600, docked: true, attachmentWidths: [], suggestionCount: suggestions,
                    hasStatus: false)
                view.frame = NSRect(x: 0, y: 0, width: 600, height: height)
                view.bounds = NSRect(origin: .zero, size: view.frame.size)
                renderer.frame = DisplayList(width: 600, height: height)
                renderer.draw(in: view)
                let points = view.convert(view.bounds, to: nil).size
                let expected = CGSize(
                    width: ceil(points.width * window.backingScaleFactor),
                    height: ceil(points.height * window.backingScaleFactor))
                precondition(
                    view.drawableSize == expected, "Stale composer pixel surface after resize")
                precondition(
                    abs(
                        view.drawableSize.width / view.bounds.width - view.drawableSize.height
                            / view.bounds.height) < 0.02,
                    "Composer must render with uniform pixel scale")
            }
        }
        print(
            "Composer surface passed: grow/shrink with six suggestions at 100%, 125%, and 150% text scale."
        )
    }
}
