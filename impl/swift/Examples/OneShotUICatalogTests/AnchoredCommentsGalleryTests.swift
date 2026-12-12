import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Commands, geometry and callback metadata only. No AppKit editor or window.
struct AnchoredCommentsGalleryTests {
    func viewport(_ width: Double) -> Rect { Rect(0, 72, width, 1400) }
    func prepared(_ width: Double = 700, coarse: Bool = false) -> (
        UILibraryAnchoredCommentsState, Rect
    ) {
        var state = UILibraryAnchoredCommentsState()
        let height = state.measure(width: width, viewportWidth: width + 40, coarse: coarse),
            body = Rect(20, 90, width, height)
        state.prepare(in: body, viewport: viewport(width + 40), at: 1, coarse: coarse)
        return (state, body)
    }
    @Test func fixtureUsesExactDocumentAuthorsAndDefaultThreadOwnership() {
        let state = UILibraryAnchoredCommentsState(), threads = state.model.threads
        #expect(
            state.model.me == "Alex Lee" && !state.model.controlled
                && threads.map(\.id) == ["t0", "t1"])
        #expect(
            threads[0].messages.map(\.author) == ["Bea Kim", "Chris Moe"]
                && threads[1].messages[0].author == "Dana Ng")
        #expect(
            threads[0].reactions == ["👍": 2] && threads[0].messages.map(\.time) == ["2 h", "1 h"])
        #expect(
            state.model.doc[0].map(\.text).joined()
                == "The new onboarding flow cuts setup from eleven steps to four, mostly by importing settings from the workspace."
        )
    }
    @Test func intrinsicSizingDoesNotAdvanceClockOrProbeVisibility() {
        var state = UILibraryAnchoredCommentsState()
        let height = state.measure(width: 390, viewportWidth: 1280)
        #expect(
            height > 0 && state.lastTime == 0 && state.model.lastTime == 0 && !state.model.visible
                && !state.isAnimating && state.nextDeadline == nil)
        let revision = state.model.metricRevision
        for _ in 0..<20 { _ = state.measure(width: 390, viewportWidth: 1280) }
        #expect(state.model.metricRevision == revision)
    }
    @Test func authoredControlsAndNativeEditorsFitReservedExtentsAtAllWidths() throws {
        for width in [294.0, 390, 619, 620, 920, 1280] {
            for coarse in [false, true] {
                let (state, body) = prepared(width, coarse: coarse),
                    inputs = state.inputs(in: body),
                    layout = try #require(state.model.layout(in: state.contentBounds(in: body)))
                #expect(inputs.count == 2 && layout.stacked == (width < 620))
                #expect(layout.bounds.y + layout.height <= body.y + body.height - 19.9)
                for input in inputs {
                    #expect(
                        input.frame.width > 0 && input.frame.y >= body.y
                            && input.frame.y + input.frame.height <= body.y + body.height)
                }
                var list = DisplayList(width: width + 40, height: 1600)
                state.draw(in: body, into: &list)
                let controls = list.hits.filter {
                    $0.accessibility.role == .button || $0.accessibility.role == .combobox
                }
                #expect(
                    !controls.isEmpty
                        && controls.allSatisfy {
                            $0.rect.x >= body.x - 1.1
                                && $0.rect.x + $0.rect.width <= body.x + body.width + 1.1
                                && $0.rect.y + $0.rect.height <= body.y + body.height
                        })
            }
        }
    }
    @Test func anchorActionProducesConcreteRevealAndNativeFocusRequests() throws {
        var (state, body) = prepared()
        let accepted = state.activate("collab.comments.anchor.0.1", at: 2),
            effects = state.takeEffects(), target = try #require(state.threadRect("t0", in: body))
        #expect(accepted && target.width == 300)
        #expect(effects.contains { if case .focusReply("t0") = $0 { true } else { false } })
        let descriptors = state.inputs(in: body)
        #expect(
            descriptors.map(\.id) == [
                "collab.comments.thread.t0.input", "collab.comments.thread.t1.input",
            ])
    }
    @Test func realSubmitRequiresInjectedWallTimeAndClearsOnlyThatDraft() {
        var (state, _) = prepared()
        state.input("  New reply  ", thread: "t0")
        state.input("Other draft", thread: "t1")
        let missingTime = state.activate("collab.comments.thread.t0.reply", at: 2)
        let sent = state.activate(
            "collab.comments.thread.t0.reply", at: 2, createdAt: 1794148800000)
        #expect(!missingTime && sent && state.model.threads[0].messages.last?.text == "New reply")
        #expect(state.model.drafts["t0"] == "" && state.model.drafts["t1"] == "Other draft")
    }
    @Test func resolveAndUndoUseGlobalOverlayAfterCardClipAndLatestData() throws {
        var (state, body) = prepared()
        let resolved = state.activate("collab.comments.thread.t0.resolve", at: 2),
            toast = try #require(state.toasts.last)
        state.prepare(in: body, viewport: viewport(740), at: 2.5)
        var list = DisplayList(width: 740, height: 1600)
        list.commands.append(.clip(body))
        state.draw(in: body, into: &list)
        list.commands.append(.unclip)
        let start = list.commands.count
        state.drawOverlays(viewport: viewport(740), into: &list)
        #expect(resolved && state.model.threads[0].resolved && list.commands.count > start)
        #expect(list.hits.contains { $0.value == "collab.comments.toast.\(toast.id).undo" })
        let undone = state.activate("collab.comments.toast.\(toast.id).undo", at: 3)
        #expect(undone && !state.model.threads[0].resolved && state.toasts.last?.exitAt == 3)
        state.prepare(in: body, viewport: viewport(740), at: 3.21)
        #expect(state.toasts.isEmpty)
    }
    @Test func toastTimeoutPausesOnOwnerHideAndHoverWithoutIdleFrameLoop() throws {
        var (state, body) = prepared()
        _ = state.activate("collab.comments.thread.t0.resolve", at: 2)
        state.prepare(in: body, viewport: viewport(740), at: 3, available: false)
        let hidden = try #require(state.toasts.last)
        #expect(
            abs(hidden.remaining - 5) < 0.001 && !state.isAnimating && state.nextDeadline == nil)
        state.prepare(in: body, viewport: viewport(740), at: 103, available: true)
        #expect(abs((state.toasts.last?.remaining ?? 0) - 5) < 0.001 && state.nextDeadline == 108)
        state.pauseToasts(true, at: 104)
        state.prepare(in: body, viewport: viewport(740), at: 200)
        #expect(
            abs((state.toasts.last?.remaining ?? 0) - 4) < 0.001 && state.nextDeadline == nil
                && !state.isAnimating)
        state.pauseToasts(false, at: 201)
        state.prepare(in: body, viewport: viewport(740), at: 205)
        #expect(state.toasts.last?.exitAt == 205)
    }
    @Test func anExpiredUndoCannotBeActivatedBeforeAnotherPreparationPass() throws {
        var (state, _) = prepared()
        _ = state.activate("collab.comments.thread.t0.resolve", at: 2)
        let toast = try #require(state.toasts.last)
        let undone = state.activate("collab.comments.toast.\(toast.id).undo", at: 9)
        #expect(!undone && state.model.threads[0].resolved && state.toasts.isEmpty)
    }
    @Test func nativeSuppressionIsPerIDAndReactionHoverUsesCanonicalThreadParent() throws {
        var (state, body) = prepared()
        let first = try #require(state.inputs(in: body).first)
        state.hover("collab.comments.thread.t0.reaction.👍", at: 2)
        #expect(state.model.hot == "t0")
        var list = DisplayList(width: 740, height: 1600)
        state.draw(in: body, nativeInputs: [first.id], into: &list)
        #expect(list.hits.contains { $0.value == first.id && $0.accessibility.hidden == true })
        #expect(
            list.hits.contains {
                $0.value == "collab.comments.thread.t1.input" && $0.accessibility.hidden != true
            })
        #expect(
            list.hits.contains {
                $0.value == "collab.comments.thread.t0.reaction.👍"
                    && $0.accessibility.parentID == "collab.comments.thread.t0"
            })
    }
    @Test func repeatedUnchangedHiddenPreparationAndDrawingKeepMetricRevisionsStable() {
        var (state, body) = prepared()
        state.prepare(in: body, viewport: Rect(0, 2000, 740, 800), at: 2)
        let metric = state.metricRevision, layoutMetric = state.model.metricRevision
        for tick in 1...50 {
            state.prepare(in: body, viewport: Rect(0, 2000, 740, 800), at: 2 + Double(tick))
            var list = DisplayList(width: 740, height: 1600)
            state.draw(in: body, into: &list)
        }
        #expect(
            state.metricRevision == metric && state.model.metricRevision == layoutMetric
                && !state.isAnimating)
        let unknown = state.activate("collab.comments.thread.missing.resolve", at: 100)
        #expect(!unknown)
    }
}
