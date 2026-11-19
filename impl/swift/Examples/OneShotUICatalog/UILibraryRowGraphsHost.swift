import StingAppKit
import OneShotUIAppKit
import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Card 126's native boundary. The owner forwards genuine local events; this
/// object installs no event monitor, timer, repository or network provider.
@MainActor final class UILibraryRowGraphsHost {
    struct Hooks {
        var clock: () -> Double
        var read: () -> UILibraryRowGraphsState
        var write: (UILibraryRowGraphsState) -> Void
        var focusedID: () -> String?
        var setFocused: (String?) -> Void
        var focusCanvas: (String) -> Void
        var reveal: (OneShotUI.Rect) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
        var copyText: (String) -> Bool
        /// The window supplies NativeContextMenu's existing theme closures.
        var presentMenu: (String, [UIMenuItem], CGPoint, @escaping (String) -> Void) -> Void
        var dismissMenu: () -> Void
        /// Gallery navigation, used only when the native search receives Tab.
        var navigate: (Bool) -> Void
        var coarse: () -> Bool = { false }
    }
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private let search: NativeTextInput
    private var body = OneShotUI.Rect(0, 0, 0, 0), viewport = OneShotUI.Rect(0, 0, 0, 0)
    private var available = false, removed = false, placing = false, pendingText = false,
        consuming = false
    private var sheetWasOpen = false, pendingSearchFocus = false, pendingSelectAll = false
    private var menuOpen = false
    private var menuTab: UILibraryRowGraphsState.Tab?
    private var lastHover: String?
    private static let searchID = "graphs.git.search"

    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
        search = NativeTextInput(
            in: canvas, id: Self.searchID, label: "Search commits",
            placeholder: "Message, author, hash")
        search.changed = { [weak self] in self?.searchChanged() }
        search.selectionChanged = { [weak self] in self?.hooks.invalidate() }
        search.focusChanged = { [weak self] on in
            guard let self, !self.removed, !self.placing else { return }
            if on {
                self.hooks.setFocused(Self.searchID)
            } else if self.hooks.focusedID() == Self.searchID {
                self.hooks.setFocused(nil)
            }
        }
        search.command = { [weak self] selector in self?.searchCommand(selector) ?? false }
    }
    var nativeViews: [NSView] { [search.field] }
    var usesNativeSearch: Bool { !search.field.isHidden && !removed }
    var isModal: Bool { available && hooks.read().detailsSheet(in: viewport) != nil }
    var occlusion: (panels: [OneShotUI.Rect], above: [NSView]) {
        guard isModal else { return ([], []) }
        // The sheet's scrim shields all native content, including this search.
        return ([viewport], [])
    }
    private func owns(_ id: String) -> Bool {
        id.hasPrefix("graphs.rows.") || id.hasPrefix("graphs.git.") || id.hasPrefix("graphs.chat.")
            || id.hasPrefix("graphs.ast.") || id.hasPrefix("graphs.agent.")
            || id.hasPrefix("graphs.deps.")
    }
    private func current() -> UILibraryRowGraphsState {
        var state = hooks.read()
        let now = hooks.clock()
        if body.width > 0, now >= state.lastTime {
            state.prepare(
                in: body, viewport: viewport, viewportWidth: viewport.width, coarse: hooks.coarse(),
                at: now, visible: available && state.visible, reducedMotion: state.reducedMotion)
        }
        return state
    }
    private func commit(_ proposed: UILibraryRowGraphsState, invalidate: Bool = true) {
        var state = proposed
        let effects = state.takeEffects()
        hooks.write(state)
        consume(effects)
        if invalidate { hooks.invalidate() }
    }
    private func consume(_ effects: [UILibraryRowGraphsState.Effect]) {
        guard !consuming else { return }
        consuming = true
        defer { consuming = false }
        for effect in effects {
            switch effect {
            case .focusRow(let id): _ = focus(id)
            case .copyText(let id, let text):
                let success = hooks.copyText(text)
                var next = hooks.read()
                next.reportTextCopy(id: id, success: success, at: hooks.clock())
                let followup = next.takeEffects()
                hooks.write(next)
                for effect in followup {
                    if case .announce(let text) = effect { hooks.announce(text) }
                }
            case .announce(let text): hooks.announce(text)
            case .git(let git):
                switch git {
                case .focusSearch(let selectAll):
                    pendingSearchFocus = true
                    pendingSelectAll = selectAll
                    hooks.invalidate()
                case .focusRow(let hash): _ = focus("graphs.git.row." + hash)
                case .copyHash(let hash):
                    let success = hooks.copyText(hash)
                    var next = hooks.read()
                    next.reportCopy(hash: hash, success: success, at: hooks.clock())
                    let followup = next.takeEffects()
                    hooks.write(next)
                    for effect in followup {
                        if case .git(.announce(let text)) = effect { hooks.announce(text) }
                    }
                case .contextMenu(let hash): showContext(hash: hash, at: nil)
                case .announce(let text): hooks.announce(text)
                case .checkout(let hash, let branch):
                    hooks.announce(
                        "Showcase checkout requested: " + (branch ?? String(hash.prefix(7))))
                case .createBranch(let hash):
                    hooks.announce("Showcase branch requested at " + String(hash.prefix(7)))
                case .cherryPick(let hash):
                    hooks.announce("Showcase cherry-pick requested: " + String(hash.prefix(7)))
                case .revert(let hash):
                    hooks.announce("Showcase revert requested: " + String(hash.prefix(7)))
                // The authored fixture itself owns its finite sample provider.
                // External provider effects remain explicit; no remote success.
                default: break
                }
            }
        }
    }
    func synchronize(
        body: OneShotUI.Rect, viewport: OneShotUI.Rect, at now: Double, available: Bool,
        resolveInk: (Ink) -> Ink
    ) {
        guard !removed else { return }
        self.body = body
        self.viewport = viewport
        self.available = available
        let state = hooks.read(), sheet = state.detailsSheet(in: viewport)
        if menuOpen, menuTab != state.tab { dismiss() }
        var rect = state.searchEditor ?? .init(0, 0, 0, 0)
        rect = OneShotUI.Rect(rect.x, rect.y + state.navigation.panelY, rect.width, rect.height)
        let clipped = rect.clipped(to: viewport),
            fullyVisible =
                rect.width > 0 && rect.height > 0 && clipped.width >= rect.width - 0.01
                && clipped.height >= rect.height - 0.01
        let hidden =
            !available || state.tab != .git || sheet != nil || !fullyVisible
            || state.navigation.panelOpacity <= 0.001
        placing = true
        search.synchronize(state.searchText)
        search.place(
            rect, font: 13, alpha: state.navigation.panelOpacity, ink: resolveInk(.text),
            hidden: hidden)
        placing = false
        if pendingText {
            pendingText = false
            searchChanged()
        }
        if hidden, hooks.focusedID() == Self.searchID { hooks.setFocused(nil) }
        if !available {
            pendingSearchFocus = false
            sheetWasOpen = false
            dismiss()
            var hiddenState = hooks.read()
            hiddenState.focusNavigationTarget("", at: max(now, hiddenState.lastTime))
            hooks.write(hiddenState)
            return
        }
        if sheet != nil, !sheetWasOpen { hooks.focusCanvas("graphs.git.close") }
        sheetWasOpen = sheet != nil
        if pendingSearchFocus, !hidden {
            pendingSearchFocus = false
            search.focus()
            if search.focused {
                hooks.setFocused(Self.searchID)
                if pendingSelectAll, !search.isComposing {
                    search.synchronize(
                        search.text,
                        selection: NSRange(location: 0, length: search.text.utf16.count))
                }
                pendingSelectAll = false
            } else {
                pendingSearchFocus = true
            }
        }
        // Preparation can complete the source's sample load and produce effects.
        var next = hooks.read()
        let effects = next.takeEffects()
        if !effects.isEmpty {
            hooks.write(next)
            consume(effects)
        }
    }
    @discardableResult func activate(_ hit: HitRegion, shift: Bool = false) -> Bool {
        guard available, !removed, owns(hit.value) else { return false }
        let initial = hooks.read()
        var validation = DisplayList(width: viewport.width, height: viewport.height)
        if isModal {
            initial.drawOverlays(viewport: viewport, into: &validation)
        } else {
            initial.draw(into: &validation)
        }
        guard
            validation.hits.contains(where: {
                $0.value == hit.value && $0.accessibilityEnabled != false
            })
        else { return false }
        if hit.value == "graphs.git.sheet" { return true }
        if hit.value == Self.searchID { return focus(hit.value) }
        if hit.value == "graphs.git.branches" {
            showBranches(at: CGPoint(x: hit.rect.x, y: hit.rect.y + hit.rect.height))
            return true
        }
        // Resigning a real field can synchronously commit composition. Read the
        // candidate and clock only after those callbacks have completed.
        if search.focused { hooks.focusCanvas(hit.value) }
        var state = current()
        let accepted = state.activate(hit.value, at: hooks.clock(), shift: shift)
        guard accepted else { return false }
        commit(state)
        if !hit.value.hasPrefix("graphs.ast.code.") { _ = focus(hit.value) }
        return true
    }
    @discardableResult func focus(_ id: String) -> Bool {
        guard available, !removed, owns(id) else { return false }
        if id == Self.searchID {
            guard hooks.read().tab == .git, !isModal else { return false }
            pendingSearchFocus = true
            pendingSelectAll = false
            if let rect = hooks.read().searchEditor { hooks.reveal(rect) }
            hooks.invalidate()
            return true
        }
        var state = current()
        // Accept real authored controls, or the kept virtual active row. Prefix
        // alone never creates a synthetic control or accepts an unknown ID.
        var list = DisplayList(width: viewport.width, height: viewport.height)
        state.draw(into: &list)
        state.drawOverlays(viewport: viewport, into: &list)
        guard list.hits.contains(where: { $0.value == id }) || state.navigationRect(for: id) != nil
        else { return false }
        state.focusNavigationTarget(id, at: hooks.clock())
        let effects = state.takeEffects()
        hooks.write(state)
        hooks.focusCanvas(id)
        if let rect = state.navigationRect(for: id) { hooks.reveal(rect) }
        consume(effects)
        hooks.invalidate()
        return true
    }
    private func searchChanged() {
        guard !removed else { return }
        if placing {
            pendingText = true
            return
        }
        var state = current()
        state.setSearch(search.text)
        commit(state)
    }
    private func searchCommand(_ selector: Selector) -> Bool {
        guard available, !removed, !search.isComposing else { return false }
        let name = NSStringFromSelector(selector)
        if name == "insertTab:" || name == "insertBacktab:" {
            hooks.navigate(name == "insertBacktab:")
            return true
        }
        let key: UIGitGraph.SearchKey
        switch name {
        case "insertNewline:", "insertNewlineIgnoringFieldEditor:": key = .enter
        case "cancelOperation:": key = .escape
        case "moveDown:": key = .down
        default: return false
        }
        var state = current()
        state.searchKey(
            key, shift: NSApp.currentEvent?.modifierFlags.contains(.shift) == true,
            isComposing: search.isComposing)
        commit(state)
        return true
    }
    func key(_ event: NSEvent) -> Bool {
        guard available, !removed, event.type == .keyDown else { return false }
        let mods = Self.modifiers(event)
        guard !mods.reservesNavigation else { return false }
        if search.focused {
            guard !search.isComposing else { return false }
            // Text/caret/Undo shortcuts remain genuine AppKit operations.
            switch event.keyCode {
            case 36, 76: return searchCommand(NSSelectorFromString("insertNewline:"))
            case 53: return searchCommand(NSSelectorFromString("cancelOperation:"))
            case 125: return searchCommand(NSSelectorFromString("moveDown:"))
            case 48:
                hooks.navigate(mods.contains(.shift))
                return true
            default: return false
            }
        }
        let id = hooks.focusedID()
        guard isModal || id.map(owns) == true else { return false }
        if isModal, event.keyCode == 48 { return navigateSheet(backward: mods.contains(.shift)) }
        var state = current()
        if id?.hasPrefix("graphs.rows.tab.") == true {
            let keys: [UInt16: UITabNavigation.Key] = [
                123: .left, 124: .right, 126: .up, 125: .down, 115: .home, 119: .end, 36: .enter,
                76: .enter, 49: .space,
            ]
            guard let key = keys[event.keyCode],
                state.tabKey(key, at: hooks.clock(), modifiers: mods)
            else { return false }
            commit(state)
            if let stop = state.navigation.tabStopID { _ = focus("graphs.rows.tab." + stop) }
            return true
        }
        let rowFocus = id.map { $0.contains(".row.") } == true
        if rowFocus, let text = event.charactersIgnoringModifiers, ["/", "n", "N"].contains(text),
            state.shortcut(text, shift: mods.contains(.shift), modifiers: mods)
        {
            commit(state)
            return true
        }
        if isModal, event.keyCode == 53 {
            state.git?.model.closeDetails(returnFocus: true)
            commit(state)
            return true
        }
        if event.keyCode == 53, !rowFocus, (state.git?.layout?.details.width ?? 0) > 0 {
            if state.git?.model.comparison != nil {
                state.git?.model.exitCompare()
                if let active = state.git?.model.graph.active { state.git?.model.goTo(active) }
            } else {
                state.git?.model.closeDetails(returnFocus: true)
            }
            commit(state)
            return true
        }
        if event.keyCode != 53, !rowFocus { return false }
        let keys: [UInt16: UILaneGraph<UIGitCommit>.Key] = [
            123: .left, 124: .right, 126: .up, 125: .down, 115: .home, 119: .end, 116: .pageUp,
            121: .pageDown, 36: .enter, 76: .enter, 53: .escape, 110: .contextMenu,
            109: .contextMenu,
        ]
        guard let key = keys[event.keyCode], event.keyCode != 109 || mods.contains(.shift) else {
            return false
        }
        let handled = state.key(key, shift: mods.contains(.shift), modifiers: mods)
        if handled { commit(state) }
        return handled
    }
    private func navigateSheet(backward: Bool) -> Bool {
        let state = hooks.read()
        var list = DisplayList(width: viewport.width, height: viewport.height)
        state.drawOverlays(viewport: viewport, into: &list)
        let hits = list.hits.filter { $0.acceptsInput && $0.accessibilityHidden != true },
            ids = hits.map(\.value)
        guard !ids.isEmpty else { return true }
        let at = hooks.focusedID().flatMap { ids.firstIndex(of: $0) },
            next =
                at.map { ($0 + (backward ? ids.count - 1 : 1)) % ids.count }
                ?? (backward ? ids.count - 1 : 0)
        _ = focus(ids[next])
        return true
    }
    func contextMenu(at point: CGPoint) -> Bool {
        guard available, !removed, !isModal, let view = hooks.read().git,
            let bounds = view.layout?.graph, bounds.contains(point.x, point.y)
        else { return false }
        let rowsViewport = OneShotUI.Rect(
            bounds.x, bounds.y + view.model.graph.headerHeight, bounds.width,
            max(0, bounds.height - view.model.graph.headerHeight)
        ).clipped(to: viewport)
        guard rowsViewport.contains(point.x, point.y),
            let row = view.model.graph.renderedIndices().first(where: {
                view.model.graph.rowRect($0, in: bounds)?.clipped(to: rowsViewport).contains(
                    point.x, point.y) == true
            })
        else { return false }
        let hash = view.model.graph.layout.rows[row].node.hash
        var state = current()
        state.git?.model.goTo(row, focus: false)
        commit(state)
        showContext(hash: hash, at: point)
        return true
    }
    private func showContext(hash: String, at point: CGPoint?) {
        let state = hooks.read(), items = state.contextItems(hash: hash)
        guard !items.isEmpty else { return }
        let rect =
            state.navigationRect(for: "graphs.git.row." + hash) ?? state.geometry?.graph ?? body
        let anchor =
            point
            ?? CGPoint(x: rect.x + min(240, rect.width / 2), y: rect.y + min(24, rect.height / 2))
        menuOpen = true
        menuTab = state.tab
        hooks.presentMenu(
            "Commit actions",
            items.map {
                UIMenuItem(
                    $0.action.rawValue, $0.label, enabled: $0.enabled, danger: $0.action == .revert)
            }, anchor
        ) { [weak self] id in
            guard let self, self.available, !self.removed,
                let action = UIGitGraph.ContextAction(rawValue: id)
            else { return }
            var next = self.current()
            next.context(action, hash: hash)
            self.commit(next)
        }
    }
    private func showBranches(at point: CGPoint) {
        let state = hooks.read()
        guard let git = state.git else { return }
        menuOpen = true
        menuTab = state.tab
        let items = git.branchChoices.map {
            UIMenuItem(
                $0, $0, kind: .checkbox(git.model.filter.branches.contains($0)),
                closeOnSelect: false)
        }
        hooks.presentMenu("Filter branches", items, point) { [weak self] id in
            guard let self, self.available, !self.removed,
                self.hooks.read().git?.branchChoices.contains(id) == true
            else { return }
            var next = self.current(), values = next.git?.model.filter.branches ?? []
            if let at = values.firstIndex(of: id) {
                values.remove(at: at)
            } else {
                values.append(id)
            }
            next.setBranches(values, at: self.hooks.clock())
            self.commit(next)
        }
    }
    func hover(_ hit: HitRegion?) {
        guard available, !removed else { return }
        // Source pointerenter belongs to the row, including its child controls.
        // AST code tokens remain direct targets for source-span linking.
        let value: String?
        if let hit, hit.value.hasPrefix("graphs.ast.code.") {
            value = hit.value
        } else if let parent = hit?.accessibilityParentID, parent.hasPrefix("graphs."),
            parent.contains(".row.")
        {
            value = parent
        } else {
            value = hit?.value
        }
        guard value != lastHover else { return }
        lastHover = value
        var state = current()
        state.hover(value)
        commit(state)
    }
    func scroll(_ event: NSEvent, at point: CGPoint, chainRemainder: (Double) -> Void) -> Bool {
        guard available, !removed,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        let state = hooks.read(), sheet = state.detailsSheet(in: viewport),
            graph = state.geometry?.graph, details = state.git?.layout?.details
        guard
            sheet?.contains(point.x, point.y) == true || graph?.contains(point.x, point.y) == true
                || (details?.width ?? 0) > 0 && details?.contains(point.x, point.y) == true
        else { return isModal }
        let
            horizontal =
                abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
                || event.modifierFlags.contains(.shift),
            raw =
                horizontal
                ? (abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
                    ? event.scrollingDeltaX : event.scrollingDeltaY) : event.scrollingDeltaY,
            delta = -Double(raw) * (event.hasPreciseScrollingDeltas ? 1 : 20)
        var next = current(), changed = false
        let detailBounds =
            sheet
            ?? ((details?.width ?? 0) > 0 && details?.contains(point.x, point.y) == true
                ? details : nil)
        if let detailBounds {
            if horizontal {
                if let view = next.git, let diff = view.diff,
                    let rect = view.diffRect(in: detailBounds),
                    let pane = diff.layout(in: rect).panes.first(where: {
                        $0.rect.contains(point.x, point.y)
                    })?.pane
                {
                    changed = next.git?.scrollDiff(by: delta, in: detailBounds, pane: pane) ?? false
                }
            } else {
                changed =
                    next.git?.scrollDetails(
                        by: delta, viewportHeight: max(0, detailBounds.height - 40)) ?? false
            }
        } else {
            changed = next.scroll(
                by: horizontal ? 0 : delta, horizontal: horizontal ? delta : 0,
                at: (point.x, point.y))
        }
        if changed { commit(next) }
        // Source lane/details scrollers use overscroll-contain: consume a routed
        // boundary rather than turning its remainder into page movement.
        _ = chainRemainder
        return true
    }
    func dismiss() {
        if menuOpen {
            menuOpen = false
            menuTab = nil
            hooks.dismissMenu()
        }
    }
    func remove() {
        guard !removed else { return }
        dismiss()
        available = false
        removed = true
        search.changed = nil
        search.selectionChanged = nil
        search.focusChanged = nil
        search.command = nil
        search.remove()
    }
    private static func modifiers(_ event: NSEvent) -> UICompositeModifiers {
        var result: UICompositeModifiers = []
        if event.modifierFlags.contains(.command) { result.insert(.command) }
        if event.modifierFlags.contains(.control) { result.insert(.control) }
        if event.modifierFlags.contains(.option) { result.insert(.option) }
        if event.modifierFlags.contains(.shift) { result.insert(.shift) }
        return result
    }
}
