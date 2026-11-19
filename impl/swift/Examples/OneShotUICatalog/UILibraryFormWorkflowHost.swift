import StingAppKit
import OneShotUIAppKit
import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Real form editors and event ownership. Headless checks use only the portable
/// owners; they never instantiate this object or synthesize native input.
@MainActor final class UILibraryFormWorkflowHost {
    struct Hooks {
        var clock: () -> Double, read: () -> UILibraryFormWorkflowsState,
            write: (UILibraryFormWorkflowsState) -> Void
        var focusedID: () -> String?, setFocused: (String?) -> Void, focusCanvas: (String) -> Bool
        var reveal: (OneShotUI.Rect) -> Void, invalidate: () -> Void, announce: (String) -> Void,
            navigate: (Bool) -> Void, toast: (String) -> Void
    }
    @MainActor private enum Input {
        case line(NativeTextInput)
        case area(NativeTextArea)
        var view: NSView {
            switch self {
            case .line(let x): x.field
            case .area(let x): x.scroll
            }
        }
        var text: String {
            switch self {
            case .line(let x): x.text
            case .area(let x): x.text
            }
        }
        var selection: NSRange {
            switch self {
            case .line(let x): x.selection
            case .area(let x): x.selection
            }
        }
        var composing: Bool {
            switch self {
            case .line(let x): x.isComposing
            case .area(let x): x.isComposing
            }
        }
        var focused: Bool {
            switch self {
            case .line(let x): x.focused
            case .area(let x): x.focused
            }
        }
        func synchronize(_ value: String, placeholder: String) {
            switch self {
            case .line(let x): x.synchronize(value, placeholder: placeholder)
            case .area(let x): x.synchronize(value)
            }
        }
        func place(_ r: OneShotUI.Rect, font: Double, ink: Ink, hidden: Bool) {
            switch self {
            case .line(let x): x.place(r, font: font, ink: ink, hidden: hidden)
            case .area(let x): x.place(r, font: font, ink: ink, hidden: hidden)
            }
        }
        func configure(enabled: Bool, readOnly: Bool, help: String?) {
            switch self {
            case .line(let x):
                x.field.isEnabled = enabled
                x.field.isEditable = enabled && !readOnly
                x.field.isSelectable = enabled
                x.field.setAccessibilityHelp(help)
            case .area(let x):
                x.enabled = enabled && !readOnly
                x.setHelp(help)
            }
        }
        func callbacks(
            changed: @escaping () -> Void, focus: @escaping (Bool) -> Void,
            command: @escaping (Selector) -> Bool
        ) {
            switch self {
            case .line(let x):
                x.changed = changed
                x.selectionChanged = changed
                x.focusChanged = focus
                x.command = command
            case .area(let x):
                x.changed = changed
                x.selectionChanged = changed
                x.focusChanged = focus
                x.command = command
            }
        }
        func focus() -> Bool {
            switch self {
            case .line(let x):
                x.focus()
                return x.focused
            case .area(let x): return x.focus()
            }
        }
        func apply(_ edit: UIFormattedEdit) -> Bool {
            switch self {
            case .line(let x): return x.apply(edit)
            case .area: return false
            }
        }
        func remove() {
            switch self {
            case .line(let x): x.remove()
            case .area(let x): x.remove()
            }
        }
    }
    private struct Field {
        let id, label, value, placeholder: String, frame, content: OneShotUI.Rect, font: Double,
            generation: UInt64, enabled, readOnly, invalid, multiline: Bool
    }
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private var dateHost: UILibraryFormWorkflowDateHost!
    private var fields: [String: Input] = [:], descriptions: [String: Field] = [:],
        snapshots: [String: (text: String, selection: NSRange)] = [:]
    private var viewport = OneShotUI.Rect(0, 0, 0, 0), bodies: [Int: OneShotUI.Rect] = [:],
        externalOccluders: [OneShotUI.Rect] = []
    private var available = false, removed = false, placing = false, applying = false,
        consuming = false, synchronizing = false, frameTime = 0.0
    private var pendingFocus: String?, effects: [UILibraryFormWorkflowsState.Effect] = [],
        changedIDs = Set<String>(), focusIDs = Set<String>()
    private var rangeDrag = UISliderDrag(), rangeLower = true
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
        dateHost = UILibraryFormWorkflowDateHost(
            in: canvas,
            hooks: .init(
                clock: { [weak self] in self?.time() ?? hooks.clock() },
                read: { hooks.read().submission },
                publish: { [weak self] submission, remaining in
                    guard let self, !self.removed else { return }
                    var state = hooks.read()
                    state.submission = submission
                    hooks.write(state)
                    self.effects.append(
                        contentsOf: remaining.map(UILibraryFormWorkflowsState.Effect.submission))
                    self.consume()
                }, reveal: hooks.reveal, invalidate: hooks.invalidate, focusedID: hooks.focusedID,
                setFocused: hooks.setFocused, navigate: hooks.navigate, announce: hooks.announce))
    }
    var nativeViews: [NSView] {
        fields.keys.sorted().compactMap { fields[$0]?.view } + dateHost.nativeViews
    }
    var nativeInputIDs: Set<String> {
        Set(fields.compactMap { id, x in !removed && !x.view.isHidden ? id : nil }).union(
            dateHost.nativeIDs)
    }
    var navigationAnchor: String? { removed ? nil : pendingFocus }
    var isCapturing: Bool { rangeDrag.id != nil }
    var overlayPanels: [OneShotUI.Rect] { removed ? [] : hooks.read().overlayPanels }
    private func time() -> Double {
        max(hooks.read().lastTime, synchronizing ? frameTime : hooks.clock())
    }
    private func describe(_ state: UILibraryFormWorkflowsState) -> [Field] {
        let a =
            bodies[162].map { r in
                state.submission.nativeFields(in: r).map {
                    Field(
                        id: $0.id, label: $0.label, value: $0.value, placeholder: $0.placeholder,
                        frame: $0.frame, content: $0.contentFrame, font: $0.fontSize,
                        generation: $0.generation, enabled: $0.enabled, readOnly: $0.readOnly,
                        invalid: $0.invalid, multiline: false)
                }
            } ?? []
        return a
            + state.profile.fields.map {
                Field(
                    id: $0.id, label: $0.label, value: $0.value, placeholder: $0.placeholder,
                    frame: $0.frame, content: $0.contentFrame, font: $0.fontSize,
                    generation: $0.generation, enabled: $0.enabled, readOnly: false,
                    invalid: $0.invalid, multiline: $0.multiline)
            }
    }
    @discardableResult private func publish(
        _ proposed: UILibraryFormWorkflowsState, invalidate: Bool = true
    ) -> Bool {
        var state = proposed
        let incoming = state.takeEffects()
        let requested = incoming.contains { effect in
            switch effect {
            case .submission(.focus), .submission(.nativeValidation), .profile(.focus): return true
            case .submission(.segment(.focus)), .submission(.timeSegment(.focus)): return true
            default: return false
            }
        }
        hooks.write(state)
        effects.append(contentsOf: incoming)
        consume()
        if invalidate { hooks.invalidate() }
        return requested
    }
    private func consume() {
        guard !consuming, !removed else { return }
        consuming = true
        defer { consuming = false }
        while !effects.isEmpty {
            let batch = effects
            effects = []
            for effect in batch {
                switch effect {
                case .submission(.focus(let id)): requestFocus(id)
                case .submission(.reveal(let r)): if available { hooks.reveal(r) }
                case .submission(.segment(let e)):
                    dateHost.acceptNativeEffects([.segment(e)], timeRow: false)
                case .submission(.timeSegment(let e)):
                    dateHost.acceptNativeEffects([.timeSegment(e)], timeRow: true)
                case .submission(.nativeValidation(let id, let message)):
                    hooks.announce(message)
                    requestFocus(id)
                case .submission(.submitted): break
                case .profile(.focus(let f)):
                    requestFocus(UILibraryUnsavedForm.id + "." + f.rawValue)
                case .profile(.announce(let text)): hooks.announce(text)
                case .profile(.toast(let title, let description)):
                    hooks.toast(title + ". " + description)
                }
            }
        }
    }
    func synchronize(
        bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, at now: Double, available: Bool,
        occluders: [OneShotUI.Rect] = [], resolveInk: (Ink) -> Ink
    ) {
        guard !removed, !synchronizing, now.isFinite, now >= hooks.read().lastTime else { return }
        synchronizing = true
        frameTime = now
        self.bodies = bodies
        self.viewport = viewport
        self.available = available
        externalOccluders = occluders
        defer { synchronizing = false }
        let previous = descriptions, all = describe(hooks.read())
        for d in all { descriptions[d.id] = d }
        placing = true
        for d in all {
            if fields[d.id] == nil, let canvas {
                fields[d.id] =
                    d.multiline
                    ? .area(
                        NativeTextArea(in: canvas, id: d.id, label: d.label, value: d.value))
                    : .line(
                        NativeTextInput(
                            in: canvas, id: d.id, label: d.label, placeholder: d.placeholder,
                            value: d.value))
            }
            guard let input = fields[d.id] else { continue }
            let id = d.id, generation = d.generation
            input.callbacks(
                changed: { [weak self] in self?.nativeChanged(id, generation: generation) },
                focus: { [weak self] on in
                    self?.nativeFocusChanged(id, on: on, generation: generation)
                },
                command: { [weak self] selector in
                    self?.nativeCommand(selector, id: id, generation: generation) ?? false
                })
            input.configure(
                enabled: d.enabled, readOnly: d.readOnly,
                help: d.invalid ? "Invalid value. Check this field." : nil)
            // Source reset deliberately replaces values; ordinary synchronization
            // never replaces a marked composition or an unchanged native range.
            if previous[d.id]?.generation != d.generation { snapshots[d.id] = nil }
            input.synchronize(d.value, placeholder: d.placeholder)
            let covered = (occluders + overlayPanels).contains { r in
                let c = d.content.clipped(to: r)
                return c.width > 0 && c.height > 0
            }
            let hidden = !available || !viewport.contains(d.content, tolerance: 0.01) || covered
            input.place(
                d.content, font: d.font, ink: resolveInk(d.enabled ? .text : .muted), hidden: hidden
            )
            if snapshots[id] == nil { snapshots[id] = (input.text, input.selection) }
        }
        let active = Set(all.map(\.id))
        for (id, input) in fields where !active.contains(id) {
            if let d = descriptions[id] {
                input.place(d.content, font: d.font, ink: resolveInk(.text), hidden: true)
            }
        }
        placing = false
        let changed = changedIDs
        changedIDs = []
        for id in changed {
            if let d = descriptions[id] { nativeChanged(id, generation: d.generation) }
        }
        let focused = focusIDs
        focusIDs = []
        for id in focused {
            if let d = descriptions[id], let input = fields[id] {
                nativeFocusChanged(id, on: input.focused, generation: d.generation)
            }
        }
        if let body = bodies[162] {
            dateHost.synchronize(
                in: body, viewport: viewport, at: now,
                available: available && body.clipped(to: viewport).width > 0
                    && body.clipped(to: viewport).height > 0, occluders: occluders + overlayPanels,
                resolveInk: resolveInk)
        }
        publish(hooks.read(), invalidate: false)
        if available {
            finishPendingFocus()
        } else {
            pendingFocus = nil
            rangeDrag.end()
        }
    }
    private func nativeChanged(_ id: String, generation: UInt64) {
        guard !removed, !applying, let input = fields[id], let d = descriptions[id],
            d.generation == generation
        else { return }
        if placing {
            changedIDs.insert(id)
            return
        }
        guard !input.composing else { return }
        let now = time()
        var state = hooks.read()
        let raw = input.text, selection = input.selection
        if id.hasPrefix("forms.submit.") {
            guard generation == state.submission.generation else { return }
            if id == "forms.submit.phone.input" {
                let before = snapshots[id] ?? (text: d.value, selection: selection),
                    edit = state.submission.phoneEdit(
                        raw, selection: selection, original: before.text,
                        originalSelection: before.selection, generation: generation, at: now)
                guard edit.accepted else { return }
                if edit.text != raw || edit.selection != selection {
                    applying = true
                    let accepted = input.focused ? input.apply(edit) : true
                    if accepted, !input.focused {
                        input.synchronize(edit.text, placeholder: d.placeholder)
                    }
                    applying = false
                    guard accepted else { return }
                }
                snapshots[id] = (edit.text, edit.selection)
            } else {
                state.submission.textInput(raw, id: id, generation: generation, at: now)
                snapshots[id] = (raw, selection)
            }
        } else {
            guard state.profile.updateField(id: id, text: raw, at: now, generation: generation)
            else { return }
            snapshots[id] = (raw, selection)
        }
        publish(state)
    }
    private func nativeFocusChanged(_ id: String, on: Bool, generation: UInt64) {
        guard !removed, !applying, descriptions[id]?.generation == generation else { return }
        if placing {
            focusIDs.insert(id)
            return
        }
        let now = time()
        var state = hooks.read()
        if on {
            pendingFocus = nil
            hooks.setFocused(id)
            if id.hasPrefix("forms.submit.") {
                state.submission.focus(id, at: now)
            } else {
                _ = state.profile.acknowledgeFocus(id: id, generation: generation, at: now)
            }
        } else {
            nativeChanged(id, generation: generation)
            state = hooks.read()
            if id.hasPrefix("forms.submit.") {
                state.submission.focus(nil, at: now)
            } else {
                _ = state.profile.commitField(id: id, at: now, generation: generation)
            }
            if hooks.focusedID() == id { hooks.setFocused(nil) }
        }
        publish(state)
    }
    private func nativeCommand(_ selector: Selector, id: String, generation: UInt64) -> Bool {
        guard !removed, let input = fields[id], !input.composing,
            descriptions[id]?.generation == generation
        else { return false }
        if selector == #selector(NSResponder.insertTab(_:))
            || selector == #selector(NSResponder.insertBacktab(_:))
        {
            nativeChanged(id, generation: generation)
            hooks.setFocused(id)
            hooks.navigate(selector == #selector(NSResponder.insertBacktab(_:)))
            return true
        }
        let keys: [Selector: String] = [
            #selector(NSResponder.moveUp(_:)): "ArrowUp",
            #selector(NSResponder.moveDown(_:)): "ArrowDown",
            #selector(NSResponder.moveLeft(_:)): "ArrowLeft",
            #selector(NSResponder.moveRight(_:)): "ArrowRight",
            #selector(NSResponder.insertNewline(_:)): "Enter",
            #selector(NSResponder.cancelOperation(_:)): "Escape",
            #selector(NSResponder.deleteBackward(_:)): "Backspace",
        ]
        guard let key = keys[selector] else { return false }
        var state = hooks.read()
        let handled = state.key(key, focused: id, at: time())
        if handled {
            if id == "forms.submit.tags.input", let d = descriptions[id] {
                applying = true
                input.synchronize(state.submission.tagDraft, placeholder: d.placeholder)
                applying = false
                snapshots[id] = (input.text, input.selection)
            }
            publish(state)
        }
        return handled
    }
    private func requestFocus(_ id: String) {
        guard available, !removed else { return }
        pendingFocus = id
        if let d = descriptions[id] { hooks.reveal(d.frame) }
        hooks.invalidate()
        if !placing { finishPendingFocus() }
    }
    private func finishPendingFocus() {
        guard available, !removed, !applying, let id = pendingFocus else { return }
        if dateHost.owns(id) {
            if dateHost.focus(id, selectAll: true) { pendingFocus = nil }
            return
        }
        if let input = fields[id], let d = descriptions[id] {
            guard !input.view.isHidden else {
                hooks.reveal(d.frame)
                return
            }
            applying = true
            let ok = input.focus()
            applying = false
            if ok {
                pendingFocus = nil
                nativeFocusChanged(id, on: true, generation: d.generation)
            }
        } else if hooks.focusCanvas(id) {
            pendingFocus = nil
            var state = hooks.read()
            state.submission.focus(
                id.hasPrefix("forms.submit.") || id.hasPrefix("slider:forms.submit.") ? id : nil,
                at: time())
            publish(state, invalidate: false)
        }
    }
    /// Flush the genuine field editor before a click closes the popup or resets
    /// its owner. A native validation veto keeps the old owner and action intact.
    func prepareForAction(toward id: String?) -> Bool {
        guard !removed else { return false }
        // A deliberate later action supersedes an earlier reveal/focus intent.
        // This does not synthesize a native focus acknowledgment.
        if let pendingFocus, pendingFocus != id { self.pendingFocus = nil }
        if id.map({ !dateHost.owns($0) }) ?? true { dateHost.cancelPendingFocus() }
        let focused = fields.first { $0.value.focused }
        let dateFocused = hooks.focusedID().map { dateHost.isFocused($0) } ?? false
        if let focused, focused.key == id { return true }
        // A list option belongs to its genuine query editor. Preserve that
        // responder on unmarked selection, just as source pointerdown does.
        if let focused, let id, !focused.value.composing {
            let owners = ["team", "office", "skills"].map { "forms.submit." + $0 }
            if owners.contains(where: {
                focused.key == $0 + ".input"
                    && (id.hasPrefix($0 + ".option.") || id.hasPrefix($0 + ".remove."))
            })
                || (focused.key == "forms.submit.kickoff.zone.input"
                    && id.hasPrefix("forms.submit.kickoff.zone.option."))
            {
                if let d = descriptions[focused.key] {
                    nativeChanged(focused.key, generation: d.generation)
                }
                return true
            }
        }
        if dateFocused, hooks.focusedID() == id { return true }
        guard focused != nil || dateFocused, let canvas else { return true }
        if let focused, let d = descriptions[focused.key] {
            nativeChanged(focused.key, generation: d.generation)
        }
        guard canvas.window?.makeFirstResponder(canvas) == true else { return false }
        // The genuine blur callback flushes the final IME buffer before its
        // source blur effects. Re-reading it here would restore a tag draft
        // which that same blur just committed and cleared.
        return true
    }
    func focus(_ id: String) -> Bool {
        guard !removed else { return false }
        guard UILibraryFormWorkflowsState.owns(id) else {
            pendingFocus = nil
            return true
        }
        guard available, prepareForAction(toward: id) else { return false }
        requestFocus(id)
        return pendingFocus == nil
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        let id = hit.keyboardID ?? hit.value
        guard !removed, available, UILibraryFormWorkflowsState.owns(id) else { return false }
        guard prepareForAction(toward: id) else { return true }
        if fields[id] != nil || dateHost.owns(id) {
            requestFocus(id)
            return true
        }
        var state = hooks.read()
        let handled = state.activate(hit, at: time())
        guard handled else { return false }
        let focusRequested = publish(state)
        if !focusRequested, !id.contains(".option."), !id.contains(".remove."),
            !id.hasPrefix("forms.submit.start.calendar."),
            !id.hasPrefix("forms.submit.kickoff.calendar.")
        {
            requestFocus(id)
        }
        return true
    }
    func key(_ event: NSEvent) -> Bool {
        if [48, 53].contains(event.keyCode) { rangeDrag.end() }
        guard !removed, available,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            let id = hooks.focusedID(), UILibraryFormWorkflowsState.owns(id)
        else { return false }
        if id == "forms.submit.tags.input", event.characters == ",", let input = fields[id],
            !input.composing, let d = descriptions[id]
        {
            nativeChanged(id, generation: d.generation)
            var state = hooks.read()
            let handled = state.key(",", focused: id, at: time())
            if handled {
                applying = true
                input.synchronize(state.submission.tagDraft, placeholder: d.placeholder)
                applying = false
                snapshots[id] = (input.text, input.selection)
                publish(state)
            }
            return handled
        }
        guard !dateHost.owns(id), fields[id] == nil else { return false }
        let names: [UInt16: String] = [
            36: "Enter", 49: " ", 53: "Escape", 123: "ArrowLeft", 124: "ArrowRight",
            125: "ArrowDown", 126: "ArrowUp", 115: "Home", 119: "End", 116: "PageUp",
            121: "PageDown",
        ]
        guard let key = names[event.keyCode] else { return false }
        var state = hooks.read()
        let handled = state.key(key, focused: id, at: time())
        if handled { publish(state) }
        return handled
    }
    func hover(_ hit: HitRegion?) {
        guard !removed, available, let id = hit?.value else { return }
        for owner in UILibraryFormSubmissionState.ChoiceOwner.allCases {
            let prefix = UILibraryFormSubmissionState.prefix + owner.rawValue + ".option."
            if id.hasPrefix(prefix), let index = Int(id.dropFirst(prefix.count)) {
                var s = hooks.read()
                s.submission.hover(index, owner: owner)
                publish(s)
                return
            }
        }
    }
    func mouseDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool {
        guard !removed, available, event.buttonNumber == 0 else { return false }
        let id = hit.map { $0.keyboardID ?? $0.value }
        if !prepareForAction(toward: id) { return true }
        if let id, id.hasPrefix("slider:forms.submit.hours."), let body = bodies[162],
            let r = hooks.read().submission.geometry(in: body)?.fields["hours"]?.field
        {
            let value = hooks.read().submission.hours
            rangeLower = id.hasSuffix(".lower")
            rangeDrag.begin(
                id: id, layout: UISliderLayout(in: r), x: point.x,
                value: rangeLower ? value.lowerControl : value.upperControl)
            updateRange(at: point.x)
            requestFocus(id)
            return true
        }
        if !overlayPanels.contains(where: { $0.contains(point.x, point.y) }),
            id.map({ !UILibraryFormWorkflowsState.owns($0) }) ?? true
        {
            var s = hooks.read()
            s.dismissOverlays(at: time())
            publish(s)
        }
        return false
    }
    private func updateRange(at x: Double) {
        guard let body = bodies[162],
            let r = hooks.read().submission.geometry(in: body)?.fields["hours"]?.field
        else { return }
        var state = hooks.read()
        let
            current =
                rangeLower
                ? state.submission.hours.lowerControl : state.submission.hours.upperControl,
            next = rangeDrag.value(at: x, layout: UISliderLayout(in: r), configuration: current)
        state.submission.setHours(
            lower: rangeLower ? next : nil, upper: rangeLower ? nil : next, at: time())
        publish(state)
    }
    func drag(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard !removed, available, isCapturing else { return false }
        updateRange(at: point.x)
        return true
    }
    func end(at point: CGPoint) {
        guard isCapturing else { return }
        updateRange(at: point.x)
        rangeDrag.end()
    }
    func cancel(at now: Double) {
        rangeDrag.end()
        pendingFocus = nil
    }
    func scroll(_ event: NSEvent, at point: CGPoint, chainRemainder: (Double) -> Void) -> Bool {
        guard !removed, available,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        let dy = -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20)
        var s = hooks.read()
        let now = time()
        var result = (handled: false, remainder: dy)
        if let body = bodies[162] {
            result = s.submission.scrollPopup(
                by: dy, x: point.x, y: point.y, in: body, viewport: viewport, at: now)
        }
        if !result.handled {
            result = s.profile.scrollPopup(by: dy, x: point.x, y: point.y, at: now)
        }
        guard result.handled else { return false }
        publish(s)
        chainRemainder(result.remainder)
        return true
    }
    func remove(at now: Double) {
        guard !removed else { return }
        _ = prepareForAction(toward: nil)
        dateHost.remove()
        for input in fields.values { input.remove() }
        fields.removeAll()
        descriptions.removeAll()
        snapshots.removeAll()
        pendingFocus = nil
        effects = []
        var s = hooks.read()
        s.unmount(at: now)
        hooks.write(s)
        removed = true
    }
}
