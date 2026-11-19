import StingAppKit
import AppKit
import QuartzCore
import OneShotUI
import OneShotUIAppKit
import StingRender
import OneShotUICatalogSupport

/// Actual native callbacks only. No test windows, event monitors, timers,
/// synthetic input or application activation are owned by this adapter.
@MainActor final class UILibraryCompositeHost: NSObject {
    struct Hooks {
        var clock: () -> Double, read: () -> UILibraryCompositePortsState,
            write: (UILibraryCompositePortsState) -> Void
        var focusedID: () -> String?, setFocused: (String?) -> Void, focusCanvas: (String) -> Bool
        var reveal: (OneShotUI.Rect) -> Void, invalidate: () -> Void, announce: (String) -> Void,
            navigate: (Bool) -> Void, link: (UILinkEffect) -> Void
    }
    private struct Field {
        let id, label, text, placeholder: String, frame, content: OneShotUI.Rect, font: Double,
            generation: UInt64, enabled: Bool
    }
    @MainActor private final class PreviewClip: NSView {
        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }
        override var acceptsFirstResponder: Bool { false }
    }
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private var fields: [String: NativeTextInput] = [:], descriptions: [String: Field] = [:],
        bodies: [Int: OneShotUI.Rect] = [:]
    private var viewport = OneShotUI.Rect(0, 0, 0, 0), available = false, removed = false,
        placing = false, synchronizing = false, consuming = false
    private var frameTime = 0.0, epoch: UInt64 = 0, previewEpoch: UInt64 = 0,
        previewTheme: UIAICanvasPreview.Theme?
    private var pendingFocus: String?, pendingOrigin: String?, pendingSelectAll = false,
        preparedFocus: String?
    private var changedIDs = Set<String>(), focusIDs = Set<String>(),
        effects: [UILibraryCompositePortsState.Effect] = []
    private var preview: UIAICanvasPreviewHost?, previewClip: PreviewClip?,
        previewGeneration: UInt64?
    private var menuCommands: [Int: (UInt64, String, UILinkActivation)] = [:]
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
        super.init()
    }
    var nativeViews: [NSView] {
        var views: [NSView] = fields.keys.sorted().compactMap { fields[$0]?.field }
        if let clip = previewClip { views.append(clip) }
        return views
    }
    var nativeInputIDs: Set<String> {
        Set(
            fields.compactMap { id, input in
                available && !removed && !input.field.isHidden ? id : nil
            })
    }
    var overlayPanels: [OneShotUI.Rect] { available && !removed ? hooks.read().overlayPanels : [] }
    var navigationAnchor: String? { available && !removed ? pendingFocus : nil }
    private func time() -> Double {
        max(hooks.read().lastTime, synchronizing ? frameTime : hooks.clock())
    }
    private static func valid(_ r: OneShotUI.Rect) -> Bool {
        [r.x, r.y, r.width, r.height].allSatisfy(\.isFinite) && r.width > 0 && r.height > 0
    }
    private static func fits(_ r: OneShotUI.Rect, in clip: OneShotUI.Rect) -> Bool {
        valid(r) && clip.contains(r, tolerance: 0.01)
    }
    private func describe(_ state: UILibraryCompositePortsState) -> [Field] {
        let address = state.address.fields.map {
            Field(
                id: $0.id, label: $0.label, text: $0.value, placeholder: $0.placeholder,
                frame: $0.frame, content: $0.contentFrame, font: $0.fontSize,
                generation: $0.generation, enabled: $0.enabled)
        }
        return address
            + state.canvas.fields.map {
                Field(
                    id: $0.id, label: $0.label, text: $0.text, placeholder: $0.placeholder,
                    frame: $0.frame, content: $0.contentFrame, font: $0.fontSize,
                    generation: $0.generation, enabled: $0.enabled)
            }
    }
    private func publish(_ proposed: UILibraryCompositePortsState, invalidate: Bool = true) {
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
                case .address(.focus(let field)):
                    requestFocus(UILibraryAddressState.id + "." + field.rawValue)
                case .address(.reveal(let rect)), .mega(.reveal(let rect)),
                    .canvas(.reveal(let rect)):
                    if available { hooks.reveal(rect) }
                case .address(.announce(let text)), .canvas(.announcement(let text)),
                    .canvas(.error(let text)):
                    if available { hooks.announce(text) }
                case .mega(.focus(let id)): requestFocus(id)
                case .mega(.link(let effect)): if available, !removed { hooks.link(effect) }
                case .canvas(.focus(let id, let all)): requestFocus(id, selectAll: all)
                case .canvas(.copy(let generation, let text)):
                    guard available, !removed else { continue }
                    let clipboard = NSPasteboard.general
                    clipboard.clearContents()
                    let accepted = clipboard.setString(text, forType: .string)
                    var state = hooks.read()
                    state.canvas.acknowledgeCopy(generation, success: accepted, at: time())
                    publish(state)
                default: break  // Local fixture completions and value proposals stay pure.
                }
            }
        }
    }
    func synchronize(
        bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, at now: Double, available: Bool,
        dark: Bool, resolveInk: (Ink) -> Ink
    ) {
        guard !removed, !synchronizing, now.isFinite, now >= hooks.read().lastTime else { return }
        synchronizing = true
        frameTime = now
        self.bodies = bodies
        self.viewport = viewport
        self.available = available
        defer { synchronizing = false }
        var focusState = hooks.read()
        if focusState.mega.model.focused != nil,
            (hooks.focusedID()?.hasPrefix("navigation.mega.") != true
                || canvas?.window?.firstResponder !== canvas)
        {
            focusState.mega.blur(outside: true, at: now)
            hooks.write(focusState)
        }
        let theme = UIAICanvasPreview.Theme(dark: dark, resolveInk: resolveInk)
        if previewTheme != theme {
            previewTheme = theme
            var state = hooks.read()
            state.canvas.setPreviewTheme(theme, at: now)
            hooks.write(state)
        }
        let old = descriptions, all = describe(hooks.read())
        descriptions = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        placing = true
        for d in all {
            if let old = old[d.id], old.generation != d.generation,
                let input = fields.removeValue(forKey: d.id)
            {
                clear(input)
            }
            if fields[d.id] == nil, let canvas {
                fields[d.id] = NativeTextInput(
                    in: canvas, id: d.id, label: d.label, placeholder: d.placeholder, value: d.text)
            }
            guard let input = fields[d.id] else { continue }
            let mount = epoch, generation = d.generation
            input.changed = { [weak self] in
                guard let self, self.epoch == mount else { return }
                self.nativeChanged(d.id, generation: generation)
            }
            input.selectionChanged = { [weak self] in
                guard let self, self.epoch == mount else { return }
                self.nativeChanged(d.id, generation: generation)
            }
            input.focusChanged = { [weak self] _ in
                guard let self, self.epoch == mount else { return }
                self.nativeFocusChanged(d.id, generation: generation)
            }
            input.command = { [weak self] selector in
                guard let self, self.epoch == mount else { return false }
                return self.nativeCommand(selector, id: d.id, generation: generation)
            }
            if input.field.isEnabled != d.enabled { input.field.isEnabled = d.enabled }
            if input.field.isEditable != d.enabled { input.field.isEditable = d.enabled }
            input.synchronize(d.text, placeholder: d.placeholder)
            input.place(
                d.content, font: d.font, ink: resolveInk(d.enabled ? .text : .muted),
                hidden: !available || !Self.fits(d.frame, in: viewport))
        }
        for id in fields.keys where descriptions[id] == nil {
            fields[id]?.place(.init(0, 0, 0, 0), font: 13, ink: resolveInk(.text), hidden: true)
        }
        placing = false
        let changes = changedIDs, focuses = focusIDs
        changedIDs = []
        focusIDs = []
        for id in changes {
            if let d = descriptions[id] { nativeChanged(id, generation: d.generation) }
        }
        for id in focuses where fields[id]?.focused == true {
            if let d = descriptions[id] { nativeFocusChanged(id, generation: d.generation) }
        }
        synchronizePreview()
        publish(hooks.read(), invalidate: false)
        if !available {
            pendingFocus = nil
            preparedFocus = nil
        } else {
            finishPendingFocus()
        }
    }
    private func clear(_ input: NativeTextInput) {
        input.changed = nil
        input.selectionChanged = nil
        input.focusChanged = nil
        input.command = nil
        input.remove()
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
        if id.hasPrefix("forms.address.") {
            _ = state.address.updateField(
                id: id, text: input.text, at: now, isComposing: input.isComposing,
                generation: generation)
        } else {
            state.canvas.updateField(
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
            pendingFocus = nil
            preparedFocus = nil
            hooks.setFocused(id)
            var state = hooks.read()
            state.mega.blur(outside: true, at: time())
            hooks.write(state)
            acknowledgeFocus(id)
        } else {
            guard !input.isComposing else { return }
            nativeChanged(id, generation: generation)
            if hooks.focusedID() == id { hooks.setFocused(nil) }
            var state = hooks.read()
            if id.hasPrefix("forms.address.") {
                _ = state.address.commitField(id: id, at: time(), generation: generation)
            } else {
                state.canvas.focus(nil, at: time())
            }
            publish(state)
        }
    }
    private func nativeCommand(_ selector: Selector, id: String, generation: UInt64) -> Bool {
        guard available, !removed, let input = fields[id], input.focused, !input.isComposing,
            descriptions[id]?.generation == generation
        else { return false }
        let name = NSStringFromSelector(selector),
            key =
                name == "moveDown:"
                ? "ArrowDown"
                : name == "moveUp:"
                    ? "ArrowUp"
                    : name == "cancelOperation:"
                        ? "Escape"
                        : name == "insertTab:" || name == "insertBacktab:"
                            ? "Tab"
                            : name == "insertNewline:"
                                || name == "insertNewlineIgnoringFieldEditor:" ? "Enter" : nil
        guard let key else { return false }
        nativeChanged(id, generation: generation)
        var state = hooks.read()
        let now = time(), handled: Bool
        if id.hasPrefix("forms.address.") {
            handled = state.address.key(key, focused: id, at: now)
        } else {
            handled = state.canvas.key(
                key, focused: id, at: now, isEditing: true, isComposing: false)
        }
        publish(state)
        if key == "Tab" {
            pendingFocus = nil
            preparedFocus = nil
            hooks.navigate(name == "insertBacktab:")
            return true
        }
        return handled
    }
    private func nativeAccepted(_ id: String) -> Bool {
        guard nativeInputIDs.contains(id), let input = fields[id], input.focused,
            let editor = input.editor, canvas?.window?.firstResponder === editor,
            let d = descriptions[id]
        else { return false }
        let r = input.field.frame
        return abs(r.minX - d.content.x) < 0.01 && abs(r.minY - d.content.y) < 0.01
            && abs(r.width - d.content.width) < 0.01 && abs(r.height - d.content.height) < 0.01
    }
    private func acknowledgeFocus(_ id: String) {
        var state = hooks.read()
        let now = time()
        if id.hasPrefix("forms.address."), let d = descriptions[id] {
            _ = state.address.acknowledgeFocus(id: id, generation: d.generation, at: now)
        } else if id.hasPrefix("navigation.mega.") {
            _ = state.mega.acknowledgeFocus(id: id, at: now)
        } else {
            state.canvas.focus(id, at: now)
        }
        publish(state, invalidate: false)
    }
    private func requestFocus(_ id: String, selectAll: Bool = false) {
        guard available, !removed else { return }
        let changed = pendingFocus != id || pendingSelectAll != selectAll
        if pendingFocus != id {
            pendingOrigin = hooks.focusedID()
            preparedFocus = nil
        }
        pendingFocus = id
        pendingSelectAll = selectAll
        // An inactive or temporarily unprepared responder waits for a real
        // placement/key-window event; retrying must not create an idle loop.
        if changed { hooks.invalidate() }
    }
    private func finishPendingFocus() {
        guard let id = pendingFocus else { return }
        guard hooks.focusedID() == pendingOrigin || hooks.focusedID() == id else {
            pendingFocus = nil
            preparedFocus = nil
            return
        }
        if focus(id) {
            if pendingSelectAll, let editor = fields[id]?.editor {
                editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
            }
            pendingFocus = nil
            preparedFocus = nil
            pendingSelectAll = false
        }
    }
    private func hits() -> [HitRegion] {
        let state = hooks.read()
        var list = DisplayList(width: viewport.width, height: viewport.height)
        for index in 151...153 {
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
        if nativeInputIDs.contains(value) { return value }
        return hits().first { $0.value == value && $0.acceptsInput && Self.valid($0.rect) }.map {
            $0.keyboardID ?? $0.value
        }
    }
    @discardableResult func focus(_ value: String?) -> Bool {
        guard value.map(UILibraryCompositePortsState.owns) == true else {
            pendingFocus = nil
            preparedFocus = nil
            if !removed {
                var state = hooks.read()
                state.mega.blur(outside: true, at: time())
                state.canvas.focus(nil, at: time())
                publish(state, invalidate: false)
            }
            return false
        }
        guard available, !removed, let value else { return false }
        if descriptions[value] != nil {
            guard nativeInputIDs.contains(value), let input = fields[value], input.field.isEnabled
            else {
                if let d = descriptions[value], d.enabled {
                    hooks.reveal(d.frame)
                    requestFocus(value)
                }
                return false
            }
            input.focus()
            guard nativeAccepted(value) else {
                requestFocus(value)
                return false
            }
            hooks.setFocused(value)
            acknowledgeFocus(value)
            return true
        }
        let current = hooks.read()
        if value.hasPrefix("navigation.mega."), !current.mega.model.tabStops.contains(value) {
            return false
        }
        if value.hasPrefix("ai.canvas.line.") {
            guard current.canvas.model.view == .code, current.canvas.model.edit == nil,
                let line = Int(value.dropFirst("ai.canvas.line.".count)),
                current.canvas.model.shownLines.indices.contains(line)
            else { return false }
        }
        if preparedFocus != value {
            preparedFocus = value
            var state = hooks.read()
            let prepared: Bool
            if value.hasPrefix("navigation.mega.") {
                prepared = state.mega.prepareFocus(id: value, at: time())
            } else if value.hasPrefix("ai.canvas.line.") {
                prepared = state.canvas.prepareFocus(id: value, at: time())
            } else {
                prepared = false
            }
            if prepared { publish(state) }
        }
        guard let id = keyboardID(for: value) else {
            if value.hasPrefix("navigation.mega.") || value.hasPrefix("ai.canvas.line.") {
                requestFocus(value)
            } else if let g = current.canvas.model.layout {
                let rect: OneShotUI.Rect?
                switch value {
                case "ai.canvas.mode.code", "ai.canvas.mode.preview": rect = g.modes
                case "ai.canvas.copy": rect = g.copy
                case "ai.canvas.previous": rect = g.previous
                case "ai.canvas.next": rect = g.next
                case "ai.canvas.send": rect = g.send
                case "ai.canvas.suggestion": rect = g.suggestion
                default: rect = nil
                }
                if let rect, Self.valid(rect) {
                    hooks.reveal(rect)
                    requestFocus(value)
                }
            }
            return false
        }
        guard hooks.focusCanvas(id), hooks.focusedID() == id else {
            requestFocus(value)
            return false
        }
        acknowledgeFocus(value)
        return true
    }
    func navigationCandidates(hits input: [HitRegion]) -> [HitRegion] {
        let state = hooks.read()
        var hits = state.navigationCandidates(hits: input)
        // Logical Tab projections are separate from pointer/AX drawing. Entry
        // first prepares/reveals the destination, then acknowledges real focus.
        if available, state.mega.model.visible {
            let ordered = state.mega.model.tabStops,
                existing = Dictionary(
                    hits.filter { $0.value.hasPrefix("navigation.mega.") }.map { ($0.value, $0) },
                    uniquingKeysWith: { a, _ in a })
            let position = hits.firstIndex { $0.value.hasPrefix("navigation.mega.") } ?? hits.count
            hits.removeAll { $0.value.hasPrefix("navigation.mega.") }
            let logical = ordered.compactMap { id -> HitRegion? in
                if let hit = existing[id] { return hit }
                guard let control = state.mega.model.control(for: id) else { return nil }
                let rect = state.mega.model.rect(for: control) ?? state.mega.model.navRect
                var hit = HitRegion(
                    Self.valid(rect) ? rect : state.mega.model.navRect, .choose, id,
                    accessibilityLabel: "Menu item", accessibilityRole: .button)
                hit.keyboardID = id
                return hit
            }
            hits.insert(contentsOf: logical, at: min(position, hits.count))
        }
        let model = state.canvas.model, id = UILibraryAICanvasState.id + ".line.\(model.activeLine)"
        if available, model.visible, model.view == .code, model.edit == nil,
            model.shownLines.indices.contains(model.activeLine),
            !hits.contains(where: { $0.value == id }), let body = model.layout?.documentBody
        {
            var hit = HitRegion(
                body, .choose, id, accessibilityLabel: "Code line \(model.activeLine+1)",
                accessibilityRole: .button)
            hit.keyboardID = id
            let index =
                hits.lastIndex { $0.value.hasPrefix("ai.canvas.") }.map { $0 + 1 } ?? hits.count
            hits.insert(hit, at: index)
        }
        return hits
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        guard available, !removed, UILibraryCompositePortsState.owns(hit.value) else {
            return false
        }
        if descriptions[hit.value] != nil { return focus(hit.value) }
        var state = hooks.read()
        let accepted = state.activate(hit.value, at: time())
        if accepted { publish(state) }
        return accepted
    }
    func key(_ event: NSEvent) -> Bool {
        guard available, !removed, event.type == .keyDown, !previewHasResponder else {
            return false
        }
        let id = fields.first { $0.value.focused }?.key ?? hooks.focusedID()
        guard let id, UILibraryCompositePortsState.owns(id) else { return false }
        let keys: [UInt16: String] = [
            123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp", 115: "Home",
            119: "End", 116: "PageUp", 121: "PageDown", 36: "Enter", 76: "Enter", 49: " ",
            53: "Escape", 48: "Tab",
        ]
        let key = keys[event.keyCode] ?? event.charactersIgnoringModifiers ?? ""
        if let input = fields[id], input.focused {
            guard !input.isComposing else { return false }
            if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                let selector =
                    key == "ArrowDown"
                    ? "moveDown:"
                    : key == "ArrowUp"
                        ? "moveUp:"
                        : key == "Enter"
                            ? "insertNewline:"
                            : key == "Escape"
                                ? "cancelOperation:"
                                : key == "Tab"
                                    ? (event.modifierFlags.contains(.shift)
                                        ? "insertBacktab:" : "insertTab:") : nil
                if let selector, let d = descriptions[id] {
                    return nativeCommand(
                        NSSelectorFromString(selector), id: id, generation: d.generation)
                }
            }
            return false
        }
        var state = hooks.read()
        let accepted = state.key(
            key, focused: id, at: time(), modifiers: Self.modifiers(event), isEditing: false,
            isComposing: false)
        if accepted { publish(state) }
        return accepted
    }
    /// Called by the existing genuine event monitor before AppKit can blur a
    /// street editor. Option activation is dispatched once and input consumed.
    func pointerDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool {
        guard available, !removed else { return false }
        pendingFocus = nil
        preparedFocus = nil
        var state = hooks.read()
        let now = time(), value = hit?.value
        let insideMega =
            value?.hasPrefix("navigation.mega.") == true
            || state.mega.host.contains(point.x, point.y)
        state.mega.blur(outside: !insideMega, at: now)
        if event.type == .leftMouseDown, let value, state.address.preservesNativeFocus(value) {
            let accepted = state.address.activate(value, at: now)
            publish(state)
            return accepted
        }
        if value?.hasPrefix("forms.address.") != true { state.address.dismissOverlays(at: now) }
        publish(state)
        return false
    }
    func mouseDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool {
        guard available, !removed, let hit, UILibraryCompositePortsState.owns(hit.value) else {
            return false
        }
        if event.type == .otherMouseDown, hit.value.hasPrefix("navigation.mega.") {
            var state = hooks.read()
            let accepted = state.mega.activate(
                hit.value, at: time(), activation: .middle, modifiers: Self.modifiers(event))
            if accepted { publish(state) }
            return accepted
        }
        guard event.type == .leftMouseDown else { return false }
        if descriptions[hit.value] != nil { return focus(hit.value) }
        if hit.value.hasPrefix("navigation.mega.") {
            // Native focus opens a trigger before click; the source350ms guard
            // prevents that same physical click from immediately closing it.
            _ = focus(hit.value)
            var state = hooks.read()
            let accepted = state.mega.activate(
                hit.value, at: time(), modifiers: Self.modifiers(event))
            if accepted { publish(state) }
            return accepted
        }
        return activate(hit)
    }
    func hover(_ hit: HitRegion?, at point: CGPoint?) {
        guard !removed else { return }
        var state = hooks.read()
        let now = time()
        if available, let point {
            state.address.hover(hit?.value)
            state.mega.hover(hit?.value, x: point.x, y: point.y, at: now)
        } else {
            state.mega.hover(nil, x: -1, y: -1, at: now)
        }
        publish(state, invalidate: false)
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
        guard dy.isFinite, dx.isFinite else { return false }
        var state = hooks.read()
        let result = state.scroll(by: dy, horizontal: dx, x: point.x, y: point.y, at: time())
        guard result.handled else { return false }
        publish(state)
        if result.remainderVertical != 0 || result.remainderHorizontal != 0 {
            chainRemainder(result.remainderVertical, result.remainderHorizontal)
        }
        return true
    }
    func contextMenu(at point: CGPoint) -> Bool {
        guard available, !removed, let canvas, let event = NSApp.currentEvent,
            let hit = hits().last(where: {
                $0.rect.contains(point.x, point.y) && $0.value.hasPrefix("navigation.mega.")
            }), hit.accessibilityURL != nil
        else { return false }
        let menu = NSMenu(title: hit.accessibilityLabel ?? "Link")
        menu.autoenablesItems = false
        menuCommands = [:]
        for (index, pair) in [
            ("Open in new window", UILinkActivation.openInNewContext),
            ("Copy link address", .copyAddress),
        ].enumerated() {
            let item = NSMenuItem(title: pair.0, action: #selector(linkMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
            menuCommands[index] = (epoch, hit.value, pair.1)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: canvas)
        return true
    }
    @objc private func linkMenu(_ sender: NSMenuItem) {
        guard available, !removed, let command = menuCommands[sender.tag], command.0 == epoch else {
            return
        }
        var state = hooks.read()
        let accepted = state.mega.activate(command.1, at: time(), activation: command.2)
        if accepted { publish(state) }
    }
    private var previewHasResponder: Bool {
        guard let preview, let view = canvas?.window?.firstResponder as? NSView else {
            return false
        }
        return view === preview.view || view.isDescendant(of: preview.view)
    }
    private func clearPreview() {
        previewEpoch &+= 1
        previewGeneration = nil
        if previewHasResponder {
            if let canvas, canvas.window?.makeFirstResponder(canvas) == true {
                hooks.setFocused(nil)
            }
        }
        preview?.onCompletion = nil
        preview?.remove()
        preview = nil
        previewClip?.removeFromSuperview()
        previewClip = nil
    }
    private func synchronizePreview() {
        guard available, !removed, let canvas, var document = hooks.read().canvas.previewDescriptor
        else {
            if preview != nil { clearPreview() }
            return
        }
        // A Metal version/line badge occupies the bottom34pt. Reserve that strip
        // explicitly so a native content subview cannot cover the shared chrome.
        document.frame.height = max(0, document.frame.height - 34)
        let visible = document.frame.clipped(to: viewport)
        guard Self.valid(visible) else {
            if preview != nil { clearPreview() }
            return
        }
        if preview == nil {
            previewEpoch &+= 1
            let mount = epoch, presentation = previewEpoch
            let provider = UIAICanvasPreviewHost(), clip = PreviewClip(frame: .zero)
            clip.wantsLayer = true
            clip.layer?.masksToBounds = true
            canvas.addSubview(clip)
            clip.addSubview(provider.view)
            preview = provider
            previewClip = clip
            provider.onCompletion = { [weak self, weak provider] generation, error in
                guard let self, !self.removed, self.available, self.epoch == mount,
                    self.previewEpoch == presentation, self.preview === provider,
                    self.previewGeneration == generation,
                    self.hooks.read().canvas.previewDescriptor?.generation == generation
                else { return }
                var state = self.hooks.read()
                state.canvas.acknowledgePreview(
                    generation: generation, error: error, at: self.time())
                self.publish(state)
            }
        }
        guard let provider = preview, let clip = previewClip else { return }
        previewGeneration = document.generation
        let clipFrame = NSRect(
            x: visible.x, y: visible.y, width: visible.width, height: visible.height)
        if clip.frame != clipFrame { clip.frame = clipFrame }
        if provider.document?.generation != document.generation
            || provider.document?.html != document.html
        {
            provider.install(document)
        }
        // A changed document install sets an absolute frame first. Correct it
        // afterwards, but leave an unchanged native viewport alone on warm frames.
        let providerFrame = NSRect(
            x: document.frame.x - visible.x, y: document.frame.y - visible.y,
            width: document.frame.width, height: document.frame.height)
        if provider.view.frame != providerFrame { provider.setFrame(providerFrame) }
        if clip.isHidden { clip.isHidden = false }
    }
    func nativeScrollReceiver(_ hit: NSView, event: NSEvent) -> NSView? {
        guard available, !removed, event.type == .scrollWheel, let preview, let clip = previewClip,
            !clip.isHiddenOrHasHiddenAncestor, clip.superview === canvas,
            preview.view.superview === clip, preview.document?.generation == previewGeneration,
            previewGeneration == hooks.read().canvas.previewDescriptor?.generation,
            hit === preview.view || hit.isDescendant(of: preview.view)
        else { return nil }
        // Preserve the genuine WebKit receiver; PointerScrollWindow delivers
        // once. Native edge handoff is a platform/isolated-machine check.
        return hit
    }
    func cancel(at now: Double) {
        guard !removed else { return }
        pendingFocus = nil
        preparedFocus = nil
        menuCommands = [:]
        var state = hooks.read()
        state.cancel(at: max(now, state.lastTime))
        publish(state, invalidate: false)
        if !available, preview != nil { clearPreview() }
    }
    func remove(at now: Double) {
        guard !removed else { return }
        pendingFocus = nil
        preparedFocus = nil
        epoch &+= 1
        placing = true
        clearPreview()
        for input in fields.values { clear(input) }
        fields = [:]
        descriptions = [:]
        effects = []
        changedIDs = []
        focusIDs = []
        menuCommands = [:]
        var state = hooks.read()
        state.unmount(at: max(now, state.lastTime))
        hooks.write(state)
        available = false
        removed = true
        placing = false
    }
    private static func modifiers(_ event: NSEvent) -> UICompositeModifiers {
        var value: UICompositeModifiers = []
        if event.modifierFlags.contains(.command) { value.insert(.command) }
        if event.modifierFlags.contains(.control) { value.insert(.control) }
        if event.modifierFlags.contains(.shift) { value.insert(.shift) }
        if event.modifierFlags.contains(.option) { value.insert(.option) }
        return value
    }
}
