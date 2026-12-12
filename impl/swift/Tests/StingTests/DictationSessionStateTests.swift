import Testing
import StingSpeech

struct DictationSessionStateTests {
    @Test func captureTailUsesTheRecordingMode() {
        #expect(DictationSessionState.Mode.dictation.captureTail == .seconds(1))
        #expect(DictationSessionState.Mode.meeting.captureTail == .milliseconds(600))
    }

    @Test func doublePressSelectsMeetingExplicitlyWithoutLosingTheCaptureSession() {
        var session = DictationSessionState()
        var gesture = DictationGestureState()
        let id = session.begin()!
        _ = gesture.sample(held: true, at: 1)
        _ = gesture.sample(held: false, at: 1.1)
        let action = gesture.sample(held: true, at: 1.2)
        #expect(action == .latch)
        #expect(gesture.isLatched)
        #expect(session.mode == .dictation && session.generation == id)
        let changed = session.selectMeeting(session: id)
        #expect(changed && session.mode == .meeting && session.generation == id)
    }

    @Test func meetingModeRequiresExplicitStartAndDoesNotLeakIntoNextDictation() {
        var session = DictationSessionState()
        let meeting = session.begin(mode: .meeting)!
        #expect(session.mode == .meeting)
        let cannotReplaceActive = session.begin(mode: .dictation) == nil
        #expect(cannotReplaceActive)
        #expect(session.mode == .meeting)
        session.cancel()
        let dictation = session.begin()!
        #expect(session.mode == .dictation && dictation > meeting)
        let staleEnd = session.end(session: meeting)
        #expect(!staleEnd && session.phase == .starting)
        let staleMode = session.selectMeeting(session: meeting)
        #expect(!staleMode && session.mode == .dictation)
    }

    @Test func explicitlyLatchedRecordingIgnoresReleaseAndStopsOnNextPress() {
        var gesture = DictationGestureState()
        gesture.startLatched()
        let release = gesture.sample(held: false, at: 1)
        #expect(release == nil && gesture.isLatched)
        let stop = gesture.sample(held: true, at: 2)
        #expect(stop == .stop && !gesture.isLatched)
    }

    @Test func releaseDuringStartupFinalizesInsteadOfCancelling() {
        var state = DictationSessionState()
        let session = state.begin()!
        let result1 = !state.requestStop()
        #expect(result1)
        #expect(state.stopRequested && state.phase == .starting)
        let result2 = state.advance(to: .recording, session: session)
        #expect(result2)
        let result3 = state.requestStop()
        #expect(result3)
        let result4 = state.advance(to: .transcribing, session: session)
        #expect(result4)
        let result5 = state.advance(to: .delivering, session: session)
        #expect(result5)
        let result6 = state.end(session: session)
        #expect(result6)
        #expect(state.phase == .idle)
    }
    @Test func cancelledSessionCannotChangeSuccessorOrSkipDelivery() {
        var state = DictationSessionState()
        let old = state.begin()!
        let result7 = !state.advance(to: .delivering, session: old)
        #expect(result7)
        state.cancel()
        let next = state.begin()!
        let result8 = !state.advance(to: .recording, session: old)
        #expect(result8)
        let result9 = !state.end(session: old)
        #expect(result9)
        #expect(state.phase == .starting && state.generation == next)
        let result10 = state.begin() == nil
        #expect(result10)
    }
    @Test func cleanupHasItsOwnLifecycleAndCanFallBackToDelivery() {
        var state = DictationSessionState()
        let session = state.begin()!
        let result11 = state.advance(to: .recording, session: session)
        #expect(result11)
        let result12 = state.requestStop()
        #expect(result12)
        let result13 = state.advance(to: .transcribing, session: session)
        #expect(result13)
        let result14 = state.advance(to: .cleaning, session: session)
        #expect(result14)
        let result15 = !state.requestStop()
        #expect(result15)
        let result16 = state.advance(to: .delivering, session: session)
        #expect(result16)
        let result17 = state.end(session: session)
        #expect(result17)
    }
    @Test func shortcutConfirmsAnUninterruptedHoldAfter200Milliseconds() {
        var shortcut = DictationShortcutState()
        #expect(shortcut.sample(chordHeld: true, at: 1).isEmpty)
        #expect(shortcut.sample(chordHeld: true, at: 1.199).isEmpty)
        #expect(shortcut.sample(chordHeld: true, otherKeyPressed: true, at: 1.1).isEmpty)
        let press = shortcut.sample(chordHeld: true, at: 1.2)
        #expect(press.map(\.held) == [true])
        #expect(press.map(\.time) == [1])
        #expect(shortcut.sample(chordHeld: true, otherKeyPressed: true, at: 1.21).isEmpty)
        #expect(shortcut.sample(chordHeld: false, at: 1.3).map(\.held) == [false])
    }

