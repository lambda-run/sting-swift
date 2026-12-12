import Foundation
import Testing
import StingProtocol
import StingRender

struct MediaPreviewComponentTests {
    private let source = "/tmp/voice.wav"
    @Test(arguments: [180.0, 320, 600])
    func audioControlsHaveStableLogicalBoundsAndCorrectPlaybackState(width: Double) throws {
        let rect = Rect(17.5, 31.25, width, 52),
            preview = MediaPreview(waveform: [0.1, 0.8, 0.3, 1], duration: 8)
        func draw(_ playing: Bool, _ progress: Double) -> DisplayList {
            var list = DisplayList(width: 700, height: 150)
            UIMediaPreview.draw(
                kind: .audio, source: source, preview: preview,
                position: .init(source: source, time: 4, duration: 8, playing: playing),
                resourceID: "recording", in: rect, iconProgress: progress, into: &list)
            return list
        }
        let paused = draw(false, 1), playing = draw(true, 0.8)
        #expect(paused.hits.map(\.rect) == playing.hits.map(\.rect))
        #expect(paused.hits.first { $0.action == .audioPlayback }?.value == "recording")
        #expect(
            playing.hits.first { $0.action == .audioPlayback }?.accessibility.label
                == "Pause audio, voice.wav")
        #expect(playing.hits.first { $0.action == .seekAudio }?.value == "0.5\n" + source)
        #expect(
            playing.commands.contains {
                if case .text(_, "0:04 / 0:08", _, _, _) = $0 { return true }
                return false
            })
        for hit in playing.hits { #expect(rect.contains(hit.rect)) }
    }
    @Test func compactLoadingAndFailureHaveNoStrayPlaybackActions() {
        let rect = Rect(10, 20, 300, 52)
        var list = DisplayList(width: 400, height: 200)
        UIMediaPreview.draw(
            kind: .audio, source: source, preview: nil, in: rect, at: 0.5, reduceMotion: true,
            into: &list)
        #expect(!list.hits.contains { $0.action == .playAudio || $0.action == .seekAudio })
        #expect(
            list.commands.contains {
                if case .rotatedIcon(_, .spinner, _, 0) = $0 { return true }
                return false
            })
        list = DisplayList(width: 400, height: 200)
        UIMediaPreview.draw(
            kind: .audio, source: source,
            preview: .init(unavailable: true, error: "The recording is unavailable."), in: rect,
            into: &list)
        #expect(
            list.hits.contains {
                $0.action == .feedbackStatus && $0.value.contains("recording is unavailable")
            })
        #expect(list.hits.contains { $0.action == .mediaRetry })
        for hit in list.hits { #expect(rect.contains(hit.rect)) }
    }
    @Test func mediaTargetsPreserveTypeAndUnusualSourceNames() throws {
        let path = "/tmp/a\nb \"quoted\".mp4"
        let audio = MediaControlTarget(path, .audio), video = MediaControlTarget(path, .video)
        #expect(UIMediaPreview.playIconProgress(0) == 1 && UIMediaPreview.playIconProgress(1) == 1)
        #expect(
            UIMediaPreview.playIconProgress(0.5) > 0.7 && UIMediaPreview.playIconProgress(0.5) < 0.9
        )
        #expect(audio.encoded != video.encoded)
        #expect(audio.encoded == MediaControlTarget(path, .audio).encoded)
        #expect(MediaControlTarget.decode(audio.encoded) == audio)
    }
    @Test func videoStateUsesNativePlayOwnershipAndExplicitReload() {
        var list = DisplayList(width: 400, height: 300)
        let rect = Rect(10, 20, 300, 180)
        UIMediaPreview.draw(
            kind: .video, source: "/tmp/video.mp4",
            preview: .init(posterPath: "poster.jpg", duration: 125, aspectRatio: 16.0 / 9),
            videoID: "clip-7", in: rect, into: &list)
        #expect(list.hits.first { $0.action == .playVideo }?.value == "clip-7")
        #expect(list.hits.contains { $0.action == .mediaRetry })
        #expect(
            list.commands.contains {
                if case .centerText(_, "2:05", _, _, _) = $0 { return true }
                return false
            })
        let image = list.commands.compactMap { command -> Rect? in
            if case .image(let rect, "poster.jpg") = command { return rect }
            return nil
        }.first!
        #expect(image.y > rect.y)
        for hit in list.hits { #expect(image.contains(hit.rect)) }
        for aspect in [100.0, 0.01] {
            list = DisplayList(width: 400, height: 300)
            UIMediaPreview.draw(
                kind: .video, source: "/tmp/video.mp4",
                preview: .init(posterPath: "poster.jpg", aspectRatio: aspect), in: rect, into: &list
            )
            #expect(
                list.hits.contains {
                    $0.action == .playVideo && $0.rect.width >= 28 && $0.rect.height >= 28
                })
            for hit in list.hits { #expect(rect.contains(hit.rect)) }
        }
    }
    @Test func missingMediaRetainsRecoverySpaceAndSourceMetadata() throws {
        for kind in [MediaContent.Kind.audio, .video] {
            let path =
                "/tmp/sting-missing-" + UUID().uuidString + (kind == .audio ? ".wav" : ".mp4")
            let media = try #require(MediaContent(source: path, available: false))
            #expect(!media.available && media.height(width: 400) > 100)
            var list = DisplayList(width: 400, height: 400)
            media.draw(
                in: Rect(0, 0, 400, media.height(width: 400)), viewport: Rect(0, 0, 400, 400),
                id: "slot", audioResourceID: kind == .audio ? "recording" : nil, into: &list)
            #expect(list.inlineMedia?.first?.kind == (kind == .audio ? .audio : .video))
            #expect(list.inlineMedia?.first?.source == path)
            if kind == .audio { #expect(list.inlineMedia?.first?.resourceID == "recording") }
            let node = ResourceNode(id: "media", title: "Media", content: .artifact(path: path))
            #expect(ResourceViewKind.preferred(for: node) == .markdown)
        }
    }
    @Test func timeAndWaveformHandleNonFiniteAndOversizedValues() {
        #expect(MediaPreview.time(.infinity) == "0:00")
        #expect(!MediaPreview.time(.greatestFiniteMagnitude).isEmpty)
        var list = DisplayList(width: 400, height: 100)
        AudioWaveform.draw(
            samples: [.nan, .infinity, -3, 2], progress: .nan, in: Rect(10, 10, 300, 28),
            source: source, into: &list)
        #expect(list.hits.first?.value == "0.0\n" + source)
        for command in list.commands {
            if case .rounded(let rect, _, _) = command {
                #expect(rect.height.isFinite && rect.height >= 2 && rect.height <= 28)
            }
        }
    }
    @Test func tinyMediaPanesExplainTheLimitWithoutHiddenPlaybackTargets() throws {
        let media = try #require(MediaContent(source: source, kind: .audio))
        var list = DisplayList(width: 300, height: 100)
        for height in [40.0, 56, 80, 93] {
            list = DisplayList(width: 300, height: 120)
            media.draw(in: Rect(10, 20, 200, height), viewport: Rect(0, 0, 300, 120), into: &list)
            #expect(list.hits.allSatisfy { $0.action == .feedbackStatus })
            #expect(
                !list.commands.contains {
                    if case .mediaPreview = $0 { return true }
                    return false
                })
        }
        for width in [40.0, 72, 99] {
            list = DisplayList(width: 300, height: 140)
            media.draw(in: Rect(10, 20, width, 108), viewport: Rect(0, 0, 300, 140), into: &list)
            #expect(list.hits.allSatisfy { $0.action == .feedbackStatus })
        }
        let node = ResourceNode(
            id: "bad", title: "Broken audio", content: .textFile(path: source, body: "damaged file")
        )
        list = DisplayList(width: 400, height: 300)
        RendererRegistry().draw(
            node, snapshot: .init(nodes: [node]), in: Rect(0, 0, 400, 300), scroll: 0, into: &list)
        #expect(
            list.commands.contains {
                if case .mediaPreview(_, _, .audio) = $0 { return true }
                return false
            })
    }

}
