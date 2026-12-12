import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
@testable import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private struct TimelineFrameError: Error { let message: String }
    @MainActor static func renderTimelineViews(to output: URL, device: MTLDevice) throws {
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
            for width in [390.0, 1280] {
                for pose in 0..<9 {
                    let tab = UILibraryTimelineViews.Tab.allCases[pose == 8 ? 2 : pose % 4],
                        active = pose >= 4
                    let height = max(
                        1100,
                        UILibrary.timelineViewsCardHeight(width: width) + UILibrary.contentTop + 64)
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    state.navigationSelected = "c177"
                    let scroll = UILibrary.withComponentHeights(state: state) {
                        UILibrary.navigationScrollTarget(177, width: width, height: height)
                    }
                    let body = UILibrary.withComponentHeights(state: state) {
                        UILibrary.timelineViewsBody(width: width, scroll: scroll)
                    }
                    state.timelineViews.prepare(in: body, at: 0, visible: true, reducedMotion: true)
                    _ = state.timelineViews.action(
                        "timeline.views.tab." + tab.rawValue, in: body, at: 0.1)
                    if active {
                        let prefix = tab == .linkedChart ? "chart" : tab.rawValue
                        _ = state.timelineViews.action(
                            "timeline.views." + prefix + ".tag.event.19", in: body, at: 0.2)
                    }
                    if pose == 8 {
                        _ = state.timelineViews.action(
                            "timeline.views.journal.delete.event.19", in: body, at: 0.3)
                    }
                    state.timelineViews.prepare(in: body, at: 1, visible: true, reducedMotion: true)
                    var presentation = UILibraryPresentation()
                    presentation.time = 1
                    presentation.hintTime = 1
                    presentation.reduceMotion = true
                    let list = UILibrary.withComponentHeights(state: state) {
                        UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            presentation: presentation)
                    }
                    guard UIDrawingLayer.inspect(list.commands) != nil else {
                        throw TimelineFrameError(message: "Nonfinite timeline commands")
                    }
                    guard list.hits.contains(where: { $0.value.hasPrefix("timeline.views.") })
                    else { throw TimelineFrameError(message: "Timeline not drawn") }
                    if pose == 8 {
                        guard state.timelineViews.canUndo,
                            list.hits.contains(where: { $0.value == "timeline.views.undo" })
                        else { throw TimelineFrameError(message: "Deletion Undo missing") }
                    }
                    let card = UILibrary.withComponentHeights(state: state) {
                        UILibrary.card(177, width: width, scroll: scroll)
                    }
                    guard
                        Rect(0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                            .contains(card, tolerance: 0.01)
                    else { throw TimelineFrameError(message: "Timeline card clipped") }
                    let label =
                        pose == 8
                        ? "journal-deleted" : tab.rawValue + (active ? "-active" : "-default")
                    let name = "timeline-\(label)-\(theme.rawValue)-\(Int(width)).png"
                    renderer.commands = list.commands
                    let image = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            output.appendingPathComponent(name) as CFURL,
                            UTType.png.identifier as CFString, 1, nil)
                    else { throw TimelineFrameError(message: "PNG destination") }
                    CGImageDestinationAddImage(destination, image, nil)
                    guard CGImageDestinationFinalize(destination) else {
                        throw TimelineFrameError(message: "PNG export")
                    }
                    records.append([
                        "file": name, "tab": tab.rawValue, "pose": label, "width": width,
                        "height": height, "theme": theme.rawValue, "commands": list.commands.count,
                        "hits": list.hits.count, "active": state.timelineViews.link.activeID ?? "",
                        "laneScroll": state.timelineViews.lanes.scroll,
                        "journalScroll": state.timelineViews.journal.scroll,
                        "desktopExecution": false,
                    ])
                }
            }
        }
        let proof: [String: Any] = [
            "status": "passed", "count": records.count, "outputs": records,
            "desktopExecution": false, "nativeFocusRuntimeVerified": false,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"))
        print("Exported54 timeline gallery frames without desktop interaction.")
    }
}
