import StingAppKit
import OneShotUIAppKit
import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Native boundary for cards 127–130. The window forwards genuine local events;
/// this adapter creates no window, event monitor, timer or remote provider.
@MainActor final class UILibraryCollaborationHost {
    struct Hooks {
        var clock: () -> Double
        var wallTime: () -> Double
        var read: () -> UILibraryCollaborationPortsState
        var write: (UILibraryCollaborationPortsState) -> Void
        var focusedID: () -> String?
        var setFocused: (String?) -> Void
        var focusCanvas: (String) -> Void
        var reveal: (OneShotUI.Rect) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
        var navigate: (Bool) -> Void
        var coarse: () -> Bool = { false }
    }
    private enum Owner {
        case comment(String)
        case inbox(UIChatInbox.Editor)
    }
    private struct Description {
        let owner: Owner, id, label, placeholder, text: String, rect, clip: OneShotUI.Rect, font,
            alpha: Double
    }
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private var fields: [String: NativeTextInput] = [:], owners: [String: Owner] = [:]
    private var descriptions: [String: Description] = [:], bodies: [Int: OneShotUI.Rect] = [:]
    private var viewport = OneShotUI.Rect(0, 0, 0, 0)
    private var available = false, removed = false, placing = false, synchronizing = false,
        consuming = false
    private var frameTime = 0.0, pendingFocus: String?, changedIDs = Set<String>(),
        focusIDs = Set<String>()
    private var toastHovered = false, presencePointerInside = false,
        pendingRevealRect: OneShotUI.Rect?
    private var bellHoverRects: [OneShotUI.Rect] = [], toastHoverRects: [OneShotUI.Rect] = []
    private var queuedComments: [UIAnchoredComments.Effect] = [],
        queuedInbox: [UILibraryChatInboxState.Effect] = [],
        queuedBells: [UINotificationBell.Effect] = []
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
    }
    var nativeViews: [NSView] { fields.keys.sorted().compactMap { fields[$0]?.field } }
    var nativeInputIDs: Set<String> {
        Set(fields.compactMap { key, input in !removed && !input.field.isHidden ? key : nil })
    }
    /// Mask native subviews underneath local overlays without resigning editors.
    /// There are no native editors inside these nonmodal overlay panels.
    var occlusion: (panels: [OneShotUI.Rect], above: [NSView]) {
        guard available, !removed else { return ([], []) }
        let state = hooks.read()
        var list = DisplayList(width: viewport.width, height: viewport.height)
        state.drawOverlays(viewport: viewport, into: &list)
        var clips = DisplayClipStack(viewport: viewport), panels: [OneShotUI.Rect] = []
        for command in list.commands {
            if case .backdrop(let rect, _, let alpha) = command, alpha > 0.001 {
                let clipped = rect.clipped(to: clips.current)
                if clipped.width > 0, clipped.height > 0 { panels.append(clipped) }
            }
            clips.consume(command)
        }
        return (panels, [])
    }
    private func time() -> Double { synchronizing ? frameTime : hooks.clock() }
    private func owns(_ id: String) -> Bool {
        id.hasPrefix("collab.comments.") || id.hasPrefix("collab.presence.")
            || id.hasPrefix("chat.inbox.") || id.hasPrefix("overlays.notifications.")
    }
    private static func toast(_ id: String?) -> Bool {
        id?.hasPrefix("collab.comments.toast.") == true
    }
    private static func fits(_ rect: OneShotUI.Rect, in clip: OneShotUI.Rect) -> Bool {
        guard
            [rect.x, rect.y, rect.width, rect.height, clip.x, clip.y, clip.width, clip.height]
                .allSatisfy(\.isFinite), rect.width > 0, rect.height > 0
        else { return false }
        return rect.x >= clip.x - 0.01 && rect.y >= clip.y - 0.01
            && rect.x + rect.width <= clip.x + clip.width + 0.01
            && rect.y + rect.height <= clip.y + clip.height + 0.01
    }
    private func describe(_ state: UILibraryCollaborationPortsState) -> [Description] {
        var result: [Description] = []
        if let body = bodies[127] {
            result += state.comments.inputs(in: body).map {
                .init(
                    owner: .comment($0.thread), id: $0.id, label: $0.label,
                    placeholder: $0.placeholder, text: $0.text, rect: $0.frame, clip: body,
                    font: $0.fontSize, alpha: $0.alpha)
            }
        }
        if let body = bodies[129] {
            result += state.inbox.editors.map {
                .init(
                    owner: .inbox($0.editor), id: $0.id,
                    label: $0.editor == .search ? "Search conversations" : "Message",
                    placeholder: $0.placeholder, text: $0.text, rect: $0.rect,
                    clip: $0.clip.clipped(to: body), font: $0.fontSize, alpha: $0.opacity)
            }
        }
        return result
    }
    private func makeField(_ descriptor: Description) -> NativeTextInput? {
        guard let canvas else { return nil }
        let id = descriptor.id,
            input = NativeTextInput(
                in: canvas, id: id, label: descriptor.label, placeholder: descriptor.placeholder,
                value: descriptor.text)
        input.changed = { [weak self] in self?.nativeChanged(id) }
        // Selection callbacks also report a marked-text transition whose string
        // is unchanged, keeping the submit guard aligned with the actual editor.
        input.selectionChanged = { [weak self] in self?.nativeChanged(id) }
        input.focusChanged = { [weak self] _ in self?.nativeFocusChanged(id) }
        input.command = { [weak self] selector in self?.nativeCommand(selector, id: id) ?? false }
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
        let preparedState = hooks.read()
        cacheOverlayHitRects(preparedState)
        let descriptors = describe(preparedState)
        descriptions = Dictionary(
            descriptors.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        placing = true
        for d in descriptors {
            owners[d.id] = d.owner
            if fields[d.id] == nil { fields[d.id] = makeField(d) }
        }
        for id in fields.keys.sorted() {
            guard let input = fields[id] else { continue }
            if let d = descriptions[id] {
                let hidden =
                    !available || !d.alpha.isFinite || d.alpha <= 0.001
                    || !Self.fits(d.rect, in: viewport) || !Self.fits(d.rect, in: d.clip)
                input.synchronize(d.text, placeholder: d.placeholder)
                input.place(
                    d.rect, font: d.font, alpha: d.alpha, ink: resolveInk(.text), hidden: hidden)
            } else {
                let r = input.field.frame
                input.place(
                    .init(r.minX, r.minY, r.width, r.height), font: 13, ink: resolveInk(.text),
                    hidden: true)
            }
        }
        placing = false
        flushNativeCallbacks()
        // Resignation during placement may have changed any owner. Always read
        // that fresh aggregate before draining preparation effects or focusing.
        drain(at: now)
        if !available {
            pendingFocus = nil
            return
        }
        finishPendingFocus(at: now)
        // Keep detached adapters until after callbacks have published their text.
        for id in fields.keys.sorted() where descriptions[id] == nil && pendingFocus != id {
            fields[id]?.changed = nil
            fields[id]?.selectionChanged = nil
            fields[id]?.focusChanged = nil
            fields[id]?.command = nil
            fields[id]?.remove()
            fields[id] = nil
            owners[id] = nil
        }
    }
    private func flushNativeCallbacks() {
        let changed = changedIDs.sorted()
        changedIDs.removeAll()
        for id in changed { nativeChanged(id) }
        let focused = focusIDs.sorted()
        focusIDs.removeAll()
        for id in focused { nativeFocusChanged(id) }
    }
    private func nativeChanged(_ id: String, at capturedTime: Double? = nil) {
        guard !removed, let input = fields[id], let owner = owners[id] else { return }
        if placing {
            changedIDs.insert(id)
            return
        }
        let now = capturedTime ?? time()
        var state = hooks.read()
        switch owner {
        case .comment(let thread):
            state.comments.input(input.text, thread: thread, isComposing: input.isComposing)
        case .inbox(.search): state.inbox.setQuery(input.text)
        case .inbox(.composer): state.inbox.setDraft(input.text)
        }
        publish(state, at: now)
    }
    private func nativeFocusChanged(_ id: String) {
        guard !removed, let input = fields[id] else { return }
        if placing {
            focusIDs.insert(id)
            return
        }
        let now = time()
        if input.focused {
            if pendingFocus != id { pendingFocus = nil }
            hooks.setFocused(id)
        } else if hooks.focusedID() == id {
            hooks.setFocused(nil)
        }
        var state = hooks.read()
        state.comments.focus(hooks.focusedID(), at: now)
        state.comments.pauseToasts(toastHovered || Self.toast(hooks.focusedID()), at: now)
        publish(state, at: now)
    }
    private func publish(
        _ proposed: UILibraryCollaborationPortsState, at now: Double, invalidate: Bool = true
    ) {
        var state = proposed
        let comments = state.comments.takeEffects(), inbox = state.inbox.takeEffects(),
            presence = state.presence.takeEffects(),
            notifications = state.notifications.takeEffects()
        _ = state.presence.takeCursorEffects()  // The showcase has no broadcast callback.
        hooks.write(state)
        consume(comments: comments, inbox: inbox, bells: presence + notifications, at: now)
        if invalidate { hooks.invalidate() }
    }
    private func drain(at now: Double) { publish(hooks.read(), at: now, invalidate: false) }
    private func consume(
        comments: [UIAnchoredComments.Effect], inbox: [UILibraryChatInboxState.Effect],
        bells: [UINotificationBell.Effect], at now: Double
    ) {
        queuedComments += comments
        queuedInbox += inbox
        queuedBells += bells
        guard !consuming else { return }
        consuming = true
        defer { consuming = false }
        while !queuedComments.isEmpty || !queuedInbox.isEmpty || !queuedBells.isEmpty {
            let comments = queuedComments, inbox = queuedInbox, bells = queuedBells
            queuedComments = []
            queuedInbox = []
            queuedBells = []
            for effect in comments {
                switch effect {
                case .focusReply(let thread):
                    requestFocus("collab.comments.thread." + thread + ".input")
                case .revealThread(let thread, _):
                    if let body = bodies[127],
                        let rect = hooks.read().comments.threadRect(thread, in: body)
                    {
                        hooks.reveal(rect)
                    }
                case .announcement(let text): hooks.announce(text)
                default: break  // The fixture owns local data and its Undo toast.
                }
            }
            for effect in inbox {
                if case .inbox(.focus(let editor, _)) = effect {
                    requestFocus("chat.inbox." + editor.rawValue)
                }
            }
            for effect in bells {
                switch effect {
                case .focus(let id): requestFocus(id)
                case .revealPopup(let rect): hooks.reveal(rect)
                case .itemsChanged: break
                }
            }
        }
    }
    private func requestFocus(_ id: String) {
        pendingFocus = id
        pendingRevealRect = nil
        let state = hooks.read()
        if let d = describe(state).first(where: { $0.id == id }) {
            revealPending(d.rect)
        } else if id.hasPrefix("collab.comments.thread."), let owner = owners[id],
            case .comment(let thread) = owner, let body = bodies[127],
            let r = state.comments.threadRect(thread, in: body)
        {
            hooks.reveal(r)
        }
        hooks.invalidate()
    }
    private func revealPending(_ rect: OneShotUI.Rect) {
        guard pendingRevealRect != rect else { return }
        pendingRevealRect = rect
        hooks.reveal(rect)
    }
    private func finishPendingFocus(at now: Double) {
        guard let id = pendingFocus else { return }
        if let input = fields[id] {
            guard !input.field.isHidden else {
                if let d = descriptions[id] { revealPending(d.rect) }
                return
            }
            pendingFocus = nil
            pendingRevealRect = nil
            input.focus()
            if input.focused {
                if pendingFocus != id { pendingFocus = nil }
                hooks.setFocused(id)
            } else {
                pendingFocus = id
            }
            return
        }
        let state = hooks.read(), hits = authoredHits(state)
        guard hits.contains(where: { $0.value == id && $0.accessibilityEnabled != false }) else {
            return
        }
        pendingFocus = nil
        // Publish the focus-side source state before real responder callbacks.
        var next = hooks.read()
        next.comments.focus(id, at: now)
        next.comments.pauseToasts(Self.toast(id) || toastHovered, at: now)
        publish(next, at: now, invalidate: false)
        hooks.focusCanvas(id)
    }
    private func authoredHits(_ state: UILibraryCollaborationPortsState) -> [HitRegion] {
        var list = DisplayList(width: viewport.width, height: viewport.height)
        for index in 127...130 {
            if let body = bodies[index] { state.draw(index, in: body, into: &list) }
        }
        state.drawOverlays(viewport: viewport, into: &list)
        return list.hits
    }
    @discardableResult func focus(_ id: String) -> Bool {
        guard available, !removed, owns(id) else { return false }
        let state = hooks.read()
        let native =
            describe(state).contains { $0.id == id }
            || (id == "chat.inbox.composer" && state.inbox.model.threadIsShown)
        if native {
            requestFocus(id)
            return true
        }
        guard
            let hit = authoredHits(state).first(where: {
                $0.value == id && $0.accessibilityEnabled != false
            })
        else { return false }
        pendingFocus = nil
        let now = time()
        var next = hooks.read()
        next.inbox.focusNavigationTarget(id)
        next.comments.focus(id, at: now)
        next.comments.pauseToasts(Self.toast(id) || toastHovered, at: now)
        publish(next, at: now, invalidate: false)
        hooks.focusCanvas(id)
        hooks.reveal(hit.rect)
        hooks.invalidate()
        return true
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        guard available, !removed, owns(hit.value), hit.accessibilityEnabled != false else {
            return false
        }
        let initial = hooks.read()
        guard
            authoredHits(initial).contains(where: {
                $0.value == hit.value && $0.accessibilityEnabled != false
            })
        else { return false }
        if describe(initial).contains(where: { $0.id == hit.value }) { return focus(hit.value) }
        pendingFocus = nil
        // An actual pointer action resigns the old native editor first. Its
        // synchronous composition callback is committed before this fresh read.
        if fields.values.contains(where: { $0.focused }) { hooks.focusCanvas(hit.value) }
        let now = time()
        var state = hooks.read()
        let accepted: Bool
        if hit.value.hasPrefix("collab.comments.") {
            let createdAt: Double?
            if case .reply? = state.comments.model.control(for: hit.value) {
                createdAt = hooks.wallTime()
            } else {
                createdAt = nil
            }
            accepted = state.comments.activate(hit.value, at: now, createdAt: createdAt)
        } else if hit.value.hasPrefix("chat.inbox.") {
            accepted = state.inbox.activate(hit.value, at: now, coarse: hooks.coarse())
        } else if hit.value.hasPrefix("collab.presence.") {
            accepted = state.presence.activate(hit.value, at: now)
        } else {
            accepted = state.notifications.activate(hit.value, at: now)
        }
        guard accepted else { return false }
        publish(state, at: now)
        return true
    }
    private func nativeCommand(_ selector: Selector, id: String) -> Bool {
        guard available, !removed, let input = fields[id], !input.isComposing,
            let owner = owners[id]
        else { return false }
        let command = NSStringFromSelector(selector)
        if command == "insertTab:" || command == "insertBacktab:" {
            pendingFocus = nil
            hooks.navigate(command == "insertBacktab:")
            return true
        }
        if command == "cancelOperation:" {
            if !escapeBells(at: time()) {
                pendingFocus = nil
                hooks.focusCanvas(id)
            }
            return true  // Keep SurfaceCanvas's window-close Escape out of editors.
        }
        guard command == "insertNewline:" || command == "insertNewlineIgnoringFieldEditor:" else {
            return false
        }
        if case .inbox(.search) = owner { return true }
        let now = time()
        var state = hooks.read()
        switch owner {
        case .comment(let thread):
            state.comments.input(input.text, thread: thread, isComposing: input.isComposing)
            let replyID = state.comments.model.id(for: .reply(thread))
            _ = state.comments.activate(replyID, at: now, createdAt: hooks.wallTime())
        case .inbox(.composer):
            state.inbox.setDraft(input.text)
            _ = state.inbox.send(at: now, isComposing: input.isComposing)
        case .inbox(.search): break
        }
        publish(state, at: now)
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
        if event.keyCode == 53 { return escapeBells(at: time()) }
        // Bell Tab intentionally falls through to the window's global candidates.
        guard event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49,
            let id = hooks.focusedID(), owns(id),
            let hit = authoredHits(hooks.read()).first(where: { $0.value == id })
        else { return false }
        return activate(hit)
    }
    private func escapeBells(at now: Double) -> Bool {
        var state = hooks.read()
        let focused = hooks.focusedID()
        if state.notifications.bell.isOpen
            && (focused?.hasPrefix(UILibraryNotificationsState.id) == true
                || !state.presence.bell.isOpen)
        {
            state.notifications.dismiss(at: now)
        } else if state.presence.bell.isOpen {
            state.presence.dismiss(at: now)
        } else if state.notifications.bell.isOpen {
            state.notifications.dismiss(at: now)
        } else {
            return false
        }
        publish(state, at: now)
        return true
    }
    func hover(_ hit: HitRegion?, at point: CGPoint?) {
        guard available, !removed else { return }
        var state = hooks.read()
        let overComments = point.map { bodies[127]?.contains($0.x, $0.y) == true } ?? false
        let canvas = bodies[128].flatMap { state.presence.canvasBounds(in: $0) }
        let overPresence =
            point.map { canvas?.clipped(to: viewport).contains($0.x, $0.y) == true } ?? false
        let overToast = Self.toast(hit?.value) || point.map { toastContains($0, in: state) } == true
        let paused = overToast || Self.toast(hooks.focusedID())
        // Unrelated gallery movement never draws these cards, publishes their
        // aggregate, advances their event clocks or requests another root frame.
        guard
            overComments || overPresence || state.comments.model.hot != nil || presencePointerInside
                || state.presence.model.mine != nil || toastHovered || overToast
                || paused != state.comments.toastPaused
        else { return }
        let now = time(), oldHot = state.comments.model.hot
        var changed = false
        if overComments || oldHot != nil {
            state.comments.hover(
                hit?.value ?? hit?.accessibilityParentID, at: now, touch: hooks.coarse())
            changed = state.comments.model.hot != oldHot
        }
        toastHovered = overToast
        if paused != state.comments.toastPaused {
            state.comments.pauseToasts(paused, at: now)
            changed = true
        }
        if overPresence, let point, let canvas, let body = bodies[128],
            !floatingContains(point, in: state)
        {
            let local = UILivePresence.Point(point.x - canvas.x, point.y - canvas.y)
            if !presencePointerInside || state.presence.model.mine != local {
                if state.presence.pointer(.init(point.x, point.y), in: body, at: now) {
                    presencePointerInside = true
                    changed = true
                }
            }
        } else {
            // The hidden rendered cursor may fade for 150ms; the pointer leave
            // itself is sent once, independently of those finite root frames.
            if presencePointerInside || state.presence.model.mine != nil {
                let hadCursor = state.presence.model.mine != nil
                presencePointerInside = false
                if hadCursor {
                    state.presence.pointerLeave(kind: .mouse, at: now)
                    changed = true
                }
            }
        }
        if changed { publish(state, at: now) }
    }
    func pointerDown(at point: CGPoint, hit: HitRegion?) {
        guard available, !removed else { return }
        pendingFocus = nil
        let now = time()
        var state = hooks.read()
        let presenceInside = insideBell(
            UILibraryLivePresenceState.bellID, point: point, hit: hit, state: state)
        let notificationsInside = insideBell(
            UILibraryNotificationsState.id, point: point, hit: hit, state: state)
        if state.presence.bell.isOpen, !presenceInside {
            state.presence.dismiss(at: now, restoreFocus: false)
        }
        if state.notifications.bell.isOpen, !notificationsInside {
            state.notifications.dismiss(at: now, restoreFocus: false)
        }
        if !floatingContains(point, in: state), let body = bodies[128],
            state.presence.canvasBounds(in: body)?.clipped(to: viewport).contains(point.x, point.y)
                == true
        {
            presencePointerInside = state.presence.pointer(
                .init(point.x, point.y), in: body, down: true, at: now)
        } else {
            presencePointerInside = false
            if state.presence.model.mine != nil {
                state.presence.pointerLeave(kind: .mouse, at: now)
            }
        }
        publish(state, at: now)
    }
    private func insideBell(
        _ id: String, point: CGPoint, hit: HitRegion?, state: UILibraryCollaborationPortsState
    ) -> Bool {
        if let value = hit?.value {
            return value == id + ".trigger" || value == id + ".all" || value == id + ".panel"
                || value.hasPrefix(id + ".item.")
        }
        return authoredHits(state).contains {
            $0.value == id + ".panel" && $0.rect.contains(point.x, point.y)
        }
    }
    /// Captured from the actual prepared overlay geometry once per root frame.
    /// Ordinary hover performs rectangle checks, never redraws all four owners.
    private func cacheOverlayHitRects(_ state: UILibraryCollaborationPortsState) {
        bellHoverRects = []
        toastHoverRects = []
        guard available else { return }
        if state.presence.bell.mounted || state.notifications.bell.mounted {
            var list = DisplayList(width: viewport.width, height: viewport.height)
            if state.presence.bell.mounted {
                state.presence.drawOverlay(viewport: viewport, into: &list)
            }
            if state.notifications.bell.mounted {
                state.notifications.drawOverlay(viewport: viewport, into: &list)
            }
            bellHoverRects = list.hits.compactMap { hit in
                guard
                    hit.value == UILibraryLivePresenceState.bellID + ".panel"
                        || hit.value == UILibraryNotificationsState.id + ".panel",
                    hit.rect.width > 0, hit.rect.height > 0
                else { return nil }
                return hit.rect
            }
        }
        if !state.comments.toasts.isEmpty {
            var list = DisplayList(width: viewport.width, height: viewport.height),
                clips = DisplayClipStack(viewport: viewport)
            state.comments.drawOverlays(viewport: viewport, into: &list)
            for command in list.commands {
                if case .backdrop(let rect, _, let alpha) = command, alpha > 0.001 {
                    let r = rect.clipped(to: clips.current)
                    if r.width > 0, r.height > 0 { toastHoverRects.append(r) }
                }
                clips.consume(command)
            }
        }
    }
    private func bellContains(_ point: CGPoint, in state: UILibraryCollaborationPortsState) -> Bool
    {
        guard state.presence.bell.mounted || state.notifications.bell.mounted else { return false }
        return bellHoverRects.contains { $0.contains(point.x, point.y) }
    }
    private func toastContains(_ point: CGPoint, in state: UILibraryCollaborationPortsState) -> Bool
    {
        guard !state.comments.toasts.isEmpty else { return false }
        return toastHoverRects.contains { $0.contains(point.x, point.y) }
    }
    private func floatingContains(_ point: CGPoint, in state: UILibraryCollaborationPortsState)
        -> Bool
    {
        if bellContains(point, in: state) || toastContains(point, in: state) { return true }
        guard let g = state.inbox.model.layout, let overlay = g.overlay, let thread = g.thread
        else { return false }
        return overlay.clipped(to: thread).clipped(to: g.bounds).clipped(to: viewport).contains(
            point.x, point.y)
    }
    func scroll(_ event: NSEvent, at point: CGPoint, chainRemainder: (Double) -> Void) -> Bool {
        guard available, !removed,
            event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
            abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
        else { return false }
        let delta = -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20)
        guard delta.isFinite, abs(delta) > 0.0001 else { return false }
        let now = time()
        var state = hooks.read()
        guard !bellContains(point, in: state), !toastContains(point, in: state),
            let g = state.inbox.model.layout
        else { return false }
        enum Pane { case details, thread, list }
        let pane: Pane
        if let rect = g.overlay, rect.clipped(to: viewport).contains(point.x, point.y) {
            pane = .details
        } else if let rect = g.details, rect.clipped(to: viewport).contains(point.x, point.y) {
            pane = .details
        } else if g.thread != nil, g.log.clipped(to: viewport).contains(point.x, point.y) {
            pane = .thread
        } else if let rect = g.list,
            OneShotUI.Rect(
                rect.x, rect.y + (state.inbox.model.coarse ? 64 : 52), rect.width,
                max(0, rect.height - (state.inbox.model.coarse ? 64 : 52))
            ).clipped(to: viewport).contains(point.x, point.y)
        {
            pane = .list
        } else {
            return false
        }
        func offset(_ state: UILibraryCollaborationPortsState) -> Double {
            switch pane {
            case .details: state.inbox.model.detailsOffset
            case .thread: state.inbox.model.threadOffset
            case .list: state.inbox.model.listOffset
            }
        }
        let old = offset(state)
        _ = state.inbox.scroll(by: delta, at: (point.x, point.y))
        let used = offset(state) - old
        if abs(used) > 0.0001 { publish(state, at: now) }
        // Source overflow-auto chains its unconsumed vertical delta. Once this
        // pane is routed, call the shared outer chain once, including at an edge.
        let remainder = delta - used
        if abs(remainder) > 0.0001 { chainRemainder(remainder) }
        return true
    }
    func dismiss() {
        guard !removed else { return }
        pendingFocus = nil
        let now = time()
        var state = hooks.read()
        state.presence.dismiss(at: now, restoreFocus: false)
        state.notifications.dismiss(at: now, restoreFocus: false)
        presencePointerInside = false
        if state.presence.model.mine != nil { state.presence.pointerLeave(kind: .mouse, at: now) }
        publish(state, at: now)
    }
    func remove() {
        guard !removed else { return }
        dismiss()
        placing = true
        for input in fields.values {
            input.changed = nil
            input.selectionChanged = nil
            input.focusChanged = nil
            input.command = nil
            input.remove()
        }
        fields.removeAll()
        owners.removeAll()
        descriptions.removeAll()
        changedIDs.removeAll()
        focusIDs.removeAll()
        available = false
        removed = true
        placing = false
    }
}
