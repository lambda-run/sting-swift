import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func citationIndex(_ value: String?) -> Int? {
        guard let value else { return nil }
        let parts = value.split(separator: ".")
        guard parts.count >= 2, parts[0] == "citation", let index = Int(parts[1]),
            state.citations.items.indices.contains(index),
            parts.count == 2 || (parts.count == 3 && parts[2] == "preview")
        else { return nil }
        return index
    }
    func prepareCodeTabs(width: Double, height: Double, at now: Double) {
        let viewport = formViewport(width: width, height: height)
        state.codeTabs.measure(
            width: UILibrary.componentFullBodyWidth(width: width), viewportWidth: width, at: now)
        let body = withGalleryLayout(measure: false) {
            UILibrary.codeTabsBody(width: width, scroll: offset)
        }
        state.codeTabs.prepare(
            in: body, viewport: viewport, at: now,
            available: compositeOwnerAvailable && !overlayHost.isModal && !mediaHost.isModal,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if state.focusedValue?.hasPrefix("code.tabs.tab.") != true {
            state.codeTabs.model.focus(nil)
        }
        consumeCodeTabsEffects(at: now)
    }
    func consumeCodeTabsEffects(at now: Double) {
        var effects = state.codeTabs.model.drainEffects()
        while !effects.isEmpty {
            let effect = effects.removeFirst()
            switch effect {
            case .focus(let label):
                if window?.makeFirstResponder(surface) == true {
                    state.focusedValue = state.codeTabs.model.tabID(
                        label, id: UILibraryCodeTabsState.id)
                    state.codeTabs.model.focus(label)
                }
            case .clipboardWrite(let request):
                let success = hierarchyCopy(request.text)
                state.codeTabs.model.acknowledgeCopy(request.generation, success: success, at: now)
                effects.append(contentsOf: state.codeTabs.model.drainEffects())
            case .announcement(let text): postAccessibilityAnnouncement(text)
            case .cancelCopy, .valueChanged: break
            }
        }
    }
    func handleCodeTabs(_ value: String) {
        let now = ProcessInfo.processInfo.systemUptime
        guard value == "code.tabs.code" || state.codeTabs.activate(value, at: now) else { return }
        if window?.makeFirstResponder(surface) == true {
            state.focusedValue = value
            if state.codeTabs.model.label(forTabID: value, id: UILibraryCodeTabsState.id) != nil {
                _ = state.codeTabs.model.focusNavigationTarget(
                    value, id: UILibraryCodeTabsState.id, at: now)
            } else {
                state.codeTabs.model.focus(nil)
            }
        }
        consumeCodeTabsEffects(at: now)
        invalidate()
    }
    func navigateCodeTabs(_ event: NSEvent) -> Bool {
        guard !state.drawerOpen, !drawerPresented, !overlayHost.isModal, !mediaHost.isModal,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            let focus = state.focusedValue, focus.hasPrefix("code.tabs.")
        else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if state.codeTabs.model.label(forTabID: focus, id: UILibraryCodeTabsState.id) != nil {
            let keys: [UInt16: UITabNavigation.Key] = [
                123: .left, 124: .right, 115: .home, 119: .end,
            ]
            guard let key = keys[event.keyCode] else { return false }
            _ = state.codeTabs.model.key(key, at: now)
            consumeCodeTabsEffects(at: now)
            invalidate()
            return true
        }
        guard focus == "code.tabs.code" else { return false }
        let body = state.codeTabs.contentBounds(
            in: UILibrary.codeTabsBody(width: surface.bounds.width, scroll: offset))
        let layout = state.codeTabs.model.layout(in: body)
        let horizontal: [UInt16: Double] = [
            123: -40, 124: 40, 115: -layout.maximumCodeScrollX, 119: layout.maximumCodeScrollX,
        ]
        let vertical: [UInt16: Double] = [
            126: -23, 125: 23, 116: -layout.code.height, 121: layout.code.height,
        ]
        guard horizontal[event.keyCode] != nil || vertical[event.keyCode] != nil else {
            return false
        }
        let result = state.codeTabs.model.scrollCode(
            dx: horizontal[event.keyCode] ?? 0, dy: vertical[event.keyCode] ?? 0, in: body)
        if result.changed { invalidate() }
        return result.changed
    }
    func scrollCodeTabs(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            point.y >= UILibrary.contentTop - 8
        else { return false }
        let body = state.codeTabs.contentBounds(
            in: UILibrary.codeTabsBody(width: surface.bounds.width, scroll: offset))
        guard body.contains(point.x, point.y) else { return false }
        let layout = state.codeTabs.model.layout(in: body)
        let scale = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
        let now = ProcessInfo.processInfo.systemUptime
        var dx = -Double(event.scrollingDeltaX) * scale
        var dy = -Double(event.scrollingDeltaY) * scale
        if event.modifierFlags.contains(.shift), dx == 0 {
            dx = dy
            dy = 0
        }
        if layout.tabsViewport.contains(point.x, point.y), dx != 0 {
            let handled = state.codeTabs.model.scrollTabs(by: dx, at: now)
            if handled {
                scrollRemainder(dy)
                invalidate()
            }
            return handled
        }
        guard layout.code.contains(point.x, point.y) else { return false }
        let result = state.codeTabs.model.scrollCode(dx: dx, dy: dy, in: body)
        guard result.changed else { return false }
        scrollRemainder(result.remainderY)
        invalidate()
        return true
    }
    func handleInstallCommand(_ value: String) {
        let now = ProcessInfo.processInfo.systemUptime
        if value == "install.command.copy" {
            _ = state.installCommand.copy(at: now, using: hierarchyCopy)
        } else if value.hasPrefix("install.command.tab."),
            let manager = UIInstallCommand.PackageManager(
                rawValue: String(value.dropFirst("install.command.tab.".count)))
        {
            _ = state.installCommand.select(manager, at: now)
        }
        state.focusedValue = value
        window?.makeFirstResponder(surface)
        invalidate()
    }
    func navigateComponentPorts(_ event: NSEvent) -> Bool {
        guard !state.drawerOpen, !drawerPresented,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        if let focus = state.focusedValue, focus.hasPrefix("media.carousel."),
            [123, 124].contains(event.keyCode)
        {
            _ = state.carousel.key(
                event.keyCode == 123 ? .left : .right, at: ProcessInfo.processInfo.systemUptime,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            invalidate()
            return true
        }
        if let focus = state.focusedValue, focus.hasPrefix("motion.playground.type."),
            [123, 124, 125, 126, 115, 119].contains(event.keyCode)
        {
            let type: UIMotionPlayground.TransitionType =
                event.keyCode == 115
                ? .spring
                : (event.keyCode == 119
                    ? .ease : (state.motionPlayground.type == .spring ? .ease : .spring))
            _ = state.motionPlayground.setType(type, at: ProcessInfo.processInfo.systemUptime)
            state.focusedValue = "motion.playground.type." + type.rawValue
            invalidate()
            return true
        }
        if let focus = state.focusedValue, focus.hasPrefix("code.diff.") {
            let body = UILibrary.diffBody(width: surface.bounds.width, scroll: offset)
            if focus.hasPrefix("code.diff.mode."), body.width >= 560 {
                let keys: [UInt16: UIDiff.Key] = [
                    123: .previous, 126: .previous, 124: .next, 125: .next, 115: .home, 119: .end,
                ]
                if let key = keys[event.keyCode] {
                    _ = state.diff.moveMode(key, at: ProcessInfo.processInfo.systemUptime)
                    state.focusedValue = "code.diff.mode." + state.diff.selectedMode.rawValue
                    invalidate()
                    return true
                }
            }
            if focus.hasPrefix("code.diff.pane."),
                let pane = UIDiff.Pane(rawValue: String(focus.dropFirst("code.diff.pane.".count))),
                let geometry = state.diff.layout(in: body).panes.first(where: { $0.pane == pane })
            {
                let keys: [UInt16: Double] = [
                    123: -40, 124: 40, 115: -geometry.maximumScroll, 119: geometry.maximumScroll,
                ]
                if let delta = keys[event.keyCode] {
                    _ = state.diff.scrollCode(by: delta, in: body, pane: pane)
                    invalidate()
                    return true
                }
            }
        }
        if state.holdConfirm.phase == .holding, [48, 53].contains(event.keyCode) {
            state.holdConfirm.cancel(at: ProcessInfo.processInfo.systemUptime)
            if event.keyCode == 53 {
                invalidate()
                return true
            }
        }
        if state.focusedValue == "hold.confirm", [36, 49].contains(event.keyCode) {
            if !event.isARepeat {
                _ = state.holdConfirm.begin(
                    at: ProcessInfo.processInfo.systemUptime, input: .keyboard)
            }
            invalidate()
            return true
        }
        if state.focusedValue == "install.command.code" {
            let body = UILibrary.installCommandBody(width: surface.bounds.width, scroll: offset)
            let layout = state.installCommand.layout(in: body)
            let moves: [UInt16: Double] = [
                123: -40, 124: 40, 115: -layout.maximumCodeScroll, 119: layout.maximumCodeScroll,
            ]
            guard let delta = moves[event.keyCode] else { return false }
            _ = state.installCommand.scrollCommand(by: delta, in: body)
            invalidate()
            return true
        }
        guard state.focusedValue?.hasPrefix("install.command.tab.") == true else { return false }
        let keys: [UInt16: UIInstallCommand.Key] = [
            123: .previous, 126: .previous, 124: .next, 125: .next, 115: .home, 119: .end,
        ]
        guard let key = keys[event.keyCode] else { return false }
        _ = state.installCommand.move(key, at: ProcessInfo.processInfo.systemUptime)
        state.focusedValue = "install.command.tab." + state.installCommand.manager.rawValue
        invalidate()
        return true
    }
    func replayThinking() {
        state.thinking.replay(
            at: ProcessInfo.processInfo.systemUptime,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
    func navigateSidebar(_ event: NSEvent) -> Bool {
        guard let focus = state.focusedValue,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        let example = focus.hasPrefix("example.nav")
        guard
            example
                || (focus.hasPrefix("library.nav")
                    && UILibrary.sidebarWidth(surface.bounds.width) > 0)
        else {
            return false
        }
        let prefix = example ? "example.nav" : "library.nav"
        let groups = example ? UILibrary.exampleNavigationGroups : UILibrary.navigationGroups
        if [36, 49, 124].contains(event.keyCode) {
            if example {
                selectExampleNavigation(focus)
                invalidate()
            } else if let target = UIScrollNavigation.target(for: focus, in: groups, id: prefix) {
                navigateToCard(target)
            }
            return true
        }
        if event.keyCode == 53 {
            state.focusedValue = prefix
            invalidate()
            return true
        }
        let selected =
            example
            ? state.exampleNavigationSelected
            : UILibrary.navigationSelection(
                state, width: surface.bounds.width, height: surface.bounds.height, scroll: offset)?
                .itemID
        let rows = UIScrollNavigation.rows(groups, selected: selected)
        guard !rows.isEmpty else { return true }
        func id(_ row: UIScrollNavigation.Row) -> String {
            prefix + (row.isGroup ? ".group." + row.groupID : ".item." + (row.itemID ?? ""))
        }
        let index =
            rows.firstIndex { id($0) == focus } ?? rows.firstIndex { $0.itemID == selected } ?? 0
        let next: Int
        switch event.keyCode {
        case 126: next = max(0, index - 1)
        case 125: next = min(rows.count - 1, index + 1)
        case 115: next = 0
        case 119: next = rows.count - 1
        case 123: next = rows.lastIndex(where: { $0.isGroup && $0.y <= rows[index].y }) ?? index
        default: return false
        }
        let row = rows[next]
        state.focusedValue = id(row)
        if !example {
            let body = UILibrary.sidebarRect(
                width: surface.bounds.width, height: surface.bounds.height)
            navigationFollowing = false
            state.navigationScroll = min(
                max(0, UIScrollNavigation.height(groups, selected: selected) - body.height),
                max(0, min(state.navigationScroll, row.y), row.y + row.height - body.height))
        }
        invalidate()
        return true
    }
    func selectExampleNavigation(_ value: String) {
        let groups = UILibrary.exampleNavigationGroups
        if let target = UIScrollNavigation.target(for: value, in: groups, id: "example.nav"),
            let selected = UIScrollNavigation.selection(for: target, in: groups)
        {
            state.exampleNavigationSelected = selected.itemID
        }
    }
}
