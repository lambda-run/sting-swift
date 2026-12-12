import Foundation
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private struct CompositionError: Error { let message: String }
    @MainActor static func renderCompositionGaps(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var evidence: [[String: String]] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280] {
                for pose in [
                    "javascript", "python", "curl", "response", "code-height-motion", "date",
                    "range", "range-selected", "date-cleared",
                ] {
                    let
                        code = ["javascript", "python", "curl", "response", "code-height-motion"]
                            .contains(pose), index = code ? 154 : 155
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    let full = UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40,
                        column =
                            (UILibrary.contentWidth(width) - UILibrary.inset * 2 - Double(
                                UILibrary.columns(width: width) - 1) * UILibrary.cardGap)
                            / Double(UILibrary.columns(width: width)) - 40
                    let height = 1200.0,
                        viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    var time = 0.0, reduced = true, scroll = 0.0
                    func prepare() {
                        state.codeTabs.measure(width: full, viewportWidth: width, at: time)
                        state.datePorts.measure(
                            .init(
                                fullWidth: full,
                                columnWidth: column,
                                viewport: viewport,
                                at: time,
                                reducedMotion: reduced))
                        scroll = UILibrary.withComponentHeights(state: state) {
                            UILibrary.navigationScrollTarget(index, width: width, height: height)
                        }
                        state.codeTabs.prepare(
                            in: UILibrary.codeTabsBody(width: width, scroll: scroll),
                            viewport: viewport, at: time, reducedMotion: reduced)
                        state.datePorts.prepare(
                            .init(
                                bodies: UILibrary.datePortBodies(width: width, scroll: scroll),
                                viewport: viewport,
                                at: time,
                                reducedMotion: reduced))
                    }
                    reduced = pose != "code-height-motion"
                    prepare()
                    if code {
                        let label =
                            pose == "python"
                            ? "Python"
                            : pose == "response"
                                ? "Response" : pose == "javascript" ? "JavaScript" : "cURL"
                        _ = state.codeTabs.activate(
                            state.codeTabs.model.tabID(label, id: UILibraryCodeTabsState.id),
                            at: 0.1)
                        time = pose == "code-height-motion" ? 0.2 : 0.7
                    } else {
                        if pose.hasPrefix("range") {
                            _ = state.datePorts.inline.activate("dates.inline.mode.range", at: 0.1)
                        }
                        if pose == "range-selected" {
                            _ = state.datePorts.inline.activate("dates.inline.clear", at: 0.15)
                            state.datePorts.inline.editCalendar(at: 0.2) {
                                _ =
                                    ($0.activate(
                                        .day(.init(year: 2026, month: 11, day: 10)!), at: 0.2))
                            }
                            state.datePorts.inline.editCalendar(at: 0.3) {
                                _ =
                                    ($0.activate(
                                        .day(.init(year: 2026, month: 11, day: 15)!), at: 0.3))
                            }
                        }
                        if pose == "date-cleared" {
                            _ = state.datePorts.inline.activate("dates.inline.clear", at: 0.2)
                        }
                        time = 0.7
                    }
                    prepare()
                    if pose == "range-selected", state.datePorts.inline.model.dayCount != 6 {
                        throw CompositionError(message: "Expected inclusive six-day range")
                    }
                    if pose == "date-cleared",
                        state.datePorts.inline.model.orderedValue.start != nil
                    {
                        throw CompositionError(message: "Clear did not remove selection")
                    }
                    if pose == "code-height-motion", !state.codeTabs.isAnimating {
                        throw CompositionError(message: "Expected in-flight panel/height motion")
                    }
                    var p = UILibraryPresentation()
                    p.time = time
                    p.hintTime = time
                    p.reduceMotion = reduced
                    let filename = "\(pose)-\(theme.rawValue)-\(Int(width)).png"
                    try UILibrary.withComponentHeights(state: state) {
                        let card = UILibrary.card(index, width: width, scroll: scroll)
                        guard viewport.contains(card, tolerance: 0.01) else {
                            throw CompositionError(message: "Target card clipped: " + filename)
                        }
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            presentation: p)
                        _ = try JSONEncoder().encode(list.commands)
                        guard UIDrawingLayer.inspect(list.commands) != nil else {
                            throw CompositionError(message: "Invalid drawing tree: " + filename)
                        }
                        let prefix = code ? "code.tabs." : "dates.inline."
                        guard list.hits.contains(where: { $0.value.hasPrefix(prefix) }) else {
                            throw CompositionError(message: "Missing target controls: " + filename)
                        }
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard
                            let dest = CGImageDestinationCreateWithURL(
                                output.appendingPathComponent(filename) as CFURL,
                                UTType.png.identifier as CFString, 1, nil)
                        else { throw CompositionError(message: "PNG destination") }
                        CGImageDestinationAddImage(dest, image, nil)
                        guard CGImageDestinationFinalize(dest),
                            let source = CGImageSourceCreateWithURL(
                                output.appendingPathComponent(filename) as CFURL, nil),
                            let saved = CGImageSourceCreateImageAtIndex(source, 0, nil),
                            saved.width == Int(width), saved.height == Int(height)
                        else { throw CompositionError(message: "PNG encoding/dimensions") }
                        evidence.append([
                            "file": filename, "card": String(index), "theme": theme.rawValue,
                            "width": String(Int(width)),
                            "selectedCode": state.codeTabs.model.selectedLabel ?? "",
                            "dateMode": state.datePorts.inline.model.mode.rawValue,
                            "dateCaption": state.datePorts.inline.model.selectionCaption,
                            "nativeFocus": "unacknowledged", "clipboard": "untouched",
                            "rendering": "actual UILibrary.draw into private Metal textures",
                        ])
                    }
                }
            }
        }
        let proof: [String: Any] = [
            "status": "passed", "desktopExecution": false, "pngCount": evidence.count,
            "sourceCommit": "83a885a0c3893547752ca8f33aea8c3add2ede92", "outputs": evidence,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Rendered \(evidence.count) catalog compositions offscreen; no native focus or clipboard acknowledgments."
        )
    }
}
