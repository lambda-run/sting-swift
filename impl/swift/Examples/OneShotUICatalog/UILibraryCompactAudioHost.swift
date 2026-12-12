import Foundation
import AVFoundation
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// The gallery's two real audio handles. Construction is inert; AVAudioPlayer
/// exists only after a typed load/play/seek request from a visible player.
/// No windows, app activation, system input or production media are involved.
@MainActor final class UILibraryCompactAudioHost: NSObject, AVAudioPlayerDelegate {
    struct Hooks {
        var clock: () -> Double
        var read: () -> UILibraryCompactAudioState
        var write: (UILibraryCompactAudioState) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
        var isVisible: () -> Bool = { true }
        var focus: (String) -> Void = { _ in }
    }
    private final class Session {
        var request: UIAudioTrack.Request
        let player: AVAudioPlayer
        init(_ request: UIAudioTrack.Request, _ player: AVAudioPlayer) {
            self.request = request
            self.player = player
        }
    }
    private struct Preparation {
        var requests: [UIAudioTrack.Request]
        let id: UUID
        let task: Task<Void, Never>
    }

    // The worker owns the player through preparation. All access after the
    // handoff, including delegate installation and playback, is on MainActor.
    private struct PreparedPlayer: @unchecked Sendable {
        let player: AVAudioPlayer
    }

    /// Delegate calls may be delivered before their main-actor continuation.
    /// Capture the request at the callback boundary, never relabel an old event
    /// with the current session's newer seek/play request.
    private final class CallbackRequests: @unchecked Sendable {
        private let lock = NSLock()
        private var requests: [ObjectIdentifier: UIAudioTrack.Request] = [:]
        func get(_ id: ObjectIdentifier) -> UIAudioTrack.Request? {
            lock.lock()
            defer { lock.unlock() }
            return requests[id]
        }
        func set(_ id: ObjectIdentifier, _ value: UIAudioTrack.Request?) {
            lock.lock()
            defer { lock.unlock() }
            requests[id] = value
        }
    }
    private nonisolated let callbackRequests = CallbackRequests()
    private let hooks: Hooks
    private var preparations: [UILibraryCompactAudioState.Owner: Preparation] = [:]
    private var latestPlay:
        (owner: UILibraryCompactAudioState.Owner, request: UIAudioTrack.Request)?
    private var sessions: [UILibraryCompactAudioState.Owner: Session] = [:], ticker: Timer?,
        removed = false, consuming = false, available = false
    init(hooks: Hooks) {
        self.hooks = hooks
        super.init()
    }
    private func time(atLeast floor: Double) -> Double {
        let value = hooks.clock()
        return value.isFinite ? max(value, floor) : floor
    }
    private func snapshot(_ player: AVAudioPlayer) -> UIAudioTrack.Snapshot {
        .init(
            ready: true, playing: player.isPlaying,
            time: min(player.duration, max(0, player.currentTime)), duration: player.duration,
            rate: Double(player.rate), volume: Double(player.volume))
    }
    private func publish(
        _ owner: UILibraryCompactAudioState.Owner, _ request: UIAudioTrack.Request,
        _ snapshot: UIAudioTrack.Snapshot, error: String? = nil
    ) {
        var state = hooks.read()
        let track = owner == .shared ? state.mini.track : state.voice.track
        guard
            error != nil || track.snapshot != snapshot
                || track.acknowledgedSequence != request.sequence
        else { return }
        let accepted = state.acknowledge(
            owner: owner, request: request, snapshot: snapshot, error: error,
            at: time(atLeast: state.lastTime))
        if accepted {
            hooks.write(state)
            if !consuming, hooks.isVisible() { hooks.invalidate() }
        }
    }
    func synchronize(available: Bool, at now: Double) {
        guard !removed, now.isFinite, now >= hooks.read().lastTime, !consuming else { return }
        self.available = available
        consuming = true
        defer { consuming = false }
        if !available { cancel(at: now) }
        while true {
            var state = hooks.read()
            let effects = state.takeEffects()
            // The parent owns the full showcase state. Avoid copying and
            // writing it back on frames where the audio owners did nothing.
            guard !effects.isEmpty else { break }
            hooks.write(state)
            for effect in effects {
                switch effect {
                case .request(let owner, let request): consume(owner, request)
                case .error(let error): hooks.announce("Couldn’t play audio. " + error)
                case .focus(let id): if available { hooks.focus(id) }
                // The parent canvas delivers native down/drag/up to the captured
                // owner; this notification needs no additional OS pointer lease.
                case .capturePointer: break
                }
            }
        }
        schedule()
    }
    private func consume(_ owner: UILibraryCompactAudioState.Owner, _ request: UIAudioTrack.Request)
    {
        guard request.source == UILibrary.exampleAudio else {
            publish(
                owner, request, .init(duration: 24),
                error: "The gallery audio source is unavailable.")
            return
        }
        if request.operation == .release {
            preparations.removeValue(forKey: owner)?.task.cancel()
            stop(owner)
            return
        }
        if request.operation == .play { latestPlay = (owner, request) }
        if let session = sessions[owner], session.request.generation == request.generation,
            session.request.source == request.source
        {
            apply(request, to: session, for: owner)
        } else if let pending = preparations[owner]?.requests.last,
            pending.generation == request.generation, pending.source == request.source
        {
            if request.sequence > pending.sequence { preparations[owner]?.requests.append(request) }
        } else {
            preparations.removeValue(forKey: owner)?.task.cancel()
            stop(owner)
            preparePlayer(for: owner, request: request)
        }
    }

