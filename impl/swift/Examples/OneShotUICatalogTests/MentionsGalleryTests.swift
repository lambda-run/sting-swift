import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Mentions catalog native boundary") struct MentionsGalleryTests {
    private let body = Rect(20, 170, 294, 340), viewport = Rect(0, 144, 390, 700)
    private func prepared() -> UILibraryMentionsState {
        var state = UILibraryMentionsState()
        state.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        return state
    }
    @Test func exactEmptyFixtureMeasureAndDrawArePure() {
        var state = prepared()
        let before = state.generation
        let height = state.measure(width: body.width, viewportWidth: viewport.width, at: 999)
        #expect(state.lastTime == 0 && state.generation == before && height > 210)
        #expect(
            UILibraryMentionsState.cardIndex == 169
                && state.nativeFields.map(\.id) == ["forms.mentions.editor"])
        #expect(
            state.model.document.isEmpty && state.model.people == UIMentionsFixtures.people
                && state.model.commands == UIMentionsFixtures.commands)
        var list = DisplayList(width: 390, height: 1000)
        state.draw(in: body, nativeInputs: ["forms.mentions.editor"], into: &list)
        #expect(
            list.hits.contains {
                $0.value == "forms.mentions.editor" && $0.accessibility.hidden == true
            })
        #expect(list.hits.contains { $0.value == "forms.mentions.send" })
        let acceptedMutation1 = state.takeEffects().isEmpty
        #expect(acceptedMutation1)
    }
    @Test func nativeCaretAnchorsPopupAndStaleSnapshotsCannotOverwriteTokens() throws {
        var state = prepared()
        let field = try #require(state.nativeFields.first)
        let acceptedMutation2 = state.updateNative(
            document: .init("@al"), selection: NSRange(location: 3, length: 0),
            caret: Rect(220, 10, 1, 22), generation: field.generation, at: 0.1)
        #expect(acceptedMutation2)
        let popup = try #require(state.popup)
        #expect(viewport.contains(popup) && popup.y == state.editorContent.y + 38)
        #expect(state.preservesNativeFocus("forms.mentions.option.0"))
        let acceptedMutation3 = state.activate("forms.mentions.option.0", at: 0.2)
        #expect(acceptedMutation3)
        #expect(state.model.document.tokens.first?.id == "al")
        let acceptedMutation4 = !state.updateNative(
            document: .init("stale"), selection: NSRange(location: 5, length: 0), caret: nil,
            generation: field.generation, at: 0.3)
        #expect(acceptedMutation4)
        #expect(state.model.document.tokens.count == 1)
    }
    @Test func popupSelectionImeAndSentPayloadUseTypedEffects() throws {
        var state = prepared()
        let generation = state.generation
        _ = state.updateNative(
            document: .init("/to"), selection: NSRange(location: 3, length: 0),
            caret: Rect(20, 0, 1, 22), generation: generation, at: 0.1)
        let acceptedMutation5 = !state.key(
            "Enter", focused: "forms.mentions.editor", at: 0.2, isComposing: true)
        #expect(acceptedMutation5)
        let acceptedMutation6 = state.key("Tab", focused: "forms.mentions.editor", at: 0.3)
        #expect(acceptedMutation6)
        _ = state.takeEffects()
        let acceptedMutation7 = state.activate("forms.mentions.send", at: 0.4)
        #expect(acceptedMutation7)
        let acceptedMutation8 = state.takeEffects().contains(
            .sent(
                segments: [
                    .init(type: .command, value: "/todo", id: "/todo"),
                    .init(type: .text, value: " "),
                ], text: "/todo"))
        #expect(acceptedMutation8)
        #expect(state.model.document.isEmpty && state.sentFrame != nil && !state.isAnimating)
    }
    @Test func actualFallbackEmitsTokenChipsAndOrdinaryTextDoesNotBecomeOne() {
        var state = prepared()
        _ = state.updateNative(
            document: .init("@al"), selection: NSRange(location: 3, length: 0), caret: nil,
            generation: state.generation, at: 0.1)
        _ = state.activate("forms.mentions.option.0", at: 0.2)
        var list = DisplayList(width: 390, height: 1000)
        state.draw(in: body, into: &list)
        #expect(
            list.commands.contains { command in
                guard case .styledText(_, let runs, 14, false) = command else { return false }
                return runs.contains { $0.text == "@Alex Lee" && $0.ink == .accent }
            })
        #expect(
            list.commands.contains { command in
                if case .rounded(_, 4, let color) = command {
                    return color == Ink.accent.opacity(0.12)
                }
                return false
            })
        var ordinary = prepared()
        _ = ordinary.updateNative(
            document: .init("ordinary text"), selection: NSRange(location: 13, length: 0),
            caret: nil, generation: ordinary.generation, at: 0.1)
        var plain = DisplayList(width: 390, height: 1000)
        ordinary.draw(in: body, into: &plain)
        let renderedText = plain.commands.compactMap { command -> String? in
            guard case .styledText(let rect, let runs, 14, false) = command,
                rect.y >= ordinary.editorContent.y,
                rect.y < ordinary.editorContent.y + ordinary.editorContent.height
            else { return nil }
            return runs.filter { $0.ink == .text }.map(\.text).joined()
        }.joined()
        #expect(renderedText == "ordinary text")
        #expect(!plain.commands.contains {
            if case .rounded(_, 4, let color) = $0 { return color == Ink.accent.opacity(0.12) }
            return false
        })
    }
    @Test func hiddenUnavailableAndUnmountedStateRetainsDraftWithoutNativeOrPopup() {
        var state = prepared()
        _ = state.updateNative(
            document: .init("@"), selection: NSRange(location: 1, length: 0), caret: nil,
            generation: state.generation, at: 0.1)
        state.prepare(in: body, viewport: viewport, at: 0.2, available: false, reducedMotion: true)
        #expect(
            state.nativeFields.isEmpty && state.overlayPanels.isEmpty && !state.isAnimating
                && state.model.document.text == "@")
        state.unmount(at: 0.3)
        let acceptedMutation9 =
            !state.activate("forms.mentions.send", at: 1) && state.nextDeadline == nil
        #expect(acceptedMutation9)
    }
    @Test func sampledCommandsAnimateActualChipsPopupExitAndBubbleThenSettle() throws {
        var state = UILibraryMentionsState()
        state.prepare(in: body, viewport: viewport, at: 0, reducedMotion: false)
        _ = state.updateNative(
            document: .init("@al"), selection: NSRange(location: 3, length: 0), caret: nil,
            generation: state.generation, at: 0.1)
        #expect(
            state.popupPose.opacity == 0 && state.popupPose.scale == 0.97 && state.popupPose.y == -4
        )
        state.prepare(in: body, viewport: viewport, at: 0.16, reducedMotion: false)
        #expect(state.popupPose.opacity > 0 && state.popupPose.scale > 0.97)
        _ = state.activate("forms.mentions.option.0", at: 0.18)
        let token = try #require(state.model.document.tokens.first)
        #expect(state.tokenScales[token.identity] == 0.8 && state.popup != nil && !state.model.open)
        var entry = DisplayList(width: 390, height: 1000)
        state.draw(in: body, into: &entry)
        let entryWidth = try #require(
            entry.commands.compactMap { command -> Double? in
                if case .rounded(let rect, _, let ink) = command, ink == Ink.accent.opacity(0.12) {
                    return rect.width
                }
                return nil
            }.first)
        var exiting = DisplayList(width: 390, height: 1000)
        state.drawOverlays(into: &exiting)
        #expect(!exiting.commands.isEmpty && exiting.hits.isEmpty)
        state.prepare(in: body, viewport: viewport, at: 0.6, reducedMotion: false)
        var settled = DisplayList(width: 390, height: 1000)
        state.draw(in: body, into: &settled)
        let settledWidth = try #require(
            settled.commands.compactMap { command -> Double? in
                if case .rounded(let rect, _, let ink) = command, ink == Ink.accent.opacity(0.12) {
                    return rect.width
                }
                return nil
            }.first)
        #expect(
            abs(entryWidth / settledWidth - 0.8) < 1e-9 && state.tokenScales[token.identity] == 1
                && state.popup == nil && !state.isAnimating)
        _ = state.activate("forms.mentions.send", at: 0.7)
        #expect(state.sentPose.opacity == 0 && state.sentPose.y == 8 && state.isAnimating)
        state.prepare(in: body, viewport: viewport, at: 0.76, reducedMotion: false)
        #expect(state.sentPose.opacity > 0 && state.sentPose.y < 8)
        state.prepare(in: body, viewport: viewport, at: 1.1, reducedMotion: false)
        #expect(state.sentPose.opacity == 1 && state.sentPose.y == 0 && !state.isAnimating)
    }
    @Test func reducedAndOffscreenPosesSnapWithoutRetainedExitOrTick() {
        var state = prepared()
        _ = state.updateNative(
            document: .init("@al"), selection: NSRange(location: 3, length: 0), caret: nil,
            generation: state.generation, at: 0.1)
        #expect(
            state.popupPose.opacity == 1 && state.popupPose.scale == 1 && state.popupPose.y == 0)
        _ = state.activate("forms.mentions.option.0", at: 0.2)
        #expect(
            state.tokenScales.values.allSatisfy { $0 == 1 } && state.popup == nil
                && !state.isAnimating)
        _ = state.activate("forms.mentions.send", at: 0.3)
        #expect(state.sentPose.opacity == 1 && state.sentPose.y == 0)
        state.prepare(
            in: Rect(20, 2000, 294, 340), viewport: viewport, at: 0.4, reducedMotion: false)
        #expect(state.nativeFields.isEmpty && state.overlayPanels.isEmpty && !state.isAnimating)
    }
    private func manyPeople(viewport: Rect? = nil, reducedMotion: Bool = true)
        -> UILibraryMentionsState
    {
        let people = (0..<24).map {
            UIMentionPerson(id: "p\($0)", name: String(format: "Person%02d", $0), sub: "Team")
        }
        var state = UILibraryMentionsState(model: .init(people: people))
        state.prepare(
            in: body, viewport: viewport ?? self.viewport, at: 0, reducedMotion: reducedMotion)
        _ = state.updateNative(
            document: .init("@"), selection: NSRange(location: 1, length: 0), caret: nil,
            generation: state.generation, at: 0.1)
        return state
    }
    @Test func arbitraryPeopleKeyboardRevealsActiveRowAndOnlyVisibleOptionsHaveHits() throws {
        var state = manyPeople()
        for _ in 0..<23 { _ = state.key("ArrowDown", focused: "forms.mentions.editor", at: 0.2) }
        #expect(
            state.model.activeIndex == 23 && state.popupScrollOffset > 0
                && state.popupScrollOffset <= state.maximumPopupScroll)
        let popup = try #require(state.popup)
        var list = DisplayList(width: 390, height: 1000)
        state.drawOverlays(into: &list)
        let rows = list.hits.filter { $0.value.hasPrefix("forms.mentions.option.") }
        let last = try #require(rows.first { $0.value == "forms.mentions.option.23" })
        #expect(last.rect.height == 38 && popup.contains(last.rect) && viewport.contains(last.rect))
        #expect(!rows.contains { $0.value == "forms.mentions.option.0" })
        #expect(
            rows.count < 24
                && rows.allSatisfy {
                    $0.rect.width > 0 && $0.rect.height > 0 && $0.accessibility.hidden != true
                })
        #expect(rows.allSatisfy { $0.accessibility.setSize == 24 })
        _ = state.key("ArrowDown", focused: "forms.mentions.editor", at: 0.3)
        #expect(state.model.activeIndex == 23)
    }
    @Test func popupWheelConservesBoundedVerticalRemainderAndLeavesHorizontalUntouched() throws {
        var state = manyPeople()
        let popup = try #require(state.popup), x = popup.x + 12, y = popup.y + 60
        let outside = state.scrollResult(by: 70, horizontal: 19, x: 0, y: 0, at: 0.2)
        #expect(
            !outside.handled && outside.consumedVertical == 0 && outside.remainderVertical == 70
                && outside.remainderHorizontal == 19)
        let first = state.scrollResult(by: 100, horizontal: 19, x: x, y: y, at: 0.3)
        #expect(
            first.handled && first.consumedVertical == 100 && first.remainderVertical == 0
                && first.remainderHorizontal == 19)
        #expect(state.popupScrollOffset == 100)  // A render/refresh must not reveal the old active row again.
        let remaining = state.maximumPopupScroll - state.popupScrollOffset
        let lower = state.scrollResult(by: 10000, horizontal: -7, x: x, y: y, at: 0.4)
        #expect(
            lower.handled && lower.consumedVertical == remaining
                && lower.remainderVertical == 10000 - remaining && lower.remainderHorizontal == -7)
        let boundary = state.scrollResult(by: 50, x: x, y: y, at: 0.5)
        #expect(
            boundary.handled && boundary.consumedVertical == 0 && boundary.remainderVertical == 50)
        let before = state.popupScrollOffset,
            upper = state.scrollResult(by: -10000, horizontal: 3, x: x, y: y, at: 0.6)
        #expect(
            upper.consumedVertical == -before
                && upper.consumedVertical + upper.remainderVertical == -10000
                && upper.remainderHorizontal == 3)
        #expect(state.popupScrollOffset == 0)
    }
    @Test func shortViewportQueryAndHoverRevealStayInsidePreparedPanel() throws {
        let short = Rect(0, 144, 390, 140)
        var state = manyPeople(viewport: short)
        for _ in 0..<23 { _ = state.key("ArrowDown", focused: "forms.mentions.editor", at: 0.2) }
        let popup = try #require(state.popup)
        #expect(short.contains(popup) && popup.height < 240)
        var list = DisplayList(width: 390, height: 1000)
        state.drawOverlays(into: &list)
        #expect(
            list.hits.contains { $0.value == "forms.mentions.option.23" && $0.rect.height == 38 })
        #expect(
            list.hits.allSatisfy {
                short.contains($0.rect) && $0.rect.width > 0 && $0.rect.height > 0
            })
        _ = state.updateNative(
            document: .init("@Person03"), selection: NSRange(location: 9, length: 0), caret: nil,
            generation: state.generation, at: 0.3)
        #expect(
            state.model.suggestions.map(\.id) == ["p3"] && state.model.activeIndex == 0
                && state.popupScrollOffset == 0)
        _ = state.updateNative(
            document: .init("@"), selection: NSRange(location: 1, length: 0), caret: nil,
            generation: state.generation, at: 0.4)
        state.hover("forms.mentions.option.20")
        #expect(state.model.activeIndex == 20 && state.popupScrollOffset > 0)
        var hovered = DisplayList(width: 390, height: 1000)
        state.drawOverlays(into: &hovered)
        #expect(
            hovered.hits.contains { $0.value == "forms.mentions.option.20" && $0.rect.height == 38 }
        )
    }
    @Test func retainedPopupExitHasNoHitsOrWheelOwnership() throws {
        var state = manyPeople(reducedMotion: false)
        state.prepare(in: body, viewport: viewport, at: 0.5, reducedMotion: false)
        let popup = try #require(state.popup)
        _ = state.scrollResult(by: 200, x: popup.x + 12, y: popup.y + 60, at: 0.55)
        let dismissed = state.key("Escape", focused: "forms.mentions.editor", at: 0.6)
        #expect(dismissed)
        #expect(state.popup != nil && state.popupScrollOffset == 200)
        var exit = DisplayList(width: 390, height: 1000)
        state.drawOverlays(into: &exit)
        #expect(!exit.commands.isEmpty && exit.hits.isEmpty)
        let wheel = state.scrollResult(
            by: 50, horizontal: 9, x: popup.x + 12, y: popup.y + 60, at: 0.61)
        #expect(
            !wheel.handled && wheel.consumedVertical == 0 && wheel.remainderVertical == 50
                && wheel.remainderHorizontal == 9)
        state.prepare(in: body, viewport: viewport, at: 0.8, reducedMotion: false)
        #expect(state.popup == nil && state.popupScrollOffset == 0)
    }
    @Test func aFinalNativeCommitSurvivesTemporaryUnavailabilityWithoutOpeningPopup() {
        var state = prepared()
        let lease = state.generation
        _ = state.updateNative(
            document: .init("draft"), selection: NSRange(location: 5, length: 0), caret: nil,
            generation: lease, isComposing: true, at: 0.1)
        state.prepare(in: body, viewport: viewport, at: 0.2, available: false, reducedMotion: true)
        let accepted = state.updateNative(
            document: .init("final @al"), selection: NSRange(location: 9, length: 0), caret: nil,
            generation: lease, isComposing: false, at: 0.21)
        #expect(accepted && state.model.document.text == "final @al" && !state.model.isComposing)
        #expect(state.nativeFields.isEmpty && state.overlayPanels.isEmpty)
    }

}
