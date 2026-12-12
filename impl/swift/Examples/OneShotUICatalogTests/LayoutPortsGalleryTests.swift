import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct LayoutPortsGalleryTests {
    @Test func preparationCanBeReusedOnlyForTheSameUnchangedOwner() {
        let viewport = Rect(0, 100, 900, 600)
        let bodies = [142: Rect(20, 120, 860, 500)]
        let placement = GalleryPlacementContext(bodies: bodies, viewport: viewport, at: 1)
        var owner = UILibraryLayoutPortsState()
        #expect(!owner.isPrepared(for: placement))
        owner.prepare(placement)
        #expect(owner.isPrepared(for: placement))
        #expect(!owner.isPrepared(for: .init(bodies: bodies, viewport: viewport, at: 2)))
        #expect(
            !owner.isPrepared(
                for: .init(bodies: bodies, viewport: viewport, at: 1, available: false)))
        #expect(
            !owner.isPrepared(
                for: .init(bodies: bodies, viewport: viewport, at: 1, feedbackPaused: true)))
        var copy = owner
        copy.hover("layout.kanban.missing", at: 1)
        #expect(!copy.isPrepared(for: placement))
        #expect(owner.isPrepared(for: placement))
    }

    private func prepare(_ state: inout UILibraryState, width: Double, index: Int) -> Double {
        let viewport = Rect(0, UILibrary.contentTop - 8, width, 1800 - UILibrary.contentTop + 8)
        state.layoutPorts.measure(
            .init(
                fullWidth: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
                viewport: viewport))
        return UILibrary.withComponentHeights(state: state) {
            let scroll = UILibrary.navigationScrollTarget(index, width: width, height: 1800)
            state.layoutPorts.prepare(
                .init(
                    bodies: UILibrary.layoutPortBodies(width: width, scroll: scroll),
                    viewport: viewport,
                    at: 1,
                    reducedMotion: true))
            return scroll
        }
    }
    @Test func sourceLayoutCardsUseOneMeasuredFullRowAndKeepTheirStableIDs() throws {
        #expect(
            Array(UILibrary.componentTitles[142...144]) == [
                "Kanban board", "Calendar scheduler", "Org chart",
            ])
        #expect(
            UILibrary.componentCount >= 145
                && UILibrary.componentTitles.count == UILibrary.componentCount)
        let group = try #require(UILibrary.navigationGroups.first { $0.id == "layout" })
        #expect(group.items.map(\.target) == [142, 51, 65, 160, 61, 159, 143, 144])
        let data = try #require(UILibrary.navigationGroups.first { $0.id == "data" })
        #expect(data.items.contains { $0.target == 38 })
        #expect(Set(UILibrary.componentOrder) == Set(0..<UILibrary.componentCount))
        for width in [390.0, 920, 1280] {
            var state = UILibraryState()
            _ = prepare(&state, width: width, index: 142)
            UILibrary.withComponentHeights(state: state) {
                for index in 142...144 {
                    let card = UILibrary.card(index, width: width)
                    #expect(
                        card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2
                            && card.height == state.layoutPorts.heights[index])
                    #expect(
                        UILibrary.layoutPortBodies(width: width)[index]
                            == Rect(card.x + 20, card.y, card.width - 40, card.height))
                    #expect(
                        (0..<UILibrary.componentCount).filter {
                            UILibrary.card($0, width: width).y == card.y
                        } == [index])
                }
            }
        }
    }
    @Test func actualRootFramesExposeInteractiveControlsAndFiniteNestedDrawing() throws {
        for width in [390.0, 1280] {
            for (index, prefix) in [
                (142, "layout.kanban."), (143, "layout.scheduler."), (144, "layout.orgchart."),
            ] {
                var state = UILibraryState()
                let scroll = prepare(&state, width: width, index: index)
                let before = state.layoutPorts.lastTime
                var presentation = UILibraryPresentation()
                presentation.hintTime = 1
                presentation.time = 1
                presentation.reduceMotion = true
                let list = UILibrary.withComponentHeights(state: state) {
                    UILibrary.draw(
                        state: state, width: width, height: 1800, scroll: scroll,
                        presentation: presentation)
                }
                #expect(list.hits.contains { $0.value.hasPrefix(prefix) && $0.acceptsInput })
                _ = try JSONEncoder().encode(list)
                #expect(
                    UIDrawingLayer.inspect(list.commands) != nil
                        && state.layoutPorts.lastTime == before)
            }
        }
    }
    @Test func optionMovementUsesTheSourceBoardAndKeepsCopiedOwnersAndEffectsIndependent() {
        var ports = UILibraryLayoutPortsState()
        let viewport = Rect(0, 0, 1200, 1800)
        ports.measure(
            .init(
                fullWidth: 1000,
                viewport: viewport))
        let bodies = Dictionary(
            uniqueKeysWithValues: (142...144).map {
                ($0, Rect(20, 20, 1000, ports.heights[$0] ?? 0))
            })
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        _ = ports.takeEffects()
        let copy = ports
        let moved = ports.key(
            "ArrowRight", focused: ports.kanban.controlID(.card("k1")), at: 1, modifiers: .option)
        #expect(moved)
        let inProgress =
            ports.kanban.model.columns.first { $0.id == "doing" }?.cards.contains { $0.id == "k1" }
            == true
        let unchanged =
            copy.kanban.model.columns.first { $0.id == "backlog" }?.cards.contains { $0.id == "k1" }
            == true
        #expect(inProgress && unchanged)
        // The source fixture starts with two cards: reaching three is allowed.
        #expect(ports.toastCount == 0)
        let overLimit = ports.key(
            "ArrowRight", focused: ports.kanban.controlID(.card("k2")), at: 2, modifiers: .option)
        #expect(overLimit)
        #expect(ports.toastCount == 1 && copy.toastCount == 0)
        let effects = ports.takeEffects()
        #expect(
            effects.contains {
                if case .kanban(.change) = $0 { return true }
                return false
            })
        let drained = ports.takeEffects()
        #expect(drained.isEmpty)
    }
}
