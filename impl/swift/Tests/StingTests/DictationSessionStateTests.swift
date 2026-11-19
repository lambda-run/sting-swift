import Testing
import StingSpeech

struct DictationSessionStateTests {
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
    @Test func shortcutIgnoresDuplicateStaleAndTransientReleases() {
        var shortcut = DictationShortcutState()
        let result18 = shortcut.sample(held: true, at: 1) == .pressed
        #expect(result18)
        let result19 = shortcut.sample(held: true, at: 1.01) == nil
        #expect(result19)
        let result20 = shortcut.sample(held: false, at: 0.9) == nil
        #expect(result20)
        let result21 = shortcut.sample(held: false, at: 1.02) == nil
        #expect(result21)
        let result22 = shortcut.sample(held: true, at: 1.05) == nil
        #expect(result22)
        #expect(shortcut.isHeld)
        let result23 = shortcut.sample(held: false, at: 2) == nil
        #expect(result23)
        let result24 = shortcut.sample(held: false, at: 2.1) == .released
        #expect(result24)
        let result25 = shortcut.sample(held: false, at: 2.2) == nil
        #expect(result25)
    }
}
