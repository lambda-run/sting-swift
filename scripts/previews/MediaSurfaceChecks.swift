import StingAppKit
import AppKit
import AVKit
import MetalKit
import ImageIO
import UniformTypeIdentifiers
import StingProtocol
import StingProviders
import StingRuntime
import StingRender
import OneShotUICatalogSupport

private actor MediaReadGate {
    private var calls: [(Int, MediaControlTarget)] = []
    private var gates: [Int: CheckedContinuation<MediaPreview?, Never>] = [:]
    func read(_ source: String, _ kind: MediaPreviewKind) async -> MediaPreview? {
        let id = calls.count + 1
        calls.append((id, .init(source, kind)))
        return await withCheckedContinuation { gates[id] = $0 }
    }
    func requests() -> [(Int, MediaControlTarget)] { calls }
    func release(_ id: Int, _ value: MediaPreview?) {
        gates.removeValue(forKey: id)?.resume(returning: value)
    }
}
@MainActor private final class MediaFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor enum MediaSurfaceChecks {
    private static func wait(_ condition: () -> Bool) async throws {
        try await NativeCheckSupport.wait(
            condition, failure: WorkspaceError.invalid("Media fixture did not reach the expected state"))
    }
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-media-" + UUID().uuidString)
        let domain = "run.lambda.sting.media." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let original = URL(fileURLWithPath: UILibrary.exampleAudio),
            movie = URL(fileURLWithPath: UILibrary.exampleVideo)
        let audio = directory.appendingPathComponent("recording.wav"),
            bad = directory.appendingPathComponent("damaged.wav")
        // Keep real playback silent while checking the production audio engine.
        var silence = try Data(contentsOf: original)
        precondition(String(decoding: silence[8..<12], as: UTF8.self) == "WAVE")
        silence.replaceSubrange(
            44..<silence.count, with: Data(repeating: 0, count: silence.count - 44))
        try silence.write(to: audio)
        try Data("damaged audio".utf8).write(to: bad)
        guard let waveform = await MediaPreviewLoader.load(source: audio.path, kind: .audio),
            let poster = await MediaPreviewLoader.load(source: movie.path, kind: .video),
            let posterPath = poster.posterPath
        else { throw WorkspaceError.invalid("Media fixtures could not be decoded") }
        let safePoster = directory.appendingPathComponent("poster.jpg")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: posterPath), to: safePoster)
        try? FileManager.default.removeItem(atPath: posterPath)
        let videoPreview = MediaPreview(
            posterPath: safePoster.path, duration: poster.duration, aspectRatio: poster.aspectRatio)
        precondition(
            waveform.waveform.count == 96 && waveform.duration > 5.9 && videoPreview.duration > 1)
        let nodes = [
            ResourceNode(id: "root", title: "Media workspace", content: .workspace),
            ResourceNode(
                id: "audio", parentID: "root", title: "Recording",
                content: .artifact(path: audio.path)),
            ResourceNode(
                id: "bad", parentID: "root", title: "Damaged recording",
                content: .artifact(path: bad.path)),
            ResourceNode(
                id: "video", parentID: "root", title: "Video preview",
                content: .artifact(path: movie.path)),
        ]
        let file = directory.appendingPathComponent("workspace.json")
        try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: nodes)).write(to: file)
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let engine = try WorkspaceEngine(
            file: file, projectsHome: directory,
            browsing: .init(includedDirectories: [], projectSearchDirectories: []))
        let store = WorkspaceStore(
            engine: engine, workingDirectory: directory.path, settings: settings,
            dataDirectory: directory,
            chatGPT: ChatGPTAccount(restoreCredentials: false), notificationDefaults: defaults)
        try await wait { store.receivedFirstSnapshot }
        store.selectedID = "audio"
        store.showSidebar = false
        store.showInspector = false
        var main = Pane(id: "main")
        main.open("audio")
        var upper = Pane(id: "upper")
        upper.open("video")
        var lower = Pane(id: "lower")
        lower.open("bad")
        let view = try MetalWorkspaceView(
            store: store,
            initialPanes: .split(
                .horizontal, 0.5, .leaf(main), .split(.vertical, 0.6, .leaf(upper), .leaf(lower))))
        let window = MediaFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 800), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 1100, height: 800)
        defer { window.close() }
        func frame() -> DisplayList {
            view.draw()
            return view.displayList
        }
        func retry(_ path: String) -> HitRegion? {
            frame().hits.first {
                $0.action == .mediaRetry && MediaControlTarget.decode($0.value)?.source == path
            }
        }
        func button() -> HitRegion? {
            frame().hits.first { $0.action == .audioPlayback && $0.value == "audio" }
        }
        func seek() -> HitRegion? {
            frame().hits.first { $0.action == .seekAudio && $0.value.hasSuffix("\n" + audio.path) }
        }
        func fraction() -> Double { Double(seek()!.value.split(separator: "\n", maxSplits: 1)[0])! }
        func press(_ hit: HitRegion) async throws {
            _ = frame()
            let elements = (view.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }
            precondition(
                elements.first { $0.accessibilityLabel() == hit.accessibility.label }!
                    .accessibilityPerformPress())
            try await Task.sleep(for: .milliseconds(30))
            _ = frame()
        }
        func key(_ code: UInt16, _ chars: String) {
            view.keyDown(
                with: NativeCheckSupport.key(code, windowNumber: window.windowNumber, characters: chars,
                ignoringModifiers: chars))
            _ = frame()
        }
        try await wait {
            button() != nil && retry(bad.path) != nil
                && frame().hits.contains { $0.action == .playVideo }
        }
        try PreviewSurfaces.export(
            frame(), from: view, name: "media-states-light", theme: .light, device: device,
            output: output)
        try PreviewSurfaces.export(
            frame(), from: view, name: "media-states-sting", theme: .sting, device: device,
            output: output)
        let initialSlider = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityRole() == .slider }!
        try await press(button()!)
        try await wait { button()?.accessibility.label?.hasPrefix("Pause audio") == true }
        try await Task.sleep(for: .milliseconds(200))
        _ = frame()
        precondition(fraction() > 0)
        let movingSlider = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityRole() == .slider }!
        precondition(
            initialSlider === movingSlider,
            "Playback updates must preserve the native slider object and VoiceOver focus")
        try await press(button()!)
        let paused = fraction()
        try await Task.sleep(for: .milliseconds(150))
        precondition(abs(fraction() - paused) < 0.001, "Pause must retain the playback position")
        let focus = frame().hits.first { $0.action == .focusPane && $0.value == "main" }!
        try await press(focus)
        key(48, "\t")
        key(49, " ")
        try await wait { button()?.accessibility.label?.hasPrefix("Pause audio") == true }
        key(49, " ")
        precondition(button()?.accessibility.label?.hasPrefix("Play audio") == true)
        key(48, "\t")
        key(119, "\u{f72b}")
        precondition(fraction() > 0.99, "End must seek to the end of the focused audio slider")
        key(115, "\u{f729}")
        key(124, "\u{f703}")
        precondition(abs(fraction() - 0.05) < 0.01)
        let slider = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityRole() == .slider }!
        precondition(slider.accessibilityLabel()?.contains("recording.wav") == true)
        precondition(slider.accessibilityPerformIncrement())
        try await Task.sleep(for: .milliseconds(30))
        _ = frame()
        precondition(abs(fraction() - 0.1) < 0.01)
        try silence.write(to: bad)
        try await press(retry(bad.path)!)
        try await wait {
            frame().hits.contains { $0.action == .audioPlayback && $0.value == "bad" }
        }
        precondition(store.error == nil)
        try PreviewSurfaces.export(
            frame(), from: view, name: "media-recovered-light", theme: .light, device: device,
            output: output)
        window.setContentSize(NSSize(width: 520, height: 440))
        view.frame.size = NSSize(width: 520, height: 440)
        for _ in 0..<30 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        try PreviewSurfaces.export(
            frame(), from: view, name: "media-narrow-light", theme: .light, device: device,
            output: output)
        let detached = try ResourceWindowController(store: store, id: "audio")
        defer { detached.close() }
        try await wait {
            PreviewSurfaces.frame(detached).hits.contains { $0.action == .audioPlayback }
        }
        try PreviewSurfaces.export(
            detached, name: "media-detached-light", theme: .light, device: device, output: output)
        try await playbackChecks(
            audio: audio, movie: movie, preview: waveform, videoPreview: videoPreview,
            directory: directory)
        try await ownershipChecks(source: audio.path, preview: waveform, video: videoPreview)
        try motionExport(audio: original.path, video: videoPreview, device: device, output: output)
        await settings.flush()
        await engine.shutdown()
        print(
            "Media native checks passed: decoded waveforms/posters, real pause/resume/seek, keyboard and accessibility, repaired files, clipped pointer seeking, visible errors, video ownership, window closure and typed stale-read rejection"
        )
    }
    private static func playbackChecks(
        audio: URL, movie: URL, preview: MediaPreview, videoPreview: MediaPreview, directory: URL
    ) async throws {
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let window = MediaFixtureWindow(
            contentRect: parent.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = parent
        defer { window.close() }
        let actions = ChatContentActions(
            previews: [audio.path: preview, movie.path: videoPreview], audioVolume: 0)
        func audioFrame(_ clipped: Bool = false) -> DisplayList {
            var list = DisplayList(width: 500, height: 400)
            if clipped { list.commands.append(.clip(Rect(140, 20, 220, 52))) }
            list.commands.append(.mediaPreview(Rect(20, 20, 460, 64), audio.path, .audio))
            if clipped { list.commands.append(.unclip) }
            actions.update(&list, in: parent)
            return list
        }
        var list = audioFrame(true)
        let seek = list.hits.first { $0.action == .seekAudio }!
        precondition(
            actions.perform(seek, in: parent, frame: list, at: CGPoint(x: 141, y: seek.rect.y + 8)))
        let full = UIAudioLayout(in: Rect(20, 20, 460, 64)).waveform
        let expected = (141 - full.x) / full.width * preview.duration
        precondition(
            abs(actions.audioPosition!.time - expected) < 0.08 && !actions.audioPosition!.playing,
            "Clipped seeking must use the full waveform's coordinates without starting playback")
        list = audioFrame()
        let play = list.hits.first { $0.action == .playAudio }!
        actions.perform(play, in: parent, frame: list)
        try await wait { actions.audioPosition?.playing == true }
        try await Task.sleep(for: .milliseconds(100))
        actions.perform(play, in: parent, frame: audioFrame())
        let position = actions.audioPosition!.time
        try await Task.sleep(for: .milliseconds(120))
        precondition(abs(actions.audioPosition!.time - position) < 0.01)
        // A file that breaks after waveform preparation must show a recovery
        // state when playback itself fails, instead of only beeping.
        let broken = directory.appendingPathComponent("changed.wav")
        try Data("broken after decoding".utf8).write(to: broken)
        let failing = ChatContentActions(previews: [broken.path: preview], audioVolume: 0)
        func brokenFrame() -> DisplayList {
            var frame = DisplayList(width: 500, height: 400)
            frame.commands = [.mediaPreview(Rect(20, 20, 460, 64), broken.path, .audio)]
            failing.update(&frame, in: parent)
            return frame
        }
        let bad = brokenFrame()
        failing.perform(bad.hits.first { $0.action == .playAudio }!, in: parent, frame: bad)
        precondition(brokenFrame().hits.contains { $0.action == .mediaRetry })
        precondition(!brokenFrame().hits.contains { $0.action == .playAudio })
        failing.close()
        func videoFrame() -> DisplayList {
            var frame = DisplayList(width: 500, height: 400)
            MediaContent(source: movie.path)!.draw(
                in: Rect(0, 110, 500, 270), viewport: Rect(0, 0, 500, 400), id: "clip", into: &frame
            )
            actions.update(&frame, in: parent)
            return frame
        }
        var video = videoFrame()
        let hit = video.hits.first { $0.action == .playVideo }!
        actions.perform(hit, in: parent, frame: video)
        let host = parent.subviews.first!, view = host.subviews.first as! AVPlayerView,
            player = view.player!
        try await wait { player.currentItem?.status == .readyToPlay }
        precondition(view.controlsStyle == .inline)
        actions.perform(hit, in: parent, frame: videoFrame())
        precondition(
            view.player === player && player.rate == 0,
            "Space/toggle must pause the same video, preserving ownership")
        actions.perform(hit, in: parent, frame: videoFrame())
        video = videoFrame()
        video.inlineMedia = [
            .init(
                id: "clip", source: movie.path, rect: Rect(10, -40, 400, 240),
                viewport: Rect(0, 0, 500, 100), kind: .video)
        ]
        actions.update(&video, in: parent)
        precondition(
            host.frame == NSRect(x: 10, y: 0, width: 400, height: 100) && view.frame.minY == -40)
        precondition(actions.dismissVideo() && parent.subviews.isEmpty && player.rate == 0)
        let shared = ChatContentActions(
            audioVolume: 0, loader: { _, kind in kind == .audio ? preview : videoPreview })
        func sharedFrame() -> DisplayList {
            var frame = DisplayList(width: 500, height: 400)
            MediaContent(source: movie.path, kind: .audio)!.draw(
                in: Rect(0, 0, 500, 108), viewport: Rect(0, 0, 500, 400), into: &frame)
            MediaContent(source: movie.path, kind: .video)!.draw(
                in: Rect(0, 130, 500, 250), viewport: Rect(0, 0, 500, 400), into: &frame)
            shared.update(&frame, in: parent)
            return frame
        }
        try await wait {
            sharedFrame().hits.contains { $0.action == .playVideo }
                && sharedFrame().hits.contains { $0.action == .seekAudio }
        }
        let sharedList = sharedFrame(),
            videoRegion = sharedList.inlineMedia!.first { $0.kind == .video }!
        shared.perform(
            sharedList.hits.first { $0.action == .playVideo }!, in: parent, frame: sharedList)
        let sharedHost = parent.subviews.first!
        precondition(
            sharedHost.frame
                == NSRect(
                    x: videoRegion.rect.x, y: videoRegion.rect.y, width: videoRegion.rect.width,
                    height: videoRegion.rect.height),
            "A shared source ID must not position video over its audio row")
        shared.close()
        let corruptMovie = directory.appendingPathComponent("changed.mp4")
        try Data("invalid video after poster preparation".utf8).write(to: corruptMovie)
        let videoFailure = ChatContentActions(
            previews: [corruptMovie.path: videoPreview], audioVolume: 0)
        func failedVideoFrame() -> DisplayList {
            var frame = DisplayList(width: 500, height: 400)
            MediaContent(source: corruptMovie.path)!.draw(
                in: Rect(0, 110, 500, 270), viewport: Rect(0, 0, 500, 400), id: "failed",
                into: &frame)
            videoFailure.update(&frame, in: parent)
            return frame
        }
        let corrupt = failedVideoFrame()
        videoFailure.perform(
            corrupt.hits.first { $0.action == .playVideo }!, in: parent, frame: corrupt)
        try await wait {
            failedVideoFrame().hits.contains { $0.action == .mediaRetry } && parent.subviews.isEmpty
        }
        precondition(
            !failedVideoFrame().hits.contains { $0.action == .playVideo },
            "A real AVPlayer failure must become an actionable pane state")
        videoFailure.close()
        list = audioFrame()
        actions.perform(list.hits.first { $0.action == .playAudio }!, in: parent, frame: list)
        try await wait { actions.audioPosition?.playing == true }
        window.close()
        precondition(
            actions.audioPosition == nil, "Closing a real window must stop audio and its ticker")
        var callbacks = 0
        let playback = InlineAudioPlayback(volume: 0) { _ in callbacks += 1 }
        try playback.toggle(resourceID: "recording", url: audio)
        try playback.seek(resourceID: "recording", url: audio, fraction: 1)
        try playback.toggle(resourceID: "recording", url: audio)
        try playback.toggle(resourceID: "recording", url: audio)
        precondition(
            playback.isPlaying && playback.currentTime < 0.2,
            "Resuming at the end must replay from the start")
        playback.stop()
        let stopped = callbacks
        try await Task.sleep(for: .milliseconds(120))
        precondition(callbacks == stopped, "Stopped playback must not keep ticking")
    }
    private static func ownershipChecks(source: String, preview: MediaPreview, video: MediaPreview)
        async throws
    {
        let gate = MediaReadGate(), parent = NSView()
        let actions = ChatContentActions(
            audioVolume: 0, loader: { source, kind in await gate.read(source, kind) })
        func frame(_ visible: Bool = true) -> DisplayList {
            var list = DisplayList(width: 500, height: 400)
            list.commands = [
                .clip(Rect(0, visible ? 0 : 390, 500, visible ? 400 : 10)),
                .mediaPreview(Rect(20, 20, 460, 64), source, .audio),
                .mediaPreview(Rect(20, 110, 320, 180), source, .video), .unclip,
            ]
            list.hits = [
                HitRegion(Rect(20, 20, 36, 36), .playAudio, source),
                HitRegion(Rect(20, 110, 300, 100), .playVideo, source),
            ]
            actions.update(&list, in: parent)
            return list
        }
        func requests(_ count: Int) async throws -> [(Int, MediaControlTarget)] {
            for _ in 0..<200 {
                let current = await gate.requests()
                if current.count >= count { return current }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw WorkspaceError.invalid("Media request gate did not start")
        }
        precondition(
            frame(false).hits.isEmpty, "A clipped media marker must remove its raw playback targets"
        )
        try await Task.sleep(for: .milliseconds(20))
        let offscreen = await gate.requests()
        precondition(offscreen.isEmpty)
        _ = frame()
        let started = try await requests(2)
        precondition(
            Set(started.map { $0.1.encoded }).count == 2,
            "The same source needs separate audio and video cache identities")
        let firstAudio = started.first { $0.1.kind == .audio }!.0,
            firstVideo = started.first { $0.1.kind == .video }!.0
        actions.perform(
            HitRegion(Rect(0, 0, 1, 1), .mediaRetry, MediaControlTarget(source, .audio).encoded),
            in: parent, frame: frame())
        let retried = try await requests(3), newAudio = retried.last!.0
        await gate.release(firstAudio, nil)
        await gate.release(firstVideo, video)
        await gate.release(newAudio, preview)
        try await wait {
            frame().hits.contains { $0.action == .seekAudio }
                && frame().hits.contains { $0.action == .playVideo }
        }
        precondition(
            !frame().hits.contains {
                $0.action == .feedbackStatus && $0.value.contains("could not")
            })
        actions.perform(
            HitRegion(Rect(0, 0, 1, 1), .mediaRetry, MediaControlTarget(source, .audio).encoded),
            in: parent, frame: frame())
        let pending = try await requests(4)
        actions.close()
        await gate.release(pending.last!.0, preview)
        try await Task.sleep(for: .milliseconds(20))
        precondition(actions.audioPosition == nil)
        actions.reopen()
        _ = frame()
        let reopened = try await requests(6)
        for (id, target) in reopened.suffix(2) {
            await gate.release(id, target.kind == .audio ? nil : video)
        }
        try await wait {
            frame().hits.contains {
                $0.action == .mediaRetry && MediaControlTarget.decode($0.value)?.kind == .audio
            }
        }
        let count = (await gate.requests()).count
        for _ in 0..<20 { _ = frame() }
        let after = (await gate.requests()).count
        precondition(after == count, "Failures must wait for explicit retry")
        actions.close()
    }
    private static func motionExport(
        audio: String, video: MediaPreview, device: MTLDevice, output: URL
    ) throws {
        let preview = MediaPreviewLoader.audio(source: audio)!
        let path = output.appendingPathComponent("native-media-controls.gif")
        let gif = CGImageDestinationCreateWithURL(
            path as CFURL, UTType.gif.identifier as CFString, 96, nil)!
        CGImageDestinationSetProperties(
            gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        var appearance = Appearance()
        appearance.selectTheme(.light)
        let renderer = try MetalBackend(device: device, appearance: appearance)
        var motion = ControlMotion(), elapsed = 0.0, intermediate = 0
        for index in 0..<96 {
            let time = Double(index) / 24,
                playing = (index >= 18 && index < 26) || (index >= 32 && index < 66)
            if playing { elapsed += 1.0 / 24 }
            motion.beginFrame(at: time)
            let target = playing ? 1.0 : 0,
                progress = motion.value(target, for: "audio", style: .press)
            let scale = UIMediaPreview.playIconProgress(progress)
            if scale < 0.995 { intermediate += 1 }
            var list = DisplayList(width: 640, height: 360)
            list.fill(Rect(0, 0, 640, 360), .panel)
            list.text("Native media controls", 24, 18, 592, size: 16)
            UIMediaPreview.draw(
                kind: .audio, source: audio,
                preview: index < 6 ? nil : (index < 12 ? .init(unavailable: true) : preview),
                position: .init(
                    source: audio, time: elapsed, duration: preview.duration, playing: playing),
                in: Rect(24, 72, 592, 64), at: time, iconProgress: scale, into: &list)
            UIMediaPreview.draw(
                kind: .video, source: UILibrary.exampleVideo, preview: video, videoID: "clip",
                in: Rect(24, 166, 280, 168), into: &list)
            list.text("Pause keeps your place.", 330, 200, 286, size: 14)
            list.text(
                "Native controls handle video playback.", 330, 236, 286, size: 11, ink: .muted)
            motion.endFrame()
            renderer.frame = list
            CGImageDestinationAddImage(
                gif, try renderer.image(size: CGSize(width: 640, height: 360), scale: 1),
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 24]]
                    as CFDictionary)
        }
        precondition(intermediate > 5 && !motion.isAnimating)
        precondition(CGImageDestinationFinalize(gif))
        print(path.path)
    }
}
