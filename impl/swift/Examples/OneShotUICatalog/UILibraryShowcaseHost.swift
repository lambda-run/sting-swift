import StingAppKit
import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Native event/provider ownership for the terminal/comparison/audio specimens.
/// This adapter is compiled but never instantiated by headless checks.
@MainActor final class UILibraryShowcaseHost {
    struct Hooks {
        var clock: () -> Double
        var read: () -> UILibraryShowcasePortsState
        var write: (UILibraryShowcasePortsState) -> Void
        var focusCanvas: (String) -> Bool
        var focusedID: () -> String?
        var invalidate: () -> Void
        var announce: (String) -> Void
        var toast: (UIModelComparison.Toast) -> Void
    }
    private let hooks: Hooks
    private var audioHost: UILibraryCompactAudioHost!
    private var bodies: [Int: OneShotUI.Rect] = [:], viewport = OneShotUI.Rect(0, 0, 0, 0),
        fullAudio = OneShotUI.Rect(0, 0, 0, 0)
    private var available = false, fullCapture = false, removed = false
    init(hooks: Hooks) {
        self.hooks = hooks
        audioHost = UILibraryCompactAudioHost(
            hooks: .init(
                clock: hooks.clock, read: { hooks.read().audio },
                write: { audio in
                    var s = hooks.read()
                    s.audio = audio
                    hooks.write(s)
                }, invalidate: hooks.invalidate, announce: hooks.announce,
                isVisible: { [weak self] in self?.audioVisible ?? false },
                focus: { [weak self] id in
                    guard let self, self.available else { return }
                    _ = hooks.focusCanvas(id)
                }))
    }
    var isCapturing: Bool { fullCapture || hooks.read().isCapturing }
    private var audioVisible: Bool {
        (bodies[158]?.clipped(to: viewport).height ?? 0) > 0
            || fullAudio.clipped(to: viewport).height > 0
    }
    private func time() -> Double { hooks.clock() }
    func synchronize(
        bodies: [Int: OneShotUI.Rect], fullAudio: OneShotUI.Rect, viewport: OneShotUI.Rect,
        at now: Double, available: Bool
    ) {
        guard !removed else { return }
        self.bodies = bodies
        self.fullAudio = fullAudio
        self.viewport = viewport
        self.available = available
        if !available {
            fullCapture = false
            var s = hooks.read()
            s.cancel(at: now)
            hooks.write(s)
        }
        consume(at: now)
    }
    private func consume(at now: Double) {
        var state = hooks.read()
        let effects = state.comparison.takeEffects()
        hooks.write(state)
        for effect in effects {
            switch effect {
            case .toast(let toast): hooks.toast(toast)
            case .announcement(let text): hooks.announce(text)
            case .focus(let id):
                if available, hooks.focusCanvas(id) {
                    var state = hooks.read()
                    state.comparison.focus(id, at: now)
                    hooks.write(state)
                }
            default: break
            }
        }
        // Mounted playback survives viewport changes, overlays and minimization.
        // Only remove() disposes native handles; visible UI input is gated here.
        audioHost.synchronize(available: available, at: now)
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        let id = hit.keyboardID ?? hit.value
        guard !removed, available, UILibraryShowcasePortsState.owns(id) else { return false }
        let now = time()
        var state = hooks.read()
        let handled = state.activate(hit, at: now)
        hooks.write(state)
        guard handled else { return false }
        if hooks.focusCanvas(id) {
            var state = hooks.read()
            state.comparison.focus(id.hasPrefix("ai.comparison.") ? id : nil, at: now)
            hooks.write(state)
        }
        consume(at: now)
        hooks.invalidate()
        return true
    }
    func focus(_ id: String) -> Bool {
        guard !removed else { return false }
        let now = time()
        var state = hooks.read()
        guard UILibraryShowcasePortsState.owns(id), available else {
            state.comparison.focus(nil, at: now)
            hooks.write(state)
            return false
        }
        guard hooks.focusCanvas(id) else { return false }
        state.comparison.focus(id.hasPrefix("ai.comparison.") ? id : nil, at: now)
        hooks.write(state)
        return true
    }
    func key(_ event: NSEvent) -> Bool {
        if !removed, isCapturing, [48, 53].contains(event.keyCode) {
            cancel(at: time())
            if event.keyCode == 53 {
                hooks.invalidate()
                return true
            }
        }
        guard !removed, available,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            let id = hooks.focusedID(), UILibraryShowcasePortsState.owns(id)
        else { return false }
        let names: [UInt16: String] = [
            36: "Enter", 49: " ", 53: "Escape", 123: "ArrowLeft", 124: "ArrowRight",
            125: "ArrowDown", 126: "ArrowUp", 115: "Home", 119: "End", 116: "PageUp",
            121: "PageDown",
        ]
        guard let key = names[event.keyCode] else { return false }
        let now = time()
        var state = hooks.read()
        if id.hasPrefix("media.compact.full.") {
            let s = state.audio.sharedSnapshot,
                value =
                    key == "Home"
                    ? 0
                    : key == "End"
                        ? s.duration
                        : min(
                            s.duration,
                            max(0, s.time + (["ArrowRight", "ArrowUp"].contains(key) ? 2 : -2)))
            let handled: Bool
            if key == " " || key == "Enter" {
                handled = state.audio.toggleShared(at: now)
            } else if id == UILibrary.sharedAudioSeekID,
                ["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown", "Home", "End"].contains(key)
            {
                handled = state.audio.seekShared(
                    fraction: s.duration > 0 ? value / s.duration : 0, at: now)
            } else {
                return false
            }
            hooks.write(state)
            consume(at: now)
            if handled { hooks.invalidate() }
            return handled
        }
        let handled = state.key(key, focused: id, at: now)
        hooks.write(state)
        consume(at: now)
        if handled { hooks.invalidate() }
        return handled
    }
    func mouseDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool {
        guard !removed, available, event.buttonNumber == 0,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty, let hit
        else { return false }
        let id = hit.keyboardID ?? hit.value, now = time()
        var state = hooks.read()
        if id == UILibrary.sharedAudioSeekID {
            fullCapture = true
            _ = state.audio.seekShared(fraction: fraction(point), at: now)
        } else if !state.audio.pointerDown(id, x: point.x, y: point.y, at: now) {
            return false
        }
        hooks.write(state)
        _ = hooks.focusCanvas(id)
        consume(at: now)
        hooks.invalidate()
        return true
    }
    func drag(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard !removed, available, isCapturing else { return false }
        let now = time()
        var state = hooks.read()
        if fullCapture {
            _ = state.audio.seekShared(fraction: fraction(point), at: now)
        } else {
            _ = state.audio.pointerMove(x: point.x, y: point.y, at: now)
        }
        hooks.write(state)
        consume(at: now)
        hooks.invalidate()
        return true
    }
    func end(at point: CGPoint) {
        guard !removed, isCapturing else { return }
        let now = time()
        var state = hooks.read()
        if fullCapture {
            fullCapture = false
            _ = state.audio.seekShared(fraction: fraction(point), at: now)
        } else {
            _ = state.audio.pointerUp(x: point.x, y: point.y, at: now)
        }
        hooks.write(state)
        consume(at: now)
        hooks.invalidate()
    }
    private func fraction(_ point: CGPoint) -> Double {
        let r = UIAudioLayout(in: fullAudio).waveform
        return r.width > 0 ? min(1, max(0, (point.x - r.x) / r.width)) : 0
    }
    func cancel(at now: Double) {
        fullCapture = false
        var state = hooks.read()
        state.cancel(at: now)
        hooks.write(state)
        audioHost.cancel(at: now)
    }
    func remove(at now: Double) {
        guard !removed else { return }
        fullCapture = false
        audioHost.remove(at: now)
        var state = hooks.read()
        state.unmount(at: now)
        hooks.write(state)
        removed = true
    }
}
