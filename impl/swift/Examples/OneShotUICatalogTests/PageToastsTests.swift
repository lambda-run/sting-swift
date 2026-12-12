import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct PageToastsTests {
    @Test func independentOwnersCannotDismissEachOthersNotifications() {
        let viewport = Rect(0, 0, 800, 600)
        var pages = UILibraryPageToastsState(),
            layout = UILibraryPageToastsState(idPrefix: "layout.toast")
        for time in [0.0, 1.0] {
            pages.advance(
                at: time, available: true, reducedMotion: true, viewport: viewport, paused: false)
            layout.advance(
                at: time, available: true, reducedMotion: true, viewport: viewport, paused: false)
            if time == 0 {
                pages.enqueue(title: "Saved", description: "Profile", at: time)
                layout.enqueue(title: "Limit reached", description: "In progress", at: time)
            }
        }
        var a = DisplayList(width: 800, height: 600), b = a
        pages.draw(into: &a)
        layout.draw(into: &b)
        #expect(a.hits.contains { $0.value == "pages.toast.close.1" })
        #expect(b.hits.contains { $0.value == "layout.toast.close.1" })
        let wrongPagesOwner = pages.activate("layout.toast.close.1", at: 1)
        let wrongLayoutOwner = layout.activate("pages.toast.close.1", at: 1)
        let dismissed = layout.activate("layout.toast.close.1", at: 1)
        #expect(!wrongPagesOwner && !wrongLayoutOwner && dismissed)
        layout.advance(
            at: 1.2, available: true, reducedMotion: true, viewport: viewport, paused: false)
        #expect(layout.count == 0 && pages.count == 1)
    }
    private let viewport = Rect(10, 20, 500, 500)
    private func shown() -> UILibraryPageToastsState {
        var state = UILibraryPageToastsState()
        state.advance(
            at: 0, available: true, reducedMotion: false, viewport: viewport, paused: false)
        state.enqueue(title: "Setup complete", description: "You’re ready to go", at: 1)
        return state
    }
    @Test func sourceDefaultDurationIs4200MillisecondsWithFiniteExit() throws {
        var state = shown()
        let deadline = try #require(state.nextDeadline)
        #expect(abs(deadline - 5.2) < 0.000001 && state.count == 1)
        state.advance(
            at: deadline, available: true, reducedMotion: false, viewport: viewport, paused: false)
        #expect(state.count == 1 && state.isAnimating)
        let exit = try #require(state.nextDeadline)
        #expect(abs(exit - deadline - 0.2) < 0.000001)
        state.advance(
            at: exit, available: true, reducedMotion: false, viewport: viewport, paused: false)
        #expect(state.count == 0 && !state.isAnimating && state.nextDeadline == nil)
    }
    @Test func RegionPausePreservesRemainingTime() throws {
        var state = shown()
        state.pause(true, at: 2)
        #expect(state.nextDeadline == nil)
        state.advance(
            at: 20, available: true, reducedMotion: false, viewport: viewport, paused: true)
        #expect(state.count == 1 && !state.isAnimating)
        state.pause(false, at: 20)
        let deadline = try #require(state.nextDeadline)
        #expect(abs(deadline - 23.2) < 0.000001)
    }
    @Test func HiddenOwnerPausesButOffscreenCardsCanKeepLocalPageToastsVisible() throws {
        var state = shown()
        state.advance(
            at: 2, available: false, reducedMotion: false, viewport: viewport, paused: false)
        #expect(state.bounds.isEmpty && state.nextDeadline == nil && !state.isAnimating)
        state.advance(
            at: 100, available: false, reducedMotion: false, viewport: viewport, paused: false)
        #expect(state.count == 1)
        state.advance(
            at: 100, available: true, reducedMotion: false, viewport: viewport, paused: false)
        let resumed = try #require(state.nextDeadline)
        #expect(abs(resumed - 103.2) < 0.000001 && !state.bounds.isEmpty)
    }
    @Test func StaleNonfiniteAndInvalidGeometryRejectBeforeMutation() {
        var state = shown()
        state.advance(
            at: 2, available: true, reducedMotion: false, viewport: viewport, paused: false)
        let revision = state.metricRevision, bounds = state.bounds, deadline = state.nextDeadline
        state.enqueue(title: "Wrong", description: "", at: 1)
        state.enqueue(title: "Wrong", description: "", at: .nan)
        state.advance(
            at: 1, available: false, reducedMotion: true, viewport: viewport, paused: true)
        state.advance(
            at: .infinity, available: false, reducedMotion: true, viewport: viewport, paused: true)
        state.advance(
            at: 3, available: false, reducedMotion: true, viewport: Rect(.nan, 0, 300, 300),
            paused: true)
        let stale = state.activate("pages.toast.close.1", at: 1),
            nan = state.activate("pages.toast.close.1", at: .nan)
        #expect(
            !stale && !nan && state.count == 1 && state.lastTime == 2
                && state.metricRevision == revision && state.bounds == bounds
                && state.nextDeadline == deadline)
    }
    @Test func ExplicitCloseAndReducedMotionHaveFiniteShortExits() throws {
        var state = shown()
        state.advance(
            at: 1, available: true, reducedMotion: true, viewport: viewport, paused: false)
        let closed = state.activate("pages.toast.close.1", at: 2),
            exit = try #require(state.nextDeadline)
        #expect(closed && abs(exit - 2.1) < 0.000001)
        state.advance(
            at: exit, available: true, reducedMotion: true, viewport: viewport, paused: false)
        #expect(state.count == 0 && !state.isAnimating)
    }
    @Test func QueueKeepsNewestFiftyAndShowsNewestFiveWithBacklogBadge() {
        var state = UILibraryPageToastsState()
        state.advance(
            at: 0, available: true, reducedMotion: false, viewport: viewport, paused: false)
        for i in 1...55 { state.enqueue(title: "Toast \(i)", description: "", at: 0) }
        #expect(state.count == 50 && state.shownIDs == [51, 52, 53, 54, 55])
        var drawing = DrawingList<ControlAction>(width: 600, height: 600)
        state.draw(into: &drawing)
        #expect(
            drawing.commands.contains {
                if case .centerText(_, let text, _, _, _) = $0 { return text == "+45 more" }
                return false
            })
        #expect(drawing.hits.filter { $0.value.hasPrefix("pages.toast.close.") }.count == 5)
        state.clear()
        #expect(state.count == 0 && state.shownIDs.isEmpty && !state.isAnimating)
    }
    @Test func DrawingAndHitBoundsStayClippedAndSourceTonesRemainDistinct() {
        let small = Rect(10, 20, 254, 130)
        var state = UILibraryPageToastsState()
        state.advance(at: 0, available: true, reducedMotion: false, viewport: small, paused: false)
        state.enqueue(title: "Setup complete", description: "You’re ready to go", at: 0)
        state.enqueue(
            title: "Message Alex", description: "Opens a conversation in the inbox",
            tone: .information, at: 0)
        state.advance(at: 1, available: true, reducedMotion: false, viewport: small, paused: false)
        var drawing = DrawingList<ControlAction>(width: 300, height: 200)
        state.draw(into: &drawing)
        #expect(drawing.hits.allSatisfy { small.contains($0.rect) })
        #expect(
            drawing.commands.contains {
                if case .icon(_, .check, _) = $0 { return true }
                return false
            })
        #expect(
            drawing.commands.contains {
                if case .icon(_, .information, _) = $0 { return true }
                return false
            })
        var depth = 0
        for command in drawing.commands {
            switch command {
            case .clip: depth += 1
            case .unclip:
                depth -= 1
                #expect(depth >= 0)
            default: break
            }
        }
        #expect(depth == 0 && !drawing.hits.contains { $0.accessibility.role == .progressbar })
    }
    @Test func UnchangedAdvanceAndDrawingDoNotReshapeAndCopiesAreIsolated() {
        var state = shown()
        state.advance(
            at: 2, available: true, reducedMotion: false, viewport: viewport, paused: false)
        let revision = state.metricRevision
        for _ in 0..<10 {
            state.advance(
                at: 2, available: true, reducedMotion: false, viewport: viewport, paused: false)
            var list = DrawingList<ControlAction>(width: 600, height: 600)
            state.draw(into: &list)
        }
        #expect(state.metricRevision == revision)
        var copy = state
        copy.enqueue(title: "Extra", description: "", at: 2)
        #expect(state.count == 1 && copy.count == 2 && state.metricRevision == revision)
        state.advance(
            at: 2, available: true, reducedMotion: false, viewport: Rect(10, 20, 300, 500),
            paused: false)
        #expect(state.metricRevision == revision + 1)
    }
}
