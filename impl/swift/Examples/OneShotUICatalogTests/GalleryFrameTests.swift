import Foundation
import Testing
@testable import OneShotUI
import StingRender
@testable import OneShotUICatalogSupport

struct GalleryFrameTests {
    @Test func copyOnWriteSupportsNestedMutationsAndReassignment() {
        struct Value: Sendable {
            @CopyOnWrite var rows = [[1, 2], [3]]
        }
        let original = Value()
        var first = original
        var second = first
        first.rows[0].append(4)
        second.rows = [[9]]
        #expect(original.rows == [[1, 2], [3]])
        #expect(first.rows == [[1, 2, 4], [3]])
        #expect(second.rows == [[9]])
    }

    @Test func preparedFrameRetainsItsGeometryAndCommitsPreparation() throws {
        var state = UILibraryState()
        let original = state
        var presentation = UILibraryPresentation()
        presentation.hintTime = 4
        presentation.reduceMotion = true
        let frame = UILibrary.prepare(
            state: &state, width: 1280, height: 900, presentation: presentation)
        #expect(state.timelineViews.lastTime == 4)
        #expect(original.timelineViews.lastTime == 0)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let baseline = try encoder.encode(UILibrary.draw(frame))
        let bounds = frame.geometry.card(112)
        let changed = try UILibrary.withUpgradeHeight(900) {
            try encoder.encode(UILibrary.draw(frame))
        }
        #expect(changed == baseline)
        #expect(frame.geometry.card(112) == bounds)
        #expect(state.timelineViews.lastTime == 4)
    }

    @Test func hostPreparedOwnersKeepTheirPlacementAndClock() {
        var state = UILibraryState(), presentation = UILibraryPresentation()
        presentation.hintTime = 1
        presentation.reduceMotion = true
        let first = UILibrary.prepare(
            state: &state, width: 1280, height: 900, presentation: presentation)
        let diagram = first.geometry.card(124)
        #expect(state.diagramPorts.gantt.model.lastTime == 1)

        var options = GalleryRenderOptions()
        options.preparedOwners = [.diagrams]
        presentation.hintTime = 2
        let next = UILibrary.prepare(
            state: &state, width: 1280, height: 900, options: options,
            presentation: presentation)
        #expect(state.diagramPorts.gantt.model.lastTime == 1)
        #expect(next.geometry.card(124) == diagram)
        #expect(state.timelineViews.lastTime == 2)
    }

    @Test func offscreenPresentationDoesNotAllocateOrAnimateOtherSpecimens() {
        var state = UILibraryState()
        var motion = ControlMotion()
        motion.beginFrame(at: 0)
        _ = UILibraryPresentation(
            state: state, at: 0, motion: &motion, visibleComponents: [0])
        motion.endFrame()
        state.moreUpdated = ["waterfall", "radar", "bars"]
        state.compactUpdated = ["donut", "spark", "heat"]
        state.quantity = 10
        motion.beginFrame(at: 0.1)
        let frame = UILibraryPresentation(
            state: state, at: 0.1, motion: &motion, visibleComponents: [0])
        motion.endFrame()
        #expect(frame.comparisonValues.isEmpty && frame.compactHeat.isEmpty)
        #expect(frame.fileTreeProgress.isEmpty && frame.tableRows.isEmpty)
        #expect(frame.quantity == nil && frame.tagReveals.isEmpty)
        #expect(!motion.isAnimating)
    }

    @Test func arbitraryButtonsAnimateAndReleaseWithoutARegistrationList() {
        var motion = ControlMotion()
        var interactions = UILibraryPresentation.Interactions()
        func sample(_ time: Double, pressed: String?) -> UILibraryPresentation {
            motion.beginFrame(at: time)
            let frame = UILibraryPresentation(
                state: UILibraryState(), pressed: pressed, at: time, motion: &motion,
                visibleComponents: [], previous: interactions)
            interactions = frame.interactions
            motion.endFrame()
            return frame
        }
        _ = sample(0, pressed: nil)
        let began = sample(0.01, pressed: "rating.clear")
        #expect(began.presses["rating.clear"] == 0)
        let held = sample(0.1, pressed: "rating.clear")
        #expect((held.presses["rating.clear"] ?? 0) > 0)
        let released = sample(0.12, pressed: "badge.next")
        #expect(released.presses["rating.clear"] != nil)
        #expect(released.presses["badge.next"] != nil)
        _ = sample(0.2, pressed: nil)
        let settled = sample(3, pressed: nil)
        #expect(settled.presses.isEmpty && !motion.isAnimating)
    }

