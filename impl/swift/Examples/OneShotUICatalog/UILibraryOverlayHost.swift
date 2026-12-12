import StingAppKit
import OneShotUIAppKit
import AppKit
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Native boundary for cards131–134 and the catalog's shared CmdK owner. All
/// events come from existing window callbacks; this owns no monitor or clock pump.
/// Native focus/IME/VoiceOver runtime checks remain unverified here; the worker
/// authored source only and never launched, focused or drove the user's desktop.
@MainActor final class UILibraryOverlayHost {
    struct Hooks {
        var clock: () -> Double
        var read: () -> UILibraryOverlayPortsState
        var write: (UILibraryOverlayPortsState) -> Void
        var focusedID: () -> String?
        var setFocused: (String?) -> Void
        var focusCanvas: (String) -> Bool
        var reveal: (OneShotUI.Rect) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
        var run: (String) -> Void
        var loadRecentIDs: (String) -> [String] = { _ in [] }
        var saveRecentIDs: (String, [String]) -> Void = { _, _ in }
    }
    private enum Owner: Hashable, CaseIterable { case basic, advanced }
    private final class Session {
        weak var responder: NSResponder?
        let id: String?
        init(responder: NSResponder?, id: String?) {
            self.responder = responder
            self.id = id
        }
    }
    private enum Event {
        case palette(Owner, UICommandPalette.Effect)
        case alert(UIAsyncAlertDialog.Effect)
        case tour(UIOnboardingTour.Effect)
    }
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private let partsHost: UILibraryOverlayPartsHost
    private var fields: [Owner: NativeTextInput] = [:], sessions: [Owner: Session] = [:],
        alertSession: Session?
    private var pendingFocus: String?, restoring: [Owner: Int] = [:], queue: [Event] = []
    private var viewport = OneShotUI.Rect(0, 0, 0, 0), bodies: [Int: OneShotUI.Rect] = [:],
        frameTime = 0.0
    private var suspendedFocus: String?
    private var loadedRecentKeys = Set<String>()
    private var available = false, removed = false, synchronizing = false, placing = false,
        consuming = false
    private var changed = Set<Owner>(), focusChanged = Set<Owner>(),
        announcements: [Owner: String] = [:], toastHovered = false
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
        partsHost = UILibraryOverlayPartsHost(
            in: canvas,
            hooks: .init(
                clock: hooks.clock, read: { hooks.read().parts },
                write: { parts in
                    var state = hooks.read()
                    state.parts = parts
                    hooks.write(state)
                }, focusedID: hooks.focusedID, setFocused: hooks.setFocused,
                focusCanvas: hooks.focusCanvas, invalidate: hooks.invalidate,
                announce: hooks.announce))
    }
    var isModal: Bool { available && !removed && hooks.read().isModal }
    var modalTitle: String? {
        guard isModal else { return nil }
        switch hooks.read().activeModal {
        case .alert: return "Revoke the production API key?"
        case .basic, .advanced: return "Command palette"
        case .parts: return hooks.read().parts.modalTitle
        case nil: return nil
        }
    }
    var nativeInputIDs: Set<String> {
        Set(
            fields.values.filter { !$0.field.isHidden }.compactMap { $0.field.identifier?.rawValue }
        ).union(partsHost.nativeInputIDs)
    }
    var nativeViews: [NSView] {
        fields.values.filter { !$0.field.isHidden }.map(\.field)
            + partsHost.nativeViews.filter { !$0.isHidden }
    }
    var overlayPanels: [OneShotUI.Rect] {
        guard available, !removed else { return [] }
        return hooks.read().overlayPanels
    }
    private func time() -> Double { synchronizing ? frameTime : hooks.clock() }
    private func palette(_ owner: Owner, _ state: UILibraryOverlayPortsState)
        -> UILibraryCommandPalettesState
    { owner == .basic ? state.basic : state.advanced }
    private func owner(_ id: String) -> Owner? {
        if id.hasPrefix("overlays.palette.basic.") { return .basic }
        if id.hasPrefix("overlays.palette.async.") { return .advanced }
        return nil
    }
    private func owns(_ id: String) -> Bool {
        id.hasPrefix("overlays.tour.") || id.hasPrefix("overlays.palette.")
            || id.hasPrefix("overlays.alert.async.") || id.hasPrefix("overlays.parts.")
    }
    private func activeOwner(_ state: UILibraryOverlayPortsState) -> Owner? {
        switch state.activeModal {
        case .basic: .basic
        case .advanced: .advanced
        default: nil
        }
    }
    private func capture() -> Session {
        let responder = canvas?.window?.firstResponder
        func field(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.currentEditor() === responder {
                return field
            }
            for child in view.subviews { if let found = field(in: child) { return found } }
            return nil
        }
        // A shared field editor is transient; store its owning text control.
        // Fall back to the canvas if a custom transient editor has no owner.
        let target: NSResponder?
        if let editor = responder as? NSTextView, editor.isFieldEditor {
            let owner: NSResponder? = canvas.flatMap { field(in: $0) }
            target = owner ?? (editor.delegate as? NSResponder) ?? canvas
        } else {
            target = responder
        }
        return Session(responder: target, id: hooks.focusedID())
    }
    private func capture(_ owner: Owner) {
        if sessions[owner] == nil { sessions[owner] = capture() }
    }
    private func edit(
        _ owner: Owner, at now: Double, _ action: (inout UILibraryCommandPalettesState) -> Void
    ) {
        var state = hooks.read()
        if owner == .basic { action(&state.basic) } else { action(&state.advanced) }
        publish(state, at: now)
    }
    private func publish(
        _ proposed: UILibraryOverlayPortsState, at now: Double, invalidate: Bool = true
    ) {
        var state = proposed
        queue += state.basic.takeEffects().map { .palette(.basic, $0) }
        queue += state.advanced.takeEffects().map { .palette(.advanced, $0) }
        queue += state.alert.takeEffects().map { .alert($0) }
        queue += state.tour.takeEffects().map { .tour($0) }
        hooks.write(state)
        consume(at: now)
        if invalidate { hooks.invalidate() }
    }
    private func consume(at now: Double) {
        guard !consuming else { return }
        consuming = true
        defer { consuming = false }
        while !queue.isEmpty {
            let event = queue.removeFirst()
            switch event {
            case .palette(let owner, let effect):
                switch effect {
                case .modalChanged(true): capture(owner)
                case .focusSearch: pendingFocus = palette(owner, hooks.read()).editorID
                case .restoreFocus(let token):
                    restoring[owner] = token
                    restore(owner, at: now)
                case .run(let action): hooks.run(action)
                case .persistRecents(let key, let ids): hooks.saveRecentIDs(key, ids)
                default: break  // Deterministic providers remain local.
                }
            case .alert(let effect):
                switch effect {
                case .focus(let target):
                    pendingFocus =
                        UILibraryAsyncAlertDialogState.id + "."
                        + (target == .cancel ? "cancel" : target == .confirm ? "confirm" : "dialog")
                case .restoreFocus:
                    if let session = alertSession, restore(session) { alertSession = nil }
                case .announce(let text): if available { hooks.announce(text) }
                default: break
                }
            case .tour(.focusNext):
                guard available, let body = bodies[131],
                    let g = hooks.read().tour.model.layout(
                        in: hooks.read().tour.contentBounds(in: body))
                else { continue }
                hooks.reveal(g.next)
                // Readiness requests focus once. A reveal can move the body;
                // keep the request until a real subsequent placement accepts it.
                pendingFocus = UILibraryOnboardingTourState.id + ".next"
            case .tour: break
            }
        }
    }
    private func restore(_ session: Session) -> Bool {
        guard available, let canvas, let window = canvas.window else { return false }
        var accepted = false
        if let target = session.responder, let view = target as? NSView, view.window === window,
            !view.isHiddenOrHasHiddenAncestor
        {
            accepted = window.makeFirstResponder(target)
            if accepted, let field = target as? NSTextField {
                accepted = field.currentEditor() === window.firstResponder
            } else if accepted {
                accepted = window.firstResponder === target
            }
        }
        if !accepted {
            accepted = window.makeFirstResponder(canvas) && window.firstResponder === canvas
        }
        if accepted { hooks.setFocused(session.id) }
        return accepted
    }
    private func restore(_ owner: Owner, at now: Double) {
        guard let token = restoring[owner], let session = sessions[owner], restore(session) else {
            return
        }
        restoring[owner] = nil
        sessions[owner] = nil
        // A chosen action is released only after the native responder check.
        edit(owner, at: now) { $0.didRestoreFocus(token: token, at: now) }
    }
    private func makeField(_ owner: Owner) -> NativeTextInput? {
        guard let canvas else { return nil }
        let model = palette(owner, hooks.read()),
            input = NativeTextInput(
                in: canvas, id: model.editorID, label: model.model.searchLabel,
                placeholder: model.model.searchPlaceholder, value: model.editorText)
        input.changed = { [weak self] in self?.nativeChanged(owner) }
        input.selectionChanged = { [weak self] in self?.nativeChanged(owner) }
        input.focusChanged = { [weak self] _ in self?.nativeFocusChanged(owner) }
        input.command = { [weak self] in self?.nativeCommand($0, owner: owner) ?? false }
        input.field.setAccessibilityRole(.comboBox)
        return input
    }
    func synchronize(
        bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, at now: Double, available: Bool,
        resolveInk: (Ink) -> Ink
    ) {
        guard !removed, now.isFinite else { return }
        self.bodies = bodies
        self.viewport = viewport
        self.available = available
        frameTime = now
        synchronizing = true
        defer { synchronizing = false }
        if let key = hooks.read().advanced.model.recentKey, !key.isEmpty,
            !loadedRecentKeys.contains(key)
        {
            loadedRecentKeys.insert(key)
            var restored = hooks.read()
            restored.advanced.synchronizeRecentIDs(hooks.loadRecentIDs(key), at: now)
            publish(restored, at: now, invalidate: false)
        }
        let state = hooks.read(), active = activeOwner(state)
        let admitsParts = state.activeModal == nil || state.activeModal == .parts
        partsHost.synchronize(
            viewport: viewport, at: now, available: available && admitsParts, resolveInk: resolveInk
        )
        if !available, let owner = fields.first(where: { $0.value.focused })?.key {
            suspendedFocus = palette(owner, state).editorID
        }
        placing = true
        for owner in Owner.allCases {
            let palette = palette(owner, state)
            if palette.isOpen, fields[owner] == nil { fields[owner] = makeField(owner) }
            guard let input = fields[owner] else { continue }
            if let g = palette.model.layout {
                let s = palette.model.panelScale, cx = g.panel.x + g.panel.width / 2,
                    cy = g.panel.y + g.panel.height / 2
                let r = OneShotUI.Rect(
                    cx + (g.input.x - cx) * s,
                    cy + (g.input.y + 14 - cy) * s + palette.model.panelY, g.input.width * s, 24 * s
                )
                input.synchronize(palette.editorText, placeholder: palette.model.searchPlaceholder)
                input.field.setAccessibilityLabel(palette.model.searchLabel)
                input.field.setAccessibilityExpanded(palette.isOpen)
                input.field.setAccessibilityHelp(
                    "Up and Down move through results. Enter runs or opens. Escape closes.")
                let fits = viewport.contains(r) && r.width > 0 && r.height > 0
                input.place(
                    r, font: 16 * s, alpha: palette.model.panelOpacity, ink: resolveInk(.text),
                    hidden: !available || active != owner || !palette.isOpen || !fits)
            } else {
                input.place(.init(0, 0, 0, 0), font: 16, ink: resolveInk(.text), hidden: true)
            }
        }
        placing = false
        let edits = changed
        changed = []
        for owner in edits { nativeChanged(owner) }
        let focuses = focusChanged
        focusChanged = []
        for owner in focuses { nativeFocusChanged(owner) }
        var prepared = hooks.read()
        prepared.alert.pauseToasts(
            toastHovered
                || hooks.focusedID()?.hasPrefix(UILibraryAsyncAlertDialogState.id + ".toast.")
                    == true,
            at: now)
        publish(prepared, at: now, invalidate: false)
        if !available {
            pendingFocus = nil
            return
        }
        for owner in Array(restoring.keys) { restore(owner, at: now) }
        if !hooks.read().alert.open, let session = alertSession, restore(session) {
            alertSession = nil
        }
        if pendingFocus == nil, let id = suspendedFocus, let owner = owner(id),
            palette(owner, hooks.read()).isOpen
        {
            pendingFocus = id
        }
        suspendedFocus = nil
        finishFocus()
        for owner in Owner.allCases {
            let palette = palette(owner, hooks.read()),
                announcement = palette.model.resultAnnouncement
            if palette.isOpen, !announcement.isEmpty, announcements[owner] != announcement {
                announcements[owner] = announcement
                hooks.announce(announcement)
            }
        }
    }
    private func nativeChanged(_ owner: Owner) {
        guard !removed, let input = fields[owner] else { return }
        if placing {
            changed.insert(owner)
            return
        }
        guard palette(owner, hooks.read()).editorText != input.text else { return }
        let now = time()
        edit(owner, at: now) { $0.input(input.text, at: now) }
    }
    private func nativeFocusChanged(_ owner: Owner) {
        guard !removed, let input = fields[owner] else { return }
        if placing {
            focusChanged.insert(owner)
            return
        }
        let id = palette(owner, hooks.read()).editorID
        if input.focused {
            hooks.setFocused(id)
        } else if hooks.focusedID() == id {
            hooks.setFocused(nil)
        }
        var state = hooks.read()
        state.alert.pauseToasts(
            toastHovered
                || hooks.focusedID()?.hasPrefix(UILibraryAsyncAlertDialogState.id + ".toast.")
                    == true,
            at: time())
        publish(state, at: time(), invalidate: false)
    }
    private func finishFocus() {
        guard let id = pendingFocus else { return }
        if let owner = owner(id), id == palette(owner, hooks.read()).editorID,
            let input = fields[owner]
        {
            guard !input.field.isHidden else { return }
            input.focus()
            if input.focused {
                pendingFocus = nil
                hooks.setFocused(id)
            }
        } else if hooks.focusCanvas(id) {
            pendingFocus = nil
        }
    }
    func openCatalog() {
        guard available, !removed, !isModal else { return }
        capture(.basic)
        let now = time()
        edit(.basic, at: now) { $0.setOpen(true, at: now) }
    }
    @discardableResult func focus(_ id: String) -> Bool {
        guard available, !removed, owns(id) else { return false }
        if id.hasPrefix("overlays.parts.") { return partsHost.focus(id) }
        pendingFocus = id
        finishFocus()
        var state = hooks.read()
        state.alert.pauseToasts(
            toastHovered || id.hasPrefix(UILibraryAsyncAlertDialogState.id + ".toast."), at: time())
        publish(state, at: time())
        return true
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        guard available, !removed, owns(hit.value), hit.accessibility.enabled != false else {
            return false
        }
        let now = time(), initial = hooks.read()
        if hit.value.hasPrefix(UILibraryAsyncAlertDialogState.id + ".toast.") {
            var state = initial
            let handled = state.alert.activate(hit.value, at: now)
            if handled { publish(state, at: now) }
            return handled
        }
        if let active = initial.activeModal {
            switch active {
            case .basic: guard owner(hit.value) == .basic else { return true }
            case .advanced: guard owner(hit.value) == .advanced else { return true }
            case .alert:
                guard hit.value.hasPrefix(UILibraryAsyncAlertDialogState.id + ".") else {
                    return true
                }
            case .parts: guard hit.value.hasPrefix("overlays.parts.") else { return true }
            }
        }
        if hit.value.hasPrefix("overlays.parts.") { return partsHost.activate(hit) }
        if let owner = owner(hit.value) {
            if hit.value == palette(owner, initial).editorID {
                pendingFocus = hit.value
                finishFocus()
                hooks.invalidate()
                return true
            }
            if hit.value.hasSuffix(".open") {
                _ = hooks.focusCanvas(hit.value)
                capture(owner)
            } else if hit.value.contains(".option.") || hit.value.contains(".back.")
                || hit.value.hasSuffix(".suggest")
            {
                _ = hooks.focusCanvas(hit.value)
            }
            var result = false
            edit(owner, at: now) { result = $0.activate(hit.value, at: now) }
            finishFocus()
            return result
        }
        var state = hooks.read(), handled = false
        if hit.value.hasPrefix(UILibraryAsyncAlertDialogState.id + ".") {
            if hit.value.hasSuffix(".trigger") {
                _ = hooks.focusCanvas(hit.value)
                alertSession = capture()
            } else if hit.value.hasSuffix(".cancel") || hit.value.hasSuffix(".confirm") {
                _ = hooks.focusCanvas(hit.value)
            }
            state = hooks.read()
            handled = state.alert.activate(hit.value, at: now)
        } else {
            if hit.value != UILibraryOnboardingTourState.id + ".dialog" {
                _ = hooks.focusCanvas(hit.value)
            }
            state = hooks.read()
            handled = state.tour.activate(hit.value, at: now)
        }
        if handled {
            publish(state, at: now)
            finishFocus()
        }
        return handled
    }
    /// Called by the existing local mouse monitor, including clicks delivered
    /// straight to a native NSTextField. Own native input receives the real event.
    func pointerDown(_ event: NSEvent, hit: HitRegion?) -> Bool {
        if partsHost.pointerDown(event, hit: hit) { return true }
        if case .parts? = hooks.read().activeModal { return false }  // genuine Name field receives its event
        guard isModal else { return false }
        if let hit, let owner = owner(hit.value),
            hit.value == palette(owner, hooks.read()).editorID, let input = fields[owner],
            !input.field.isHidden
        {
            return false
        }
        if let hit { _ = activate(hit) }
        return true
    }
    @discardableResult func cancel() -> Bool {
        guard isModal else { return false }
        let now = time()
        if case .parts? = hooks.read().activeModal { return partsHost.cancel() }
        if let owner = activeOwner(hooks.read()) { return paletteKey(.escape, owner: owner) }
        var state = hooks.read()
        _ = state.alert.key("Escape", focused: hooks.focusedID(), at: now)
        publish(state, at: now)
        return true
    }
    private func nativeCommand(_ selector: Selector, owner: Owner) -> Bool {
        guard isModal, let input = fields[owner], !input.isComposing else { return false }
        switch NSStringFromSelector(selector) {
        case "insertTab:": return tab(backward: false)
        case "insertBacktab:": return tab(backward: true)
        case "moveUp:": return paletteKey(.up, owner: owner)
        case "moveDown:": return paletteKey(.down, owner: owner)
        case "insertNewline:", "insertNewlineIgnoringFieldEditor:":
            return paletteKey(.enter, owner: owner)
        case "cancelOperation:": return paletteKey(.escape, owner: owner)
        case "deleteBackward:":
            return palette(owner, hooks.read()).editorText.isEmpty
                && !palette(owner, hooks.read()).model.pages.isEmpty
                ? paletteKey(.backspace, owner: owner) : false
        default: return false
        }
    }
    private func paletteKey(_ key: UICommandPalette.Key, owner: Owner) -> Bool {
        let now = time()
        var handled = false
        edit(owner, at: now) {
            handled = $0.key(key, at: now, isComposing: fields[owner]?.isComposing == true)
        }
        return handled
    }
    @discardableResult func tab(backward: Bool) -> Bool {
        guard isModal else { return false }
        let state = hooks.read(), now = time()
        if case .parts? = state.activeModal { return partsHost.tab(backward: backward) }
        if case .alert? = state.activeModal {
            var next = state
            _ = next.alert.key("Tab", focused: hooks.focusedID(), shift: backward, at: now)
            publish(next, at: now)
            finishFocus()
            return true
        }
        guard let owner = activeOwner(state) else { return true }
        let palette = palette(owner, state)
        // Result buttons have source tabIndex=-1. Breadcrumbs, search and the
        // empty-state suggestion form the actual modal Tab sequence.
        var ids =
            palette.model.pages.indices.map { palette.id + ".back.\($0)" } + [palette.editorID]
        if palette.model.list.isEmpty, !palette.model.loading, palette.model.currentError == nil,
            palette.model.pages.isEmpty, !palette.model.suggestedQuery.isEmpty
        {
            ids.append(palette.id + ".suggest")
        }
        let current = hooks.focusedID().flatMap { ids.firstIndex(of: $0) },
            index =
                current.map { ($0 + (backward ? ids.count - 1 : 1)) % ids.count }
                ?? (backward ? ids.count - 1 : 0)
        pendingFocus = ids[index]
        finishFocus()
        hooks.invalidate()
        return true
    }
    func key(_ event: NSEvent, editable: Bool = false) -> Bool {
        guard available, !removed, event.type == .keyDown else { return false }
        if case .parts? = hooks.read().activeModal { return partsHost.key(event) }
        if !isModal, partsHost.key(event) { return true }
        if isModal {
            if let owner = activeOwner(hooks.read()), fields[owner]?.isComposing == true {
                return false
            }
            if event.keyCode == 48 { return tab(backward: event.modifierFlags.contains(.shift)) }
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                return false
            }
            if case .alert? = hooks.read().activeModal {
                let names: [UInt16: String] = [53: "Escape", 36: "Enter", 76: "Enter", 49: " "]
                if let key = names[event.keyCode] {
                    let now = time()
                    var state = hooks.read()
                    _ = state.alert.key(key, focused: hooks.focusedID(), at: now)
                    publish(state, at: now)
                    finishFocus()
                }
                return true
            }
            guard let owner = activeOwner(hooks.read()) else { return true }
            let palette = palette(owner, hooks.read()), id = hooks.focusedID()
            if event.keyCode == 53 { return paletteKey(.escape, owner: owner) }
            if id == palette.editorID {
                let keys: [UInt16: UICommandPalette.Key] = [
                    126: .up, 125: .down, 36: .enter, 76: .enter, 51: .backspace,
                ]
                if let key = keys[event.keyCode],
                    key != .backspace || palette.editorText.isEmpty && !palette.model.pages.isEmpty
                {
                    return paletteKey(key, owner: owner)
                }
                return false  // Native caret, edit and IME commands stay native.
            }
            if [36, 76, 49].contains(event.keyCode), let id,
                id.hasPrefix(palette.id + ".back.") || id == palette.id + ".suggest"
            {
                return activate(HitRegion(.init(0, 0, 0, 0), .choose, id))
            }
            return true
        }
        guard hooks.focusedID()?.hasPrefix(UILibraryOnboardingTourState.id + ".") == true else {
            return false
        }
        let names: [UInt16: String] = [53: "Escape", 123: "ArrowLeft", 124: "ArrowRight"]
        guard let key = names[event.keyCode] else { return false }
        let now = time()
        var state = hooks.read(), handled = state.tour.key(key, editable: editable, at: now)
        if handled { publish(state, at: now) }
        return handled
    }
    func hover(_ hit: HitRegion?, at point: CGPoint? = nil) {
        guard available, !removed else { return }
        partsHost.hover(hit, at: point)
        let state = hooks.read(), prefix = UILibraryAsyncAlertDialogState.id + ".toast."
        let over =
            hit?.value.hasPrefix(prefix) == true
            || point.map { p in state.alert.toastBounds.contains { $0.contains(p.x, p.y) } } == true
        let paused = over || hooks.focusedID()?.hasPrefix(prefix) == true
        if over != toastHovered {
            toastHovered = over
            var next = state
            next.alert.pauseToasts(paused, at: time())
            publish(next, at: time())
        }
        guard isModal, let hit, let owner = activeOwner(hooks.read()),
            self.owner(hit.value) == owner
        else { return }
        let optionPrefix = palette(owner, hooks.read()).id + ".option."
        guard hit.value.hasPrefix(optionPrefix),
            let index = Int(hit.value.dropFirst(optionPrefix.count)),
            palette(owner, hooks.read()).model.active != index
        else { return }
        let now = time()
        edit(owner, at: now) { $0.hover(index, at: now) }
    }
    func scroll(_ event: NSEvent, at point: CGPoint) -> Bool {
        if partsHost.scroll(event) { return true }
        guard isModal else { return false }
        let delta = -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20),
            now = time()
        if event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
            delta.isFinite, abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
        {
            var state = hooks.read(), changed = false
            if let owner = activeOwner(state), let g = palette(owner, state).model.layout,
                g.list.contains(point.x, point.y)
            {
                if owner == .basic {
                    changed = state.basic.scroll(delta: delta, at: now)
                } else {
                    changed = state.advanced.scroll(delta: delta, at: now)
                }
            } else if case .alert? = state.activeModal {
                changed = state.alert.scrollModal(by: delta)
            }
            if changed { publish(state, at: now) }
        }
        return true  // Source modal/overscroll-contain consumes boundary deltas.
    }
    func remove(at now: Double) {
        guard !removed else { return }
        partsHost.remove(at: now)
        var state = hooks.read()
        state.basic.unmount(at: now)
        state.advanced.unmount(at: now)
        state.alert.unmount(at: now)
        hooks.write(state)
        removed = true
        available = false
        pendingFocus = nil
        queue = []
        restoring = [:]
        sessions = [:]
        alertSession = nil
        for input in fields.values {
            input.changed = nil
            input.selectionChanged = nil
            input.focusChanged = nil
            input.command = nil
            input.remove()
        }
        fields = [:]
    }
}
