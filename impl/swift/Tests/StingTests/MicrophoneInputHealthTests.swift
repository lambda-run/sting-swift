import Testing
import StingSpeech

struct MicrophoneInputHealthTests {
    @Test func zeroFilledCallbacksAreSilentButNotStalled() {
        var health = MicrophoneInputHealth()
        health.record([0, 0, 0], at: 12)
        #expect(!health.isStalled(since: 10, now: 12))
        #expect(health.isSilent(since: 10, now: 12))
    }

    @Test func silenceAfterWorkingInputCanTriggerRecovery() {
        var health = MicrophoneInputHealth()
        health.record([0.1], at: 11)
        health.record([0, .nan, .infinity], at: 13)
        #expect(!health.isStalled(since: 10, now: 13))
        #expect(health.isSilent(since: 10, now: 13))
        health.record([-0.01], at: 13.1)
        #expect(!health.isSilent(since: 10, now: 13.2))
    }

    @Test func startupAndRecoveryHaveAGracePeriod() {
        let health = MicrophoneInputHealth()
        #expect(!health.isStalled(since: 20, now: 21))
        #expect(!health.isSilent(since: 20, now: 21))
        #expect(health.isStalled(since: 20, now: 22))
    }

    @Test func emptyBuffersDoNotKeepADeadInputAlive() {
        var health = MicrophoneInputHealth()
        health.record([], at: 22)
        #expect(health.isStalled(since: 20, now: 22))
    }
}
