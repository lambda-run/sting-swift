import StingAppKit
import OneShotUIAppKit
import AppKit
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Local native boundary for PagesSection. It consumes genuine gallery callbacks;
/// it creates no window, timer, event monitor, synthetic input, or service client.
@MainActor final class UILibraryPagesHost {
    struct Hooks {
        var takeEffects: () -> [UILibraryPagePortsState.Effect]
        var clock: () -> Double
        var read: () -> UILibraryPagePortsState
        var write: (UILibraryPagePortsState) -> Void
        var focusedID: () -> String?
        var setFocused: (String?) -> Void
        var focusCanvas: (String) -> Void
        var reveal: (OneShotUI.Rect) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
        var navigate: (Bool) -> Void
    }
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private var fields: [String: NativeTextInput] = [:],
        descriptions: [String: UICheckout.Editor] = [:]
    private var typography: [String: Typography] = [:], bodies: [Int: OneShotUI.Rect] = [:]
    private struct Typography: Equatable { let size: Double, mono: Bool }
    private var viewport = OneShotUI.Rect(0, 0, 0, 0), frameTime = 0.0, lastTime = 0.0
    private var available = false, removed = false, placing = false, synchronizing = false,
        consuming = false, resynchronize = false
    private var nativeTransaction = false, changedIDs = Set<String>(), focusIDs = Set<String>(),
        pendingFocus: String?, pendingReveal: OneShotUI.Rect?
    private var effects: [UILibraryPagePortsState.Effect] = [], hoveredPricing: String?,
        toastHovered = false
    private var toasts = UILibraryPageToastsState()
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
    }
    var nativeViews: [NSView] { fields.keys.sorted().compactMap { fields[$0]?.field } }
    var nativeInputIDs: Set<String> {
        Set(fields.compactMap { id, input in !removed && !input.field.isHidden ? id : nil })
    }
    var isAnimating: Bool { available && !removed && toasts.isAnimating }
    var nextDeadline: Double? { available && !removed ? toasts.nextDeadline : nil }
    var overlayPanels: [OneShotUI.Rect] {
        guard available, !removed else { return [] }
        return hooks.read().overlayPanels + toasts.bounds
    }
    var occlusion: (panels: [OneShotUI.Rect], above: [NSView]) { (overlayPanels, []) }
    private func time() -> Double { synchronizing ? frameTime : hooks.clock() }
    private func owns(_ id: String) -> Bool {
        id.hasPrefix("pages.pricing.") || id.hasPrefix("pages.checkout.")
            || id.hasPrefix("pages.profile.") || id.hasPrefix("pages.checklist.")
            || id.hasPrefix("pages.toast.")
    }
    private static func fits(_ rect: OneShotUI.Rect, in clip: OneShotUI.Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height, clip.x, clip.y, clip.width, clip.height]
            .allSatisfy(\.isFinite) && rect.width > 0 && rect.height > 0
            && clip.contains(rect, tolerance: 0.01)
    }
    private func describe(_ state: UILibraryPagePortsState) -> [UICheckout.Editor] {
        bodies[136] == nil ? [] : state.editors
    }
    private func makeField(_ d: UICheckout.Editor) -> NativeTextInput? {
        guard let canvas else { return nil }
        let id = d.id,
            input = NativeTextInput(
                in: canvas, id: id, label: d.label, placeholder: d.placeholder, value: d.text)
        input.changed = { [weak self] in self?.nativeChanged(id) }
        input.selectionChanged = { [weak self] in self?.nativeChanged(id) }
        input.focusChanged = { [weak self] _ in self?.nativeFocusChanged(id) }
        input.command = { [weak self] selector in self?.nativeCommand(selector, id: id) ?? false }
        return input
    }
    func synchronize(
        bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, at now: Double, available: Bool,
        reducedMotion: Bool = false, resolveInk: (Ink) -> Ink
    ) {
        guard !removed, now.isFinite, now >= lastTime,
            [viewport.x, viewport.y, viewport.width, viewport.height].allSatisfy(\.isFinite),
            viewport.width >= 0, viewport.height >= 0
        else { return }
        if synchronizing {
            resynchronize = true
            return
        }
        synchronizing = true
        defer {
            synchronizing = false
            if resynchronize {
                resynchronize = false
                hooks.invalidate()
            }
        }
        self.bodies = bodies
        self.viewport = viewport
        frameTime = now
        lastTime = now
        toasts.advance(
            at: now, available: available, reducedMotion: reducedMotion, viewport: viewport,
            paused: toastHovered || hooks.focusedID()?.hasPrefix("pages.toast.") == true)
        self.available = available
        let descriptors = describe(hooks.read())
        descriptions = Dictionary(
            descriptors.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        placing = true
        for d in descriptors where fields[d.id] == nil { fields[d.id] = makeField(d) }
        for id in fields.keys.sorted() {
            guard let input = fields[id] else { continue }
            if let d = descriptions[id] {
                let clip = d.clip.clipped(to: bodies[136] ?? viewport),
                    hidden =
                        !available || !d.enabled || !d.opacity.isFinite || d.opacity <= 0.001
                        || !Self.fits(d.rect, in: viewport) || !Self.fits(d.rect, in: clip)
                // synchronize is quiet and refuses marked-text replacement.
                input.synchronize(d.text, placeholder: d.placeholder)
                input.place(
                    d.rect, font: d.fontSize, mono: d.mono, alpha: d.opacity,
                    ink: resolveInk(.text), hidden: hidden)
                typography[id] = Typography(size: d.fontSize, mono: d.mono)
            } else {
                let r = input.field.frame
                input.place(
                    .init(r.minX, r.minY, r.width, r.height), font: typography[id]?.size ?? 13,
                    mono: typography[id]?.mono ?? false, ink: resolveInk(.text), hidden: true)
            }
        }
        placing = false
        flushNativeCallbacks()
        // Native resignation/IME callbacks may have published a newer aggregate.
        // Drain that fresh value rather than writing the pre-placement snapshot.
        effects.append(contentsOf: hooks.takeEffects())
        consume(at: now)
        if available { finishPendingFocus() }
        // Retain detached fields: they own raw drafts/UTF-16 ranges until the
        // source step mounts again. Unavailability never means source unmount.
    }
    private func flushNativeCallbacks() {
        let changed = changedIDs.sorted()
        changedIDs.removeAll()
        for id in changed { nativeChanged(id) }
        let focused = focusIDs.sorted()
        focusIDs.removeAll()
        for id in focused { nativeFocusChanged(id) }
    }
    private func nativeChanged(_ id: String) {
        guard !removed, !nativeTransaction, let input = fields[id] else { return }
        if placing {
            changedIDs.insert(id)
            return
        }
        // React's composition transaction is still owned by the native editor.
        guard !input.isComposing else { return }
        let now = time()
        guard now.isFinite else { return }
        let raw = input.text, selection = input.selection
        var candidate = hooks.read()
        guard now >= candidate.checkout.lastTime else { return }
        let edit = candidate.checkout.input(
            field: id, text: raw, selection: selection, isComposing: false, at: now)
        guard edit.accepted else { return }
        if edit.text != raw || edit.selection != selection {
            nativeTransaction = true
            let accepted: Bool
            if input.focused && !input.field.isHidden {
                accepted = input.apply(edit)
            } else {
                input.synchronize(edit.text, selection: edit.selection)
                accepted = true
            }
            nativeTransaction = false
            guard accepted else { return }
        }
        publish(candidate, at: now)
    }
    private func nativeFocusChanged(_ id: String) {
        guard !removed, let input = fields[id] else { return }
        if placing {
            focusIDs.insert(id)
            return
        }
        if input.focused {
            if pendingFocus != id {
                pendingFocus = nil
                pendingReveal = nil
            }
            hooks.setFocused(id)
        } else if hooks.focusedID() == id {
            hooks.setFocused(nil)
        }
        focusChanged()
    }
    private func publish(
        _ proposed: UILibraryPagePortsState, at now: Double, invalidate: Bool = true
    ) {
        guard now.isFinite else { return }
        var state = proposed
        effects += state.takeEffects()
        hooks.write(state)
        consume(at: now)
        if invalidate { hooks.invalidate() }
    }
    private func consume(at now: Double) {
        guard !consuming else { return }
        consuming = true
        defer { consuming = false }
        while !effects.isEmpty {
            let batch = effects
            effects = []
            for effect in batch {
                switch effect {
                case .focus(let id), .focusReveal(let id): requestFocus(id)
                case .toast(let title, let description, let tone):
                    toasts.enqueue(title: title, description: description, tone: tone, at: now)
                    let word =
                        tone == .information
                        ? "Info"
                        : tone == .danger ? "Error" : tone == .warning ? "Warning" : "Success"
                    hooks.announce(
                        word + ": " + title + (description.isEmpty ? "" : ". " + description))
                default: break  // Showcase callback payloads have no external side effect.
                }
            }
        }
    }
    private func requestFocus(_ id: String) {
        pendingFocus = id
        pendingReveal = nil
        if let d = describe(hooks.read()).first(where: { $0.id == id }) {
            revealPending(d.rect)
        } else if let body = bodies[136], id.hasPrefix("pages.checkout.") {
            revealPending(hooks.read().checkout.contentBounds(in: body))
        }
        hooks.invalidate()
    }
    private func revealPending(_ rect: OneShotUI.Rect) {
        guard pendingReveal != rect else { return }
        pendingReveal = rect
        hooks.reveal(rect)
    }
    private func finishPendingFocus() {
        guard available, let id = pendingFocus else { return }
        if let input = fields[id], descriptions[id] != nil {
            guard !input.field.isHidden else {
                if let d = descriptions[id] { revealPending(d.rect) }
                return
            }
            pendingFocus = nil
            pendingReveal = nil
            input.focus()
            if input.focused { hooks.setFocused(id) } else { pendingFocus = id }
            return
        }
        guard let hit = authoredHits().first(where: { $0.value == id && $0.acceptsInput }) else {
            return
        }
        pendingFocus = nil
        pendingReveal = nil
        hooks.focusCanvas(id)
        hooks.reveal(hit.rect)
        focusChanged()
    }
    private func authoredHits() -> [HitRegion] {
        let state = hooks.read()
        var list = DisplayList(width: viewport.width, height: viewport.height)
        for index in 135...138 {
            if let body = bodies[index] {
                state.draw(index, in: body, nativeInputs: nativeInputIDs, into: &list)
            }
        }
        state.drawOverlays(into: &list)
        toasts.draw(focused: hooks.focusedID(), hovered: nil, into: &list)
        return list.hits
    }
    @discardableResult func focus(_ id: String) -> Bool {
        guard available, !removed, owns(id) else { return false }
        if fields[id] != nil || describe(hooks.read()).contains(where: { $0.id == id }) {
            requestFocus(id)
            return true
        }
        guard let hit = authoredHits().first(where: { $0.value == id && $0.acceptsInput }) else {
            return false
        }
        pendingFocus = nil
        pendingReveal = nil
        hooks.focusCanvas(id)
        hooks.reveal(hit.rect)
        focusChanged()
        hooks.invalidate()
        return true
    }
    /// Call after every global focus change, including leaving PagesSection.
    func focusChanged() {
        guard !removed else { return }
        let now = time()
        guard now.isFinite else { return }
        toasts.pause(toastHovered || hooks.focusedID()?.hasPrefix("pages.toast.") == true, at: now)
        hooks.invalidate()
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        guard available, !removed, owns(hit.value), hit.acceptsInput,
            authoredHits().contains(where: { $0.value == hit.value && $0.acceptsInput })
        else { return false }
        if fields[hit.value] != nil { return focus(hit.value) }
        pendingFocus = nil
        pendingReveal = nil
        // Resign first; synchronous field callbacks publish the committed draft.
        if fields.values.contains(where: { $0.focused }) { hooks.focusCanvas(hit.value) }
        // AppKit may refuse resignation while validating or composing. Consume
        // the click without advancing the page until the actual editor releases.
        if fields.values.contains(where: { $0.focused || $0.isComposing }) { return true }
        let now = time()
        guard now.isFinite else { return false }
        if toasts.activate(hit.value, at: now) {
            hooks.invalidate()
            return true
        }
        var state = hooks.read()
        let handled = state.activate(hit.value, at: now)
        guard handled else { return false }
        let restoreCountry =
            hit.value.hasPrefix("pages.checkout.country.")
            && state.checkout.checkout.countryMenu == nil
        publish(state, at: now)
        if restoreCountry { requestFocus("pages.checkout.country") }
        return true
    }
    private func nativeCommand(_ selector: Selector, id: String) -> Bool {
        guard available, !removed, let input = fields[id], !input.isComposing else { return false }
        switch NSStringFromSelector(selector) {
        case "insertTab:", "insertBacktab:":
            pendingFocus = nil
            hooks.navigate(NSStringFromSelector(selector) == "insertBacktab:")
            return true
        case "cancelOperation:":
            if hooks.read().checkout.checkout.countryMenu != nil { return countryKey("Escape") }
            pendingFocus = nil
            hooks.focusCanvas(id)
            return true
        case "insertNewline:", "insertNewlineIgnoringFieldEditor:":
            if id == "pages.checkout.promo" {
                nativeChanged(id)
                var state = hooks.read()
                let now = time()
                state.checkout.activate("pages.checkout.apply", at: now)
                publish(state, at: now)
            }
            return true  // Only the source promo form submits on Enter.
        default: return false
        }
    }
    private func countryKey(_ key: String) -> Bool {
        var state = hooks.read()
        let now = time()
        guard now.isFinite else { return false }
        let handled = state.checkout.key(key, focused: hooks.focusedID(), at: now)
        guard handled else { return false }
        let closed = state.checkout.checkout.countryMenu == nil
        publish(state, at: now)
        if closed { requestFocus("pages.checkout.country") }
        return true
    }
    func key(_ event: NSEvent) -> Bool {
        guard available, !removed, event.type == .keyDown,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        if let entry = fields.first(where: { $0.value.focused }) {
            guard !entry.value.isComposing else { return false }
            switch event.keyCode {
            case 36, 76: return nativeCommand(NSSelectorFromString("insertNewline:"), id: entry.key)
            case 48:
                return nativeCommand(
                    NSSelectorFromString(
                        event.modifierFlags.contains(.shift) ? "insertBacktab:" : "insertTab:"),
                    id: entry.key)
            case 53: return nativeCommand(NSSelectorFromString("cancelOperation:"), id: entry.key)
            default: return false
            }
        }
        if event.keyCode == 48, hooks.read().checkout.checkout.countryMenu != nil {
            var state = hooks.read()
            let now = time()
            state.checkout.activate("pages.checkout.dismissCountry", at: now)
            publish(state, at: now)
            pendingFocus = nil
            hooks.navigate(event.modifierFlags.contains(.shift))
            return true
        }
        let keys: [UInt16: String] = [
            123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp", 115: "Home",
            119: "End", 36: "Enter", 76: "Enter", 49: " ", 53: "Escape",
        ]
        guard let key = keys[event.keyCode] else { return false }
        if hooks.read().checkout.checkout.countryMenu != nil { return countryKey(key) }
        guard let id = hooks.focusedID(), owns(id) else { return false }
        if id == "pages.checkout.country", ["ArrowDown", "ArrowUp"].contains(key) {
            var state = hooks.read()
            let now = time()
            state.checkout.activate(id, at: now)
            publish(state, at: now)
            return true
        }
        var state = hooks.read()
        let now = time()
        let handled = state.key(key, focused: id, at: now)
        if handled {
            publish(state, at: now)
            if id.hasPrefix("pages.profile.tab."),
                let target = state.profile.model.navigation.focusedID
            {
                requestFocus("pages.profile.tab." + target)
            }
            return true
        }
        guard key == "Enter" || key == " ",
            let hit = authoredHits().first(where: { $0.value == id && $0.acceptsInput })
        else { return false }
        return activate(hit)
    }
    func hover(_ hit: HitRegion?, at point: CGPoint?) {
        guard available, !removed else { return }
        let pricing = hit?.value.hasPrefix("pages.pricing.") == true ? hit?.value : nil,
            overToast =
                point.map { point in toasts.bounds.contains { $0.contains(point.x, point.y) } }
                ?? false
        let now = time()
        guard now.isFinite else { return }
        if pricing != hoveredPricing {
            hoveredPricing = pricing
            var state = hooks.read()
            state.hover(pricing, at: now)
            publish(state, at: now)
        }
        if overToast != toastHovered {
            toastHovered = overToast
            toasts.pause(overToast || hooks.focusedID()?.hasPrefix("pages.toast.") == true, at: now)
            hooks.invalidate()
        }
    }
    func pointerDown(at point: CGPoint, hit: HitRegion?) {
        guard available, !removed else { return }
        pendingFocus = nil
        pendingReveal = nil
        let state = hooks.read()
        guard state.checkout.checkout.countryMenu != nil else { return }
        let inside =
            hit?.value == "pages.checkout.country"
            || hit?.value.hasPrefix("pages.checkout.country.") == true
            || state.overlayPanels.contains { $0.contains(point.x, point.y) }
        if !inside {
            var next = hooks.read()
            let now = time()
            next.checkout.activate("pages.checkout.dismissCountry", at: now)
            publish(next, at: now)
        }
    }
    func scroll(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard available, !removed,
            event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
            hooks.read().overlayPanels.contains(where: { $0.contains(point.x, point.y) })
        else { return false }
        let delta = -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20)
        guard delta.isFinite else { return false }
        var state = hooks.read()
        let now = time()
        state.checkout.scrollCountry(pixels: delta, at: now)
        publish(state, at: now)
        return true
    }
    func drawOverlays(focused: String? = nil, hovered: String? = nil, into list: inout DisplayList)
    {
        guard available, !removed else { return }
        toasts.draw(focused: focused, hovered: hovered, into: &list)
    }
    func dismiss() {
        guard !removed else { return }
        pendingFocus = nil
        pendingReveal = nil
        hoveredPricing = nil
        var state = hooks.read()
        let now = time()
        state.hover(nil, at: now)
        state.checkout.activate("pages.checkout.dismissCountry", at: now)
        publish(state, at: now)
    }
    func remove() {
        guard !removed else { return }
        placing = true
        // Commit existing native edits before disabling their callbacks.
        for id in fields.keys.sorted() { nativeChanged(id) }
        placing = false
        flushNativeCallbacks()
        removed = true
        for input in fields.values {
            input.changed = nil
            input.selectionChanged = nil
            input.focusChanged = nil
            input.command = nil
            input.remove()
        }
        fields = [:]
        descriptions = [:]
        typography = [:]
        effects = []
        available = false
        pendingFocus = nil
        pendingReveal = nil
        toasts.clear()
    }
}
