import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct UILibraryAsyncAlertDialogTests {
    let body = Rect(20, 100, 350, 500), viewport = Rect(0, 0, 390, 600)
    func prepare(
        _ state: inout UILibraryAsyncAlertDialogState, at now: Double, available: Bool = true,
        reducedMotion: Bool = true
    ) {
        state.prepare(
            in: body, viewport: viewport, at: now, available: available,
            reducedMotion: reducedMotion)
    }
    @Test func firstAttemptFailsSecondSucceedsAndReopenReplaysExactFixture() {
        var state = UILibraryAsyncAlertDialogState()
        prepare(&state, at: 0)
        let mutation1 = state.activate("overlays.alert.async.trigger", at: 0)
        #expect(mutation1)
        #expect(state.open)
        let mutation2 = state.activate("overlays.alert.async.confirm", at: 0)
        #expect(mutation2)
        #expect(state.pending && state.providerDeadline == 1.1)
        prepare(&state, at: 1.099)
        #expect(state.pending && state.dialog.error == nil)
        prepare(&state, at: 1.1)
        #expect(state.open && !state.pending && !state.revoked)
        #expect(state.dialog.error == UILibraryAsyncAlertDialogState.failure && !state.fail)
        let mutation3 = state.activate("confirm", at: 1.2)
        #expect(mutation3)
        prepare(&state, at: 2.31)
        #expect(state.revoked && !state.open && !state.pending)
        let mutation4 = state.takeEffects()
        #expect(mutation4.contains(.announce("Error: API key revoked. sk_live_…4f2a")))
        let mutation5 = state.activate("trigger", at: 2.4)
        #expect(mutation5)
        #expect(state.open && !state.revoked && state.fail && state.dialog.error == nil)
        let mutation6 = state.activate("confirm", at: 2.4)
        #expect(mutation6)
        prepare(&state, at: 3.51)
        #expect(state.dialog.error == UILibraryAsyncAlertDialogState.failure && !state.revoked)
    }
    @Test func hiddenOwnerKeepsLogicalDeadlineWithoutContinuousAnimation() {
        var state = UILibraryAsyncAlertDialogState()
        prepare(&state, at: 0, reducedMotion: false)
        let mutation7 = state.activate("trigger", at: 0)
        #expect(mutation7)
        let mutation8 = state.activate("confirm", at: 0)
        #expect(mutation8)
        prepare(&state, at: 0.2, available: false, reducedMotion: false)
        #expect(state.open && state.pending && !state.isAnimating && state.providerDeadline == 1.1)
        prepare(&state, at: 1.1, available: false, reducedMotion: false)
        #expect(
            state.open && !state.pending
                && state.dialog.error == UILibraryAsyncAlertDialogState.failure)
        #expect(!state.isAnimating && state.providerDeadline == nil)
    }
    @Test func measuringDoesNotAdvanceProviderOrVisibilityAndCachesTypography() {
        var state = UILibraryAsyncAlertDialogState()
        let first = state.measure(width: 350, viewportWidth: 390, coarse: false),
            revision = state.measurementRevision
        let second = state.measure(width: 350, viewportWidth: 390, coarse: false)
        #expect(
            first == second && first == state.contentHeight && state.measurementRevision == revision
        )
        #expect(state.lastTime == 0 && !state.available && !state.open && state.nextDeadline == nil)
        prepare(&state, at: 10)
        let measured = state.measurementRevision
        prepare(&state, at: 10.5)
        #expect(state.measurementRevision == measured)
        var list = DisplayList(width: 390, height: 600)
        state.draw(in: body, into: &list)
        #expect(list.hits.map(\.value) == ["overlays.alert.async.trigger"])
        #expect(
            list.commands.contains {
                if case .text(_, let t, _, _, _) = $0 { return t == "Couldn’t reach the API." }
                return false
            })
    }

    func completePreview(_ state: inout UILibraryAsyncAlertDialogState, at start: Double = 0) {
        prepare(&state, at: start)
        _ = state.activate("trigger", at: start)
        _ = state.activate("confirm", at: start)
        prepare(&state, at: start + 1.11)
        _ = state.activate("confirm", at: start + 1.2)
        prepare(&state, at: start + 2.31)
    }
    @Test func successToastUsesSourcePlain4200msAndPausesForHoverFocusAndHiddenOwner() throws {
        var state = UILibraryAsyncAlertDialogState()
        completePreview(&state)
        let toast = try #require(state.toasts.first)
        #expect(
            toast.title == "API key revoked" && toast.description == "sk_live_…4f2a"
                && toast.tone == "bad")
        #expect(abs(toast.remaining - (4.2 - (state.lastTime - toast.began))) < 0.00001)
        prepare(&state, at: 3)
        state.pauseToasts(true, at: 3)
        let remaining = try #require(state.toasts.first?.remaining)
        #expect(state.nextDeadline == nil && !state.isAnimating)
        prepare(&state, at: 10)
        #expect(state.toasts.first?.remaining == remaining)
        state.pauseToasts(false, at: 10)
        #expect(abs((state.nextDeadline ?? 0) - (10 + remaining)) < 0.00001)
        prepare(&state, at: 11, available: false)
        let hiddenRemaining = try #require(state.toasts.first?.remaining)
        #expect(state.nextDeadline == nil && !state.isAnimating && state.toastBounds.isEmpty)
        prepare(&state, at: 100, available: false)
        #expect(state.toasts.first?.remaining == hiddenRemaining)
        prepare(&state, at: 100)
        #expect(abs((state.nextDeadline ?? 0) - (100 + hiddenRemaining)) < 0.00001)
        prepare(&state, at: 100 + hiddenRemaining + 0.01)
        #expect(state.toasts.first?.exitAt != nil)
        prepare(&state, at: 100 + hiddenRemaining + 0.11)
        #expect(state.toasts.isEmpty && state.toastBounds.isEmpty && state.nextDeadline == nil)
    }
    @Test func toastDrawsGloballyAfterClosedModalAndClosesWithFiniteExit() throws {
        var state = UILibraryAsyncAlertDialogState()
        completePreview(&state)
        prepare(&state, at: 2.5)
        #expect(!state.mounted && state.toasts.count == 1)
        var list = DisplayList(width: 390, height: 600)
        state.drawOverlay(viewport: viewport, into: &list)
        let close = try #require(
            list.hits.first { $0.value == "overlays.alert.async.toast.close.1" })
        #expect(close.accessibility.label == "Dismiss notification")
        #expect(
            state.toastBounds.count == 1 && state.toastBounds[0].x == 12
                && state.toastBounds[0].width == 366)
        #expect(
            list.hits.contains { $0.accessibility.label == "Error: API key revoked. sk_live_…4f2a" })
        #expect(
            list.commands.contains {
                if case .backdrop = $0 { return true }
                return false
            })
        #expect(
            list.commands.contains {
                if case .icon(_, _, let ink) = $0 { return ink.role == .danger }
                return false
            })
        let mutation9 = state.activate(close.value, at: 2.5)
        #expect(mutation9)
        #expect(state.toasts.first?.exitAt == 2.5)
        list = DisplayList(width: 390, height: 600)
        state.drawOverlay(viewport: viewport, into: &list)
        #expect(!list.hits.contains { $0.value == close.value })
        prepare(&state, at: 2.61)
        #expect(state.toasts.isEmpty)
    }
    @Test func desktopToastPlacementAndSwipeRespectSourceEndEdge() throws {
        var state = UILibraryAsyncAlertDialogState()
        completePreview(&state)
        let desktop = Rect(0, 0, 920, 600)
        state.prepare(in: body, viewport: desktop, at: 2.5, available: true, reducedMotion: true)
        let bounds = try #require(state.toastBounds.first)
        #expect(bounds.x == 644 && bounds.width == 260 && bounds.y + bounds.height == 584)
        let mutation10 = state.swipeToast(1, offset: -120, velocity: -600, at: 2.5)
        #expect(!mutation10)
        let mutation11 = state.swipeToast(1, offset: 80, velocity: 500, at: 2.5)
        #expect(!mutation11)
        let mutation12 = state.swipeToast(1, offset: 81, velocity: 0, at: 2.5)
        #expect(mutation12)
    }
    @Test func fixtureNotificationsStayBoundedAcrossPausedReplays() {
        var state = UILibraryAsyncAlertDialogState()
        state.pauseToasts(true, at: 0)
        for replay in 0..<6 { completePreview(&state, at: Double(replay) * 3) }
        #expect(
            state.toasts.count == 5 && state.toasts.first?.id == 2 && state.toasts.last?.id == 6)
        #expect(state.toasts.allSatisfy { $0.remaining == 4.2 })
    }
    @Test func overdueVisibleSuccessAgesToastAndExitFromProviderDeadline() {
        var state = UILibraryAsyncAlertDialogState()
        prepare(&state, at: 0)
        _ = state.activate("trigger", at: 0)
        _ = state.activate("confirm", at: 0)
        prepare(&state, at: 1.1)
        _ = state.activate("confirm", at: 1.2)
        var hidesAtNextPaint = state
        prepare(&state, at: 10)
        #expect(state.revoked && !state.open && !state.mounted && !state.pending)
        #expect(
            state.toasts.isEmpty && state.providerDeadline == nil && state.nextDeadline == nil
                && !state.isAnimating)
        // The interval before a hide event was still visible: an overdue toast
        // must not restart its duration just because this paint also hides it.
        prepare(&hidesAtNextPaint, at: 10, available: false)
        #expect(hidesAtNextPaint.revoked && hidesAtNextPaint.toasts.isEmpty)
        #expect(!hidesAtNextPaint.mounted && hidesAtNextPaint.nextDeadline == nil)
    }
    @Test func overdueHiddenSuccessKeepsPausedToastUntilActualReveal() throws {
        var state = UILibraryAsyncAlertDialogState()
        prepare(&state, at: 0)
        _ = state.activate("trigger", at: 0)
        _ = state.activate("confirm", at: 0)
        prepare(&state, at: 1.1)
        _ = state.activate("confirm", at: 1.2)
        prepare(&state, at: 1.3, available: false)
        prepare(&state, at: 10, available: false)
        let toast = try #require(state.toasts.first)
        #expect(abs(toast.began - 2.3) < 0.00001 && toast.remaining == 4.2 && toast.updatedAt == 10)
        #expect(state.revoked && !state.open && !state.mounted && !state.pending)
        #expect(state.nextDeadline == nil && !state.isAnimating && state.toastBounds.isEmpty)
        prepare(&state, at: 20)
        #expect(state.toasts.first?.remaining == 4.2 && !state.toastBounds.isEmpty)
        #expect(abs((state.nextDeadline ?? 0) - 24.2) < 0.00001)
    }
    @Test func overdueFailureFinishesItsErrorRevealBeforeLatePaint() {
        var state = UILibraryAsyncAlertDialogState()
        prepare(&state, at: 0, reducedMotion: false)
        _ = state.activate("trigger", at: 0)
        _ = state.activate("confirm", at: 0)
        prepare(&state, at: 10, reducedMotion: false)
        #expect(
            state.open && !state.pending
                && state.dialog.error == UILibraryAsyncAlertDialogState.failure)
        #expect(state.dialog.errorProgress == 1 && !state.isAnimating && state.nextDeadline == nil)
    }
    @Test func staleOrNonfiniteUnmountCannotDiscardLiveProvider() {
        var state = UILibraryAsyncAlertDialogState()
        prepare(&state, at: 10)
        _ = state.activate("trigger", at: 10)
        _ = state.activate("confirm", at: 10)
        _ = state.takeEffects()
        let provider = state.providerDeadline, deadline = state.nextDeadline
        state.unmount(at: 9)
        state.unmount(at: Double.nan)
        #expect(
            state.open && state.pending && state.dialog.alive && state.lastTime == 10
                && state.dialog.lastTime == 10)
        #expect(state.providerDeadline == provider && state.nextDeadline == deadline)
        let rejectedEffects = state.takeEffects()
        #expect(rejectedEffects.isEmpty)
        prepare(&state, at: 11.11)
        #expect(!state.pending && state.dialog.error == UILibraryAsyncAlertDialogState.failure)
        state.unmount(at: 11.2)
        #expect(
            state.lastTime == 11.2 && state.dialog.lastTime == 11.2 && !state.dialog.alive
                && state.providerDeadline == nil)
    }
}
