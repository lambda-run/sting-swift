import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func prepareNavigationPorts(
        width: Double, height: Double, at now: Double, available: Bool
    ) {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func readable(_ r: Rect) -> Bool {
            available && r.y + r.height > UILibrary.contentTop - 8 && r.y < height
        }
        let (advanced, toolbar, links) = withGalleryLayout {
            (UILibrary.card(115, width: width, scroll: offset),
                UILibrary.card(116, width: width, scroll: offset),
                UILibrary.card(117, width: width, scroll: offset))
        }
        let bodyWidth = UILibrary.columnBodyWidth(width: width)
        state.advancedTabs.prepare(
            width: bodyWidth, viewportWidth: width, at: now,
            visible: readable(advanced),
            reducedMotion: reduced)
        state.toolbar.prepare(width: bodyWidth)
        state.linksAsButtons.prepare(width: bodyWidth)
        state.toolbar.advance(at: now, visible: readable(toolbar), reducedMotion: reduced)
        state.linksAsButtons.advance(at: now, visible: readable(links), reducedMotion: reduced)
        if !available { state.linksAsButtons.setOpen(false, at: now) }
    }
    func suspendNavigationPorts(at now: Double, reducedMotion: Bool) {
        surface.discardBackdropCache()
        let width = surface.bounds.width
        state.advancedTabs.prepare(
            width: UILibrary.columnBodyWidth(width: width), viewportWidth: width, at: now,
            visible: false,
            reducedMotion: reducedMotion)
        state.toolbar.advance(at: now, visible: false, reducedMotion: reducedMotion)
        state.linksAsButtons.setOpen(false, at: now)
        state.linksAsButtons.advance(at: now, visible: false, reducedMotion: reducedMotion)
        navigationToolbarHover = nil
        navigationToolbarPress = nil
        state.toolbar.toolbar.hover(nil, at: now)
        state.toolbar.toolbar.press(nil, at: now)
    }
    func navigationModifiers(_ flags: NSEvent.ModifierFlags) -> UICompositeModifiers {
        var value: UICompositeModifiers = []
        if flags.contains(.command) { value.insert(.command) }
        if flags.contains(.control) { value.insert(.control) }
        if flags.contains(.option) { value.insert(.option) }
        if flags.contains(.shift) { value.insert(.shift) }
        return value
    }
    func isLinkMenuFocus(_ id: String?) -> Bool {
        id == "navigation.links.menu" || state.linksAsButtons.menuLinks.contains { $0.id == id }
    }
    func focusLinkMenuSelection() {
        if let index = state.linksAsButtons.menu.selection.first,
            state.linksAsButtons.menuLinks.indices.contains(index)
        {
            state.focusedValue = state.linksAsButtons.menuLinks[index].id
        }
    }
    func applyNavigationLink(_ effect: UILinkEffect?) {
        guard let effect else { return }
        switch effect {
        case .route: postAccessibilityAnnouncement(state.linksAsButtons.announcement)
        case .copyAddress(let href): _ = hierarchyCopy(href)
        case .navigate(let href, let newContext, _):
            if href.hasPrefix("#") {
                let id = String(href.dropFirst())
                let target = UILibrary.navigationGroups.first { $0.id == id }?.items.first?.target
                if newContext {
                    do {
                        let context = try UILibraryWindow(
                            initialWidth: surface.bounds.width, initialHeight: surface.bounds.height
                        )
                        context.applyPlaygroundAppearance(playgroundAppearance)
                        Self.navigationContexts.removeAll { $0.closed }
                        Self.navigationContexts.append(context)
                        context.showWindow(nil)
                        if let target { context.navigateToCard(target, animated: false) }
                    } catch {
                        showFeedbackToast(
                            "Couldn’t open the linked example.",
                            at: ProcessInfo.processInfo.systemUptime)
                    }
                } else if let target {
                    navigateToCard(target)
                }
            } else if let url = URL(string: href), url.scheme != nil {
                surface.perform(HitRegion(Rect(0, 0, 0, 0), .openLink, url.absoluteString))
            }
        }
    }
    func activateNavigationLink(
        _ id: String, activation: UILinkActivation = .primary, modifiers: UICompositeModifiers = [],
        at now: Double
    ) {
        if state.linksAsButtons.open, !isLinkMenuFocus(id) {
            state.linksAsButtons.setOpen(false, at: now)
        }
        let effect = state.linksAsButtons.activate(
            id, at: now, activation: activation, modifiers: modifiers)
        let menuItem = state.linksAsButtons.menuLinks.contains { $0.id == id }
        state.focusedValue = menuItem && !state.linksAsButtons.open ? "navigation.links.menu" : id
        applyNavigationLink(effect)
        invalidate()
    }
    func navigationMouse(_ event: NSEvent, hit: HitRegion?) -> Bool {
        guard !closed, !state.drawerOpen, !drawerPresented else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let id = hit?.value ?? ""
        if state.linksAsButtons.open, !isLinkMenuFocus(id) {
            state.linksAsButtons.setOpen(false, at: now)
            invalidate()
        }
        if (state.linksAsButtons.links + state.linksAsButtons.menuLinks).contains(where: {
            $0.id == id
        }) {
            activateNavigationLink(
                id, activation: event.type == .otherMouseDown ? .middle : .primary,
                modifiers: navigationModifiers(event.modifierFlags), at: now)
            window?.makeFirstResponder(surface)
            return true
        }
        if event.type == .leftMouseDown, id.hasPrefix("navigation.toolbar.format.") {
            navigationToolbarPress = String(id.dropFirst("navigation.toolbar.format.".count))
            state.toolbar.toolbar.press(navigationToolbarPress, at: now)
        }
        return false
    }
    func handleNavigationPort(_ hit: HitRegion) -> Bool {
        guard hit.accessibility.enabled != false else { return false }
        let id = hit.value
        let now = ProcessInfo.processInfo.systemUptime
        if id.hasPrefix("navigation.toolbar.") {
            _ = state.toolbar.activate(String(id.dropFirst("navigation.toolbar.".count)), at: now)
            state.toolbar.focusNavigationTarget(id)
            state.focusedValue =
                id.hasPrefix("navigation.toolbar.format.")
                ? "navigation.toolbar.format"
                : (id.hasPrefix("navigation.toolbar.range.")
                    ? "navigation.toolbar.range" : "navigation.toolbar.weekends")
        } else if id.hasPrefix("navigation.advanced.settings.tab.") {
            _ = state.advancedTabs.select(
                String(id.dropFirst("navigation.advanced.settings.tab.".count)), settings: true,
                at: now)
            state.focusedValue = id
        } else if id.hasPrefix("navigation.advanced.projects.tab.") {
            _ = state.advancedTabs.select(
                String(id.dropFirst("navigation.advanced.projects.tab.".count)), settings: false,
                at: now)
            state.focusedValue = id
        } else if id == "navigation.advanced.settings.digest" {
            state.advancedTabs.toggleDigest(at: now)
            state.focusedValue = id
        } else if id == "navigation.links.menu" {
            state.linksAsButtons.setOpen(!state.linksAsButtons.open, at: now)
            if state.linksAsButtons.open {
                focusLinkMenuSelection()
            } else {
                state.focusedValue = id
            }
        } else if (state.linksAsButtons.links + state.linksAsButtons.menuLinks).contains(where: {
            $0.id == id
        }) {
            activateNavigationLink(id, at: now)
            window?.makeFirstResponder(surface)
            return true
        } else {
            return false
        }
        window?.makeFirstResponder(surface)
        invalidate()
        return true
    }
    func navigateNavigationPorts(_ event: NSEvent) -> Bool {
        guard !state.drawerOpen, !drawerPresented else { return false }
        let keys: [UInt16: UICompositeKey] = [
            123: .left, 124: .right, 125: .down, 126: .up, 115: .home, 119: .end, 36: .enter,
            76: .enter, 49: .space,
            48: .tab, 53: .escape,
        ]
        let mods = navigationModifiers(event.modifierFlags)
        let now = ProcessInfo.processInfo.systemUptime
        let focus = state.focusedValue ?? ""
        if state.linksAsButtons.open, !isLinkMenuFocus(focus) {
            state.linksAsButtons.setOpen(false, at: now)
        }
        if state.linksAsButtons.open {
            if let key = keys[event.keyCode] {
                guard !mods.reservesNavigation || key == .enter else { return false }
                let effect = state.linksAsButtons.key(key, at: now, modifiers: mods)
                if key == .tab {
                    state.focusedValue = "navigation.links.menu"
                    if !event.modifierFlags.contains(.shift) { moveFocus(backward: false) }
                } else if state.linksAsButtons.open {
                    focusLinkMenuSelection()
                } else {
                    state.focusedValue = "navigation.links.menu"
                }
                applyNavigationLink(effect)
                invalidate()
                return true
            }
            if !mods.reservesNavigation, let text = event.characters, text.count == 1,
                !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }
                )
            {
                state.linksAsButtons.type(text, at: now)
                focusLinkMenuSelection()
                invalidate()
                return true
            }
            return false
        }
        if focus == "navigation.links.menu", let key = keys[event.keyCode],
            [.up, .down, .enter, .space].contains(key),
            !mods.reservesNavigation
        {
            _ = state.linksAsButtons.key(key, at: now)
            focusLinkMenuSelection()
            invalidate()
            return true
        }
        if (state.linksAsButtons.links + state.linksAsButtons.menuLinks).contains(where: {
            $0.id == focus
        }),
            let key = keys[event.keyCode], key == .enter || key == .space
        {
            if key == .space {
                scrollRemainder(
                    (event.modifierFlags.contains(.shift) ? -1 : 1)
                        * max(40, surface.bounds.height - UILibrary.contentTop) * 0.9)
                return true
            }
            activateNavigationLink(focus, activation: .enter, modifiers: mods, at: now)
            return true
        }
        if focus.hasPrefix("navigation.advanced."), focus.contains(".tab.") {
            let tabKeys: [UICompositeKey: UITabNavigation.Key] = [
                .left: .left, .right: .right, .up: .up, .down: .down, .home: .home, .end: .end,
                .enter: .enter,
                .space: .space,
            ]
            if let key = keys[event.keyCode], let tabKey = tabKeys[key] {
                let settings = focus.hasPrefix("navigation.advanced.settings.")
                let prefix =
                    settings
                    ? "navigation.advanced.settings.tab." : "navigation.advanced.projects.tab."
                if settings {
                    state.advancedTabs.settings.focus(String(focus.dropFirst(prefix.count)))
                } else {
                    state.advancedTabs.projects.focus(String(focus.dropFirst(prefix.count)))
                }
                let handled = state.advancedTabs.key(
                    tabKey, settings: settings, at: now, alt: mods.contains(.option),
                    control: mods.contains(.control),
                    meta: mods.contains(.command))
                if handled {
                    state.focusedValue =
                        prefix
                        + ((settings
                            ? state.advancedTabs.settings.focusedID
                            : state.advancedTabs.projects.focusedID)
                            ?? "")
                    invalidate()
                }
                return handled
            }
        }
        if ["navigation.toolbar.format", "navigation.toolbar.range", "navigation.toolbar.weekends"]
            .contains(focus),
            let key = keys[event.keyCode], key != .tab, key != .escape
        {
            guard !mods.reservesNavigation || key == .enter else { return false }
            if focus == "navigation.toolbar.format" {
                applyToolbarLinkEffect(state.toolbar.toolbar.key(key, at: now, modifiers: mods))
            } else if focus == "navigation.toolbar.range" {
                _ = state.toolbar.range.key(key, at: now, modifiers: mods)
            } else {
                _ = state.toolbar.weekends.key(key, at: now, modifiers: mods)
            }
            invalidate()
            return [.left, .right, .home, .end, .enter, .space].contains(key)
        }
        return false
    }
    func applyToolbarLinkEffect(_ effect: UIToolbar.Effect?) {
        if case .link(let effect) = effect { applyNavigationLink(effect) }
    }
    func hoverNavigationPorts(_ point: CGPoint?) {
        let hit = point.flatMap { surface.displayedHit(at: $0) }
        let value = hit?.value ?? ""
        let next =
            value.hasPrefix("navigation.toolbar.format.")
            ? String(value.dropFirst("navigation.toolbar.format.".count)) : nil
        if next != navigationToolbarHover {
            navigationToolbarHover = next
            state.toolbar.toolbar.hover(next, at: ProcessInfo.processInfo.systemUptime)
            invalidate()
        }
        if state.linksAsButtons.open,
            state.linksAsButtons.menuLinks.contains(where: { $0.id == value }),
            state.linksAsButtons.menu.selection.first.flatMap({
                state.linksAsButtons.menuLinks.indices.contains($0)
                    ? state.linksAsButtons.menuLinks[$0].id : nil
            }) != value
        {
            state.linksAsButtons.hoverMenu(value)
            state.focusedValue = value
            invalidate()
        }
    }
    func releaseNavigationPress() {
        guard navigationToolbarPress != nil else { return }
        navigationToolbarPress = nil
        state.toolbar.toolbar.press(nil, at: ProcessInfo.processInfo.systemUptime)
        invalidate()
    }
    func scrollNavigationPorts(_ delta: Double, at point: CGPoint) -> Bool {
        guard !state.drawerOpen, !drawerPresented, point.y >= UILibrary.contentTop - 8,
            let geometry = state.advancedTabs.geometry(
                in: UILibrary.advancedTabsBody(
                    width: surface.bounds.width, scroll: offset, state: state)),
            geometry.projectsList.contains(point.x, point.y)
        else { return false }
        let handled = state.advancedTabs.projects.scroll(
            by: delta, at: ProcessInfo.processInfo.systemUptime)
        if handled { invalidate() }
        return handled
    }
    func showNavigationLinkMenu(at point: CGPoint) -> Bool {
        guard !closed, !state.drawerOpen, !drawerPresented else { return false }
        let target = surface.displayedHit(at: point)
        if state.linksAsButtons.open, !isLinkMenuFocus(target?.value) {
            state.linksAsButtons.setOpen(false, at: ProcessInfo.processInfo.systemUptime)
            invalidate()
        }
        guard let hit = target,
            let link = (state.linksAsButtons.links + state.linksAsButtons.menuLinks).first(where: {
                $0.id == hit.value
            }
            ), link.destination != nil
        else { return false }
        contextMenu?.close(restoreFocus: false)
        let menu = makeContextMenu(
            items: [.init("open", "Open in new window"), .init("copy", "Copy link address")],
            label: link.label.accessibilityLabel)
        contextMenu = menu
        menu.onSelect = { [weak self] item in
            guard let self else { return }
            self.activateNavigationLink(
                link.id, activation: item.id == "copy" ? .copyAddress : .openInNewContext,
                at: ProcessInfo.processInfo.systemUptime)
        }
        do { try menu.show(at: point, in: surface) } catch {
            contextMenu = nil
            return false
        }
        return true
    }
}