    @Test func specializedControlsUseTheirActualSpecimenVisibility() {
        var state = UILibraryState()
        state.hexStateIndex = 3
        var motion = ControlMotion()
        motion.beginFrame(at: 0, reducedMotion: true)
        let p = UILibraryPresentation(
            state: state, at: 0, motion: &motion, reduceMotion: true,
            visibleComponents: [19, 92, 100])
        #expect(p.hexSuccess == 1)
        #expect(p.thinkingOpen != nil && p.permissionAlwaysPosition != nil)
    }

    @Test func editorScenariosWrapAndClampFromTheSameStatusTables() {
        var state = UILibraryState()
        state.hexStateIndex = Int.max
        state.editorStateIndex = Int.min
        #expect(state.hexStatus == .failure("The file is unavailable. Check access, then retry."))
        #expect(state.editorStatus == .modified)
        for _ in 0..<5 {
            state.activate(HitRegion(Rect(0, 0, 1, 1), .choose, "hex.next"))
        }
        #expect((0..<5).contains(state.hexStateIndex))
    }

    @Test func stateOwnsChartBannerAndDataActions() {
        var state = UILibraryState()
        func activate(_ value: String) -> Bool {
            state.activate(HitRegion(Rect(0, 0, 1, 1), .choose, value), at: 7)
        }
        #expect(activate("badge.next") && state.badgePhase == 1)
        #expect(activate("delta.reverse") && state.deltaValue < 0 && state.deltaRevision == 1)
        #expect(activate("banner.dismiss") && !state.bannerOpen)
        #expect(state.focusedValue == "banner.restore")
        #expect(activate("banner.restore") && state.bannerOpen)
        #expect(activate("compact.update.donut") && state.compactUpdated.contains("donut"))
        #expect(activate("more.update.radar") && state.moreUpdated.contains("radar"))
        #expect(activate("more.replay.radar") && state.compactSeen["radar"] == 7)
        #expect(activate("data.stats.update") && state.statAt == 7)
        #expect(activate("data.avatars") && state.focusedValue == "data.avatars")
        #expect(activate("more.radar") && state.focusedValue == "more.radar")
        let count = state.timeline.items.count
        #expect(activate("data.timeline.add") && state.timeline.items.count == count + 1)
        #expect(!activate("more.update.missing") && !activate("compact.donut.-1"))
    }

    @Test func drawerExportsOnlyItsOwnHitsAndClosingRestoresHeader() {
        var state = UILibraryState()
        state.drawerOpen = true
        var p = UILibraryPresentation()
        p.reduceMotion = true
        let open = UILibrary.draw(state: state, width: 1280, height: 900, presentation: p)
        #expect(!open.hits.isEmpty)
        #expect(open.hits.allSatisfy { $0.value.hasPrefix("drawer.") })
        state.drawerOpen = false
        let closed = UILibrary.draw(state: state, width: 1280, height: 900, presentation: p)
        #expect(closed.hits.contains { $0.value == "reset" })
        #expect(closed.hits.contains { $0.value == "library.theme" })
    }

    @Test func modalPaletteWinsOverAnOpenDrawer() {
        var state = UILibraryState()
        var p = UILibraryPresentation()
        p.hintTime = 1
        p.reduceMotion = true
        _ = UILibrary.prepare(state: &state, width: 1280, height: 900, presentation: p)
        state.overlayPorts.basic.setOpen(true, at: 1)
        p.hintTime = 2
        _ = UILibrary.prepare(state: &state, width: 1280, height: 900, presentation: p)
        state.drawerOpen = true
        // Snapshot the conflicting states to test deterministic hit-layer priority.
        let geometry = UILibrary.geometry(width: 1280)
        let context = UILibrary.GalleryRenderContext(
            geometry: geometry, state: state, width: 1280, height: 900, scroll: 0,
            options: .init(), presentation: p)
        let list = UILibrary.draw(UILibrary.PreparedFrame(context: context))
        #expect(!list.hits.isEmpty)
        #expect(list.hits.allSatisfy { $0.value.hasPrefix("overlays.palette.basic.") })
    }
}
