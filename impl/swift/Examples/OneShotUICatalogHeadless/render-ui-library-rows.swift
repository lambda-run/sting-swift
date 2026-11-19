import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private struct RowEvidence: Codable {
        let file, pose, theme: String
        let width, time, height, scroll: Double
        let commands, hits, rows, renderedRows: Int
        let sheet: Rect?
    }
    private enum RowRenderError: Error { case invalid(String) }
    /// Actual catalog drawing into private textures, with injected model actions.
    /// No application, window, clipboard, input event, cursor or desktop capture.
    @MainActor static func renderRows(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var evidence: [RowEvidence] = []
        let poses: [(String, UILibraryRowGraphsState.Tab)] = [
            ("git", .git), ("chat", .chat), ("ast", .ast), ("agent", .agent),
            ("dependencies", .deps),
            ("git-details", .git), ("git-search", .git), ("chat-fork", .chat),
        ]
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for (pose, tab) in poses {
                    let height = 1400.0,
                        viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
                    state.tagsOverTime.prepare(
                        width: full, at: 0, visible: false, reducedMotion: true)
                    state.upgradePrompt.prepare(
                        width: max(0, UILibrary.card(112, width: width).width - 40))
                    state.upgradePrompt.advance(at: 0, visible: false, reducedMotion: true)
                    state.diagramPorts.rows.select(tab, at: 0)
                    var now = 1.0,
                        scroll = placeRowFrame(
                            &state, width: width, height: height, viewport: viewport, at: now)
                    if pose == "git-details" {
                        guard
                            let row = state.diagramPorts.rows.git?.model.graph.layout.rows.first(
                                where: { !$0.node.subject.hasPrefix("Merge") })
                        else { throw RowRenderError.invalid("No authored commit") }
                        guard
                            state.diagramPorts.rows.activate(
                                "graphs.git.row." + row.node.hash, at: now)
                        else { throw RowRenderError.invalid("Commit action rejected") }
                        now = 1.5
                    } else if pose == "git-search" {
                        state.diagramPorts.rows.setSearch("fix")
                        state.diagramPorts.rows.searchKey(.enter)
                    } else if pose == "chat-fork" {
                        _ = state.diagramPorts.rows.chat?.editGraph(
                            { $0.scrollToID("u2b") }, at: now)
                        scroll = placeRowFrame(
                            &state, width: width, height: height, viewport: viewport, at: now)
                        guard state.diagramPorts.rows.activate("graphs.chat.u2b.fork", at: now)
                        else { throw RowRenderError.invalid("Chat fork action rejected") }
                        now = 1.5
                    }
                    scroll = placeRowFrame(
                        &state, width: width, height: height, viewport: viewport, at: now)
                    var presentation = UILibraryPresentation()
                    presentation.time = now
                    presentation.hintTime = now
                    presentation.reduceMotion = true
                    try withRowHeights(state: state, at: now) {
                        let card = UILibrary.card(126, width: width, scroll: scroll),
                            rows = state.diagramPorts.rows
                        guard card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2,
                            card.height == rows.contentHeight, rows.geometry != nil, rows.visible
                        else {
                            throw RowRenderError.invalid("Rows must share actual full-row geometry")
                        }
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            presentation: presentation)
                        let count: Int, visible: Int
                        switch tab {
                        case .git:
                            count = rows.git?.model.graph.layout.rows.count ?? 0
                            visible = rows.git?.model.graph.renderedIndices().count ?? 0
                        case .chat:
                            count = rows.chat?.graph.layout.rows.count ?? 0
                            visible = rows.chat?.graph.renderedIndices().count ?? 0
                        case .ast:
                            count = rows.ast?.graph.layout.rows.count ?? 0
                            visible = rows.ast?.graph.renderedIndices().count ?? 0
                        case .agent:
                            count = rows.agent?.layout.rows.count ?? 0
                            visible = rows.agent?.renderedIndices().count ?? 0
                        case .deps:
                            count = rows.dependencies?.layout.rows.count ?? 0
                            visible = rows.dependencies?.renderedIndices().count ?? 0
                        }
                        guard count > 0, visible > 0, visible <= count, list.commands.count < 12000
                        else { throw RowRenderError.invalid("Unbounded or absent row drawing") }
                        let sheet = rows.detailsSheet(in: viewport)
                        if pose == "git-details" {
                            guard rows.git?.model.request == nil,
                                rows.git?.model.showsDetails == true
                            else {
                                throw RowRenderError.invalid(
                                    "Fake details provider did not complete")
                            }
                            guard (width < 768) == (sheet != nil) else {
                                throw RowRenderError.invalid(
                                    "Details responsive presentation wrong")
                            }
                        }
                        let name = "rows-\(pose)-\(theme.rawValue)-\(Int(width)).png"
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard
                            let destination = CGImageDestinationCreateWithURL(
                                output.appendingPathComponent(name) as CFURL,
                                UTType.png.identifier as CFString, 1, nil)
                        else { throw RowRenderError.invalid("PNG destination") }
                        CGImageDestinationAddImage(destination, image, nil)
                        guard CGImageDestinationFinalize(destination) else {
                            throw RowRenderError.invalid("PNG write")
                        }
                        evidence.append(
                            .init(
                                file: name, pose: pose, theme: theme.rawValue, width: width,
                                time: now, height: card.height, scroll: scroll,
                                commands: list.commands.count, hits: list.hits.count, rows: count,
                                renderedRows: visible, sheet: sheet))
                    }
                }
            }
        }
        guard evidence.count == 48 else { throw RowRenderError.invalid("Expected 48 row frames") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(evidence).write(
            to: output.appendingPathComponent("rows-fixtures.json"), options: .atomic)
        print("Exported 48 offscreen graph-row PNGs across all five tabs.")
    }
    private static func withRowHeights<T>(
        state: UILibraryState, at now: Double, perform: () throws -> T
    ) rethrows -> T {
        try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: now)) {
            try UILibrary.withUpgradeHeight(UILibrary.upgradePromptCardHeight(state: state)) {
                try UILibrary.withNavigationHeights(state: state) {
                    try UILibrary.withComponentHeights(state: state, perform: perform)
                }
            }
        }
    }
    private static func placeRowFrame(
        _ state: inout UILibraryState, width: Double, height: Double, viewport: Rect, at now: Double
    ) -> Double {
        state.diagramPorts.measure(
            .init(
                fullWidth: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
                viewport: viewport,
                at: now,
                reducedMotion: true))
        return withRowHeights(state: state, at: now) {
            let scroll = UILibrary.navigationScrollTarget(126, width: width, height: height)
            state.diagramPorts.prepare(
                .init(
                    bodies: UILibrary.diagramPortBodies(width: width, scroll: scroll),
                    viewport: viewport,
                    at: now,
                    reducedMotion: true))
            return scroll
        }
    }
}