    private func stop(_ owner: UILibraryCompactAudioState.Owner) {
        if let old = sessions.removeValue(forKey: owner) {
            callbackRequests.set(ObjectIdentifier(old.player), nil)
            old.player.stop()
        }
    }

    private func preparePlayer(
        for owner: UILibraryCompactAudioState.Owner, request: UIAudioTrack.Request
    ) {
        let id = UUID()
        let retained =
            owner == .shared
            ? hooks.read().mini.track.snapshot : hooks.read().voice.track.snapshot
        let task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: request.source))
                player.enableRate = true
                player.rate = Float(retained.rate)
                player.volume = Float(retained.volume)
                guard player.prepareToPlay(), player.duration.isFinite, player.duration > 0 else {
                    throw Failure.unavailable
                }
                return PreparedPlayer(player: player)
            }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            guard let self, !self.removed, !Task.isCancelled,
                let pending = self.preparations[owner], pending.id == id
            else { return }
            self.preparations.removeValue(forKey: owner)
            self.finishPreparation(result, for: owner, requests: pending.requests)
        }
        preparations[owner] = Preparation(requests: [request], id: id, task: task)
    }

    private func finishPreparation(
        _ result: Result<PreparedPlayer, Error>, for owner: UILibraryCompactAudioState.Owner,
        requests: [UIAudioTrack.Request]
    ) {
        guard let first = requests.first, let latest = requests.last else { return }
        consuming = true
        switch result {
        case .success(let prepared):
            let player = prepared.player
            player.delegate = self
            let session = Session(first, player)
            sessions[owner] = session
            for request in requests { apply(request, to: session, for: owner) }
        case .failure(let error):
            publish(owner, latest, .init(duration: 24), error: error.localizedDescription)
        }
        consuming = false
        synchronize(available: available, at: time(atLeast: hooks.read().lastTime))
        if hooks.isVisible() { hooks.invalidate() }
    }

    private func apply(
        _ request: UIAudioTrack.Request, to session: Session,
        for owner: UILibraryCompactAudioState.Owner
    ) {
        guard request.sequence >= session.request.sequence else { return }
        session.request = request
        do {
            let player = session.player
            callbackRequests.set(ObjectIdentifier(player), request)
            switch request.operation {
            case .load: break
            case .play:
                // A slower audio load must not take playback away from a
                // newer play request that arrived while it was preparing.
                guard latestPlay?.owner == owner, latestPlay?.request == request else { break }
                if player.currentTime >= player.duration { player.currentTime = 0 }
                guard player.play() else { throw Failure.unavailable }
                for (other, current) in sessions where other != owner {
                    current.player.pause()
                    publish(other, current.request, snapshot(current.player))
                }
            case .pause: player.pause()
            case .seek(let value): player.currentTime = min(player.duration, max(0, value))
            case .rate(let value): player.rate = Float(value)
            case .volume(let value): player.volume = Float(value)
            case .release: break
            }
            publish(owner, request, snapshot(player))
        } catch {
            let current = sessions[owner]
            current?.player.pause()
            publish(
                owner, request, current.map { snapshot($0.player) } ?? .init(duration: 24),
                error: error.localizedDescription)
        }
    }
    private func sample() {
        for (owner, session) in sessions {
            publish(owner, session.request, snapshot(session.player))
        }
    }
    private func schedule() {
        guard sessions.values.contains(where: { $0.player.isPlaying }) else {
            ticker?.invalidate()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard self != nil else {
                timer.invalidate()
                return
            }
            Task { @MainActor [weak self] in
                guard let self, !self.removed else { return }
                self.sample()
                self.schedule()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }
    func cancel(at now: Double) {
        guard now.isFinite else { return }
        var state = hooks.read()
        state.cancel(at: max(now, state.lastTime))
        hooks.write(state)
    }
    func remove(at now: Double) {
        guard !removed, now.isFinite else { return }
        for session in sessions.values {
            callbackRequests.set(ObjectIdentifier(session.player), nil)
            session.player.stop()
        }
        sessions.removeAll()
        for pending in preparations.values { pending.task.cancel() }
        preparations.removeAll()
        ticker?.invalidate()
        ticker = nil
        var state = hooks.read()
        state.unmount(at: max(now, state.lastTime))
        _ = state.takeEffects()
        hooks.write(state)
        removed = true
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let identity = ObjectIdentifier(player)
        guard let request = callbackRequests.get(identity) else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.removed,
                let (owner, session) = self.sessions.first(where: {
                    ObjectIdentifier($0.value.player) == identity
                }), session.request == request, !session.player.isPlaying
            else { return }
            let p = session.player
            guard p.currentTime == 0 || p.currentTime >= p.duration - 0.05 else { return }
            p.currentTime = 0
            self.publish(
                owner, request, self.snapshot(p), error: flag ? nil : "Playback was interrupted.")
            self.schedule()
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let identity = ObjectIdentifier(player),
            message = error?.localizedDescription ?? "This audio format could not be decoded."
        guard let request = callbackRequests.get(identity) else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.removed,
                let (owner, session) = self.sessions.first(where: {
                    ObjectIdentifier($0.value.player) == identity
                }), session.request == request
            else { return }
            session.player.pause()
            self.publish(owner, request, self.snapshot(session.player), error: message)
            self.schedule()
        }
    }
    private enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { "The audio file could not be played." }
    }
}
