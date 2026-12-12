import Foundation
import ImageIO
import UniformTypeIdentifiers
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    static func withFixtureHeights<T>(
        state: UILibraryState, at time: Double, perform: () throws -> T
    ) rethrows -> T {
        try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: time)) {
            try UILibrary.withUpgradeHeight(UILibrary.upgradePromptCardHeight(state: state)) {
                try UILibrary.withNavigationHeights(state: state) {
                    try UILibrary.withComponentHeights(state: state, perform: perform)
                }
            }
        }
    }

    static func writeFixturePNG(_ image: CGImage, to url: URL) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw RenderError.write }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.write }
        print(url.path)
    }

    enum Fixture {
        case forms, dates, diagrams, collaboration, overlays, pages, mapRuns, media, data, composite
    }

    // Measure only cards preceding the fixture. The fixture sets its own pose and size.
    static func prepareFixtureBackground(
        _ state: inout UILibraryState, width: Double, viewport: Rect, for fixture: Fixture = .mapRuns
    ) {
        func cardWidth(_ index: Int) -> Double {
            max(0, UILibrary.card(index, width: width).width - 40)
        }
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
        let column = switch fixture {
        case .forms, .dates, .diagrams: cardWidth(121)
        case .collaboration: cardWidth(128)
        case .overlays, .pages, .mapRuns: cardWidth(132)
        case .media, .data: cardWidth(147)
        case .composite: cardWidth(151)
        }
        let separateWidths = [.forms, .dates, .diagrams, .collaboration].contains(fixture)
        state.tagsOverTime.prepare(width: full, at: 0, visible: false, reducedMotion: true)
        state.upgradePrompt.prepare(width: cardWidth(112))
        state.upgradePrompt.advance(at: 0, visible: false, reducedMotion: true)
        state.advancedTabs.prepare(
            width: separateWidths ? cardWidth(115) : column, viewportWidth: width,
            at: 0, visible: false, reducedMotion: true)
        state.toolbar.prepare(width: separateWidths ? cardWidth(116) : column)
        state.toolbar.advance(at: 0, visible: false, reducedMotion: true)
        state.linksAsButtons.prepare(width: separateWidths ? cardWidth(117) : column)
        state.linksAsButtons.advance(at: 0, visible: false, reducedMotion: true)
        if fixture == .forms { return }
        state.asyncOptions.prepare(
            width: full, viewportWidth: width, viewportHeight: viewport.height, at: 0,
            comboVisible: false, multipleVisible: false, reducedMotion: true)
        state.emojiPicker.advance(at: 0, visible: false, reducedMotion: true)
        state.emojiPicker.prepare(width: column, viewportHeight: viewport.height)
        if fixture == .dates { return }
        state.datePorts.measure(
            .init(fullWidth: full, columnWidth: column, viewport: viewport, at: 0, reducedMotion: true))
        if fixture == .diagrams { return }
        state.diagramPorts.measure(.init(fullWidth: full, viewport: viewport, at: 0, reducedMotion: true))
        if fixture == .collaboration { return }
        state.collaborationPorts.measure(.init(fullWidth: full, columnWidth: column, viewport: viewport))
        if fixture == .overlays { return }
        state.overlayPorts.measure(.init(fullWidth: column, viewport: viewport))
        state.pagePorts.measure(.init(fullWidth: full, columnWidth: column, viewport: viewport))
        if fixture == .pages { return }
        state.mapRunPorts.measure(.init(fullWidth: full, viewport: viewport))
        if fixture == .mapRuns { return }
        state.layoutPorts.measure(.init(fullWidth: full, viewport: viewport))
        if fixture == .media { return }
        state.mediaPorts.measure(.init(fullWidth: full, columnWidth: column, viewport: viewport))
        if fixture == .data { return }
        state.dataPorts.measure(.init(fullWidth: full, viewport: viewport))
    }
}
