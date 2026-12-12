import StingAppKit
import OneShotUIAppKit
import AppKit
import UniformTypeIdentifiers
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Native callbacks only. Tests use the pure data owner; this adapter never
/// starts a timer, event monitor, application, window or synthetic input.
@MainActor final class UILibraryDataHost: NSObject {
    struct Hooks {
        var takeEffects: () -> [UILibraryDataPortsState.Effect]
        var clock: () -> Double
        var read: () -> UILibraryDataPortsState
        var write: (UILibraryDataPortsState) -> Void
        var focusedID: () -> String?
        var setFocused: (String?) -> Void
        var focusCanvas: (String) -> Bool
        var reveal: (OneShotUI.Rect) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
        var navigate: (Bool) -> Void
        var ownerWindow: () -> NSWindow?
    }
    private struct Field {
        let id, label, text, placeholder: String, rect, contentRect: OneShotUI.Rect,
            generation: UInt64, font: Double, mono, commitsOnBlur: Bool
    }
    private enum Owner: Sendable { case basic, large, server, binary }
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private var fields: [String: NativeTextInput] = [:], descriptions: [String: Field] = [:],
        bodies: [Int: OneShotUI.Rect] = [:]
    private var viewport = OneShotUI.Rect(0, 0, 0, 0), available = false, removed = false,
        placing = false, synchronizing = false, consuming = false
    private var frameTime = 0.0, owner: Owner?, capture = false, pointerID: String?
    private var pendingFocus: String?, pendingFocusOrigin: String?, pendingSelectAll = false
    private var changedIDs = Set<String>(), focusIDs = Set<String>(),
        effects: [UILibraryDataPortsState.Effect] = []
    private var exportTask: Task<Void, Never>?, largeGridTask: Task<Void, Never>?
    private var epoch: UInt64 = 0, savePanel: NSSavePanel?,
        menuCommands: [Int: (UInt64, String)] = [:]
    private var fixtureWorker: Task<UIBinaryView?, Never>?, fixtureInstallation: Task<Void, Never>?,
        fixtureGeneration: UInt64?
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
        super.init()
    }
    var nativeViews: [NSView] { fields.keys.sorted().compactMap { fields[$0]?.field } }
    var nativeInputIDs: Set<String> {
        Set(
            fields.compactMap { id, input in
                available && !removed && !input.field.isHidden ? id : nil
            })
    }
    var overlayPanels: [OneShotUI.Rect] { available && !removed ? hooks.read().overlayPanels : [] }
    var isCapturing: Bool { available && !removed && (capture || owner != nil) }
    var navigationAnchor: String? { available && !removed ? pendingFocus : nil }
    private func time() -> Double {
        max(hooks.read().lastTime, synchronizing ? frameTime : hooks.clock())
    }
    private static func fits(_ rect: OneShotUI.Rect, in clip: OneShotUI.Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite) && rect.width > 0
            && rect.height > 0 && clip.contains(rect, tolerance: 0.01)
    }
    private func describe(_ state: UILibraryDataPortsState) -> [Field] {
        let gridFields = state.gridBasic.fields + state.grid50k.fields + state.gridServer.fields
        return gridFields.map {
            Field(
                id: $0.id, label: $0.placeholder.isEmpty ? $0.kind.rawValue : $0.placeholder,
                text: $0.text, placeholder: $0.placeholder, rect: $0.rect,
                contentRect: OneShotUI.Rect(
                    $0.rect.x + 8, $0.rect.y + ($0.rect.height - 18) / 2,
                    max(0, $0.rect.width - 16), 18), generation: $0.generation, font: 12,
                mono: $0.kind != .cell, commitsOnBlur: $0.kind == .cell)
        }
            + state.binary.fields.map {
                Field(
                    id: $0.id, label: $0.label, text: $0.value, placeholder: $0.placeholder,
                    rect: $0.frame, contentRect: $0.contentFrame, generation: $0.generation,
                    font: $0.fontSize, mono: true, commitsOnBlur: false)
            }
    }
    private func publish(_ proposed: UILibraryDataPortsState, invalidate: Bool = true) {
        var state = proposed
        let incoming = state.takeEffects()
        hooks.write(state)
        effects.append(contentsOf: incoming)
        consume()
        if invalidate { hooks.invalidate() }
    }
    private func consume() {
        guard !consuming else { return }
        consuming = true
        defer { consuming = false }
        while !effects.isEmpty {
            let batch = effects
            effects = []
            for effect in batch {
                switch effect {
                case .gridBasic(let effect): consumeGrid(effect, owner: .basic)
                case .grid50k(let effect): consumeGrid(effect, owner: .large)
                case .gridServer(let effect): consumeGrid(effect, owner: .server)
                case .binary(.focus(let id, let selectAll)): requestFocus(id, selectAll: selectAll)
                case .binary(.capturePointer(let value)): capture = value && available
                case .binary(.clipboardWrite(let request)):
                    guard available, !removed else { continue }
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    let success = pasteboard.setString(request.text, forType: .string)
                    var state = hooks.read()
                    state.binary.acknowledgeCopy(request.generation, success: success, at: time())
                    publish(state)
                case .binary(.prepareFixture(let generation, let megabytes)):
                    prepareFixture(generation: generation, megabytes: megabytes)
                case .binary(.cancelFixture(let generation)):
                    if fixtureGeneration == generation { cancelFixture() }
                case .binary(.contextMenu(let menu)): show(menu)
                case .binary(.announcement(let text)): hooks.announce(text)
                default: break  // Typed data proposals are handled by each wrapper.
                }
            }
        }
    }
    private func consumeGrid(_ effect: UIDataGridView.Effect, owner: Owner) {
        switch effect {
        case .focus(let request):
            if let rect = request.rect { hooks.reveal(rect) }
            requestFocus(request.id, selectAll: request.selectAll)
        case .capture(let value): capture = value && available
        case .reveal(let rect): hooks.reveal(rect)
        case .announce(let text): hooks.announce(text)
        case .model(.export(let request)): save(request, owner: owner)
        case .model(.toast(let toast)):
            hooks.announce(toast.title + (toast.description.map { ". " + $0 } ?? ""))
        default: break
        }
    }
    func synchronize(
        bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, at now: Double, available: Bool,
        resolveInk: (Ink) -> Ink
    ) {
        guard !removed, !synchronizing, now.isFinite, now >= hooks.read().lastTime else { return }
        synchronizing = true
        frameTime = now
        self.bodies = bodies
        self.viewport = viewport
        self.available = available
        defer { synchronizing = false }
        if largeGridTask == nil, let prepare = hooks.read().grid50k.largeGridPreparation {
            largeGridTask = Task { [weak self] in
                guard !Task.isCancelled else { return }
                let prepared = await Task.detached(priority: .userInitiated, operation: prepare).value
                guard let self, !Task.isCancelled, !self.removed else { return }
                self.largeGridTask = nil
                var state = self.hooks.read()
                if state.grid50k.installLargeGrid(prepared, at: self.time()) { self.publish(state) }
            }
        }
        var paletteState = hooks.read()
        paletteState.binary.setPalette(UIBinaryPalette(resolveInk: resolveInk), at: now)
        hooks.write(paletteState)
        let previousDescriptions = descriptions
        let descriptors = describe(hooks.read())
        descriptions = Dictionary(
            descriptors.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        placing = true
        for d in descriptors {
            if let old = previousDescriptions[d.id], old.generation != d.generation,
                let input = fields.removeValue(forKey: d.id)
            {
                input.changed = nil
                input.selectionChanged = nil
                input.focusChanged = nil
                input.command = nil
                input.remove()
            }
            if fields[d.id] == nil, let canvas {
                let input = NativeTextInput(
                    in: canvas, id: d.id, label: d.label, placeholder: d.placeholder, value: d.text)
                fields[d.id] = input
            }
            guard let input = fields[d.id] else { continue }
            let generation = d.generation
            input.changed = { [weak self] in self?.nativeChanged(d.id, generation: generation) }
            input.selectionChanged = { [weak self] in
                self?.nativeChanged(d.id, generation: generation)
            }
            input.focusChanged = { [weak self] _ in
                self?.nativeFocusChanged(d.id, generation: generation)
            }
            input.command = { [weak self] selector in
                self?.nativeCommand(selector, id: d.id, generation: generation) ?? false
            }
            let covered = overlayPanels.contains {
                let r = $0.clipped(to: d.rect)
                return r.width > 0 && r.height > 0
            }
            let hidden = !available || covered || !Self.fits(d.rect, in: viewport)
            input.synchronize(d.text, placeholder: d.placeholder)
            input.place(
                d.contentRect, font: d.font, mono: d.mono, ink: resolveInk(.text), hidden: hidden)
        }
        for id in Array(fields.keys) where descriptions[id] == nil {
            guard let input = fields[id] else { continue }
            input.place(.init(0, 0, 0, 0), font: 13, ink: resolveInk(.text), hidden: true)
            // Keep an in-flight IME transaction until AppKit settles it, but do
            // not cache one native field for every historical edited cell.
            guard !input.isComposing else { continue }
            input.changed = nil
            input.selectionChanged = nil
            input.focusChanged = nil
            input.command = nil
            input.remove()
            fields.removeValue(forKey: id)
        }
        placing = false
        let changed = changedIDs, focused = focusIDs
        changedIDs = []
        focusIDs = []
        for id in changed {
            if let d = descriptions[id] { nativeChanged(id, generation: d.generation) }
        }
        for id in focused where fields[id]?.focused == true {
            if let d = descriptions[id] { nativeFocusChanged(id, generation: d.generation) }
        }
        effects.append(contentsOf: hooks.takeEffects())
        consume()
        if !available { cancel(at: now) } else { finishPendingFocus() }
    }
    private func nativeChanged(_ id: String, generation: UInt64) {
        guard !removed, let input = fields[id], descriptions[id]?.generation == generation else {
            return
        }
        if placing {
            changedIDs.insert(id)
            return
        }
        var state = hooks.read()
        let now = time()
        if id.hasPrefix("data.gridBasic.") {
            state.gridBasic.updateField(
                id: id, text: input.text, at: now, isComposing: input.isComposing,
                generation: generation)
        } else if id.hasPrefix("data.grid50k.") {
            state.grid50k.updateField(
                id: id, text: input.text, at: now, isComposing: input.isComposing,
                generation: generation)
        } else if id.hasPrefix("data.gridServer.") {
            state.gridServer.updateField(
                id: id, text: input.text, at: now, isComposing: input.isComposing,
                generation: generation)
        } else {
            state.binary.updateField(
                id, text: input.text, isComposing: input.isComposing, generation: generation,
                at: now)
        }
        publish(state)
    }
    private func nativeFocusChanged(_ id: String, generation: UInt64) {
        guard !removed, let input = fields[id], descriptions[id]?.generation == generation else {
            return
        }
        if placing {
            focusIDs.insert(id)
            return
        }
        if input.focused {
            guard nativeAccepted(id) else { return }
            if pendingFocus != id { pendingFocus = nil }
            hooks.setFocused(id)
            acknowledgeFocus(id)
        } else {
            guard !input.isComposing else { return }
            nativeChanged(id, generation: generation)
            if hooks.focusedID() == id { hooks.setFocused(nil) }
            if descriptions[id]?.commitsOnBlur == true { _ = commit(id, generation: generation) }
        }
    }
    private func nativeCommand(_ selector: Selector, id: String, generation: UInt64) -> Bool {
        guard available, !removed, let input = fields[id], input.focused, !input.isComposing,
            descriptions[id]?.generation == generation
        else { return false }
        let command = NSStringFromSelector(selector)
        if command == "insertTab:" || command == "insertBacktab:" {
            nativeChanged(id, generation: generation)
            if descriptions[id]?.commitsOnBlur == true, !commit(id, generation: generation) {
                return true
            }
            pendingFocus = nil
            hooks.navigate(command == "insertBacktab:")
            return true
        }
        if command == "insertNewline:" || command == "insertNewlineIgnoringFieldEditor:" {
            nativeChanged(id, generation: generation)
            _ = commit(id, generation: generation)
            return true
        }
        if command == "cancelOperation:" {
            var state = hooks.read()
            let now = time()
            if id.hasPrefix("data.gridBasic.") {
                state.gridBasic.cancelField(id: id, at: now, generation: generation)
            } else if id.hasPrefix("data.grid50k.") {
                state.grid50k.cancelField(id: id, at: now, generation: generation)
            } else if id.hasPrefix("data.gridServer.") {
                state.gridServer.cancelField(id: id, at: now, generation: generation)
            } else {
                state.binary.cancelField(id, at: now)
            }
            publish(state)
            return true
        }
        return false
    }
    private func commit(_ id: String, generation: UInt64) -> Bool {
        var state = hooks.read()
        let now = time(), accepted: Bool
        if id.hasPrefix("data.gridBasic.") {
            accepted = state.gridBasic.commitField(id: id, at: now, generation: generation)
        } else if id.hasPrefix("data.grid50k.") {
            accepted = state.grid50k.commitField(id: id, at: now, generation: generation)
        } else if id.hasPrefix("data.gridServer.") {
            accepted = state.gridServer.commitField(id: id, at: now, generation: generation)
        } else {
            accepted = state.binary.commitField(
                id, backward: NSApp.currentEvent?.modifierFlags.contains(.shift) == true, at: now)
        }
        publish(state)
        return accepted
    }
    private func nativeAccepted(_ id: String) -> Bool {
        guard nativeInputIDs.contains(id), let input = fields[id], input.focused,
            let editor = input.editor, canvas?.window?.firstResponder === editor,
            let d = descriptions[id]
        else { return false }
        let r = input.field.frame
        return abs(r.minX - d.contentRect.x) < 0.01 && abs(r.minY - d.contentRect.y) < 0.01
            && abs(r.width - d.contentRect.width) < 0.01
            && abs(r.height - d.contentRect.height) < 0.01
    }
    private func acknowledgeFocus(_ id: String) {
        var state = hooks.read()
        let now = time()
        if id.hasPrefix("data.gridBasic.") {
            _ = state.gridBasic.acknowledgeFocus(id: id, at: now)
        } else if id.hasPrefix("data.grid50k.") {
            _ = state.grid50k.acknowledgeFocus(id: id, at: now)
        } else if id.hasPrefix("data.gridServer.") {
            _ = state.gridServer.acknowledgeFocus(id: id, at: now)
        } else {
            state.binary.focus(id, at: now)
        }
        publish(state, invalidate: false)
    }
    private func requestFocus(_ id: String, selectAll: Bool = false) {
        guard available, !removed else { return }
        pendingFocus = id
        pendingFocusOrigin = hooks.focusedID()
        pendingSelectAll = selectAll
        hooks.invalidate()
    }
    private func finishPendingFocus() {
        guard let id = pendingFocus else { return }
        guard hooks.focusedID() == pendingFocusOrigin || hooks.focusedID() == id else {
            pendingFocus = nil
            return
        }
        if focus(id) {
            if pendingSelectAll, let input = fields[id], let editor = input.editor {
                editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
            }
            pendingFocus = nil
            pendingSelectAll = false
        }
    }
    private func hits() -> [HitRegion] {
        let state = hooks.read()
        var list = DisplayList(width: viewport.width, height: viewport.height)
        for index in [148, 149, 150, 164] {
            if let body = bodies[index] {
                state.draw(
                    index, in: body, nativeInputs: nativeInputIDs, focused: hooks.focusedID(),
                    into: &list)
            }
        }
        state.drawOverlays(
            viewport: viewport, nativeInputs: nativeInputIDs, focused: hooks.focusedID(),
            into: &list)
        return list.hits
    }
    func keyboardID(for value: String) -> String? {
        if descriptions[value] != nil { return value }
        return hits().first { $0.value == value && $0.accessibility.enabled != false }.map {
            $0.keyboardID ?? $0.value
        }
    }
    @discardableResult func focus(_ value: String?) -> Bool {
        if value.map(UILibraryDataPortsState.owns) != true {
            pendingFocus = nil
            return false
        }
        guard available, !removed, let value else { return false }
        if descriptions[value] != nil {
            guard nativeInputIDs.contains(value), let input = fields[value] else { return false }
            input.focus()
            guard nativeAccepted(value) else { return false }
            hooks.setFocused(value)
            acknowledgeFocus(value)
            return true
        }
        guard let id = keyboardID(for: value), hooks.focusCanvas(id), hooks.focusedID() == id else {
            return false
        }
        acknowledgeFocus(value)
        return true
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        guard available, !removed, UILibraryDataPortsState.owns(hit.value) else { return false }
        if descriptions[hit.value] != nil { return focus(hit.value) }
        var state = hooks.read()
        let accepted = state.activate(hit.value, at: time())
        if accepted { publish(state) }
        return accepted
    }
    func key(_ event: NSEvent) -> Bool {
        guard available, !removed, event.type == .keyDown else { return false }
        let id = fields.first { $0.value.focused }?.key ?? hooks.focusedID()
        guard let id, UILibraryDataPortsState.owns(id) else { return false }
        let keys: [UInt16: String] = [
            123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp", 115: "Home",
            119: "End", 116: "PageUp", 121: "PageDown", 36: "Enter", 76: "Enter", 49: " ",
            53: "Escape", 48: "Tab", 51: "Backspace", 117: "Delete", 120: "F2",
        ]
        let key = keys[event.keyCode] ?? event.charactersIgnoringModifiers ?? ""
        if let input = fields[id], input.focused {
            guard !input.isComposing else { return false }
            let command =
                key == "Enter"
                ? "insertNewline:"
                : key == "Escape"
                    ? "cancelOperation:"
                    : key == "Tab"
                        ? (event.modifierFlags.contains(.shift) ? "insertBacktab:" : "insertTab:")
                        : nil
            if let command, let d = descriptions[id] {
                return nativeCommand(
                    NSSelectorFromString(command), id: id, generation: d.generation)
            }
        }
        let input = fields[id], selection = input?.selection ?? NSRange(location: 0, length: 0)
        var state = hooks.read()
        let handled = state.key(
            key, focused: id, at: time(), modifiers: UICompositeModifiers(event.modifierFlags),
            isEditing: input?.focused == true, isComposing: input?.isComposing == true,
            caretAtStart: selection.location == 0,
            caretAtEnd: selection.location + selection.length == (input?.text.utf16.count ?? 0))
        if handled { publish(state) }
        return handled
    }
    func mouseDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool {
        guard available, !removed, event.type == .leftMouseDown,
            viewport.contains(point.x, point.y), let hit, UILibraryDataPortsState.owns(hit.value)
        else { return false }
        pendingFocus = nil
        var state = hooks.read()
        let now = time(), accepted: Bool
        if hit.value.hasPrefix("data.gridBasic."), let body = bodies[164] {
            accepted = state.gridBasic.pointerDown(
                hit.value, x: point.x, y: point.y, in: body, at: now, touch: false,
                clickCount: event.clickCount, modifiers: UICompositeModifiers(event.modifierFlags))
            if accepted { owner = .basic }
        } else if hit.value.hasPrefix("data.grid50k."), let body = bodies[148] {
            accepted = state.grid50k.pointerDown(
                hit.value, x: point.x, y: point.y, in: body, at: now, touch: false,
                clickCount: event.clickCount, modifiers: UICompositeModifiers(event.modifierFlags))
            if accepted { owner = .large }
        } else if hit.value.hasPrefix("data.gridServer."), let body = bodies[149] {
            accepted = state.gridServer.pointerDown(
                hit.value, x: point.x, y: point.y, in: body, at: now, touch: false,
                clickCount: event.clickCount, modifiers: UICompositeModifiers(event.modifierFlags))
            if accepted { owner = .server }
        } else {
            accepted = state.binary.pointerDown(
                hit.value, x: point.x, y: point.y, at: now,
                shift: event.modifierFlags.contains(.shift), touch: false, button: 0)
            if accepted { owner = .binary }
        }
        if accepted {
            pointerID = hit.value
            publish(state)
        }
        return accepted
    }
    func drag(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard available, !removed, event.type == .leftMouseDragged, let owner else { return false }
        var state = hooks.read()
        switch owner {
        case .basic:
            if let body = bodies[164] {
                state.gridBasic.pointerMove(x: point.x, y: point.y, in: body, at: time())
            }
        case .large:
            if let body = bodies[148] {
                state.grid50k.pointerMove(x: point.x, y: point.y, in: body, at: time())
            }
        case .server:
            if let body = bodies[149] {
                state.gridServer.pointerMove(x: point.x, y: point.y, in: body, at: time())
            }
        case .binary: state.binary.pointerMove(x: point.x, y: point.y, at: time())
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
        case .basic:
            if let body = bodies[164] {
                state.gridBasic.pointerUp(
                    x: point.x, y: point.y, in: body, at: time(), cancelled: cancelled)
            }
        case .large:
            if let body = bodies[148] {
                state.grid50k.pointerUp(
                    x: point.x, y: point.y, in: body, at: time(), cancelled: cancelled)
            }
        case .server:
            if let body = bodies[149] {
                state.gridServer.pointerUp(
                    x: point.x, y: point.y, in: body, at: time(), cancelled: cancelled)
            }
        case .binary:
            state.binary.pointerUp(x: point.x, y: point.y, at: time(), cancelled: cancelled)
        }
        pointerID = nil
        publish(state)
    }
    func scroll(_ event: NSEvent, at point: CGPoint, chainRemainder: (Double, Double) -> Void)
        -> Bool
    {
        guard available, !removed, event.type == .scrollWheel, viewport.contains(point.x, point.y)
        else { return false }
        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
        var dy = -Double(event.scrollingDeltaY) * factor,
            dx = -Double(event.scrollingDeltaX) * factor
        if event.modifierFlags.contains(.shift), dx == 0 {
            dx = dy
            dy = 0
        }
        guard dx.isFinite, dy.isFinite else { return false }
        var state = hooks.read()
        let now = time()
        if state.binary.wheelZoom(
            deltaY: dy, x: point.x, y: point.y, modifiers: UICompositeModifiers(event.modifierFlags), at: now)
        {
            publish(state)
            return true
        }
        let y: Double, x: Double, handled: Bool
        // A popup can extend above/below its card or cover the next card.
        // Resolve overlay ownership before card bounds, just as draw order does.
        let target: Owner?
        if state.gridServer.overlayPanels.contains(where: { $0.contains(point.x, point.y) }) {
            target = .server
        } else if state.grid50k.overlayPanels.contains(where: { $0.contains(point.x, point.y) }) {
            target = .large
        } else if state.gridBasic.overlayPanels.contains(where: { $0.contains(point.x, point.y) }) {
            target = .basic
        } else if bodies[164]?.contains(point.x, point.y) == true {
            target = .basic
        } else if bodies[148]?.contains(point.x, point.y) == true {
            target = .large
        } else if bodies[149]?.contains(point.x, point.y) == true {
            target = .server
        } else if bodies[150]?.contains(point.x, point.y) == true {
            target = .binary
        } else {
            target = nil
        }
        switch target {
        case .some(.basic):
            let r = state.gridBasic.scrollResult(
                by: dy, horizontal: dx, x: point.x, y: point.y, at: now)
            y = r.remainderVertical
            x = r.remainderHorizontal
            handled = r.handled
        case .some(.large):
            let r = state.grid50k.scrollResult(
                by: dy, horizontal: dx, x: point.x, y: point.y, at: now)
            y = r.remainderVertical
            x = r.remainderHorizontal
            handled = r.handled
        case .some(.server):
            let r = state.gridServer.scrollResult(
                by: dy, horizontal: dx, x: point.x, y: point.y, at: now)
            y = r.remainderVertical
            x = r.remainderHorizontal
            handled = r.handled
        case .some(.binary):
            let r = state.binary.scroll(by: dy, horizontal: dx, x: point.x, y: point.y, at: now)
            y = r.remainderVertical
            x = r.remainderHorizontal
            handled = r.consumedVertical != 0 || r.consumedHorizontal != 0
        case nil: return false
        }
        guard handled else { return false }
        publish(state)
        if y != 0 || x != 0 { chainRemainder(y, x) }
        return true
    }
    func hover(_ hit: HitRegion?, at point: CGPoint?) {
        guard !removed else { return }
        var state = hooks.read()
        let now = time()
        let location: CGPoint? = point.flatMap { point in
            guard available, viewport.contains(point.x, point.y),
                bodies[150]?.contains(point.x, point.y) == true,
                !state.overlayPanels.contains(where: { $0.contains(point.x, point.y) })
            else { return nil }
            return point
        }
        state.binary.hover(
            x: location.map { Double($0.x) }, y: location.map { Double($0.y) }, at: now)
        publish(state)
    }
    func contextMenu(at point: CGPoint) -> Bool {
        guard available, !removed, bodies[150]?.contains(point.x, point.y) == true else {
            return false
        }
        var state = hooks.read()
        let handled = state.binary.contextMenu(x: point.x, y: point.y, at: time())
        if handled { publish(state) }
        return handled
    }
    private func show(_ specification: UIBinaryHexEditor.Menu) {
        guard available, !removed, let canvas else { return }
        menuCommands = [:]
        let menu = NSMenu(title: "Binary actions")
        menu.autoenablesItems = false
        for (index, item) in specification.items.enumerated() {
            let entry = NSMenuItem(
                title: item.title, action: #selector(menuSelected(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = index
            entry.isEnabled = item.enabled
            menuCommands[index] = (specification.generation, item.id)
            menu.addItem(entry)
        }
        menu.popUp(
            positioning: nil, at: CGPoint(x: specification.anchor.x, y: specification.anchor.y),
            in: canvas)
        menuCommands = [:]
    }
    @objc private func menuSelected(_ item: NSMenuItem) {
        guard available, !removed, let (generation, id) = menuCommands[item.tag] else { return }
        var state = hooks.read()
        if state.binary.activateMenu(generation: generation, itemID: id, at: time()) {
            publish(state)
        }
    }
    private func save(_ request: UIDataGrid.ExportRequest, owner: Owner) {
        guard available, !removed, savePanel == nil, exportTask == nil,
            let window = hooks.ownerWindow()
        else {
            finishExport(request.generation, owner: owner, success: false)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = request.filename
        panel.allowedContentTypes = [.commaSeparatedText]
        savePanel = panel
        let current = epoch
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, !self.removed, self.epoch == current else { return }
            self.savePanel = nil
            guard response == .OK, let url = panel.url else {
                self.finishExport(request.generation, owner: owner, success: false)
                return
            }
            let csv = request.csv, generation = request.generation
            self.exportTask = Task { [weak self] in
                let failure = await Task.detached(priority: .utility) {
                    do {
                        try Data(csv.utf8).write(to: url, options: .atomic)
                        return Optional<String>.none
                    } catch { return error.localizedDescription }
                }.value
                guard let self, !Task.isCancelled, !self.removed, self.epoch == current else {
                    return
                }
                self.exportTask = nil
                if let failure { self.hooks.announce("Could not save CSV: " + failure) }
                self.finishExport(generation, owner: owner, success: failure == nil)
            }
        }
    }
    private func cancelFixture() {
        fixtureWorker?.cancel()
        fixtureInstallation?.cancel()
        fixtureWorker = nil
        fixtureInstallation = nil
        fixtureGeneration = nil
    }
    private func prepareFixture(generation: UInt64, megabytes: Double) {
        guard !removed, megabytes.isFinite, megabytes > 0, megabytes <= 100 else { return }
        cancelFixture()
        fixtureGeneration = generation
        let current = epoch
        let worker = Task.detached(priority: .userInitiated) {
            UILibraryBinaryFixture.preparedLarge(
                megabytes: megabytes, shouldContinue: { !Task.isCancelled })
        }
        fixtureWorker = worker
        fixtureInstallation = Task { [weak self] in
            let prepared = await worker.value
            guard !Task.isCancelled, let self, !self.removed, self.epoch == current,
                self.fixtureGeneration == generation,
                self.hooks.read().binary.pendingFixtureGeneration == generation
            else { return }
            self.fixtureWorker = nil
            self.fixtureInstallation = nil
            self.fixtureGeneration = nil
            var state = self.hooks.read()
            if let prepared {
                if state.binary.installFixture(
                    generation: generation, model: prepared, at: self.time())
                {
                    self.publish(state)
                }
            } else if state.binary.failFixture(generation: generation, at: self.time()) {
                self.publish(state)
            }
        }
    }
    private func finishExport(_ generation: UInt64, owner: Owner, success: Bool) {
        guard !removed else { return }
        var state = hooks.read()
        switch owner {
        case .basic:
            _ = state.gridBasic.acknowledgeExport(
                generation: generation, success: success, at: time())
        case .large:
            _ = state.grid50k.acknowledgeExport(
                generation: generation, success: success, at: time())
        case .server:
            _ = state.gridServer.acknowledgeExport(
                generation: generation, success: success, at: time())
        case .binary: break
        }
        publish(state)
    }
    func cancel(at now: Double) {
        guard !removed else { return }
        owner = nil
        capture = false
        pointerID = nil
        pendingFocus = nil
        pendingFocusOrigin = nil
        pendingSelectAll = false
        var state = hooks.read()
        let t = max(now, state.lastTime)
        state.cancelPointer(at: t)
        state.binary.hover(x: nil, y: nil, at: t)
        publish(state, invalidate: false)
    }
    func remove(at now: Double) {
        guard !removed else { return }
        cancel(at: now)
        epoch &+= 1
        cancelFixture()
        largeGridTask?.cancel()
        largeGridTask = nil
        exportTask?.cancel()
        exportTask = nil
        pendingFocus = nil
        placing = true
        savePanel?.cancel(nil)
        savePanel = nil
        for input in fields.values {
            input.changed = nil
            input.selectionChanged = nil
            input.focusChanged = nil
            input.command = nil
            input.remove()
        }
        fields = [:]
        descriptions = [:]
        effects = []
        menuCommands = [:]
        changedIDs = []
        focusIDs = []
        var state = hooks.read()
        let time = max(now, state.lastTime)
        state.gridBasic.unmount(at: time)
        state.grid50k.unmount(at: time)
        state.gridServer.unmount(at: time)
        state.binary.unmount(at: time)
        publish(state, invalidate: false)
        available = false
        removed = true
        placing = false
    }
    func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hooks.read().navigationCandidates(hits: hits)
    }
}
