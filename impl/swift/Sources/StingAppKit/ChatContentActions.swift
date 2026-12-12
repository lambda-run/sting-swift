import OneShotUIAppKit
import AppKit
import AVKit
import StingRender

@MainActor private final class VideoClipView: NSView {
    package override var isFlipped: Bool { true }
}

/// The GPU owns content geometry; a native AVPlayerView supplies playback and
/// seeking only after a click. Its clipped host follows the transcript viewport.
@MainActor package final class ChatContentActions: NSObject {
    private var player: AVPlayer?
    private var playerView: AVPlayerView?
    private var clipView: VideoClipView?
    private var activeVideo: String?
    private var windows: [NSWindow] = []
    private var copied: String?
    private var copyTask: Task<Void, Never>?
    private weak var audioParent: NSView?
    private var playingAudio: String?
    private var conversationQueue = ConversationPlaybackQueue()
    private var conversationSources: Set<String> = []
    private var previews: [String: MediaPreview]
    private var previewTasks: [String: Task<Void, Never>] = [:]
    package typealias PreviewLoader = @Sendable (String, MediaPreviewKind) async -> MediaPreview?
    private let previewLoader: PreviewLoader
    private let audioVolume: Float
    private let copyText: (String) -> Void
    private let openLink: (URL) -> Void
    private var generations: [String: String] = [:]
    private var failures: [String: String] = [:]
    private var visibleRegions: [MediaPreviewRegion] = []
    private var motion = ControlMotion()
    private var observedWindow: WindowCloseObservation?
    private weak var ownerWindow: NSWindow?
    private var closed = false
    private var itemObservation: NSKeyValueObservation?
    private var endObservation: NSObjectProtocol?
    private lazy var audio = InlineAudioPlayback(
        volume: audioVolume,
        failed: { [weak self] source, message in
            self?.failures[MediaControlTarget(source, .audio).encoded] = message
            self?.audioParent?.needsDisplay = true
        }
    ) { [weak self] id in
        self?.playingAudio = id
        self?.audioParent?.needsDisplay = true
    }
    private var responseAnimating = false
    package var isAnimating: Bool { motion.isAnimating || responseAnimating }
    package var audioPosition: MediaPlaybackPosition? {
        audio.currentResourceID.map {
            .init(
                source: $0, time: audio.currentTime, duration: audio.duration,
                playing: audio.isPlaying)
        }
    }
    package init(
        previews: [String: MediaPreview] = [:], audioVolume: Float = 1,
        loader: PreviewLoader? = nil, copyText: ((String) -> Void)? = nil,
        openLink: ((URL) -> Void)? = nil
    ) {
        self.openLink = openLink ?? { NSWorkspace.shared.open($0) }
        self.copyText =
            copyText ?? { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        self.previews = Dictionary(
            uniqueKeysWithValues: previews.map { source, value in
                let kind: MediaPreviewKind =
                    MediaContent(source: source)?.kind == .video || value.posterPath != nil
                    ? .video : .audio
                return (MediaControlTarget(source, kind).encoded, value)
            })
        self.audioVolume = audioVolume
        previewLoader =
            loader ?? { source, kind in
                let worker = Task.detached(priority: .utility) {
                    await MediaPreviewLoader.load(source: source, kind: kind)
                }
                return await withTaskCancellationHandler(
                    operation: { await worker.value }, onCancel: { worker.cancel() })
            }
        super.init()
    }
    package func reopen() { closed = false }
    package func close() {
        responseAnimating = false
        closed = true
        observedWindow = nil
        ownerWindow = nil
        stopVideo()
        conversationQueue.clear()
        conversationSources = []
        audio.stop()
        copyTask?.cancel()
        copied = nil
        for task in previewTasks.values { task.cancel() }
        previewTasks.removeAll()
        generations.removeAll()
        visibleRegions.removeAll()
        failures.removeAll()
        motion.reset()
        for preview in previews.values { Self.discard(preview) }
        previews.removeAll()
    }
    private static func discard(_ preview: MediaPreview?) {
        if let path = preview?.posterPath,
            URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
                == "StingMediaPreviews"
        {
            try? FileManager.default.removeItem(atPath: path)
        }
    }
    private func request(_ source: String, kind: MediaPreviewKind) {
        let key = MediaControlTarget(source, kind).encoded
        guard previews[key] == nil, previewTasks[key] == nil, source.hasPrefix("/"), !closed else {
            return
        }
        let generation = UUID().uuidString, loader = previewLoader
        generations[key] = generation
        previewTasks[key] = Task { [weak self] in
            let value = await loader(source, kind)
            guard !Task.isCancelled, let self, !self.closed, self.generations[key] == generation
            else {
                Self.discard(value)
                return
            }
            self.previews[key] =
                value
                ?? MediaPreview(
                    unavailable: true,
                    error: "This file could not be read. Check the file and try again.")
            self.previewTasks[key] = nil
            self.audioParent?.needsDisplay = true
        }
    }
    package func update(
        _ frame: inout DisplayList, in parent: NSView,
        at time: Double = ProcessInfo.processInfo.systemUptime,
        reduceMotion: Bool = false, focused: String? = nil, focusViewport: Rect? = nil,
        retainedAudioSource: String? = nil
    ) {
        guard !closed else { return }
        responseAnimating = ResponseStatusPainter.apply(
            to: &frame, at: time, reduceMotion: reduceMotion)
        audioParent = parent
        if let window = parent.window, window !== ownerWindow {
            ownerWindow = window
            observedWindow = WindowCloseObservation(window) { [weak self] in self?.close() }
        }
        let regions = MediaPreviewPainter.regions(in: frame), sources = Set(regions.map(\.source))
        let keys = Set(regions.map { MediaControlTarget($0.source, $0.kind).encoded })
        for (source, task) in previewTasks where !keys.contains(source) {
            task.cancel()
            previewTasks.removeValue(forKey: source)
            generations.removeValue(forKey: source)
        }
        if let source = audio.currentResourceID,
           !sources.contains(source), !conversationSources.contains(source), retainedAudioSource != source
        { audio.stop() }
        for region in regions { request(region.source, kind: region.kind) }
        visibleRegions = regions
        // Keep a small nearby cache; visible previews are never evicted.
        let unused = previews.keys.filter { !keys.contains($0) }.sorted()
        for source in unused.dropFirst(4) {
            Self.discard(previews.removeValue(forKey: source))
            generations.removeValue(forKey: source)
            failures.removeValue(forKey: source)
        }
        motion.beginFrame(at: time, reducedMotion: reduceMotion)
        var icons: [String: Double] = [:]
        for source in Set(
            regions.filter {
                $0.kind == .audio
                    && previews[MediaControlTarget($0.source, .audio).encoded]?.unavailable == false
            }.map(\.source))
        {
            let target = audio.currentResourceID == source && audio.isPlaying ? 1.0 : 0
            let progress = motion.value(target, for: source, style: .press)
            icons[source] = UIMediaPreview.playIconProgress(progress)
        }
        motion.endFrame()
        MediaPreviewPainter.apply(
            to: &frame, previews: [:], audio: audioPosition, failures: failures, at: time,
            reduceMotion: reduceMotion, focused: focused, focusViewport: focusViewport,
            typedPreviews: previews, iconProgress: icons)
        if let copied {
            let buttons = frame.hits.filter { $0.action == .copyText && $0.value == copied }.map(
                \.rect)
            for i in frame.commands.indices {
                if case .centerText(let rect, let text, let size, let ink, let mono) =
                    frame.commands[i], text.hasPrefix("Copy"),
                    buttons.contains(where: { $0.contains(rect) })
                {
                    frame.commands[i] = .centerText(rect, "Copied", size, ink, mono)
                }
            }
        }
        guard let activeVideo else { return }
        guard
            let region = frame.inlineMedia?.first(where: {
                $0.id == activeVideo && ($0.kind ?? .video) == .video
            })
        else {
            stopVideo()
            return
        }
        let visible = region.rect.clipped(to: region.viewport)
        guard visible.width > 0, visible.height > 0 else {
            stopVideo()
            return
        }
        clipView?.frame = NSRect(
            x: visible.x, y: visible.y, width: visible.width, height: visible.height)
        playerView?.frame = NSRect(
            x: region.rect.x - visible.x, y: region.rect.y - visible.y, width: region.rect.width,
            height: region.rect.height)
    }

    package func seekMeeting(_ source: String, to time: Double, in parent: NSView) {
        guard !closed, source.hasPrefix("/"), time.isFinite else { return }
        conversationQueue.clear()
        conversationSources.removeAll()
        audioParent = parent
        do {
            try audio.seek(resourceID: source, url: URL(fileURLWithPath: source), seconds: time)
        } catch {
            failures[MediaControlTarget(source, .audio).encoded] = error.localizedDescription
            audio.stop()
        }
        parent.needsDisplay = true
    }

    package func stopMeetingAudio(_ source: String) {
        guard audio.currentResourceID == source else { return }
        conversationQueue.clear()
        conversationSources.removeAll()
        audio.stop()
    }

    @discardableResult package func perform(
        _ hit: HitRegion, in parent: NSView, frame: DisplayList,
        resolveAudio: ((String) -> String?)? = nil,
        conversationAudio: ((String) -> [String])? = nil, at point: CGPoint? = nil
    ) -> Bool {
        if closed {
            return [
                .playAudio, .audioPlayback, .seekAudio, .playVideo, .mediaRetry, .copyText,
                .openLink, .openMedia,
            ].contains(hit.action)
        }
        switch hit.action {
        case .mediaRetry:
            guard let target = MediaControlTarget.decode(hit.value),
                visibleRegions.contains(where: {
                    $0.source == target.source && $0.kind == target.kind
                })
            else { return true }
            previewTasks.removeValue(forKey: target.encoded)?.cancel()
            generations.removeValue(forKey: target.encoded)
            Self.discard(previews.removeValue(forKey: target.encoded))
            failures.removeValue(forKey: target.encoded)
            if target.kind == .audio, audio.currentResourceID == target.source { audio.stop() }
            if target.kind == .video,
                frame.inlineMedia?.first(where: {
                    $0.id == activeVideo && ($0.kind ?? .video) == .video
                })?.source == target.source
            {
                stopVideo()
            }
            request(target.source, kind: target.kind)
            parent.needsDisplay = true
        case .playAudio, .audioPlayback:
            let source =
                hit.action == .audioPlayback
                ? (resolveAudio?(hit.value)
                    ?? visibleRegions.first(where: { $0.resourceID == hit.value })?.source)
                : hit.value
            guard let source, let media = MediaContent(source: source), media.local,
                visibleRegions.contains(where: { $0.source == source && $0.kind == .audio })
            else { return true }
            audioParent = parent
            if audio.currentResourceID != media.source || !audio.isPlaying && conversationQueue.remaining.isEmpty {
                let sources = conversationAudio?(hit.value) ?? []
                conversationSources = Set(sources)
                conversationQueue.start(at: media.source, sources: sources)
            }
            audio.completed = { [weak self] _ in
                guard let self, !closed, let next = conversationQueue.next() else { return }
                do { try audio.toggle(resourceID: next, url: URL(fileURLWithPath: next)) }
                catch { conversationQueue.clear(); audio.stop() }
            }
            do {
                try audio.toggle(resourceID: media.source, url: URL(fileURLWithPath: media.source))
            } catch {
                failures[MediaControlTarget(media.source, .audio).encoded] =
                    error.localizedDescription
                audio.stop()
                parent.needsDisplay = true
            }
        case .seekAudio:
            let values = hit.value.split(
                separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard values.count == 2, let stored = Double(values[0]), stored.isFinite,
                let media = MediaContent(source: String(values[1])), media.local
            else { return true }
            guard
                let region = visibleRegions.first(where: { region in
                    guard region.kind == .audio, region.source == media.source else { return false }
                    let visible = UIAudioLayout(in: region.rect).waveform.clipped(
                        to: region.viewport)
                    return visible.contains(hit.rect) && hit.rect.contains(visible)
                })
            else { return true }
            let waveform = UIAudioLayout(in: region.rect).waveform
            let fraction =
                point.map { waveform.width > 0 ? ($0.x - waveform.x) / waveform.width : stored }
                ?? stored
            audioParent = parent
            do {
                try audio.seek(
                    resourceID: media.source, url: URL(fileURLWithPath: media.source),
                    fraction: fraction)
            } catch {
                failures[MediaControlTarget(media.source, .audio).encoded] =
                    error.localizedDescription
                audio.stop()
                parent.needsDisplay = true
            }
        case .copyText:
            guard
                frame.hits.contains(where: {
                    $0.action == .copyText && $0.value == hit.value
                        && (hit.keyboardID == nil || $0.keyboardID == hit.keyboardID)
                })
            else { return true }
            copyText(hit.value)
            copied = hit.value
            parent.needsDisplay = true
            copyTask?.cancel()
            copyTask = Task { [weak self, weak parent] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.copied = nil
                parent?.needsDisplay = true
            }
        case .openLink:
            guard
                frame.hits.contains(where: {
                    $0.action == .openLink && $0.value == hit.value
                        && (hit.keyboardID == nil || $0.keyboardID == hit.keyboardID)
                }),
                let safe = MediaContent.safeLink(hit.value), let url = URL(string: safe)
            else { return true }
            openLink(url)
        case .openMedia:
            guard let media = MediaContent(source: hit.value) else { return true }
            if !media.local {
                if let safe = MediaContent.safeLink(media.source), let url = URL(string: safe) {
                    NSWorkspace.shared.open(url)
                }
            } else if media.kind == .image, let image = NSImage(contentsOfFile: media.source) {
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                    styleMask: [.titled, .closable, .resizable, .miniaturizable],
                    backing: .buffered, defer: false)
                window.title = media.title
                window.isReleasedWhenClosed = false
                let view = NSImageView(frame: NSRect(x: 0, y: 0, width: 760, height: 560))
                view.image = image
                view.imageScaling = .scaleProportionallyUpOrDown
                window.contentView = view
                window.center()
                window.makeKeyAndOrderFront(nil)
                windows.removeAll { !$0.isVisible }
                windows.append(window)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: media.source)])
            }
        case .playVideo:
            guard
                let region = frame.inlineMedia?.first(where: {
                    $0.id == hit.value && ($0.kind ?? .video) == .video
                }),
                let media = MediaContent(source: region.source), media.available,
                (visibleRegions + MediaPreviewPainter.regions(in: frame)).contains(where: {
                    $0.id == hit.value && $0.kind == .video
                })
            else { return true }
            if activeVideo == hit.value, let player {
                if player.rate > 0 { player.pause() } else { player.play() }
                return true
            }
            stopVideo()
            let player = AVPlayer(
                url: media.local ? URL(fileURLWithPath: media.source) : URL(string: media.source)!)
            player.volume = audioVolume
            let clip = VideoClipView()
            clip.wantsLayer = true
            clip.layer?.masksToBounds = true
            let view = AVPlayerView()
            view.player = player
            view.controlsStyle = .inline
            view.videoGravity = .resizeAspect
            clip.addSubview(view)
            parent.addSubview(clip)
            self.player = player
            playerView = view
            clipView = clip
            activeVideo = hit.value
            if let item = player.currentItem {
                itemObservation = item.observe(\.status, options: [.initial, .new]) {
                    [weak self, weak item, weak parent] _, _ in
                    Task { @MainActor in
                        guard let self, let item, self.player?.currentItem === item,
                            item.status == .failed
                        else { return }
                        self.failures[MediaControlTarget(media.source, .video).encoded] =
                            item.error?.localizedDescription ?? "This video could not be played."
                        self.stopVideo()
                        parent?.needsDisplay = true
                    }
                }
                endObservation = NotificationCenter.default.addObserver(
                    forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
                ) { [weak self, weak parent, weak item] _ in
                    MainActor.assumeIsolated {
                        guard let self, let item, self.player?.currentItem === item else { return }
                        self.stopVideo()
                        parent?.needsDisplay = true
                    }
                }
            }
            var current = frame
            update(&current, in: parent)
            player.play()
        default: return false
        }
        return true
    }
    @discardableResult package func dismissVideo() -> Bool {
        guard activeVideo != nil else { return false }
        stopVideo()
        audioParent?.needsDisplay = true
        return true
    }
    package func stopVideo() {
        itemObservation = nil
        if let endObservation {
            NotificationCenter.default.removeObserver(endObservation)
            self.endObservation = nil
        }
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        playerView?.player = nil
        clipView?.removeFromSuperview()
        player = nil
        playerView = nil
        clipView = nil
        activeVideo = nil
    }
}
