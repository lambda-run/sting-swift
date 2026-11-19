import StingAppKit
import OneShotUIAppKit
import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Genuine callback boundary for LayoutSection. The window supplies real input,
/// first-responder acceptance and the shared animation/deadline clock. This host
/// creates no windows, monitors, timers, tasks or synthetic input.
@MainActor final class UILibraryLayoutHost {
    struct Hooks {
        var clock: () -> Double
        var read: () -> UILibraryLayoutPortsState
        var write: (UILibraryLayoutPortsState) -> Void
        var focusedID: () -> String?
        var setFocused: (String?) -> Void
        var focusCanvas: (String) -> Bool
        var reveal: (OneShotUI.Rect) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
        var navigate: (Bool) -> Void
        /// Kanban edge auto-scroll, distinct from a wheel event's remainder.
        var scrollParent: (Double) -> Void
    }
    private enum PointerOwner { case kanban, scheduler, orgchart }
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private var bodies: [Int: OneShotUI.Rect] = [:], viewport = OneShotUI.Rect(0, 0, 0, 0)
    private var available = false, removed = false, placing = false, synchronizing = false,
        consuming = false, focusing = false
    private var frameTime = 0.0, lastTime = 0.0
    private var owner: PointerOwner?, capture = false, schedulerWheelActive = false
    private var effects: [UILibraryLayoutPortsState.Effect] = []
    private var textArea: FormTextArea?, kanbanGeneration: UInt64?
    private var titleInput: NativeTextInput?, titleIdentity: String?
    private var pendingFocus: String? {
        didSet { if pendingFocus != oldValue { pendingFocusOrigin = hooks.focusedID() } }
    }
    private var pendingFocusOrigin: String?, requestedFocus: String?
    /// A requested editor may require reveal/placement before genuine focus.
    /// It anchors subsequent Tab traversal without claiming responder success.
    var navigationAnchor: String? {
        guard available, !removed else { return nil }
        let state = hooks.read(), value = pendingFocus ?? hooks.focusedID()
        // Scheduler's real title field replaces its event's visual contents;
        // the authored event button remains the chronological Tab anchor.
        if value == state.scheduler.editorID, let editor = state.scheduler.editor {
            return UILibrarySchedulerState.id + ".event." + editor.id
        }
        return pendingFocus
    }
    private var queuedChanges = Set<String>(), queuedFocus = Set<String>(),
        pendingNativeBlur = Set<String>()
    private var lastFocused: String?
    private let kanbanID = UILibraryKanbanState.id + ".editor"
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
    }

    var nativeViews: [NSView] {
        var result: [NSView] = []
        if let view = textArea?.scroll { result.append(view) }
        if let view = titleInput?.field { result.append(view) }
        return result
    }
    var nativeInputIDs: Set<String> {
        guard available, !removed else { return [] }
        var ids = Set<String>()
        if !removed, textArea?.scroll.isHidden == false, kanbanGeneration != nil {
            ids.insert(kanbanID)
        }
        if !removed, titleInput?.field.isHidden == false, let id = titleIdentity { ids.insert(id) }
        return ids
    }
    var overlayPanels: [OneShotUI.Rect] { available && !removed ? hooks.read().overlayPanels : [] }
    var isCapturing: Bool { available && !removed && (owner != nil || capture) }
    private func time() -> Double {
        max(hooks.read().lastTime, synchronizing ? frameTime : hooks.clock())
    }
    private static func fits(_ rect: OneShotUI.Rect, in clip: OneShotUI.Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height, clip.x, clip.y, clip.width, clip.height]
            .allSatisfy(\.isFinite) && rect.width > 0 && rect.height > 0
            && clip.contains(rect, tolerance: 0.01)
    }
    private static func intersects(_ a: OneShotUI.Rect, _ b: OneShotUI.Rect) -> Bool {
        let r = a.clipped(to: b)
        return r.width > 0 && r.height > 0
    }
    private func uncovered(_ rect: OneShotUI.Rect, state: UILibraryLayoutPortsState) -> Bool {
        Self.fits(rect, in: viewport) && !state.overlayPanels.contains { Self.intersects(rect, $0) }
    }
    private func publish(_ proposed: UILibraryLayoutPortsState, invalidate: Bool = true) {
        var state = proposed
        let pending = state.takeEffects()
        hooks.write(state)
        consume(pending)
        if invalidate { hooks.invalidate() }
    }
    /// Always publish drained state before callbacks. Reentrant callbacks append
    /// effects to this queue and read the newly published model, never an old copy.
    private func consume(_ incoming: [UILibraryLayoutPortsState.Effect]) {
        effects.append(contentsOf: incoming)
        guard !consuming else { return }
        consuming = true
        defer { consuming = false }
        while !effects.isEmpty {
            let batch = effects
            effects.removeAll(keepingCapacity: true)
            for effect in batch {
                switch effect {
                case .kanban(.focus(let control)):
                    requestFocus(hooks.read().kanban.controlID(control))
                case .scheduler(.focus(let control)):
                    requestFocus(hooks.read().scheduler.id(for: control))
                case .kanban(.editor(let editor)):
                    if editor != nil {
                        requestFocus(kanbanID)
                    } else if pendingFocus == kanbanID {
                        pendingFocus = nil
                    }
                case .scheduler(.editorBegan(let id, _)):
                    requestFocus(UILibrarySchedulerState.id + ".editor." + id)
                case .scheduler(.editorEnded(let id)):
                    let nativeID = UILibrarySchedulerState.id + ".editor." + id
                    if pendingFocus == nativeID { pendingFocus = nil }
                    if hooks.focusedID() == nativeID {
                        requestFocus(UILibrarySchedulerState.id + ".calendar")
                    }
                case .kanban(.capturePointer(let value)), .scheduler(.capturePointer(let value)),
                    .orgchart(.capturePointer(let value)):
                    capture = value && available
                case .kanban(.scrollParent(let delta)):
                    if available, delta.isFinite, delta != 0 { hooks.scrollParent(delta) }
                case .kanban(.haptic), .scheduler(.haptic):
                    if available {
                        NSHapticFeedbackManager.defaultPerformer.perform(
                            .alignment, performanceTime: .now)
                    }
                case .scheduler(.announcement(let text)): hooks.announce(text)
                case .scheduler(.requestClock):
                    var fresh = hooks.read()
                    fresh.scheduler.setNow(Date(), timeZone: TimeZone.current, at: time())
                    publish(fresh)
                // Change, toast and preventClick are already retained by the
                // aggregate/model. Click suppression is consumed in activate.
                default: break
                }
            }
        }
    }
    func synchronize(
        bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, available: Bool, at now: Double,
        reducedMotion: Bool = false, resolveInk: (Ink) -> Ink
    ) {
        guard !removed, now.isFinite, now >= lastTime,
            [viewport.x, viewport.y, viewport.width, viewport.height].allSatisfy(\.isFinite),
            viewport.width >= 0, viewport.height >= 0
        else { return }
        if synchronizing {
            hooks.invalidate()
            return
        }
        synchronizing = true
        defer { synchronizing = false }
        self.bodies = bodies
        self.viewport = viewport
        self.available = available
        frameTime = now
        lastTime = now
        if !available {
            pendingFocus = nil
            cancel(at: now)
        }
        var drained = hooks.read()
        let pending = drained.takeEffects()
        hooks.write(drained)
        consume(pending)
        let state = hooks.read()
        reconcilePendingFocus(in: state)
        if let active = owner {
            let visible: Bool
            switch active {
            case .kanban: visible = bodies[142] != nil && state.kanban.model.visible
            case .scheduler: visible = bodies[143] != nil && state.scheduler.model.visible
            case .orgchart: visible = bodies[144] != nil && state.orgchart.model.visible
            }
            if !visible {
                owner = nil
                capture = false
            }
        }
        let focusBeforePlacement = hooks.focusedID()
        placing = true
        placeKanban(state, resolveInk: resolveInk)
        placeScheduler(state, resolveInk: resolveInk)
        placing = false
        // Hiding an old native editor can resign it during placement. This is
        // our own responder transition, not an external choice of destination.
        if pendingFocus != nil, hooks.focusedID() != focusBeforePlacement {
            pendingFocusOrigin = hooks.focusedID()
        }
        flushCallbacks()
        reconcilePendingFocus(in: hooks.read())
        finishPendingFocus()
        if hooks.focusedID() != lastFocused, pendingFocus == nil { _ = focus(hooks.focusedID()) }
    }
    private func placeKanban(_ state: UILibraryLayoutPortsState, resolveInk: (Ink) -> Ink) {
        if let editor = state.kanban.editor, let canvas {
            if textArea == nil {
                textArea = FormTextArea(
                    in: canvas, label: editor.label, placeholder: "Card title, Enter to add")
            }
            guard let input = textArea else { return }
            if kanbanGeneration != editor.generation, input.textView.hasMarkedText() {
                if input.focused { resignNative(input.textView, id: kanbanID) }
                input.place(in: .init(0, 0, 0, 0), hidden: true, ink: resolveInk(.text))
                return
            }
            if kanbanGeneration != editor.generation {
                kanbanGeneration = editor.generation
                input.textView.identifier = NSUserInterfaceItemIdentifier(kanbanID)
                input.textView.setAccessibilityIdentifier(kanbanID)
                input.textView.setAccessibilityLabel(editor.label)
                if !input.textView.hasMarkedText() {
                    input.text = editor.text
                    input.textView.setSelectedRange(
                        NSRange(location: editor.text.utf16.count, length: 0))
                }
            } else if !input.textView.hasMarkedText(), input.text != editor.text {
                let selection = input.textView.selectedRange()
                input.text = editor.text
                input.textView.setSelectedRange(
                    NSRange(location: min(selection.location, editor.text.utf16.count), length: 0))
            }
            let generation = editor.generation
            input.changed = { [weak self] in
                self?.nativeChanged(self?.kanbanID ?? "", generation: generation)
            }
            input.focusChanged = { [weak self] in
                guard let self else { return }
                self.nativeFocusChanged(self.kanbanID, generation: generation)
            }
            input.command = { [weak self] selector in
                self?.nativeCommand(selector, id: self?.kanbanID ?? "", generation: generation)
                    ?? false
            }
            input.dismiss = { [weak self] in
                guard let self else { return }
                _ = self.nativeCommand(
                    NSSelectorFromString("cancelOperation:"), id: self.kanbanID,
                    generation: generation)
            }
            let rect = state.kanban.editorBounds?.inset(10) ?? .init(0, 0, 0, 0)
            let clip =
                bodies[142].flatMap { _ in state.kanban.model.layout?.board } ?? .init(0, 0, 0, 0)
            let hidden =
                !available || bodies[142] == nil || !state.kanban.model.visible
                || !uncovered(rect, state: state) || !Self.fits(rect, in: clip)
            if hidden, input.focused { resignNative(input.textView, id: kanbanID) }
            input.place(
                in: rect, hidden: hidden, fontSize: state.kanban.model.coarse ? 16 : 13,
                ink: resolveInk(.text))
        } else {
            if let input = textArea {
                if input.focused { resignNative(input.textView, id: kanbanID) }
                input.place(in: .init(0, 0, 0, 0), hidden: true, ink: resolveInk(.text))
            }
            kanbanGeneration = nil
        }
    }
    private func placeScheduler(_ state: UILibraryLayoutPortsState, resolveInk: (Ink) -> Ink) {
        if let editor = state.scheduler.editor, let id = state.scheduler.editorID, let canvas {
            if titleIdentity != id, titleInput?.isComposing == true {
                titleInput?.place(.init(0, 0, 0, 0), font: 12, ink: resolveInk(.text), hidden: true)
                return
            }
            if titleIdentity != id {
                titleInput?.changed = nil
                titleInput?.focusChanged = nil
                titleInput?.command = nil
                titleInput?.remove()
                titleInput = NativeTextInput(
                    in: canvas, id: id, label: "Event title", placeholder: "Event title",
                    value: editor.text)
                titleIdentity = id
            }
            guard let input = titleInput else { return }
            input.changed = { [weak self] in self?.nativeChanged(id) }
            input.focusChanged = { [weak self] _ in self?.nativeFocusChanged(id) }
            input.command = { [weak self] selector in self?.nativeCommand(selector, id: id) ?? false
            }
            input.synchronize(editor.text)
            let rect = state.scheduler.editorFieldRect ?? .init(0, 0, 0, 0)
            let clip = state.scheduler.model.layout?.timeViewport ?? .init(0, 0, 0, 0)
            let hidden =
                !available || bodies[143] == nil || !state.scheduler.model.visible
                || !uncovered(rect, state: state) || !Self.fits(rect, in: clip)
            input.place(rect, font: 12, ink: resolveInk(.text), hidden: hidden)
            if hidden, hooks.focusedID() == id { hooks.setFocused(nil) }
        } else if let input = titleInput {
            let old = titleIdentity
            input.place(.init(0, 0, 0, 0), font: 12, ink: resolveInk(.text), hidden: true)
            if hooks.focusedID() == old { hooks.setFocused(nil) }
            titleIdentity = nil
        }
    }
    private func nativeReady(_ id: String, in state: UILibraryLayoutPortsState) -> Bool {
        guard nativeInputIDs.contains(id) else { return false }
        let rect: OneShotUI.Rect?, view: NSView?
        if id == kanbanID {
            guard state.kanban.editor?.generation == kanbanGeneration else { return false }
            rect = state.kanban.editorBounds?.inset(10)
            view = textArea?.scroll
        } else {
            guard id == state.scheduler.editorID, id == titleIdentity else { return false }
            rect = state.scheduler.editorFieldRect
            view = titleInput?.field
        }
        guard let rect, let frame = view?.frame, uncovered(rect, state: state) else { return false }
        return abs(rect.x - frame.minX) < 0.01 && abs(rect.y - frame.minY) < 0.01
            && abs(rect.width - frame.width) < 0.01 && abs(rect.height - frame.height) < 0.01
    }
    private func nativeAccepted(_ id: String) -> Bool {
        guard let responder = canvas?.window?.firstResponder, nativeReady(id, in: hooks.read())
        else { return false }
        if id == kanbanID {
            return textArea.map { responder === $0.textView && $0.focused } ?? false
        }
        guard let editor = titleInput?.editor else { return false }
        return responder === editor
    }
    private func resignNative(_ view: NSView, id: String) {
        guard let canvas else { return }
        _ = canvas.window?.makeFirstResponder(canvas)
        if hooks.focusedID() == id { hooks.setFocused(nil) }
    }
    private func flushCallbacks() {
        let changed = queuedChanges.sorted(), focused = queuedFocus.sorted()
        queuedChanges = []
        queuedFocus = []
        for id in changed { nativeChanged(id, generation: id == kanbanID ? kanbanGeneration : nil) }
        // Placement-induced blur only hides the editor; it is not a source blur.
        for id in focused where (id == kanbanID ? textArea?.focused : titleInput?.focused) == true {
            nativeFocusChanged(id, generation: id == kanbanID ? kanbanGeneration : nil)
        }
    }
    private func nativeChanged(_ id: String, generation: UInt64? = nil) {
        if placing {
            queuedChanges.insert(id)
            return
        }
        guard !removed else { return }
        var state = hooks.read()
        let now = time()
        if id == kanbanID, let input = textArea, let generation, generation == kanbanGeneration,
            state.kanban.editor?.generation == generation
        {
            guard !input.textView.hasMarkedText() else { return }
            state.kanban.updateEditor(text: input.text, generation: generation, at: now)
        } else if let input = titleInput, id == titleIdentity, state.scheduler.editorID == id {
            guard !input.isComposing else { return }
            _ = state.scheduler.editTitle(input.text, at: now)
        } else {
            return
        }
        publish(state)
        if pendingNativeBlur.remove(id) != nil { nativeFocusChanged(id, generation: generation) }
    }
    private func nativeFocusChanged(_ id: String, generation: UInt64? = nil) {
        if placing {
            queuedFocus.insert(id)
            return
        }
        guard !removed else { return }
        let actual = id == kanbanID ? textArea?.focused == true : titleInput?.focused == true
        if actual {
            guard nativeAccepted(id) else { return }
            pendingNativeBlur.remove(id)
            hooks.setFocused(id)
            lastFocused = id
            hooks.invalidate()
            return
        }
        let composing =
            id == kanbanID
            ? textArea?.textView.hasMarkedText() == true : titleInput?.isComposing == true
        if composing {
            pendingNativeBlur.insert(id)
            return
        }
        pendingNativeBlur.remove(id)
        nativeChanged(id, generation: generation)
        if hooks.focusedID() == id { hooks.setFocused(nil) }
        var state = hooks.read()
        let now = time()
        if id == kanbanID, let generation, state.kanban.editor?.generation == generation {
            state.kanban.cancelEditor(generation: generation, at: now)
        } else if id == titleIdentity, state.scheduler.editorID == id {
            state.scheduler.commit(at: now)
        } else {
            return
        }
        publish(state)
    }
    private func nativeCommand(_ selector: Selector, id: String, generation: UInt64? = nil) -> Bool
    {
        guard available, !removed else { return false }
        let kanban = id == kanbanID
        guard
            kanban
                ? (generation == kanbanGeneration
                    && generation == hooks.read().kanban.editor?.generation
                    && textArea?.focused == true && textArea?.textView.hasMarkedText() == false)
                : (id == titleIdentity && id == hooks.read().scheduler.editorID
                    && titleInput?.focused == true && titleInput?.isComposing == false)
        else { return false }
        let name = NSStringFromSelector(selector)
        if kanban, (name == "insertNewline:" || name == "insertNewlineIgnoringFieldEditor:"),
            let event = NSApp.currentEvent, event.type == .keyDown,
            event.modifierFlags.contains(.shift)
        {
            return false
        }
        if name == "insertTab:" || name == "insertBacktab:" {
            nativeChanged(id, generation: generation)
            pendingFocus = nil
            hooks.navigate(name == "insertBacktab:")
            return true
        }
        if name == "cancelOperation:" {
            var state = hooks.read()
            if kanban, let generation {
                state.kanban.cancelEditor(generation: generation, at: time())
            } else {
                state.scheduler.cancel(at: time())
            }
            publish(state)
            return true
        }
        if name == "insertNewline:" || name == "insertNewlineIgnoringFieldEditor:" {
            // Shift+Return (including AppKit alternate newline selectors) is
            // passed through above; ordinary Return commits the current draft.
            nativeChanged(id, generation: generation)
            var state = hooks.read()
            if kanban, let generation {
                _ = state.kanban.commitEditor(
                    id: UUID().uuidString, generation: generation, at: time())
            } else {
                state.scheduler.commit(at: time())
            }
            publish(state)
            return true
        }
        return false
    }
    private func hits(_ state: UILibraryLayoutPortsState) -> [HitRegion] {
        var list = DisplayList(width: max(0, viewport.width), height: max(0, viewport.height))
        for index in 142...144 {
            if let body = bodies[index] {
                state.draw(
                    index, in: body, nativeInputs: nativeInputIDs, focused: hooks.focusedID(),
                    into: &list)
            }
        }
        state.drawOverlays(viewport: viewport, focused: hooks.focusedID(), into: &list)
        return list.hits
    }
    private func known(_ id: String, in state: UILibraryLayoutPortsState) -> HitRegion? {
        hits(state).first { $0.value == id && $0.accessibilityEnabled != false }
    }
    func keyboardID(for value: String) -> String? {
        let state = hooks.read()
        if value == kanbanID, state.kanban.editor != nil { return value }
        if value == state.scheduler.editorID { return value }
        if value == UILibrarySchedulerState.id + ".views" { return value }
        return known(value, in: state).map { $0.keyboardID ?? $0.value }
    }
    private func reconcilePendingFocus(in state: UILibraryLayoutPortsState) {
        guard let pending = pendingFocus else { return }
        let actual = hooks.focusedID()
        guard actual == pendingFocusOrigin || actual == pending else {
            pendingFocus = nil
            return
        }
        if pending == kanbanID {
            if state.kanban.editor == nil { pendingFocus = nil }
        } else if pending.hasPrefix(UILibrarySchedulerState.id + ".editor.") {
            if state.scheduler.editorID != pending { pendingFocus = nil }
        } else if keyboardID(for: pending) == nil {
            pendingFocus = nil
        }
    }
    private func requestFocus(_ id: String) {
        guard available, !removed else { return }
        pendingFocus = id
        finishPendingFocus()
        hooks.invalidate()
    }
    private func finishPendingFocus() {
        guard let id = pendingFocus else { return }
        if focus(id) { pendingFocus = nil }
    }
    @discardableResult func focus(_ value: String?) -> Bool {
        if value.map(UILibraryLayoutPortsState.owns) != true {
            pendingFocus = nil
        } else if let pending = pendingFocus, pending != value {
            pendingFocus = nil
        }
        guard available, !removed else { return false }
        guard let value, UILibraryLayoutPortsState.owns(value) else {
            lastFocused = value
            var state = hooks.read()
            state.focus(nil, at: time())
            publish(state, invalidate: false)
            return false
        }
        if focusing { return requestedFocus == value && hooks.focusedID() == value }
        if value == kanbanID || value == hooks.read().scheduler.editorID {
            var native = hooks.read()
            if value == kanbanID {
                guard let editor = native.kanban.editor else { return false }
                let rect = native.kanban.reveal(.add(editor.columnID), at: time())
                publish(native, invalidate: false)
                if let rect { hooks.reveal(rect) }
            } else if let rect = native.scheduler.editorFieldRect {
                hooks.reveal(rect)
            }
            guard nativeReady(value, in: hooks.read()), let canvas else {
                pendingFocus = value
                hooks.invalidate()
                return false
            }
            focusing = true
            requestedFocus = value
            if value == kanbanID, let input = textArea {
                _ = canvas.window?.makeFirstResponder(input.textView)
            } else {
                titleInput?.focus()
            }
            let accepted = nativeAccepted(value)
            focusing = false
            requestedFocus = nil
            guard accepted else { return false }
            hooks.setFocused(value)
            lastFocused = value
            return true
        }
        var state = hooks.read()
        guard let id = keyboardID(for: value) else { return false }
        if let control = state.kanban.control(for: value),
            let rect = state.kanban.reveal(control, at: time())
        {
            publish(state, invalidate: false)
            hooks.reveal(rect)
        } else if let body = bodies[144],
            case .node(let node) = state.orgchart.model.control(
                for: value, id: UILibraryOrgChartState.id),
            let geometry = state.orgchart.layout(in: body), let rect = geometry.badges[node]
        {
            var dx = 0.0, dy = 0.0
            let clip = geometry.viewport
            if rect.x < clip.x {
                dx = rect.x - clip.x
            } else if rect.x + rect.width > clip.x + clip.width {
                dx = rect.x + rect.width - clip.x - clip.width
            }
            if rect.y < clip.y {
                dy = rect.y - clip.y
            } else if rect.y + rect.height > clip.y + clip.height {
                dy = rect.y + rect.height - clip.y - clip.height
            }
            _ = state.orgchart.scrollResult(
                by: dy, horizontal: dx, atX: clip.x, y: clip.y, in: body, at: time())
            publish(state, invalidate: false)
        }
        guard
            let target = hits(hooks.read()).first(where: {
                $0.value == value || $0.value == id || $0.keyboardID == id
            }), target.accessibilityEnabled != false
        else { return false }
        if target.rect.width > 0, target.rect.height > 0 { hooks.reveal(target.rect) }
        focusing = true
        requestedFocus = id
        let accepted = hooks.focusCanvas(id)
        focusing = false
        requestedFocus = nil
        guard accepted, hooks.focusedID() == id, keyboardID(for: value) == id else { return false }
        lastFocused = id
        var fresh = hooks.read()
        fresh.focus(value, at: time())
        publish(fresh, invalidate: false)
        if let rect = known(value, in: hooks.read())?.rect, rect.width > 0, rect.height > 0 {
            hooks.reveal(rect)
        }
        hooks.invalidate()
        return true
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        guard available, !removed else { return false }
        if hit.value == kanbanID || hit.value == hooks.read().scheduler.editorID {
            return focus(hit.value)
        }
        var state = hooks.read()
        guard known(hit.value, in: state) != nil else { return false }
        if hit.value.hasPrefix(UILibraryKanbanState.id + "."),
            state.kanban.consumeClickGuard(at: time())
        {
            publish(state)
            return true
        }
        let handled = state.activate(hit.value, at: time())
        guard handled else { return false }
        publish(state)
        return true
    }
    func key(_ event: NSEvent) -> Bool {
        guard available, !removed, event.type == .keyDown else { return false }
        let editingID =
            textArea?.focused == true
            ? kanbanID : (titleInput?.focused == true ? titleIdentity : nil)
        if let id = editingID {
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                return false
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                if id == kanbanID, event.modifierFlags.contains(.shift) { return false }
                return nativeCommand(
                    NSSelectorFromString("insertNewline:"), id: id,
                    generation: id == kanbanID ? kanbanGeneration : nil)
            }
            if event.keyCode == 48 {
                return nativeCommand(
                    NSSelectorFromString(
                        event.modifierFlags.contains(.shift) ? "insertBacktab:" : "insertTab:"),
                    id: id, generation: id == kanbanID ? kanbanGeneration : nil)
            }
            if event.keyCode == 53 {
                return nativeCommand(
                    NSSelectorFromString("cancelOperation:"), id: id,
                    generation: id == kanbanID ? kanbanGeneration : nil)
            }
            return false
        }
        let keys: [UInt16: String] = [
            123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp", 115: "Home",
            119: "End", 36: "Enter", 76: "Enter", 49: " ", 53: "Escape",
        ]
        guard let key = keys[event.keyCode], let id = hooks.focusedID(),
            UILibraryLayoutPortsState.owns(id)
        else { return false }
        var state = hooks.read()
        let handled = state.key(
            key, focused: id, at: time(), modifiers: Self.modifiers(event),
            shift: event.modifierFlags.contains(.shift))
        if handled { publish(state) }
        return handled
    }
    @discardableResult func mouseDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool
    {
        guard available, !removed, event.type == .leftMouseDown, point.x.isFinite, point.y.isFinite,
            viewport.contains(point.x, point.y), let hit
        else { return false }
        pendingFocus = nil
        var state = hooks.read()
        guard known(hit.value, in: state) != nil else { return false }
        let now = time(), accepted: Bool
        if hit.value.hasPrefix(UILibraryKanbanState.id + ".") {
            accepted = state.kanban.pointerDown(hit.value, x: point.x, y: point.y, at: now)
            if accepted { owner = .kanban }
        } else if hit.value.hasPrefix(UILibrarySchedulerState.id + "."), let body = bodies[143] {
            accepted = state.scheduler.pointerDown(
                hit.value, x: point.x, y: point.y, in: body, at: now)
            if accepted { owner = .scheduler }
        } else if hit.value == UILibraryOrgChartState.id + ".canvas", let body = bodies[144] {
            accepted = state.orgchart.beginPan(x: point.x, y: point.y, in: body, at: now)
            if accepted { owner = .orgchart }
        } else {
            return false
        }
        guard accepted else { return false }
        publish(state)
        return true
    }
    @discardableResult func drag(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard available, !removed, event.type == .leftMouseDragged, point.x.isFinite,
            point.y.isFinite, let owner
        else { return false }
        var state = hooks.read()
        switch owner {
        case .kanban: _ = state.kanban.pointerMove(x: point.x, y: point.y, at: time())
        case .scheduler:
            if let body = bodies[143] {
                _ = state.scheduler.pointerMove(x: point.x, y: point.y, in: body, at: time())
            }
        case .orgchart: _ = state.orgchart.pan(x: point.x, y: point.y, at: time())
        }
        publish(state)
        return true
    }
    func end(at point: CGPoint, cancelled: Bool = false) {
        guard !removed, let active = owner else { return }
        owner = nil
        capture = false
        var state = hooks.read()
        switch active {
        case .kanban: state.kanban.pointerUp(at: time(), cancelled: cancelled)
        case .scheduler:
            if let body = bodies[143], point.x.isFinite, point.y.isFinite {
                state.scheduler.pointerUp(
                    x: point.x, y: point.y, in: body, at: time(), cancelled: cancelled)
            } else {
                state.scheduler.cancelPointer(at: time())
            }
        case .orgchart: state.orgchart.endPan(at: time(), cancelled: cancelled)
        }
        publish(state)
    }
    func hover(_ hit: HitRegion?, at point: CGPoint?) {
        guard available, !removed else { return }
        let id = point.map { viewport.contains($0.x, $0.y) } == false ? nil : hit?.value
        var state = hooks.read()
        state.hover(id, at: time())
        publish(state)
    }
    /// Once routed, only unconsumed deltas reach the outer page, exactly once.
    /// Kanban and OrgChart contain horizontal overscroll as their source does.
    func scroll(
        _ event: NSEvent, at point: CGPoint,
        chainRemainder: (_ vertical: Double, _ horizontal: Double) -> Void
    ) -> Bool {
        guard available, !removed, event.type == .scrollWheel else { return false }
        let finished =
            event.phase.contains(.ended) || event.phase.contains(.cancelled)
            || event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled)
        guard viewport.contains(point.x, point.y),
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else {
            if schedulerWheelActive, finished {
                var state = hooks.read()
                state.scheduler.finishHorizontalSwipe(at: time())
                schedulerWheelActive = false
                publish(state)
            }
            return false
        }
        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
        var dy = -Double(event.scrollingDeltaY) * factor,
            dx = -Double(event.scrollingDeltaX) * factor
        if event.modifierFlags.contains(.shift), dx == 0 {
            dx = dy
            dy = 0
        }
        guard dx.isFinite, dy.isFinite else { return false }
        var state = hooks.read()
        let y: Double, x: Double
        let overScheduler =
            bodies[143] != nil
            && state.scheduler.model.layout?.card.contains(point.x, point.y) == true
        let finishAway = schedulerWheelActive && finished && !overScheduler
        if finishAway {
            state.scheduler.finishHorizontalSwipe(at: time())
            schedulerWheelActive = false
        }
        if bodies[142] != nil, state.kanban.model.layout?.board.contains(point.x, point.y) == true {
            let result = state.kanban.scroll(by: dy, horizontal: dx, at: time())
            y = result.remainderVertical
            x = 0
        } else if overScheduler {
            let result = state.scheduler.scrollResult(
                by: dy, horizontal: dx, x: point.x, y: point.y, at: time())
            y = result.remainderVertical
            x = result.remainderHorizontal
            if dx != 0 { schedulerWheelActive = !finished }
            if finished {
                state.scheduler.finishHorizontalSwipe(at: time())
                schedulerWheelActive = false
            }
        } else if let body = bodies[144],
            state.orgchart.layout(in: body)?.viewport.contains(point.x, point.y) == true
        {
            let result = state.orgchart.scrollResult(
                by: dy, horizontal: dx, atX: point.x, y: point.y, in: body, at: time())
            y = result.remainderVertical
            x = 0
        } else {
            if finishAway { publish(state) }
            return false
        }
        publish(state)
        if y != 0 || x != 0 { chainRemainder(y, x) }
        return true
    }
    func cancel(at now: Double) {
        guard !removed else { return }
        owner = nil
        capture = false
        var state = hooks.read()
        let t = max(now, state.lastTime)
        if schedulerWheelActive { state.scheduler.finishHorizontalSwipe(at: t) }
        schedulerWheelActive = false
        state.cancelPointer(at: t)
        state.hover(nil, at: t)
        publish(state, invalidate: false)
    }
    func remove(at now: Double) {
        guard !removed else { return }
        cancel(at: now)
        pendingFocus = nil
        placing = true
        if let input = textArea {
            input.changed = nil
            input.focusChanged = nil
            input.command = nil
            input.dismiss = nil
            input.submit = nil
            if input.focused { resignNative(input.textView, id: kanbanID) }
            input.textView.delegate = nil
            input.scroll.removeFromSuperview()
        }
        titleInput?.changed = nil
        titleInput?.focusChanged = nil
        titleInput?.command = nil
        titleInput?.remove()
        textArea = nil
        titleInput = nil
        kanbanGeneration = nil
        titleIdentity = nil
        queuedChanges = []
        queuedFocus = []
        pendingNativeBlur = []
        effects = []
        available = false
        removed = true
        placing = false
    }
    func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        let state = hooks.read(), base = state.navigationCandidates(hits: hits),
            views = UILibrarySchedulerState.id + ".views"
        return base.filter { hit in hit.keyboardID != views || hit.accessibilityChecked == true }
            .map { hit in
                var copy = hit
                if hit.keyboardID == views { copy.keyboardID = views }
                return copy
            }
    }
    private static func modifiers(_ event: NSEvent) -> UICompositeModifiers {
        var value: UICompositeModifiers = []
        if event.modifierFlags.contains(.command) { value.insert(.command) }
        if event.modifierFlags.contains(.control) { value.insert(.control) }
        if event.modifierFlags.contains(.option) { value.insert(.option) }
        if event.modifierFlags.contains(.shift) { value.insert(.shift) }
        return value
    }
}