    @Test func commandCancelsThePendingChordUntilControlOrOptionIsReleased() {
        var shortcut = DictationShortcutState()
        #expect(shortcut.sample(chordHeld: true, at: 1).isEmpty)
        #expect(shortcut.sample(chordHeld: true, extraModifierHeld: true, at: 1.199).isEmpty)
        #expect(shortcut.sample(chordHeld: true, at: 1.2).isEmpty)
        #expect(shortcut.sample(chordHeld: true, at: 1.5).isEmpty)
        #expect(shortcut.sample(chordHeld: false, at: 1.6).isEmpty)
        #expect(shortcut.sample(chordHeld: true, at: 2).isEmpty)
        #expect(shortcut.sample(chordHeld: true, at: 2.2).map(\.held) == [true])
    }

    @Test func anotherKeyCancelsBothAHeldChordAndARecentlyReleasedTap() {
        var shortcut = DictationShortcutState()
        #expect(shortcut.sample(chordHeld: true, at: 1).isEmpty)
        #expect(shortcut.sample(chordHeld: false, at: 1.08).isEmpty)
        #expect(shortcut.sample(chordHeld: false, otherKeyPressed: true, at: 1.1).isEmpty)
        #expect(shortcut.sample(chordHeld: false, at: 1.3).isEmpty)
        #expect(shortcut.sample(chordHeld: true, at: 2).isEmpty)
        #expect(shortcut.sample(chordHeld: true, otherKeyPressed: true, at: 2.1).isEmpty)
        #expect(shortcut.sample(chordHeld: true, at: 2.3).isEmpty)
    }

    @Test func cleanQuickTapsKeepTheirOriginalDoublePressTiming() {
        var shortcut = DictationShortcutState()
        var gesture = DictationGestureState()
        #expect(shortcut.sample(chordHeld: true, at: 1).isEmpty)
        #expect(shortcut.sample(chordHeld: false, at: 1.06).isEmpty)
        #expect(shortcut.sample(chordHeld: true, at: 1.12).isEmpty)
        #expect(shortcut.sample(chordHeld: false, at: 1.18).isEmpty)
        let first = shortcut.sample(chordHeld: false, at: 1.2)
        #expect(first.compactMap { gesture.sample(held: $0.held, at: $0.time) } == [.begin, .release])
        let second = shortcut.sample(chordHeld: false, at: 1.33)
        #expect(second.compactMap { gesture.sample(held: $0.held, at: $0.time) } == [.latch])
    }

    @Test func endingTheSessionDiscardsAnUnconfirmedChord() {
        var shortcut = DictationShortcutState()
        #expect(shortcut.sample(chordHeld: true, at: 1).isEmpty)
        shortcut.discardPending()
        #expect(shortcut.sample(chordHeld: true, at: 1.3).isEmpty)
        #expect(shortcut.sample(chordHeld: false, at: 1.4).isEmpty)
        #expect(shortcut.sample(chordHeld: true, at: 1.5).isEmpty)
        #expect(shortcut.sample(chordHeld: true, at: 1.7).map(\.held) == [true])
    }
}
