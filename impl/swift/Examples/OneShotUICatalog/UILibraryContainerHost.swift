import StingAppKit
import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Genuine native input belongs here; portable checks never instantiate this
/// host or claim that an emitted focus intent changed the system responder.
@MainActor final class UILibraryContainerHost {
    struct Hooks {
        var clock: () -> Double
        var read: () -> UILibraryContainerPortsState
        var write: (UILibraryContainerPortsState) -> Void
        var modify: ((inout UILibraryContainerPortsState) -> Void) -> Void
        var focusedID: () -> String?
        var setFocused: (String?) -> Void
        var navigate: (Bool) -> Void
        var focusCanvas: (String) -> Bool
        var clearFocus: (String) -> Void
        var reveal: (OneShotUI.Rect) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
        var toast: (String) -> Void
        var theme: (String) -> Void
        var scroll: (Double, Double) -> Void
        var jump: (Int) -> Void

        // Finish the model mutation before processing effects. Focus and
        // native editor callbacks can access the same state synchronously.
        func update<Result>(_ body: (inout UILibraryContainerPortsState) -> Result) -> Result? {
            var result: Result?
            modify { result = body(&$0) }
            return result
        }
    }
    private let hooks: Hooks
    private var editors: UILibraryEditorHost!
    private var settings: UILibrarySettingsHost!
    private var ai: UILibraryAIHost!
    private var viewport = Rect(0, 0, 0, 0)
    var isModal: Bool { !removed && available && hooks.read().isModal }
    var nativeViews: [NSView] { editors.nativeViews + settings.nativeViews + ai.nativeViews }
    var popupNativeViews: [NSView] { editors.popupNativeViews + ai.popupNativeViews }
    var nativeInputIDs: Set<String> {
        editors.nativeInputIDs.union(settings.nativeInputIDs).union(ai.nativeInputIDs)
    }
    var overlayPanels: [OneShotUI.Rect] {
        guard !removed, available else { return [] }
        if isModal { return [viewport] }
        return editors.overlayPanels + hooks.read().settings.overlayPanels + ai.overlayPanels
    }
    private var available = false, removed = false
    private var bodies: [Int: OneShotUI.Rect] = [:]
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.hooks = hooks
        editors = UILibraryEditorHost(in: canvas, hooks: hooks)
        settings = UILibrarySettingsHost(in: canvas, hooks: hooks)
        ai = UILibraryAIHost(in: canvas, hooks: hooks)
    }
    var isCapturing: Bool { !removed && hooks.read().isCapturing }
    func synchronize(
        bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, at now: Double, available: Bool,
        resolveInk: (Ink) -> Ink
    ) {
        guard !removed else { return }
        self.bodies = bodies
        self.available = available
        self.viewport = viewport
        if !available { cancel(at: now) }
        editors.synchronize(
            viewport: viewport, at: now, available: available && !isModal, resolveInk: resolveInk)
        settings.synchronize(
            viewport: viewport, at: now, available: available && !isModal, resolveInk: resolveInk)
        ai.synchronize(
            viewport: viewport, at: now, available: available && !isModal, resolveInk: resolveInk)
        consume(at: now)
    }
    private func consume(at now: Double) {
        ai.consume()
        let effects = hooks.update { state in
            (
                state.split.takeEffects(), state.tree.takeEffects(), state.accordion.takeEffects(),
                state.sidebar.takeEffects(), state.mobile.takeEffects(),
                state.workflows.takeEffects(), state.shortcuts.takeEffects(),
                state.settings.takeEffects()
            )
        }
        guard let (split, tree, accordion, sidebar, mobile, workflows, shortcuts, settingEffects) =
            effects
        else { return }
        let shortcutsTrigger =
            shortcuts.contains(.restoreFocus)
            ? bodies[171].map { hooks.read().shortcuts.triggerBounds(in: $0) } : nil
        func focus(_ id: String) {
            guard available, UILibraryContainerPortsState.owns(id), hooks.focusCanvas(id) else {
                return
            }
            var next = hooks.read()
            next.focus(id, at: now)
            hooks.write(next)
            revealFocus(id, state: next)
        }
        for effect in settingEffects {
            switch effect {
            case .focus(let id): if !settings.focus(id) { focus(id) }
            case .theme(let mode): hooks.theme(mode)
            case .action(let title, let description): hooks.toast(title + ". " + description)
            }
        }
        for effect in shortcuts {
            switch effect {
            case .focus(let id): focus(id)
            case .restoreFocus:
                if let shortcutsTrigger, viewport.contains(shortcutsTrigger, tolerance: 0.01) {
                    focus("data.shortcuts.trigger")
                }
            case .openChanged, .exitComplete: break
            }
        }
        for effect in split {
            switch effect {
            case .focus(let id): focus(id)
            case .announce(let text): hooks.announce(text)
            case .haptic:
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            case .capturePointer: break  // The NSView's delivered drag/end events own capture.
            }
        }
        for effect in tree {
            switch effect {
            case .focus(let id): focus(id)
            case .announce(let text): hooks.announce(text)
            case .opened(_, let label): hooks.toast("Opened. " + label)
            }
        }
        for effect in sidebar {
            switch effect {
            case .focus(let id): focus(id)
            case .selectionChanged, .collapsedChanged: break
            }
        }
        for effect in workflows { if case .focus(let id) = effect { focus(id) } }
        for effect in mobile {
            if case .toast(let title, let description) = effect {
                hooks.toast(title + ". " + description)
            }
        }
        for effect in accordion {
            switch effect {
            case .focus(let id): focus(id)
            case .invalidateFocus(let id): hooks.clearFocus(id)
            case .announcement(let text): hooks.announce(text)
            case .valueChanged: break
            }
        }
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        let id = hit.keyboardID ?? hit.value
        if UILibraryAIHost.owns(id) { return ai.activate(hit) }
        if UILibrarySettingsHost.owns(id), settings.activate(hit) { return true }
        if UILibraryEditorHost.owns(id) { return editors.activate(hit) }
        guard !removed, available, UILibraryContainerPortsState.owns(id) else { return false }
        let now = hooks.clock()
        var state = hooks.read()
        let handled = state.activate(hit, at: now)
        hooks.write(state)
        guard handled else { return false }
        if !id.hasPrefix("data.shortcuts."), id != "nav.sidebar.outside", hooks.focusCanvas(id) {
            var next = hooks.read()
            next.focus(id, at: now)
            hooks.write(next)
            revealFocus(id, state: next)
        }
        consume(at: now)
        hooks.invalidate()
        return true
    }
    @discardableResult func focus(_ id: String) -> Bool {
        guard !removed else { return false }
        settings.cancelPendingFocus(toward: id)
        ai.cancelPendingFocus(toward: id)
        if UILibraryAIHost.owns(id) { return ai.focus(id) }
        if UILibrarySettingsHost.owns(id),
            hooks.read().settings.fields.contains(where: { $0.id == id })
        {
            return settings.focus(id)
        }
        if UILibraryEditorHost.owns(id) { return editors.focus(id) }
        let now = hooks.clock()
        guard available, UILibraryContainerPortsState.owns(id) else {
            var state = hooks.read()
            state.focus(nil, at: now)
            hooks.write(state)
            return false
        }
        guard hooks.focusCanvas(id) else { return false }
        var state = hooks.read()
        state.focus(id, at: now)
        hooks.write(state)
        revealFocus(id, state: state)
        consume(at: now)
        return true
    }
    private func revealFocus(_ id: String, state: UILibraryContainerPortsState) {
        if let raw = state.tree.model.row(for: id, prefix: UILibraryVirtualTreeState.id),
            let r = state.tree.model.rect(for: raw)
        {
            hooks.reveal(r)
            return
        }
        guard
            let index = id.hasPrefix("layout.split.")
                ? 159
                : id.hasPrefix("data.accordion.parts.")
                    ? 161
                    : id.hasPrefix("nav.sidebar.")
                        ? 165
                        : id.hasPrefix("navigation.mobile.")
                            ? 166
                            : id.hasPrefix("diagrams.workflows.")
                                ? 170
                                : id.hasPrefix("data.shortcuts.")
                                    ? 171 : id.hasPrefix("pages.settings.") ? 172 : nil,
            let body = bodies[index]
        else { return }
        var list = DisplayList(width: body.width, height: body.height)
        state.draw(index, in: body, focused: id, into: &list)
        if let r = list.hits.first(where: { ($0.keyboardID ?? $0.value) == id })?.rect, r.width > 0,
            r.height > 0
        {
            hooks.reveal(r)
        }
    }
    func editorKey(_ event: NSEvent) -> Bool { editors.key(event) }
    func prepareForAction(toward id: String?) -> Bool {
        ai.prepareForAction(toward: id) && settings.prepareForAction(toward: id)
            && editors.prepareForAction(toward: id)
    }
    func pointerDown(_ event: NSEvent, hit: HitRegion?) -> Bool {
        ai.pointerDown(event, hit: hit)
        return editors.pointerDown(event, hit: hit)
    }
    func key(_ event: NSEvent, includeEditors: Bool = true) -> Bool {
        if includeEditors, editors.key(event) { return true }
        guard !removed, available else { return false }
        if isCapturing, [48, 53].contains(event.keyCode) {
            cancel(at: hooks.clock())
            if event.keyCode == 53 {
                hooks.invalidate()
                return true
            }
        }
        let names: [UInt16: String] = [
            36: "Enter", 49: " ", 53: "Escape", 123: "ArrowLeft", 124: "ArrowRight",
            125: "ArrowDown", 126: "ArrowUp", 115: "Home", 119: "End", 116: "PageUp",
            121: "PageDown", 48: "Tab",
        ]
        let bracket = event.characters == "["
        guard let key = bracket ? "[" : (event.characters == "?" ? "?" : names[event.keyCode]),
            isModal || bracket || event.characters == "?"
                || hooks.focusedID().map(UILibraryContainerPortsState.owns) == true
        else { return false }
        let editor = event.window?.firstResponder as? NSTextView
        let now = hooks.clock()
        var state = hooks.read()
        let handled = state.key(
            key, focused: hooks.focusedID(), at: now, modifiers: UICompositeModifiers(event.modifierFlags),
            isEditing: editor?.isEditable == true, isComposing: editor?.hasMarkedText() == true)
        hooks.write(state)
        consume(at: now)
        if handled { hooks.invalidate() }
        return handled
    }
    func mouseDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool {
        if editors.mouseDown(event, hit: hit, at: point) { return true }
        guard !removed, available, event.buttonNumber == 0, let hit else { return false }
        let id = hit.keyboardID ?? hit.value
        guard id.hasPrefix("layout.split.") else { return false }
        let now = hooks.clock()
        var state = hooks.read()
        let handled: Bool
        if event.clickCount > 1 {
            handled = state.split.doubleClick(id, at: now)
        } else {
            handled = state.split.pointerDown(
                id, x: point.x, y: point.y, button: event.buttonNumber, modifiers: UICompositeModifiers(event.modifierFlags),
                at: now)
        }
        hooks.write(state)
        guard handled else { return false }
        consume(at: now)
        hooks.invalidate()
        return true
    }
    func drag(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard !removed, available, isCapturing else { return false }
        let now = hooks.clock()
        var state = hooks.read()
        _ = state.split.pointerMove(
            x: point.x, y: point.y, buttons: 1, modifiers: UICompositeModifiers(event.modifierFlags), at: now)
        hooks.write(state)
        consume(at: now)
        hooks.invalidate()
        return true
    }
    func end(at point: CGPoint) {
        guard !removed, isCapturing else { return }
        let now = hooks.clock()
        var state = hooks.read()
        _ = state.split.pointerUp(x: point.x, y: point.y, at: now)
        hooks.write(state)
        consume(at: now)
        hooks.invalidate()
    }
    func scroll(_ event: NSEvent, at point: CGPoint, chainRemainder: (Double, Double) -> Void)
        -> Bool
    {
        if isModal {
            var state = hooks.read()
            if state.shortcuts.modalBounds.contains(point.x, point.y) {
                _ = state.shortcuts.scrollModal(
                    by: -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20))
            }
            hooks.write(state)
            hooks.invalidate()
            return true
        }
        if editors.scroll(event, at: point, chainRemainder: chainRemainder) { return true }
        guard !removed, available,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 20.0, now = hooks.clock()
        var dy = -Double(event.scrollingDeltaY) * factor,
            dx = -Double(event.scrollingDeltaX) * factor
        if event.modifierFlags.contains(.shift), dx == 0 {
            dx = dy
            dy = 0
        }
        var state = hooks.read()
        let liveScroll = state.liveChat.scrollResult(
            x: point.x, y: point.y, deltaX: dx, deltaY: dy, at: now)
        if liveScroll.handled {
            hooks.write(state)
            consume(at: now)
            chainRemainder(liveScroll.outerV, dx)
            hooks.invalidate()
            return true
        }
        let chatScroll = state.chat.scrollResult(
            x: point.x, y: point.y, deltaX: dx, deltaY: dy, at: now)
        if chatScroll.handled {
            hooks.write(state)
            consume(at: now)
            chainRemainder(chatScroll.outerV, 0)
            hooks.invalidate()
            return true
        }
        let composerScroll = state.composer.scrollResult(
            by: dy, horizontal: dx, x: point.x, y: point.y, at: now)
        if composerScroll.handled {
            hooks.write(state)
            consume(at: now)
            chainRemainder(composerScroll.remainderVertical, composerScroll.remainderHorizontal)
            hooks.invalidate()
            return true
        }
        let settingsScroll = state.settings.scrollResult(
            x: point.x, y: point.y, deltaX: dx, deltaY: dy, at: now)
        if settingsScroll.handled {
            hooks.write(state)
            consume(at: now)
            chainRemainder(settingsScroll.outerV, 0)
            hooks.invalidate()
            return true
        }
        let workflow = state.workflows.scrollResult(
            by: dy, horizontal: dx, x: point.x, y: point.y, at: now)
        if workflow.handled {
            hooks.write(state)
            consume(at: now)
            chainRemainder(workflow.remainderVertical, workflow.remainderHorizontal)
            hooks.invalidate()
            return true
        }
        if let body = bodies[160] {
            let r = state.tree.scrollResult(
                by: dy, horizontal: dx, atX: point.x, y: point.y, in: body, at: now)
            if r.handled {
                hooks.write(state)
                consume(at: now)
                chainRemainder(r.remainderVertical, r.remainderHorizontal)
                if r.consumedVertical != 0 || r.consumedHorizontal != 0 { hooks.invalidate() }
                return true
            }
        }
        let r = state.split.scroll(by: dy, horizontal: dx, x: point.x, y: point.y, at: now)
        hooks.write(state)
        guard r.handled else { return false }
        consume(at: now)
        chainRemainder(r.remainderVertical, r.remainderHorizontal)
        hooks.invalidate()
        return true
    }
    func hoverPoint(_ point: CGPoint?) { ai?.hover(at: point) }
    func hover(_ hit: HitRegion?) {
        guard !removed, available else { return }
        editors.hover(hit)
        let now = hooks.clock()
        var state = hooks.read()
        let id = hit?.keyboardID ?? hit?.value
        state.composer.hover(id?.hasPrefix("ai.composer.") == true ? id : nil, at: now)
        state.sidebar.hoverHit(id?.hasPrefix("nav.sidebar.") == true ? id : nil, at: now)
        state.mobile.hoverHit(id?.hasPrefix("navigation.mobile.") == true ? id : nil, at: now)
        hooks.write(state)
        consume(at: now)
    }
    func cancel(at now: Double) {
        guard !removed else { return }
        var state = hooks.read()
        state.cancel(at: now)
        hooks.write(state)
    }
    func remove(at now: Double) {
        guard !removed else { return }
        ai.remove(at: now)
        settings.remove(at: now)
        editors.remove(at: now)
        var state = hooks.read()
        state.unmount(at: now)
        hooks.write(state)
        removed = true
        available = false
    }
}
