import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal

extension HeadlessCatalogRenderer {
    private struct SharedPresentationError: Error { let message: String }
    /// Uses the SDK's standalone buffer, appearance, markup and source renderer.
    @MainActor static func renderSharedPresentation(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var records: [[String: Any]] = []
        for theme in UIColorTheme.allCases {
            var appearance = UIAppearanceValues()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 900] {
                let height = 580.0, panel = Rect(16, 84, width - 32, 480)
                var list = UISelectableDrawingList<ControlAction>(width: width, height: height)
                list.fill(Rect(0, 0, width, height), palette.theme.resolve(.background))
                list.commands.append(
                    .ellipse(
                        Rect(width - 220, 10, 210, 210),
                        palette.theme.resolve(.accent.opacity(0.18))))
                list.text(theme.title, 24, 24, width - 48, size: 20)
                list.text("Shared native presentation", 24, 54, width - 48, size: 12, ink: .muted)
                if palette.usesGlass(reduceTransparency: false) {
                    list.commands.append(.backdrop(panel, 12, palette.blurRadius))
                }
                list.commands.append(.rounded(panel, 12, .panel))
                list.text("Typography", 32, 104, width - 64, size: 12, ink: .muted)
                let runs = UIInlineMarkdown.parse(
                    "**Bold** · *italic* · `code` · [link](https://example.com)")
                list.commands.append(.styledText(Rect(32, 134, width - 64, 30), runs, 15, false))
                list.text("Unicode · café · é · 🐝", 32, 172, width - 64, size: 15)
                list.text("Math", 32, 216, width - 64, size: 12, ink: .muted)
                let extracted = UIInlineMathMarkup.inline(#"Energy $E=mc^2$"#)
                guard let formula = extracted.formulas.first, formula.raw == "$E=mc^2$" else {
                    throw SharedPresentationError(message: "Formula source changed")
                }
                MathTypesetting(formula.source, size: 22).draw(x: 32, y: 242, into: &list)
                list.text("Source", 32, 304, width - 64, size: 12, ink: .muted)
                let source =
                    "/* Native source */\nlet title = \"OneShot UI 🐝\"\nlet count = 42\n\tprint(title) // exact source\n"
                UISourceTextRenderer().draw(
                    text: source, path: "example.swift", in: Rect(24, 330, width - 48, 160),
                    into: &list)
                guard let document = list.textDocuments.first else {
                    throw SharedPresentationError(message: "Missing selection metadata")
                }
                var selection = UITextSelection(document: document, offset: 0)
                selection.focus = source.utf16.count
                guard selection.selectedText == source, document.lines.first?.start == 0,
                    UIDrawingLayer.inspect(list.commands) != nil
                else { throw SharedPresentationError(message: "Source or geometry changed") }
                list.text(
                    "\(document.lines.count) visible lines", 32, 526, width - 64, size: 12,
                    ink: .muted)
                renderer.commands = list.commands
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                let name = "shared-presentation-\(theme.rawValue)-\(Int(width)).png"
                guard
                    let destination = CGImageDestinationCreateWithURL(
                        output.appendingPathComponent(name) as CFURL,
                        UTType.png.identifier as CFString, 1, nil)
                else { throw SharedPresentationError(message: "PNG destination") }
                CGImageDestinationAddImage(destination, image, nil)
                guard CGImageDestinationFinalize(destination) else {
                    throw SharedPresentationError(message: "PNG export")
                }
                records.append([
                    "file": name, "theme": theme.rawValue, "width": width, "height": height,
                    "commands": list.commands.count, "sourceUTF16Length": source.utf16.count,
                    "visibleLines": document.lines.count, "desktopExecution": false,
                ])
            }
        }
        try JSONSerialization.data(
            withJSONObject: [
                "status": "passed", "count": records.count, "outputs": records,
                "desktopExecution": false,
                "drawingBuffer": "OneShotUI.UISelectableDrawingList<ControlAction>",
            ], options: [.prettyPrinted, .sortedKeys]
        ).write(to: output.appendingPathComponent("proof.json"))
        print("Exported14 shared presentation frames without desktop interaction.")
    }
}
