import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct ChatInboxCatalogTests {
    func prepare(
        _ state: inout UILibraryChatInboxState, width: Double = 1000, at now: Double = 1,
        available: Bool = true, reduced: Bool = true, viewport: Rect? = nil
    ) {
        state.prepare(
            in: Rect(30, 100, width, 800), viewport: viewport ?? Rect(0, 0, width + 60, 1400),
            at: now, available: available, reducedMotion: reduced)
    }
    @Test
    func sourceFixtureIsFourExactThreadsAndPureMeasureHasNoClockProviderOrPlacementSideEffects() {
        var state = UILibraryChatInboxState()
        let count = state.model.conversations.count
        let narrow = state.measure(width: 330, viewportWidth: 390),
            wide = state.measure(width: 1220, viewportWidth: 1280)
        #expect(count == 4 && state.model.conversations.map(\.id) == ["bk", "cm", "dn", "ep"])
        #expect(state.model.conversations.map { $0.files.count } == [3, 5, 7, 9])
        #expect(narrow >= wide && state.lastTime == 0 && state.model.lastTime == 0)
        #expect(state.body == nil && state.component == nil && state.nextDeadline == nil)
        #expect(state.model.localTime == "–" && !state.available)
    }
    @Test func sourceBodyBreakpointsEditorsAndOverlayStayInsideTheAuthored480Component() throws {
        for width in [330.0, 620, 860, 1220] {
            var state = UILibraryChatInboxState()
            prepare(&state, width: width)
            let component = try #require(state.component), g = try #require(state.model.layout)
            #expect(component.x == 30 && component.width == width && component.height == 480)
            #expect(component.y + 480 <= 100 + state.contentHeight - 20)
            #expect(
                state.editors.map(\.editor) == (width < 620 ? [.search] : [.search, .composer]))
            if width < 860 {
                if width < 620 { _ = state.activate("chat.inbox.conversation.bk", at: 1) }
                _ = state.activate("chat.inbox.details", at: 2)
                prepare(&state, width: width, at: 2)
                let overlay = try #require(state.overlay),
                    thread = try #require(state.model.layout?.thread)
                #expect(
                    overlay.width == min(260, thread.width * 0.85) && overlay.y == thread.y
                        && overlay.height == 480)
                var list = DisplayList(width: width + 60, height: 1400)
                state.drawOverlays(into: &list)
                let shield = try #require(
                    list.hits.first { $0.value == "chat.inbox.details.shield" })
                #expect(
                    shield.accessibility.hidden == true && shield.rect.x >= thread.x
                        && shield.rect.x + shield.rect.width <= thread.x + thread.width)
            } else {
                #expect(!state.hasOverlay)
            }
        }
    }
    @Test func sendCompletionTypingAndReplyFollowSourceCausalDeadlinesEvenWhenPaintClockJumps()
        throws
    {
        var state = UILibraryChatInboxState()
        prepare(&state)
        state.setDraft("Hi")
        let sent = state.send(at: 2)
        #expect(
            sent && state.model.current?.messages.last?.status == .sending
                && state.nextOwnerDeadline == 2.3)
        prepare(&state, at: 2.3)
        #expect(
            state.model.current?.messages.last?.status == nil
                && abs((state.nextOwnerDeadline ?? 0) - 2.7) < 1e-9)
        prepare(&state, at: 2.7)
        #expect(state.model.typing.contains("bk"))
        let before = try #require(state.model.current?.messages.count)
        prepare(&state, at: 4.1)
        #expect(
            !state.model.typing.contains("bk") && state.model.current?.messages.count == before + 1)
        #expect(
            state.model.current?.messages.last?.from == .them && state.model.current?.unread == 0)
        var jump = UILibraryChatInboxState()
        prepare(&jump)
        jump.setDraft("Jump")
        _ = jump.send(at: 2)
        prepare(&jump, at: 5)
        #expect(jump.model.current?.messages.last?.from == .them && jump.nextOwnerDeadline == nil)
    }
    @Test func hiddenProviderWorkCompletesButNoNewPingSchedulesAndUnmountCancelsAllOwnership() {
        var state = UILibraryChatInboxState()
        prepare(&state)
        state.setDraft("Offscreen")
        _ = state.send(at: 2)
        prepare(&state, at: 2.1, available: false)
        #expect(state.nextVisibleDeadline == nil && state.nextOwnerDeadline == 2.3)
        prepare(&state, at: 5, available: false)
        #expect(
            state.model.current?.messages.last?.from == .them && state.nextOwnerDeadline == nil
                && !state.isAnimating)
        state.setDraft("Unmount")
        _ = state.send(at: 6)
        state.unmount(at: 6.1)
        #expect(state.nextDeadline == nil && state.model.pendingRequests.isEmpty)
        let list = state.model.conversations
        prepare(&state, at: 20)
        #expect(state.model.conversations == list)
    }
    @Test func seededOtherThreadPingsStopAfterThreeAndDoNotRunWhenInactive() throws {
        var state = UILibraryChatInboxState(seed: 11)
        prepare(&state, at: 0)
        for _ in 0..<20 {
            guard let next = state.nextDeadline else { break }
            prepare(&state, at: next)
            if state.pingsRemaining == 0 && state.nextOwnerDeadline == nil { break }
        }
        #expect(state.pingsRemaining == 0)
        #expect(
            state.model.conversations.filter { $0.id != "bk" }.reduce(0) { $0 + ($1.unread ?? 0) }
                == 4)
        let messages = state.model.conversations.flatMap(\.messages).count
        prepare(&state, at: 200, available: false)
        prepare(&state, at: 1000, available: false)
        #expect(
            state.model.conversations.flatMap(\.messages).count == messages
                && state.nextDeadline == nil)
        var inactive = UILibraryChatInboxState(seed: 11)
        prepare(&inactive, at: 100, available: false)
        #expect(inactive.pingsRemaining == 3 && inactive.nextDeadline == nil)
    }
    @Test func independentNativeEditorFallbackPreservesTheClippedSiblingTextAndKeyboardOrder() {
        var state = UILibraryChatInboxState()
        prepare(&state)
        var list = DisplayList(width: 1100, height: 1400)
        state.draw(nativeEditors: [.composer], into: &list)
        #expect(list.hits.first { $0.value == "chat.inbox.search" }?.accessibility.hidden == false)
        #expect(list.hits.first { $0.value == "chat.inbox.composer" }?.accessibility.hidden == true)
        let raw = list.hits.filter { $0.accessibility.role == .option },
            keyboard = state.navigationCandidates(hits: list.hits)
        #expect(
            raw.count == 4
                && keyboard.filter {
                    $0.value.hasPrefix("chat.inbox.conversation.")
                        && $0.accessibility.role == .button
                }.map(\.value) == raw.map(\.value))
        #expect(
            !list.hits.contains {
                $0.value == "chat.inbox.call" || $0.value == "chat.inbox.profile"
            })
    }
    @Test func selectingNewThreadClearsSourceUnreadAndNativeFocusIsAnEffectNotPerformedByModel() {
        var state = UILibraryChatInboxState()
        prepare(&state, width: 330)
        let selected = state.activate("chat.inbox.conversation.dn", at: 2)
        #expect(selected && state.model.current?.id == "dn" && state.model.current?.unread == 0)
        let effects = state.takeEffects()
        #expect(
            effects.contains {
                if case .inbox(.focus(.composer, preventScroll: true)) = $0 { true } else { false }
            })
        prepare(&state, width: 330, at: 2)
        #expect(state.editors.map(\.editor) == [.composer])
    }
    @Test func innerScrollClampsAtBoundaryAndRejectsInvalidLocations() throws {
        var state = UILibraryChatInboxState()
        prepare(&state)
        let log = try #require(state.model.layout?.log), point = (log.x + 20, log.y + 20)
        let boundary = state.scroll(by: -100, at: point)
        #expect(!boundary && state.model.threadOffset == 0)
        let outside = state.scroll(by: 100, at: (0, 0))
        #expect(!outside)
        let invalid = state.scroll(by: .nan, at: point)
        #expect(!invalid)
        var conversations = state.model.conversations
        conversations[0].messages = (0..<100).map {
            .init(id: "long-\($0)", from: .them, text: "Long source thread")
        }
        state.model.synchronize(conversations: conversations, at: 2)
        prepare(&state, at: 2)
        _ = state.model.scrollThread(by: -1e9)
        let maximum = state.model.maximumThreadScroll
        let moved = state.scroll(by: maximum + 125, at: point)
        #expect(moved)
        #expect(state.model.threadOffset == maximum)
        let settled = state.scroll(by: 100, at: point)
        #expect(!settled)
    }

}
