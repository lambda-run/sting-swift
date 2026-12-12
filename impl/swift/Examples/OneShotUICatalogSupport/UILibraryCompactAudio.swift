import StingRender
import Foundation
import OneShotUI

/// Exact Compact audio specimen. Mini and full player share `shared`; the voice
/// owns a separate handle to the same immutable, source-generated WAV.
public struct UILibraryCompactAudioState: Sendable {
    public static let id = "media.compact", cardIndex = 158, title = "Compact audio",
        caption =
            "Slim player and a chat-style voice note. The slim one stays in sync with the full player."
    public enum Owner: String, Hashable, Sendable { case shared, voice }
    public enum Effect: Equatable, Sendable {
        case request(Owner, UIAudioTrack.Request)
        case capturePointer(Int, Bool)
        case focus(String)
        case error(String)
    }
    public private(set) var mini: UICompactAudioPlayer, voice: UICompactAudioPlayer, height = 0.0,
        lastTime = 0.0, metricRevision = 0
    public var sharedSnapshot: UIAudioTrack.Snapshot { mini.track.snapshot }
    public var isCapturing: Bool { mini.isCapturing || voice.isCapturing }
    public var isAnimating: Bool { mini.isAnimating || voice.isAnimating }
    public var nextDeadline: Double? {
        [mini.nextDeadline, voice.nextDeadline].compactMap { $0 }.min()
    }
    private var captionLines: [String] = [], width = -1.0, body = Rect(0, 0, 0, 0), top = 76.0,
        effects: [Effect] = []
    public static let peaks: [Double] = [
        0.87, 0.64, 0.69, 0.71, 0.76, 0.74, 0.77, 0.73, 0.71, 0.7, 0.92, 0.94, 0.85, 0.87, 0.71,
        0.73, 0.66, 0.72, 0.67, 0.61, 0.57, 0.89, 0.85, 0.65, 0.59, 0.59, 0.69, 0.69, 0.59, 0.5,
        0.7, 0.87, 0.91, 0.83, 0.84, 0.7, 0.75, 0.66, 0.67, 0.68, 0.62, 0.65, 0.83, 0.63, 0.77,
        0.74, 0.69, 0.72, 0.82, 0.74, 0.67, 0.67, 1, 0.93, 0.85, 0.78, 0.72, 0.77, 0.67, 0.62, 0.69,
        0.63, 0.72, 0.82, 0.8, 0.67, 0.62, 0.57, 0.68, 0.7, 0.58, 0.55, 0.64, 0.93, 0.92, 0.86,
        0.72, 0.72, 0.78, 0.69, 0.61, 0.67, 0.64, 0.77, 0.74, 0.59, 0.8, 0.75, 0.72, 0.68, 0.76,
        0.56, 0.41, 0.27, 0.27, 0.08,
    ]
    public init(source: String = UILibrary.exampleAudio) {
        mini = UICompactAudioPlayer(source: source, title: "Night Drive", duration: 24)
        voice = UICompactAudioPlayer(source: source, duration: 24, style: .voice, peaks: Self.peaks)
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at time: Double = 0, coarse: Bool = false
    ) -> Double {
        guard accepts(time), width.isFinite, width >= 0, width <= 16384, viewportWidth.isFinite,
            viewportWidth >= 0
        else { return height }
        lastTime = time
        if self.width != width {
            self.width = width
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            top = 44 + Double(max(1, captionLines.count)) * 16 + 16
            metricRevision += 1
        }
        height = top + (coarse ? 54 : 50) + 16 + (coarse ? 58 : 46) + 20
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time) else { return }
        _ = measure(width: body.width, viewportWidth: viewport.width, at: time, coarse: coarse)
        self.body = body
        let miniRect = Rect(body.x, body.y + top, body.width, coarse ? 54 : 50),
            voiceRect = Rect(
                body.x, miniRect.y + miniRect.height + 16, body.width, coarse ? 58 : 46)
        mini.prepare(
            in: miniRect, viewport: viewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
        voice.prepare(
            in: voiceRect, viewport: viewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
        collect()
    }
    private mutating func collect() {
        for owner in [Owner.shared, .voice] {
            let requests = owner == .shared ? mini.takeTrackEffects() : voice.takeTrackEffects()
            for effect in requests {
                switch effect {
                case .request(let r): effects.append(.request(owner, r))
                case .failure(let e): effects.append(.error(e))
                }
            }
            let inputs = owner == .shared ? mini.takeEffects() : voice.takeEffects()
            for effect in inputs {
                switch effect {
                case .capturePointer(let id, let on): effects.append(.capturePointer(id, on))
                case .focus(let id): effects.append(.focus(id))
                }
            }
        }
    }
    private func control(_ value: String) -> (Owner, String)? {
        for owner in [Owner.shared, .voice] {
            let prefix = Self.id + "." + owner.rawValue + "."
            if value.hasPrefix(prefix) { return (owner, String(value.dropFirst(prefix.count))) }
        }
        return nil
    }
    public func controlID(_ owner: Owner, _ control: String) -> String {
        Self.id + "." + owner.rawValue + "." + control
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), let (owner, control) = control(value) else { return false }
        let accepted =
            owner == .shared ? mini.activate(control, at: time) : voice.activate(control, at: time)
        if accepted {
            lastTime = time
            collect()
        }
        return accepted
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), !isEditing, !isComposing,
            let (owner, control) = focused.flatMap({ self.control($0) })
        else { return false }
        let accepted =
            owner == .shared
            ? mini.key(key, control: control, at: time, modifiers: modifiers)
            : voice.key(key, control: control, at: time, modifiers: modifiers)
        if accepted {
            lastTime = time
            collect()
        }
        return accepted
    }
    @discardableResult public mutating func pointerDown(
        _ value: String, id: Int = 0, x: Double, y: Double, touch: Bool = false, at time: Double
    ) -> Bool {
        guard accepts(time), let (owner, control) = control(value), control == "seek" else {
            return false
        }
        let accepted =
            owner == .shared
            ? mini.pointerDown(id: id, x: x, y: y, touch: touch, at: time)
            : voice.pointerDown(id: id, x: x, y: y, touch: touch, at: time)
        if accepted {
            lastTime = time
            if !touch { effects.append(.focus(value)) }
            collect()
        }
        return accepted
    }
    @discardableResult public mutating func pointerMove(
        id: Int = 0, x: Double, y: Double, at time: Double
    ) -> Bool {
        guard accepts(time) else { return false }
        let a = mini.pointerMove(id: id, x: x, y: y, at: time),
            b = voice.pointerMove(id: id, x: x, y: y, at: time)
        lastTime = time
        collect()
        return a || b
    }
    @discardableResult public mutating func pointerUp(
        id: Int = 0, x: Double, y: Double, cancelled: Bool = false, at time: Double
    ) -> Bool {
        guard accepts(time) else { return false }
        let a = mini.pointerUp(id: id, x: x, y: y, cancelled: cancelled, at: time),
            b = voice.pointerUp(id: id, x: x, y: y, cancelled: cancelled, at: time)
        lastTime = time
        collect()
        return a || b
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        mini.cancel(at: time)
        voice.cancel(at: time)
        lastTime = time
        collect()
    }
    public mutating func hover(_ value: String?, x: Double?, y: Double?, at time: Double) {
        guard accepts(time) else { return }
        mini.pointerHover(x: x, y: y, at: time)
        voice.pointerHover(x: x, y: y, at: time)
        lastTime = time
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        mini.release(at: time)
        voice.release(at: time)
        lastTime = time
        collect()
    }
    @discardableResult public mutating func setSliderValue(
        _ value: Double, for id: String, at time: Double
    ) -> Bool {
        guard accepts(time), let (owner, control) = control(id), control == "seek" else {
            return false
        }
        let accepted = owner == .shared ? mini.seek(value, at: time) : voice.seek(value, at: time)
        if accepted {
            lastTime = time
            collect()
        }
        return accepted
    }
    @discardableResult public mutating func toggleShared(at time: Double) -> Bool {
        guard accepts(time) else { return false }
        let accepted = mini.requestPlaybackToggle(at: time)
        if accepted {
            lastTime = time
            collect()
        }
        return accepted
    }
    @discardableResult public mutating func reloadShared(at time: Double) -> Bool {
        guard accepts(time) else { return false }
        let accepted = mini.requestReload(at: time)
        if accepted {
            lastTime = time
            collect()
        }
        return accepted
    }
    @discardableResult public mutating func seekShared(fraction: Double, at time: Double) -> Bool {
        guard accepts(time), fraction.isFinite else { return false }
        let accepted = mini.requestSeek(
            min(1, max(0, fraction)) * sharedSnapshot.duration, at: time)
        if accepted {
            lastTime = time
            collect()
        }
        return accepted
    }
    @discardableResult public mutating func acknowledge(
        owner: Owner, request: UIAudioTrack.Request, snapshot: UIAudioTrack.Snapshot,
        error: String? = nil, at time: Double
    ) -> Bool {
        guard accepts(time) else { return false }
        let accepted =
            owner == .shared
            ? mini.acknowledge(request, snapshot: snapshot, error: error, at: time)
            : voice.acknowledge(request, snapshot: snapshot, error: error, at: time)
        if accepted {
            lastTime = time
            collect()
        }
        return accepted
    }
    public mutating func takeEffects() -> [Effect] {
        collect()
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body == self.body else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun(Self.title, .text, style: TextStyle(bold: true))], 14, false))
        for (index, line) in captionLines.enumerated() {
            list.text(
                line, body.x, body.y + 44 + Double(index) * 16, body.width, size: 11, ink: .muted)
        }
        mini.draw(id: Self.id + ".shared", focused: focused, hovered: hovered, into: &list)
        voice.draw(id: Self.id + ".voice", focused: focused, hovered: hovered, into: &list)
    }
}
