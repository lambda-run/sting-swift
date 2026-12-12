import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import StingRender
import OneShotUICatalogSupport

/// Native text clients for the portable editor owners. The existing catalog
/// supplies one event monitor, clock, popup mask and navigation coordinator.
@MainActor final class UILibraryEditorHost {
    typealias Hooks = UILibraryContainerHost.Hooks
    @MainActor private final class Clip: NSView {
        override var isFlipped: Bool { true }
        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            isHidden = true
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    }
    private let richClip = Clip(), mentionsClip = Clip()
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private var rich: UIRichTextNativeEditor?, mentions: NativeMentionsInput?,
        link: NativeTextInput?
    private var available = false, removed = false, placing = false, consuming = false,
        applying = false, frameTime: Double?
    private var viewport = OneShotUI.Rect(0, 0, 0, 0), pendingFocus: String?
    private var deferredRich = false, deferredMentions = false, deferredLink = false,
        deferredFocus = false
    private var richGeneration: UInt64?, linkGeneration: UInt64?, palette: [Ink] = []
    private var richColors: UIRichTextNativeEditor.Colors?,
        mentionColors: NativeMentionsInput.Colors?
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
        canvas.addSubview(richClip)
        canvas.addSubview(mentionsClip)
    }
    static func owns(_ id: String) -> Bool {
        id.hasPrefix("forms.richtext.") || id.hasPrefix("forms.mentions.")
    }
    var nativeViews: [NSView] { [richClip, mentionsClip] + (link.map { [$0.field] } ?? []) }
    var popupNativeViews: [NSView] { link.map { !$0.field.isHidden ? [$0.field] : [] } ?? [] }
    var nativeInputIDs: Set<String> {
        guard available, !removed else { return [] }
        var result = Set<String>()
        if rich != nil, !richClip.isHidden { result.insert("forms.richtext.body") }
        if mentions != nil, !mentionsClip.isHidden { result.insert("forms.mentions.editor") }
        if link?.field.isHidden == false { result.insert("forms.richtext.link") }
        return result
    }
    var overlayPanels: [OneShotUI.Rect] {
        guard available, !removed else { return [] }
        let state = hooks.read()
        return state.richText.overlayPanels + state.mentions.overlayPanels
    }
    private func time() -> Double { max(hooks.read().lastTime, frameTime ?? hooks.clock()) }
    private func color(_ ink: Ink) -> NSColor {
        NSColor(
            calibratedRed: min(1, max(0, ink.r)), green: min(1, max(0, ink.g)),
            blue: min(1, max(0, ink.b)), alpha: min(1, max(0, ink.a)))
    }
    private func publish(_ state: UILibraryContainerPortsState, invalidate: Bool = true) {
        hooks.write(state)
        consume()
        if invalidate { hooks.invalidate() }
    }
    func synchronize(
        viewport: OneShotUI.Rect, at now: Double, available: Bool, resolveInk: (Ink) -> Ink
    ) {
        guard !removed, now.isFinite, now >= hooks.read().lastTime else { return }
        self.viewport = viewport
        self.available = available
        frameTime = now
        defer { frameTime = nil }
        let next: [Ink] = [.text, .muted, .accent, .selected, .warning, .panel, .onPrimary].map(
            resolveInk)
        if next != palette {
            palette = next
            richColors = .init(
                text: color(next[0]), muted: color(next[1]), accent: color(next[2]),
                codeBackground: color(next[5]))
            mentionColors = .init(
                text: color(next[0]), placeholder: color(next[1]), mention: color(next[2]),
                mentionBackground: color(next[3]), command: color(next[4]),
                commandBackground: color(next[4].opacity(0.15)))
            if let rich { rich.synchronize(model: hooks.read().richText.model, colors: richColors) }
            if let mentions {
                let state = hooks.read().mentions
                mentions.synchronize(
                    document: state.model.document, selection: state.model.selection,
                    generation: state.generation, placeholder: state.model.placeholder,
                    colors: mentionColors)
            }
        }
        // Consume native commands before a model echo can overwrite the native
        // selection/undo state from which those commands were requested.
        consume()
        placeNative()
        finishFocus()
    }
    private func canHide(_ view: NSView) -> Bool {
        guard let canvas else { return true }
        if let responder = canvas.window?.firstResponder as? NSView,
            responder === view || responder.isDescendant(of: view)
        {
            return canvas.window?.makeFirstResponder(canvas) == true
        }
        return true
    }
    private func placeNative() {
        guard !removed, let canvas else { return }
        placing = true
        defer {
            placing = false
            if deferredRich {
                deferredRich = false
                if let rich { richChanged(rich.snapshot(), generation: richGeneration ?? 0) }
            }
            if deferredMentions {
                deferredMentions = false
                if let mentions { mentionsChanged(mentions.snapshot()) }
            }
            if deferredLink {
                deferredLink = false
                if let generation = linkGeneration { linkChanged(generation: generation) }
            }
            if deferredFocus {
                deferredFocus = false
                if let rich { richFocus(rich.focused, generation: richGeneration ?? 0) }
                if let mentions { mentionsFocus(mentions.focused, generation: mentions.generation) }
                if let link { linkFocus(link.focused, generation: linkGeneration ?? 0) }
            }
        }
        let state = hooks.read()
        if let region = state.richText.nativeRegions.first {
            if richGeneration != region.generation {
                rich?.remove()
                rich = nil
                richGeneration = region.generation
            }
            if rich == nil {
                let input = UIRichTextNativeEditor(
                    model: state.richText.model, colors: richColors ?? .init(), id: region.id)
                rich = input
                richClip.addSubview(input.view)
                input.now = { [weak self] in self?.time() ?? 0 }
                let generation = region.generation
                input.changed = { [weak self] snapshot in
                    self?.richChanged(snapshot, generation: generation)
                }
                input.selectionChanged = input.changed
                input.focusChanged = { [weak self] on in self?.richFocus(on, generation: generation)
                }
                input.command = { [weak self] selector, shift, composing in
                    self?.nativeCommand(
                        selector, id: "forms.richtext.body", shift: shift, composing: composing)
                        ?? false
                }
            }
            if let rich {
                rich.synchronize(model: state.richText.model)
                let placement = UILibraryEditorViewport(document: region.rect, viewport: viewport),
                    hidden = !available || !placement.visible
                if !hidden || canHide(rich.view) {
                    richClip.frame = NSRect(
                        x: placement.frame.x, y: placement.frame.y, width: placement.frame.width,
                        height: placement.frame.height)
                    richClip.isHidden = hidden
                    rich.place(in: placement.documentFrame, hidden: hidden)
                }
            }
        } else if let rich, canHide(rich.view) {
            richClip.isHidden = true
            rich.place(in: .init(0, 0, 0, 0), hidden: true)
        }
        if let field = state.mentions.nativeFields.first {
            if mentions == nil {
                let input = NativeMentionsInput(colors: mentionColors ?? .init())
                mentions = input
                mentionsClip.addSubview(input.view)
                input.view.identifier = NSUserInterfaceItemIdentifier(field.id)
                input.view.setAccessibilityIdentifier(field.id)
                input.changed = { [weak self] snapshot in self?.mentionsChanged(snapshot) }
                input.focusChanged = { [weak self] on, generation in
                    self?.mentionsFocus(on, generation: generation)
                }
                input.command = { [weak self] selector, shift, composing, _ in
                    self?.nativeCommand(
                        selector, id: "forms.mentions.editor", shift: shift, composing: composing)
                        ?? false
                }
            }
            if let mentions {
                mentions.synchronize(
                    document: field.document, selection: field.selection,
                    generation: field.generation, placeholder: field.placeholder,
                    tokenScales: field.tokenScales)
                let placement = UILibraryEditorViewport(document: field.frame, viewport: viewport),
                    hidden = !available || !placement.visible
                if !hidden || canHide(mentions.view) {
                    mentionsClip.frame = NSRect(
                        x: placement.frame.x, y: placement.frame.y, width: placement.frame.width,
                        height: placement.frame.height)
                    mentionsClip.isHidden = hidden
                    mentions.place(in: placement.documentFrame, hidden: hidden)
                }
                mentions.view.setAccessibilityHelp(
                    "Type @ or / to choose a token. Enter sends; Shift+Enter inserts a newline.")
            }
        } else if let mentions, canHide(mentions.view) {
            mentionsClip.isHidden = true
            mentions.place(in: .init(0, 0, 0, 0), hidden: true)
        }
        if let field = state.richText.fields.first {
            if linkGeneration != field.generation {
                link?.remove()
                link = nil
                linkGeneration = field.generation
            }
            if link == nil {
                link = NativeTextInput(
                    in: canvas, id: field.id, label: field.label, placeholder: field.placeholder,
                    value: field.text)
            }
            if let link {
                let generation = field.generation
                link.changed = { [weak self] in self?.linkChanged(generation: generation) }
                link.selectionChanged = link.changed
                link.focusChanged = { [weak self] on in self?.linkFocus(on, generation: generation)
                }
                link.command = { [weak self] selector in
                    self?.nativeCommand(
                        selector, id: field.id,
                        shift: NSApp.currentEvent?.modifierFlags.contains(.shift) == true,
                        composing: self?.link?.isComposing == true) ?? false
                }
                link.synchronize(field.text, placeholder: field.placeholder)
                let
                    content = Rect(
                        field.rect.x + 8, field.rect.y + (field.rect.height - 20.8) / 2,
                        max(0, field.rect.width - 16), 20.8),
                    hidden = !available || !viewport.contains(content, tolerance: 0.01)
                link.place(content, font: 13, ink: palette.last ?? .onPrimary, hidden: hidden)
            }
        } else {
            link?.remove()
            link = nil
            linkGeneration = nil
        }
    }
    private func richChanged(_ snapshot: UIRichTextNativeEditor.Snapshot, generation: UInt64) {
        if placing {
            deferredRich = true
            return
        }
        guard !removed, !applying, generation == hooks.read().richText.generation, let rich,
            let canvas
        else { return }
        let r = snapshot.selectionRect,
            native = rich.textView.convert(
                NSRect(x: r.x, y: r.y, width: r.width, height: r.height), to: canvas)
        var state = hooks.read()
        state.richText.setNativeSnapshot(
            document: snapshot.document, selection: snapshot.selection,
            isComposing: snapshot.isComposing, typingMarks: snapshot.typingMarks,
            linkDraft: snapshot.linkDraft, synchronizeLinkDraft: true,
            selectionRect: Rect(native.minX, native.minY, native.width, native.height), at: time())
        publish(state)
        if available, rich.focused, snapshot.selection.length == 0,
            NSApp.currentEvent?.type == .keyDown
        {
            hooks.reveal(Rect(native.minX, native.minY, native.width, native.height))
        }
    }
    private func richFocus(_ on: Bool, generation: UInt64) {
        if placing {
            deferredFocus = true
            return
        }
        guard !removed, generation == hooks.read().richText.generation else { return }
        if !on, let rich { richChanged(rich.snapshot(), generation: generation) }
        let id = on ? "forms.richtext.body" : nil
        if on {
            hooks.setFocused(id)
        } else if hooks.focusedID() == "forms.richtext.body" {
            hooks.setFocused(nil)
        }
        var state = hooks.read()
        state.richText.focus(
            on
                ? id
                : (pendingFocus?.hasPrefix("forms.richtext.") == true
                    ? pendingFocus : hooks.focusedID()), at: time())
        publish(state)
    }
    private func mentionsChanged(_ snapshot: NativeMentionsInput.Snapshot) {
        if placing {
            deferredMentions = true
            return
        }
        guard !removed, !applying else { return }
        var state = hooks.read()
        guard
            state.mentions.updateNative(
                document: snapshot.document, selection: snapshot.selection, caret: snapshot.caret,
                generation: snapshot.generation, isComposing: snapshot.isComposing, at: time())
        else { return }
        publish(state)
        if available, mentions?.focused == true, snapshot.selection.length == 0,
            NSApp.currentEvent?.type == .keyDown
        {
            let frame = state.mentions.editorContent, r = snapshot.caret
            hooks.reveal(Rect(frame.x + r.x, frame.y + r.y, r.width, r.height))
        }
    }
    private func mentionsFocus(_ on: Bool, generation: UInt64) {
        if placing {
            deferredFocus = true
            return
        }
        guard !removed else { return }
        var state = hooks.read()
        if on {
            guard state.mentions.acknowledgeFocus(generation: generation, at: time()) else {
                return
            }
            hooks.setFocused("forms.mentions.editor")
        } else {
            state.mentions.blur(generation: generation, at: time())
            if hooks.focusedID() == "forms.mentions.editor" { hooks.setFocused(nil) }
        }
        publish(state)
    }
    private func linkChanged(generation: UInt64) {
        if placing {
            deferredLink = true
            return
        }
        guard !removed, !applying, let link, !link.isComposing else { return }
        var state = hooks.read()
        guard
            state.richText.updateField(
                id: "forms.richtext.link", text: link.text, generation: generation, at: time())
        else { return }
        publish(state)
    }
    private func linkFocus(_ on: Bool, generation: UInt64) {
        if placing {
            deferredFocus = true
            return
        }
        guard !removed, generation == hooks.read().richText.generation else { return }
        if !on { linkChanged(generation: generation) }
        if on {
            hooks.setFocused("forms.richtext.link")
        } else if hooks.focusedID() == "forms.richtext.link" {
            hooks.setFocused(nil)
        }
        var state = hooks.read()
        if !on { state.richText.blurField("forms.richtext.link", at: time()) }
        state.richText.focus(hooks.focusedID(), at: time())
        publish(state)
    }
    private func consume() {
        guard !removed, !consuming else { return }
        consuming = true
        defer { consuming = false }
        let effects = hooks.update { state in
            (state.richText.takeEffects(), state.mentions.takeEffects())
        }
        guard let (richTextEffects, mentionEffects) = effects else { return }
        for effect in richTextEffects {
            switch effect {
            case .focus(let id): pendingFocus = id
            case .nativeCommand(let command): _ = rich?.perform(command)
            case .nativeLink(let value): _ = rich?.applyLink(value)
            case .nativeCancelLink(let restoringFocus):
                rich?.cancelLink(restoringFocus: restoringFocus)
            case .change: break  // The source fixture supplies no onChange provider.
            }
        }
        for effect in mentionEffects {
            switch effect {
            case .focus: pendingFocus = "forms.mentions.editor"
            case .documentChanged: break
            case .sent: break  // The authored wrapper paints its local sent message.
            case .shake: break
            }
        }
        if available, !placing {
            placeNative()
            finishFocus()
        }
    }
    private func finishFocus() {
        guard !removed, available, !placing, let id = pendingFocus else { return }
        var accepted = false
        if id == "forms.richtext.body", let rich, !rich.view.isHiddenOrHasHiddenAncestor {
            rich.focus()
            accepted = rich.focused
        } else if id == "forms.mentions.editor", let mentions,
            !mentions.view.isHiddenOrHasHiddenAncestor
        {
            mentions.focus()
            accepted = mentions.focused
        } else if id == "forms.richtext.link", let link, !link.field.isHidden {
            link.focus()
            accepted = link.focused
        } else if id.hasPrefix("forms.richtext.tool.") {
            accepted = hooks.focusCanvas(id)
        }
        guard accepted else { return }
        pendingFocus = nil
        hooks.setFocused(id)
        if id.hasPrefix("forms.richtext.") {
            var state = hooks.read()
            state.richText.focus(id, at: time())
            hooks.write(state)
        }
    }
    @discardableResult func focus(_ id: String) -> Bool {
        guard available, !removed, Self.owns(id) else { return false }
        pendingFocus = id
        placeNative()
        finishFocus()
        return pendingFocus == nil
    }
    func prepareForAction(toward id: String?) -> Bool {
        guard !removed else { return true }
        if let id,
            hooks.read().richText.preservesNativeFocus(id)
                || hooks.read().mentions.preservesNativeFocus(id)
        {
            return true
        }
        pendingFocus = nil
        let current = hooks.focusedID()
        guard let current, Self.owns(current), current != id else { return true }
        if current == "forms.richtext.body", let rich {
            richChanged(rich.snapshot(), generation: richGeneration ?? 0)
        }
        if current == "forms.mentions.editor", let mentions { mentionsChanged(mentions.snapshot()) }
        if current == "forms.richtext.link", let generation = linkGeneration {
            linkChanged(generation: generation)
        }
        guard let canvas else { return true }
        return canvas.window?.makeFirstResponder(canvas) == true
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        let id = hit.keyboardID ?? hit.value
        guard !removed, available, Self.owns(id), hit.accessibility.enabled != false else {
            return false
        }
        if id == "forms.richtext.body" || id == "forms.mentions.editor"
            || id == "forms.richtext.link"
        {
            return focus(id)
        }
        if let rich, rich.focused { richChanged(rich.snapshot(), generation: richGeneration ?? 0) }
        if let mentions, mentions.focused { mentionsChanged(mentions.snapshot()) }
        var state = hooks.read()
        let handled =
            id.hasPrefix("forms.richtext.")
            ? state.richText.activate(id, at: time()) : state.mentions.activate(id, at: time())
        if handled { publish(state) }
        return handled
    }
    private func sendKey(
        _ key: String, id: String, shift: Bool = false, modifiers: UICompositeModifiers = []
    ) -> Bool {
        var state = hooks.read()
        let handled: Bool
        if id.hasPrefix("forms.richtext.") {
            handled = state.richText.key(
                key, focused: id, at: time(), modifiers: modifiers,
                isEditing: id.hasSuffix(".body") || id.hasSuffix(".link"),
                isComposing: rich?.isComposing == true || link?.isComposing == true)
        } else {
            handled = state.mentions.key(
                key, focused: id, at: time(), shift: shift,
                isComposing: mentions?.view.hasMarkedText() == true)
        }
        if handled { publish(state) }
        return handled
    }
    private func nativeCommand(_ selector: Selector, id: String, shift: Bool, composing: Bool)
        -> Bool
    {
        guard available, !removed, !composing else { return false }
        let map = [
            "insertNewline:": "Enter", "insertTab:": "Tab", "insertBacktab:": "Tab",
            "moveUp:": "ArrowUp", "moveDown:": "ArrowDown", "cancelOperation:": "Escape",
        ]
        guard let key = map[NSStringFromSelector(selector)] else { return false }
        if sendKey(key, id: id, shift: shift) { return true }
        if key == "Tab" {
            hooks.navigate(shift)
            return true
        }
        return false
    }
    func key(_ event: NSEvent) -> Bool {
        guard available, !removed, let id = hooks.focusedID(), Self.owns(id) else { return false }
        if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        var modifiers: UICompositeModifiers = []
        if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        let names: [UInt16: String] = [
            36: "Enter", 76: "Enter", 48: "Tab", 53: "Escape", 49: " ", 123: "ArrowLeft",
            124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp", 115: "Home", 119: "End",
        ]
        guard let key = names[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased()
        else { return false }
        if sendKey(key, id: id, shift: modifiers.contains(.shift), modifiers: modifiers) {
            return true
        }
        if key == "Tab", modifiers.intersection([.command, .control, .option]).isEmpty {
            hooks.navigate(modifiers.contains(.shift))
            return true
        }
        return false
    }
    func scroll(_ event: NSEvent, at point: CGPoint, chainRemainder: (Double, Double) -> Void)
        -> Bool
    {
        guard available, !removed,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
        var dy = -Double(event.scrollingDeltaY) * factor,
            dx = -Double(event.scrollingDeltaX) * factor
        if event.modifierFlags.contains(.shift), dx == 0 {
            dx = dy
            dy = 0
        }
        var state = hooks.read()
        let result = state.mentions.scrollResult(
            by: dy, horizontal: dx, x: point.x, y: point.y, at: time())
        guard result.handled else { return false }
        hooks.write(state)
        chainRemainder(result.remainderVertical, result.remainderHorizontal)
        if result.consumedVertical != 0 { hooks.invalidate() }
        return true
    }
    func pointerDown(_ event: NSEvent, hit: HitRegion?) -> Bool {
        guard available, !removed, let canvas else { return false }
        let point = canvas.convert(event.locationInWindow, from: nil)
        let ownPanel = overlayPanels.contains { $0.contains(point.x, point.y) },
            id = hit.map { $0.keyboardID ?? $0.value }
        if !ownPanel, !prepareForAction(toward: id) { return true }
        if !ownPanel, id?.hasPrefix("forms.mentions.") != true {
            var state = hooks.read()
            state.mentions.dismissOverlays(at: time())
            publish(state)
        }
        return false
    }
    func mouseDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool {
        guard let hit, Self.owns(hit.keyboardID ?? hit.value), event.buttonNumber == 0 else {
            return false
        }
        return activate(hit)
    }
    func hover(_ hit: HitRegion?) {
        guard available, !removed else { return }
        var state = hooks.read()
        state.mentions.hover(hit?.value)
        hooks.write(state)
    }
    func remove(at now: Double) {
        guard !removed else { return }
        _ = prepareForAction(toward: nil)
        removed = true
        available = false
        pendingFocus = nil
        rich?.remove()
        rich = nil
        richClip.removeFromSuperview()
        mentionsClip.removeFromSuperview()
        mentions?.view.delegate = nil
        mentions?.view.removeFromSuperview()
        mentions = nil
        link?.remove()
        link = nil
    }
}
