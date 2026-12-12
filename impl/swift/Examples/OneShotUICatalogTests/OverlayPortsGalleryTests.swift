import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct OverlayPortsGalleryTests {
    private func prepare(
        _ state: inout UILibraryState, width: Double, scroll: Double = 0, at time: Double = 0,
        available: Bool = true
    ) {
        let viewport = Rect(0, 0, width, 900),
            column = max(
                0,
                (UILibrary.contentWidth(width) - UILibrary.inset * 2 - Double(
                    UILibrary.columns(width: width) - 1) * UILibrary.cardGap)
                    / Double(UILibrary.columns(width: width)) - 40)
        state.overlayPorts.measure(
            .init(
                fullWidth: column,
                viewport: viewport))
        UILibrary.withComponentHeights(state: state) {
            state.overlayPorts.prepare(
                .init(
                    bodies: UILibrary.overlayPortBodies(width: width, scroll: scroll),
                    viewport: viewport,
                    at: time,
                    available: available,
                    reducedMotion: true))
        }
    }
    @Test func appendedCardsKeepSourceMenuOrderAndActualColumnHeightSnapshots() throws {
        let overlays = try #require(UILibrary.navigationGroups.first { $0.id == "overlays" })
        let targets = overlays.items.map(\.target)
        #expect(targets.filter { (131...134).contains($0) } == [131, 132, 133, 134])
        #expect(targets.firstIndex(of: 134)! < targets.firstIndex(of: 130)!)
        for width in [390.0, 1280] {
            var state = UILibraryState()
            prepare(&state, width: width)
            UILibrary.withComponentHeights(state: state) {
                let cards = (131...134).map { UILibrary.card($0, width: width) }
                let column = UILibrary.card(128, width: width).width
                for (offset, card) in cards.enumerated() {
                    #expect(
                        card.width == column
                            && card.height == state.overlayPorts.heights[offset + 131])
                    if offset > 0 {
                        let prior = cards[offset - 1]
                        #expect(card.y > prior.y || (card.y == prior.y && card.x > prior.x))
                    }
                }
            }
        }
    }
    @Test func globalPaletteStaysOpenOffscreenAndRemovesUnderlyingInputAndAccessibilityTargets()
        throws
    {
        var state = UILibraryState()
        prepare(&state, width: 1280)
        state.overlayPorts.basic.setOpen(true, at: 1)
        prepare(&state, width: 1280, at: 2)
        #expect(state.overlayPorts.isModal && state.overlayPorts.basic.isOpen)
        var presentation = UILibraryPresentation()
        presentation.time = 2
        presentation.hintTime = 2
        presentation.reduceMotion = true
        let list = UILibrary.draw(
            state: state, width: 1280, height: 900, presentation: presentation)
        #expect(
            !list.hits.isEmpty
                && list.hits.allSatisfy { $0.value.hasPrefix("overlays.palette.basic.") })
        let shield = try #require(list.hits.first { $0.value == "overlays.palette.basic.outside" })
        #expect(shield.rect == Rect(0, 0, 1280, 900))
        let dialog = try #require(list.hits.first { $0.accessibility.role == .dialog })
        #expect(dialog.accessibility.modal == true && dialog.accessibility.only == true)
        let panel = try #require(state.overlayPorts.basic.model.layout?.panel)
        // Identity affine transforms can differ by one floating-point ulp.
        #expect(
            list.commands.contains {
                if case .backdrop(let rect, _, _) = ($0) {
                    return abs(rect.x - panel.x) < 1e-8 && abs(rect.y - panel.y) < 1e-8
                        && abs(rect.width - panel.width) < 1e-8
                        && abs(rect.height - panel.height) < 1e-8
                }
                return false
            })
    }
    @Test func nativeInputSuppressionIsPerPaletteAndUnavailableDrawingDoesNotResurrectAnOwner() {
        var state = UILibraryState()
        prepare(&state, width: 390)
        state.overlayPorts.basic.setOpen(true, at: 1)
        let query = "unique typed query 72841"
        state.overlayPorts.basic.input(query, at: 1)
        prepare(&state, width: 390, at: 2)
        var presentation = UILibraryPresentation()
        presentation.time = 2
        presentation.hintTime = 2
        presentation.reduceMotion = true
        func containsQuery(_ list: DisplayList) -> Bool {
            list.commands.contains { command in
                switch command {
                case .text(_, let text, _, _, _), .centerText(_, let text, _, _, _),
                    .rightText(_, let text, _, _, _):
                    return text == query
                default: return false
                }
            }
        }
        let fallback = UILibrary.draw(
            state: state, width: 390, height: 900, presentation: presentation)
        let native = UILibrary.draw(
            state: state, width: 390, height: 900,
            nativeOverlayInputs: [state.overlayPorts.basic.editorID], presentation: presentation)
        #expect(containsQuery(fallback) && !containsQuery(native))
        prepare(&state, width: 390, at: 3, available: false)
        presentation.time = 3
        presentation.hintTime = 3
        let hidden = UILibrary.draw(
            state: state, width: 390, height: 900, overlayOwnerAvailable: false,
            presentation: presentation)
        #expect(!hidden.hits.contains { $0.value == "overlays.palette.basic.outside" })
        #expect(hidden.hits.contains { $0.value == "library.catalog" })
        state.drawerOpen = true
        let preferences = UILibrary.draw(
            state: state, width: 390, height: 900, presentation: presentation)
        #expect(preferences.hits.contains { $0.value == "drawer.apply" })
        #expect(!preferences.hits.contains { $0.value == "overlays.palette.basic.outside" })
        #expect(state.overlayPorts.basic.isOpen && state.overlayPorts.basic.model.query == query)
    }
    @Test
    func copiedOwnersKeepIndependentRequestsAndCatalogCommandsCoverEveryCurrentDestinationOnce() {
        var state = UILibraryState()
        prepare(&state, width: 1280)
        state.overlayPorts.advanced.setOpen(true, at: 1)
        state.overlayPorts.advanced.input("fix", at: 1)
        var copy = state
        copy.overlayPorts.advanced.input("Bea", at: 1.1)
        #expect(
            state.overlayPorts.advanced.model.query == "fix"
                && copy.overlayPorts.advanced.model.query == "Bea")
        #expect(
            state.overlayPorts.basic.model.query.isEmpty
                && copy.overlayPorts.basic.model.query.isEmpty)
        let commands = UILibraryOverlayPortsState.catalogCommands(),
            destinations = commands.filter { $0.id.hasPrefix("component.") }
        let blocks = commands.compactMap(\.group).reduce(into: [String]()) {
            if $0.last != $1 { $0.append($1) }
        }
        #expect(blocks == ["Navigate", "Components", "Actions"])
        #expect(destinations.count == UILibrary.componentCount)
        #expect(Set(destinations.map(\.id)).count == UILibrary.componentCount)
        #expect(
            Set(destinations.compactMap { $0.action })
                == Set((0..<UILibrary.componentCount).map { "catalog.\($0)" }))
    }
}
