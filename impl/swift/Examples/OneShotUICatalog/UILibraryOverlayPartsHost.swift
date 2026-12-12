import StingAppKit
import OneShotUIAppKit
import AppKit
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// One genuine text client for the composed dialog. The existing overlay host
/// supplies its modal admission, event monitor, scheduler and accessibility shell.
@MainActor final class UILibraryOverlayPartsHost {
    struct Hooks {
        var clock: () -> Double, read: () -> UILibraryComposableOverlaysState,
            write: (UILibraryComposableOverlaysState) -> Void
        var focusedID: () -> String?, setFocused: (String?) -> Void, focusCanvas: (String) -> Bool
        var invalidate: () -> Void, announce: (String) -> Void
    }
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private var input: NativeTextInput?,
        descriptor: UILibraryComposableOverlaysState.NativeField?
    private var pendingFocus: String?, effects: [UILibraryComposableOverlaysState.Effect] = []
    private var available = false, removed = false, placing = false, consuming = false,
        applying = false, synchronizing = false
    private var changed = false, focusChanged = false, frameTime = 0.0
    private var priorHover: String?
    private var suspendedFocus: (id: String, generation: UInt64)?
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
    }
    var isModal: Bool { available && !removed && hooks.read().activeModal != nil }
    var nativeViews: [NSView] { input.map { [$0.field] } ?? [] }
    var nativeInputIDs: Set<String> {
        guard available, !removed, let input, !input.field.isHidden,
            let id = input.field.identifier?.rawValue
        else { return [] }
        return [id]
    }
    private func time() -> Double {
        max(hooks.read().lastTime, synchronizing ? frameTime : hooks.clock())
    }
    private func owns(_ id: String) -> Bool {
        id.hasPrefix(UILibraryComposableOverlaysState.id + ".")
    }
    private func publish(_ proposed: UILibraryComposableOverlaysState, invalidate: Bool = true) {
        var state = proposed
        let incoming = state.takeEffects()
        hooks.write(state)
        effects.append(contentsOf: incoming)
        consume()
        if invalidate { hooks.invalidate() }
    }
    private func consume() {
        guard !removed, !consuming else { return }
        consuming = true
        defer { consuming = false }
        while !effects.isEmpty {
            let incoming = effects
            effects = []
            for effect in incoming {
                switch effect {
                case .focus(let id), .restoreFocus(let id): pendingFocus = id
                case .announce(let text): if available { hooks.announce(text) }
                case .toast: break  // The authored wrapper paints its one local toast.
                }
            }
        }
        finishFocus()
    }
    func synchronize(
        viewport: OneShotUI.Rect, at now: Double, available: Bool, resolveInk: (Ink) -> Ink
    ) {
        guard !removed, now.isFinite, now >= hooks.read().lastTime else { return }
        synchronizing = true
        frameTime = now
        self.available = available
        defer { synchronizing = false }
        let state = hooks.read(), field = state.nativeFields.first
        if !available, input?.focused == true, let descriptor {
            suspendedFocus = (descriptor.id, descriptor.generation)
        }
        placing = true
        if let field, let canvas {
            if let descriptor, descriptor.generation != field.generation {
                input?.remove()
                input = nil
                suspendedFocus = nil
            }
            descriptor = field
            if input == nil {
                input = NativeTextInput(
                    in: canvas, id: field.id, label: field.accessibilityLabel, placeholder: "",
                    value: field.text)
            }
            if let input {
                let generation = field.generation
                input.changed = { [weak self] in self?.nativeChanged(generation: generation) }
                input.selectionChanged = input.changed
                input.focusChanged = { [weak self] _ in
                    self?.nativeFocusChanged(generation: generation)
                }
                input.command = { [weak self] in
                    self?.nativeCommand($0, generation: generation) ?? false
                }
                input.synchronize(field.text)
                let raw = state.rename.content.fieldRect,
                    scale =
                        state.rename.panel.width > 0
                        ? state.rename.presentedPanel.width / state.rename.panel.width : 1,
                    r = field.rect
                let complete =
                    abs(r.width - raw.width * scale) < 0.5
                    && abs(r.height - raw.height * scale) < 0.5
                let content = OneShotUI.Rect(
                    r.x + 10 * scale, r.y + (r.height - 20.8 * scale) / 2,
                    max(0, r.width - 20 * scale), 20.8 * scale)
                input.place(
                    content, font: 13 * scale, alpha: state.rename.opacity, ink: resolveInk(.text),
                    hidden: !available || !state.rename.open || !complete
                        || !viewport.contains(content, tolerance: 0.01))
            }
        } else if let input {
            input.place(.init(0, 0, 0, 0), font: 13, ink: resolveInk(.text), hidden: true)
        }
        placing = false
        if changed {
            changed = false
            if let descriptor { nativeChanged(generation: descriptor.generation) }
        }
        if focusChanged {
            focusChanged = false
            if let descriptor { nativeFocusChanged(generation: descriptor.generation) }
        }
        publish(hooks.read(), invalidate: false)
        if available {
            if pendingFocus == nil, let suspendedFocus,
                suspendedFocus.generation == hooks.read().fieldGeneration, hooks.read().rename.open
            {
                pendingFocus = suspendedFocus.id
            }
            suspendedFocus = nil
            finishFocus()
        } else {
            pendingFocus = nil
        }
    }
    private func nativeChanged(generation: UInt64) {
        guard !removed, !applying, let input, let descriptor, descriptor.generation == generation
        else { return }
        if placing {
            changed = true
            return
        }
        guard !input.isComposing else { return }
        var state = hooks.read()
        guard
            state.updateNativeField(
                id: descriptor.id, text: input.text, generation: generation, at: time())
        else { return }
        publish(state)
    }
    private func nativeFocusChanged(generation: UInt64) {
        guard !removed, !applying, let input, let descriptor, descriptor.generation == generation
        else { return }
        if placing {
            focusChanged = true
            return
        }
        if !input.focused { nativeChanged(generation: generation) }
        let id = input.focused ? descriptor.id : nil
        if let id {
            hooks.setFocused(id)
        } else if hooks.focusedID() == descriptor.id {
            hooks.setFocused(nil)
        }
        var state = hooks.read()
        state.observeFocus(id, at: time())
        if let request = state.nativeFocus, request.id == id {
            _ = state.acknowledgeFocus(request, focused: id)
            pendingFocus = nil
        }
        publish(state)
    }
    private func nativeCommand(_ selector: Selector, generation: UInt64) -> Bool {
        guard let input, !input.isComposing, descriptor?.generation == generation else {
            return false
        }
        switch NSStringFromSelector(selector) {
        case "insertTab:": return tab(backward: false)
        case "insertBacktab:": return tab(backward: true)
        case "cancelOperation:": return sendKey("Escape")
        default: return false  // Name has no source form/implicit Enter-to-save.
        }
    }
    private func finishFocus() {
        guard available, !removed, !placing, !applying, let id = pendingFocus else { return }
        var accepted = false
        if id == descriptor?.id, let input {
            guard !input.field.isHidden else { return }
            applying = true
            input.focus()
            accepted = input.focused
            applying = false
        } else {
            accepted = hooks.focusCanvas(id)
        }
        guard accepted else { return }
        pendingFocus = nil
        hooks.setFocused(id)
        var state = hooks.read()
        state.observeFocus(id, at: time())
        if let request = state.nativeFocus, request.id == id {
            _ = state.acknowledgeFocus(request, focused: id)
        }
        publish(state, invalidate: false)
    }
    /// Flush before the source owner closes, rather than reading stale native
    /// text after its close/reset effects have already replaced the draft.
    private func preflight(toward id: String?) -> Bool {
        guard let input, input.focused, descriptor?.id != id else { return true }
        if let descriptor { nativeChanged(generation: descriptor.generation) }
        guard let canvas, canvas.window?.makeFirstResponder(canvas) == true else { return false }
        return true
    }
    @discardableResult func focus(_ id: String) -> Bool {
        guard !removed, available, owns(id) else { return false }
        guard preflight(toward: id) else { return false }
        pendingFocus = id
        finishFocus()
        return pendingFocus == nil
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        let id = hit.keyboardID ?? hit.value
        guard !removed, available, owns(id), hit.accessibility.enabled != false else { return false }
        guard preflight(toward: id) else { return true }
        if id == descriptor?.id {
            pendingFocus = id
            finishFocus()
            return true
        }
        if id.hasSuffix(".trigger"), !hooks.focusCanvas(id) { return true }
        var state = hooks.read()
        let handled = state.activate(id, at: time())
        if handled { publish(state) }
        return handled
    }
    private func sendKey(_ key: String, shift: Bool = false) -> Bool {
        if key == "Escape", !preflight(toward: nil) { return true }
        if let descriptor { nativeChanged(generation: descriptor.generation) }
        var state = hooks.read()
        let handled = state.key(key, focused: hooks.focusedID(), shift: shift, at: time())
        if handled { publish(state) }
        return handled
    }
    func tab(backward: Bool) -> Bool {
        guard isModal else { return false }
        return sendKey("Tab", shift: backward)
    }
    func key(_ event: NSEvent) -> Bool {
        guard !removed, available,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        let floatingEscape =
            event.keyCode == 53 && (hooks.read().tooltip.open || hooks.read().person.open)
        guard isModal || hooks.focusedID().map(owns) == true || floatingEscape else { return false }
        if input?.isComposing == true
            || (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true
        {
            return false
        }
        if event.keyCode == 48 { return tab(backward: event.modifierFlags.contains(.shift)) }
        let keys: [UInt16: String] = [53: "Escape", 36: "Enter", 76: "Enter", 49: " "]
        guard let key = keys[event.keyCode] else { return false }
        if input?.focused == true, key == "Enter" || key == " " { return false }
        return sendKey(key)
    }
    func pointerDown(_ event: NSEvent, hit: HitRegion?) -> Bool {
        guard available, !removed, let canvas else { return false }
        let point = canvas.convert(event.locationInWindow, from: nil)
        var target = hit.map { $0.keyboardID ?? $0.value }
        if let descriptor, descriptor.rect.contains(point.x, point.y),
            input?.field.isHidden == false
        {
            target = descriptor.id
        }
        guard preflight(toward: target) else { return true }
        var state = hooks.read()
        let before = [state.info.open, state.person.open, state.tooltip.open]
        let consumed = state.pointerDown(x: point.x, y: point.y, target: target, at: time())
        publish(
            state, invalidate: before != [state.info.open, state.person.open, state.tooltip.open])
        if consumed {
            hooks.invalidate()
            return true
        }
        if isModal {
            if target == descriptor?.id { return false }
            if let hit, owns(hit.value) { _ = activate(hit) }
            return true
        }
        return false
    }
    func hover(_ hit: HitRegion?, at point: CGPoint?) {
        guard available, !removed else { return }
        let state = hooks.read(), id = hit?.value
        let owner = "overlays.parts.info.owner", trigger = "overlays.parts.info.trigger"
        let person =
            point.map {
                state.person.available && state.person.mounted
                    && state.person.presentedPanel.contains($0.x, $0.y)
            } ?? false
        let target = person ? "overlays.parts.person.panel" : id
        if target == priorHover { return }
        var next = state
        if let priorHover, [owner, trigger, "overlays.parts.person.panel"].contains(priorHover) {
            next.hover(priorHover, inside: false, at: time())
        }
        if let target, [owner, trigger, "overlays.parts.person.panel"].contains(target) {
            next.hover(target, inside: true, at: time())
        }
        priorHover = target
        publish(next)
    }
    func scroll(_ event: NSEvent) -> Bool {
        guard isModal else { return false }
        let delta = -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20)
        if delta.isFinite,
            event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        {
            var state = hooks.read()
            if state.scrollModal(by: delta) { publish(state) }
        }
        return true
    }
    func cancel() -> Bool {
        guard isModal else { return false }
        _ = sendKey("Escape")
        return true
    }
    func remove(at now: Double) {
        guard !removed else { return }
        _ = preflight(toward: nil)
        input?.remove()
        input = nil
        descriptor = nil
        pendingFocus = nil
        effects = []
        var state = hooks.read()
        state.unmount(at: max(now, state.lastTime))
        hooks.write(state)
        removed = true
        available = false
    }
}
