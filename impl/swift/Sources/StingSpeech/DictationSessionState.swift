import Foundation

/// The user-visible dictation lifecycle. Async results must carry the session
/// that created them; ending one session never ends its successor.
public struct DictationSessionState: Sendable {
    public enum Mode: String, Sendable {
        case dictation, meeting

        public var captureTail: Duration {
            switch self {
            case .dictation: .seconds(1)
            case .meeting: .milliseconds(600)
            }
        }
    }
    public enum Phase: String, Sendable {
        case idle, authorizing, starting, recording, stopping, transcribing, cleaning, delivering
    }
    public private(set) var phase: Phase = .idle
    public private(set) var generation = 0
    public private(set) var stopRequested = false
    public private(set) var mode: Mode = .dictation
    public init() {}

    public mutating func begin(authorizing: Bool = false, mode: Mode = .dictation) -> Int? {
        guard phase == .idle else { return nil }
        generation += 1
        self.mode = mode
        stopRequested = false
        phase = authorizing ? .authorizing : .starting
        return generation
    }

    @discardableResult
    public mutating func advance(to next: Phase, session: Int) -> Bool {
        guard session == generation else { return false }
        let allowed: Bool
        switch (phase, next) {
        case (.starting, .recording), (.stopping, .transcribing),
            (.transcribing, .cleaning), (.transcribing, .delivering), (.cleaning, .delivering):
            allowed = true
        default: allowed = false
        }
        guard allowed else { return false }
        phase = next
        return true
    }

    /// Releasing during startup queues finalization; it must not discard the
    /// destination or any audio already delivered before start acknowledged.
    public mutating func requestStop() -> Bool {
        if phase == .starting {
            stopRequested = true
            return false
        }
        guard phase == .recording else { return false }
        stopRequested = true
        phase = .stopping
        return true
    }
    @discardableResult
    public mutating func selectMeeting(session: Int) -> Bool {
        guard session == generation, phase == .starting || phase == .recording else { return false }
        mode = .meeting
        stopRequested = false
        return true
    }

    @discardableResult
    public mutating func end(session: Int) -> Bool {
        guard session == generation else { return false }
        phase = .idle
        stopRequested = false
        return true
    }

    public mutating func cancel() {
        generation += 1
        phase = .idle
        stopRequested = false
    }
}

/// Defer modifier-only presses so they can be distinguished from the start of
/// another shortcut. Keep original edge times for double-press recognition.
public struct DictationShortcutState: Sendable {
    public struct Transition: Equatable, Sendable {
        public let held: Bool
        public let time: Double
    }
    private static let conflictWindow = 0.2
    private var pending: [Transition] = []
    private var isHeld = false
    private var blockedUntilRelease = false
    private var lastSample = -Double.infinity
    public init() {}

    public var hasPendingPress: Bool { !pending.isEmpty }

    public mutating func sample(
        chordHeld: Bool, extraModifierHeld: Bool = false, otherKeyPressed: Bool = false,
        at time: Double
    ) -> [Transition] {
        guard time.isFinite, time >= lastSample else { return [] }
        lastSample = time
        if !chordHeld { blockedUntilRelease = false }
        if extraModifierHeld || otherKeyPressed {
            pending.removeAll(keepingCapacity: true)
            if chordHeld && (extraModifierHeld || !isHeld) { blockedUntilRelease = true }
        }

        let held = chordHeld && !blockedUntilRelease
        if held != (pending.last?.held ?? isHeld) {
            pending.append(Transition(held: held, time: time))
        }
        let ready = pending.prefix { !$0.held || time >= $0.time + Self.conflictWindow }
        guard let last = ready.last else { return [] }
        let transitions = Array(ready)
        isHeld = last.held
        pending.removeFirst(transitions.count)
        return transitions
    }

    public mutating func discardPending() {
        if pending.last?.held == true { blockedUntilRelease = true }
        pending.removeAll(keepingCapacity: true)
    }
}

/// Physical chord transitions are distinct from recording finalization. The
/// microphone remains open during the tail, so another press can latch it.
/// A short double press emits the meeting-selection gesture. The controller
/// explicitly changes session mode; a resumed long hold remains dictation.
public struct DictationGestureState: Sendable {
    public enum Action: Equatable, Sendable { case begin, release, resume, latch, stop }
    public static let doubleTapWindow = 0.35
    public private(set) var isLatched = false
    public private(set) var isHeld = false
    private var active = false
    private var releasedAt: Double?
    private var pressedAt: Double?
    private var wasTap = false
    private var lastSample = -Double.infinity
    public init() {}

    public mutating func sample(held: Bool, at time: Double) -> Action? {
        guard time.isFinite, time >= lastSample else { return nil }
        lastSample = time
        guard held != isHeld else { return nil }
        isHeld = held
        if !held {
            guard active, !isLatched else { return nil }
            wasTap = pressedAt.map { time - $0 <= Self.doubleTapWindow } ?? false
            releasedAt = time
            return .release
        }
        if isLatched {
            isLatched = false
            active = false
            releasedAt = nil
            return .stop
        }
        guard active else {
            active = true
            pressedAt = time
            return .begin
        }
        let gap = releasedAt.map { time - $0 }
        releasedAt = nil
        pressedAt = time
        if wasTap, let gap, gap >= 0.02, gap <= Self.doubleTapWindow {
            isLatched = true
            return .latch
        }
        return .resume
    }

    /// Preserve physical key state so a held chord cannot restart a finished
    /// or cancelled recording until the user releases and presses it again.
    public mutating func end() {
        active = false
        isLatched = false
        releasedAt = nil
        pressedAt = nil
        wasTap = false
    }
    public mutating func startLatched() {
        active = true
        isLatched = true
        releasedAt = nil
    }
}
