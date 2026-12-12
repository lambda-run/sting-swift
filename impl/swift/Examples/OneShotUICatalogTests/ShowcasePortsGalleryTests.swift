import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct ShowcasePortsGalleryTests {
    private func prepare(
        _ state: inout UILibraryState, index: Int, width: Double = 1280, at time: Double = 0,
        reduced: Bool = true
    ) -> Double {
        let height = 1800.0,
            viewport = Rect(0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8),
            full = UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40,
            column =
                (UILibrary.contentWidth(width) - UILibrary.inset * 2 - Double(
                    UILibrary.columns(width: width) - 1) * UILibrary.cardGap)
                / Double(UILibrary.columns(width: width)) - 40
        state.showcasePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport,
                at: time))
        let scroll = UILibrary.withComponentHeights(state: state) {
            UILibrary.navigationScrollTarget(index, width: width, height: height)
        }
        state.showcasePorts.prepare(
            .init(
                bodies: UILibrary.withComponentHeights(state: state) {
                    UILibrary.showcasePortBodies(width: width, scroll: scroll)
                },
                viewport: viewport,
                at: time,
                reducedMotion: reduced))
        return scroll
    }
    @Test func allCardsAreUniqueAndFollowTheirReferenceNeighbours() throws {
        #expect(
            Array(UILibrary.componentTitles[156...158]) == [
                "Terminal", "Model comparison", "Compact audio",
            ])
        for (section, before, target, after) in [
            ("code", 21, 156, 154), ("ai", 103, 157, 153), ("media", 16, 158, 147),
        ] {
            let items = try #require(UILibrary.navigationGroups.first { $0.id == section }).items
                .map(\.target)
            let i = try #require(items.firstIndex(of: target))
            #expect(items[i - 1] == before && items[i + 1] == after)
        }
        for width in [390.0, 768, 1280] {
            var state = UILibraryState()
            _ = prepare(&state, index: 157, width: width)
            UILibrary.withComponentHeights(state: state) {
                for index in 156...158 {
                    #expect(
                        UILibrary.card(index, width: width).height
                            == state.showcasePorts.heights[index])
                }
                #expect(
                    UILibrary.card(157, width: width).width == UILibrary.contentWidth(width)
                        - UILibrary.inset * 2)
            }
        }
    }
    @Test func copiedCatalogOwnersKeepRunAndSharedPlaybackRequestsIndependent() throws {
        var original = UILibraryState()
        _ = prepare(&original, index: 157)
        var copied = original
        let ran = copied.showcasePorts.activate("ai.comparison.run", at: 1)
        let played = copied.showcasePorts.audio.toggleShared(at: 1)
        #expect(ran && played)
        #expect(
            copied.showcasePorts.comparison.model.generation
                > original.showcasePorts.comparison.model.generation)
        let effects = copied.showcasePorts.audio.takeEffects()
        #expect(
            effects.contains {
                if case .request(.shared, let request) = $0, request.operation == .play {
                    return true
                }
                return false
            })
        #expect(original.showcasePorts.audio.sharedSnapshot.playing == false)
        let untouched = original.showcasePorts.audio.takeEffects()
        #expect(
            !untouched.contains {
                if case .request(.shared, let request) = $0, request.operation == .play {
                    return true
                }
                return false
            })
        // Bound the outer value after the actual worker-stack regression in batch20.
        #expect(MemoryLayout<UILibraryState>.size <= 28 * 1024)
    }
    @Test func fullPlayerUsesTheSameAcknowledgedTrackAndBypassesAttachmentOwnership() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 158)
        _ = state.showcasePorts.audio.takeEffects()
        let started = state.showcasePorts.audio.toggleShared(at: 1)
        #expect(started)
        let trackEffects = state.showcasePorts.audio.takeEffects()
        let request = try #require(
            trackEffects.compactMap { effect -> UIAudioTrack.Request? in
                if case .request(.shared, let request) = effect { return request }
                return nil
            }.last)
        let acknowledged = state.showcasePorts.audio.acknowledge(
            owner: .shared, request: request,
            snapshot: .init(ready: true, playing: true, time: 9, duration: 24), at: 2)
        #expect(acknowledged)
        var list = DisplayList(width: 500, height: 200)
        UILibrary.sharedAudioPreview(
            state.showcasePorts.audio, in: Rect(0, 0, 400, 108), focused: nil, into: &list)
        let play = try #require(list.hits.first { $0.value == UILibrary.sharedAudioPlayID })
        #expect(play.action == .choose && play.accessibility.label == "Pause Night Drive")
        let seek = try #require(list.hits.first { $0.keyboardID == UILibrary.sharedAudioSeekID })
        #expect(seek.slider?.value == 9 && seek.slider?.maximum == 24 && seek.slider?.step == 2)
        #expect(
            !list.commands.contains {
                if case .mediaPreview = $0 { return true }
                return false
            })
        #expect(
            !list.hits.contains { [.playAudio, .seekAudio, .audioPlayback].contains($0.action) })
    }
    @Test func actualCatalogDrawingRetainsNewControlsWithoutNativeProviderAcknowledgment() {
        for index in 156...158 {
            var state = UILibraryState()
            let scroll = prepare(&state, index: index, width: 390)
            var p = UILibraryPresentation()
            p.reduceMotion = true
            let frame = UILibrary.withComponentHeights(state: state) {
                UILibrary.draw(
                    state: state, width: 390, height: 1800, scroll: scroll, presentation: p)
            }
            let prefixes = [156: "code.terminal.", 157: "ai.comparison.", 158: "media.compact."]
            #expect(frame.hits.contains { $0.value.hasPrefix(prefixes[index]!) })
            #expect(
                !state.showcasePorts.audio.sharedSnapshot.ready
                    && !state.showcasePorts.audio.sharedSnapshot.playing)
        }
    }
    @Test func unmountCancelsAllSourceWorkAndRejectsStaleParentInput() {
        var state = UILibraryState()
        _ = prepare(&state, index: 157, reduced: false)
        state.showcasePorts.unmount(at: 1)
        #expect(!state.showcasePorts.isAnimating && state.showcasePorts.nextDeadline == nil)
        let action = state.showcasePorts.activate("ai.comparison.run", at: 2)
        #expect(!action)
    }
    @Test func accessibilitySeekAndFullReloadUseThePortableSharedOwner() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 158)
        _ = state.showcasePorts.audio.takeEffects()
        var seek = HitRegion(Rect(0, 0, 100, 30), .choose, "11")
        seek.keyboardID = "media.compact.voice.seek"
        seek.slider = UISliderValue(11, range: 0...24, step: 2)
        let changed = state.showcasePorts.activate(seek, at: 1)
        #expect(changed)
        let seeking = state.showcasePorts.audio.takeEffects()
        #expect(
            seeking.contains {
                if case .request(.voice, let request) = $0, request.operation == .seek(11) {
                    return true
                }
                return false
            })
        let generation = state.showcasePorts.audio.mini.track.generation
        let reloaded = state.showcasePorts.activate(
            HitRegion(Rect(0, 0, 32, 32), .choose, UILibrary.sharedAudioRetryID), at: 2)
        #expect(reloaded)
        let reload = state.showcasePorts.audio.takeEffects().compactMap {
            effect -> UIAudioTrack.Request? in
            if case .request(.shared, let request) = effect { return request }
            return nil
        }
        #expect(reload.map(\.operation) == [.release, .load])
        #expect(
            state.showcasePorts.audio.mini.track.generation > generation
                && !state.showcasePorts.audio.sharedSnapshot.playing)
    }
    @Test func translatedFullPlayerIDsKeepAllThreeNativeFocusRings() throws {
        let state = UILibraryCompactAudioState(source: UILibrary.exampleAudio)
        var ordinary = DisplayList(width: 400, height: 120)
        UILibrary.sharedAudioPreview(state, in: Rect(0, 0, 400, 108), focused: nil, into: &ordinary)
        for id in [
            UILibrary.sharedAudioPlayID, UILibrary.sharedAudioSeekID, UILibrary.sharedAudioRetryID,
        ] {
            var focused = DisplayList(width: 400, height: 120)
            UILibrary.sharedAudioPreview(
                state, in: Rect(0, 0, 400, 108), focused: id, into: &focused)
            let target = try #require(ordinary.hits.first { $0.keyboardID == id })
            #expect(
                focused.commands.contains {
                    if case .roundedStroke(let rect, _, 2, let ink) = $0 {
                        return ink == .accent && rect == target.rect.inset(-3)
                    }
                    return false
                })
        }
    }
}
