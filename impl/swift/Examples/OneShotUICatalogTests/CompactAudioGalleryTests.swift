import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct CompactAudioGalleryTests {
    private func request(
        _ effects: [UILibraryCompactAudioState.Effect], owner: UILibraryCompactAudioState.Owner
    ) -> UIAudioTrack.Request? {
        effects.compactMap {
            if case .request(let who, let value) = $0, who == owner { return value }
            return nil
        }.last
    }
    @Test func compactControlsOnlyLoadWhenVisibleAndSharedFullControlUsesSameAcknowledgedPosition()
        throws
    {
        var state = UILibraryCompactAudioState(source: "fixture.wav")
        _ = state.measure(width: 360, viewportWidth: 400, at: 0)
        state.prepare(
            in: Rect(0, 2000, 360, state.height), viewport: Rect(0, 0, 400, 600), at: 0,
            reducedMotion: true)
        let offscreenEffects = state.takeEffects()
        #expect(offscreenEffects.isEmpty)
        let fullPlay = state.toggleShared(at: 1)
        #expect(fullPlay && !state.sharedSnapshot.playing)
        let play = try #require(request(state.takeEffects(), owner: .shared))
        let played = state.acknowledge(
            owner: .shared, request: play,
            snapshot: .init(ready: true, playing: true, time: 7, duration: 24), at: 2)
        #expect(played && state.mini.track.snapshot.time == 7)
        state.prepare(
            in: Rect(0, 0, 360, state.height), viewport: Rect(0, 0, 400, 600), at: 3,
            reducedMotion: true)
        _ = state.takeEffects()
        let pause = state.activate(state.controlID(.shared, "play"), at: 4)
        #expect(pause)
        let pauseRequest = try #require(request(state.takeEffects(), owner: .shared))
        #expect(pauseRequest.operation == .pause)
        let paused = state.acknowledge(
            owner: .shared, request: pauseRequest,
            snapshot: .init(ready: true, time: 7, duration: 24), at: 5)
        #expect(paused && !state.sharedSnapshot.playing)
        let fullSeek = state.seekShared(fraction: 0.5, at: 6)
        #expect(fullSeek)
        let seekEffects = state.takeEffects()
        #expect(request(seekEffects, owner: .shared)?.operation == .seek(12))
    }
    @Test func independentVoiceSpeedDoesNotMutateSharedTrackAndDrawIsStable() throws {
        var state = UILibraryCompactAudioState(source: "fixture.wav")
        _ = state.measure(width: 240, viewportWidth: 280, at: 0, coarse: true)
        let body = Rect(0, 0, 240, state.height)
        state.prepare(
            in: body, viewport: Rect(0, 0, 280, 600), at: 0, reducedMotion: true, coarse: true)
        let effects = state.takeEffects(),
            voiceLoad = try #require(request(effects, owner: .voice)),
            sharedLoad = try #require(request(effects, owner: .shared))
        let voiceReady = state.acknowledge(
            owner: .voice, request: voiceLoad, snapshot: .init(ready: true, duration: 24), at: 1)
        let sharedReady = state.acknowledge(
            owner: .shared, request: sharedLoad, snapshot: .init(ready: true, duration: 24), at: 1)
        #expect(voiceReady && sharedReady)
        let copy = state, speed = state.activate(state.controlID(.voice, "speed"), at: 2)
        #expect(speed)
        let rate = try #require(request(state.takeEffects(), owner: .voice))
        #expect(rate.operation == .rate(1.5))
        let changed = state.acknowledge(
            owner: .voice, request: rate, snapshot: .init(ready: true, duration: 24, rate: 1.5),
            at: 3)
        #expect(changed && state.sharedSnapshot.rate == 1 && copy.voice.track.snapshot.rate == 1)
        var a = DisplayList(width: 280, height: 600), b = DisplayList(width: 280, height: 600)
        state.draw(in: body, into: &a)
        state.draw(in: body, into: &b)
        #expect(try canonicalTestJSON(a) == canonicalTestJSON(b))
        #expect(a.hits.count == 5 && a.hits.filter { $0.slider != nil }.count == 2)
        #expect(state.voice.layout?.bounds.width == 240 && state.voice.layout?.seek.height == 32)
    }
}
