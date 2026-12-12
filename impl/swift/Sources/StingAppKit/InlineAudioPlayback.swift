import AVFoundation

/// One playback owner per workspace window. Finishing resets the rendered control.
@MainActor
package final class InlineAudioPlayback: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var resourceID: String?
    private var ticker: Timer?
    private let changed: (String?) -> Void
    private let failed: (String, String) -> Void
    private let volume: Float
    package var completed: ((String) -> Void)?
    package var currentResourceID: String? { resourceID }
    package var currentTime: Double { player?.currentTime ?? 0 }
    package var duration: Double { player?.duration ?? 0 }
    package var isPlaying: Bool { player?.isPlaying == true }

    package init(
        volume: Float = 1, failed: @escaping (String, String) -> Void = { _, _ in },
        changed: @escaping (String?) -> Void
    ) {
        self.volume = min(1, max(0, volume))
        self.failed = failed
        self.changed = changed
    }

    package func toggle(resourceID: String, url: URL) throws {
        if self.resourceID == resourceID, let player {
            if player.isPlaying {
                player.pause()
                ticker?.invalidate()
                ticker = nil
                changed(nil)
            } else {
                if player.currentTime >= player.duration { player.currentTime = 0 }
                guard player.play() else { throw PlaybackError.unavailable }
                startTicks()
                changed(resourceID)
            }
            return
        }
        try load(resourceID: resourceID, url: url)
        guard let player else { throw PlaybackError.unavailable }
        guard player.play() else { throw PlaybackError.unavailable }
        startTicks()
        changed(resourceID)
    }

    package func seek(resourceID: String, url: URL, fraction: Double) throws {
        guard fraction.isFinite else { return }
        try seek(resourceID: resourceID, url: url) { fraction * $0 }
    }

    package func seek(resourceID: String, url: URL, seconds: Double) throws {
        guard seconds.isFinite else { return }
        try seek(resourceID: resourceID, url: url) { _ in seconds }
    }

    private func seek(resourceID: String, url: URL, time: (Double) -> Double) throws {
        if self.resourceID != resourceID { try load(resourceID: resourceID, url: url) }
        guard let player else { return }
        let seconds = time(player.duration)
        guard seconds.isFinite else { return }
        player.currentTime = min(player.duration, max(0, seconds))
        changed(player.isPlaying ? resourceID : nil)
    }

    private func load(resourceID: String, url: URL) throws {
        stop()
        let next = try AVAudioPlayer(contentsOf: url)
        next.delegate = self
        next.volume = volume
        next.prepareToPlay()
        player = next
        self.resourceID = resourceID
    }
    private func startTicks() {
        ticker?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard self != nil else {
                timer.invalidate()
                return
            }
            Task { @MainActor in
                guard let self else { return }
                if !self.isPlaying {
                    self.ticker?.invalidate()
                    self.ticker = nil
                }
                self.changed(self.isPlaying ? self.resourceID : nil)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    package func stop() {
        player?.stop()
        ticker?.invalidate()
        ticker = nil
        player = nil
        resourceID = nil
        changed(nil)
    }

    package nonisolated func audioPlayerDidFinishPlaying(
        _ player: AVAudioPlayer, successfully flag: Bool
    ) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == finished else {
                return
            }
            let id = self.resourceID
            self.stop()
            if !flag, let id { self.failed(id, PlaybackError.unavailable.localizedDescription) }
            else if let id { self.completed?(id) }
        }
    }

    private enum PlaybackError: Error, LocalizedError {
        case unavailable
        var errorDescription: String? { "This recording could not be played." }
    }
}
