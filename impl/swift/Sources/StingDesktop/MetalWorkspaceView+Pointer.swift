import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTracking = area
    }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hit = renderer.frame.hit(x: point.x, y: point.y)
        let editorHover = hit.flatMap { hit -> HitAction? in
            guard let editor = hexEditor,
                UIHexEditor.owner(of: hit)
                    == PaneControlTarget(editor.paneID, editor.document.resourceID)
            else { return nil }
            return hit.action
        }
        if editorHover != hexHoveredControl {
            hexHoveredControl = editorHover
            needsDisplay = true
        }
        let tabHover = hit.flatMap { hit -> PaneControlTarget? in
            guard [.tabSelect, .tabClose].contains(hit.action),
                let target = PaneControlTarget.decode(hit.value),
                let pane = canvas.panes.leaves.first(where: { $0.id == target.paneID }),
                let frame = motion.current[pane.id]
            else { return nil }
            let base = WorkspaceStyle.content(
                frame, gap: canvas.paneGap, workspace: workspaceRect(),
                edgeInsets: canvas.surfaceInsets)
            return PaneTabsLayout(pane: pane, content: base, scroll: canvas.tabScroll[pane.id])
                .viewport.contains(point.x, point.y) ? target : nil
        }
        if canvas.hoveredTab != tabHover {
            canvas.hoveredTab = tabHover
            needsDisplay = true
        }
        let navOwner = canvas.panes.leaves.first {
            $0.content == .navigation && motion.current[$0.id]?.contains(point.x, point.y) == true
        }?.id
        let navHover = hit?.action == .nav ? QuickView(rawValue: hit!.value) : nil
        if canvas.navigationHoverPane != navOwner || canvas.navigationHovered != navHover {
            canvas.navigationHoverPane = navOwner
            canvas.navigationHovered = navHover
            needsDisplay = true
        }
        let overViews = openViewsPanes.contains { pane in
            motion.current[pane.id].map {
                OpenViewsLayout(in: paneContent($0)).body.contains(point.x, point.y)
            } ?? false
        }
        let openHover =
            overViews && (hit?.action == .tabSelect || hit?.action == .tabClose) ? hit?.value : nil
        if canvas.openViewsHovered != openHover {
            canvas.openViewsHovered = openHover
            needsDisplay = true
        }
        let hovered = renderer.frame.hit(x: point.x, y: point.y)?.action == .inscription
        handlePointer = point
        let sessionDivider =
            dockedSessionLayout()?.1.dividerHitRect.contains(point.x, point.y) == true
        let workspace = workspaceRect()
        let handle = PaneHandles.target(
            x: point.x, y: point.y, workspace: workspace, sidebar: canvas.sidebar,
            dividers: paneDividers(), headers: renderer.frame.hits, paneGap: canvas.paneGap,
            sidebarPlacement: canvas.sidebarPlacement)
        if canvas.inscriptionHovered != hovered || handle != hoveredPaneHandle || handle != nil
            || hoveringSessionDivider != sessionDivider
        {
            hoveringSessionDivider = sessionDivider
            canvas.inscriptionHovered = hovered
            hoveredPaneHandle = handle
            needsDisplay = true
        }
    }
    override func mouseExited(with event: NSEvent) {
        if hexHoveredControl != nil {
            hexHoveredControl = nil
            needsDisplay = true
        }
        if canvas.hoveredTab != nil || canvas.navigationHovered != nil {
            canvas.hoveredTab = nil
            canvas.navigationHovered = nil
            canvas.navigationHoverPane = nil
            needsDisplay = true
        }
        if canvas.openViewsHovered != nil {
            canvas.openViewsHovered = nil
            needsDisplay = true
        }
        if canvas.inscriptionHovered || hoveredPaneHandle != nil || hoveringSessionDivider {
            canvas.inscriptionHovered = false
            hoveredPaneHandle = nil
            hoveringSessionDivider = false
            needsDisplay = true
        }
    }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        resetNavigationKeys()
        canvas.contentActionFocus = nil
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        if canvas.messageRunTarget != nil {
            if let hit = renderer.frame.hit(x: point.x, y: point.y) {
                performHit(hit, point: point)
            }
            needsDisplay = true
            return
        }
        resourceDrag = nil
        pendingSelection = nil
        handlePointer = point
        if let (pane, layout) = dockedSessionLayout(),
            layout.dividerHitRect.contains(point.x, point.y)
        {
            canvas.activePane = pane
            sessionInputDrag = (pane, point.y - layout.input.y)
            selectingText = false
            needsDisplay = true
            return
        }
        let workspace = workspaceRect()
        let handle = PaneHandles.target(
            x: point.x, y: point.y, workspace: workspace, sidebar: canvas.sidebar,
            dividers: paneDividers(), headers: renderer.frame.hits, paneGap: canvas.paneGap,
            sidebarPlacement: canvas.sidebarPlacement)
        if case .junction(let junction) = handle {
            junctionDrag = (
                junction,
                PaneJunctionDrag(tree: canvas.panes, junction: junction, x: point.x, y: point.y),
                point.x, canvas.sidebarWidth
            )
            needsDisplay = true
            return
        }
        if handle == .sidebar {
            sidebarGrabOffset =
                point.x
                - (canvas.sidebarPlacement == .left
                    ? canvas.sidebarWidth : bounds.width - canvas.sidebarWidth)
            resizingSidebar = true
            needsDisplay = true
            return
        }
        if case .divider(let path) = handle {
            dividerDrag = paneDividers().first { $0.path == path }
            needsDisplay = true
            return
        }
        selectingText = false
        let hit = renderer.frame.hit(x: point.x, y: point.y)
        if let hit, let editor = hexEditor,
            UIHexEditor.owner(of: hit)
                == PaneControlTarget(editor.paneID, editor.document.resourceID)
        {
            hexPressedControl = hit.action
            needsDisplay = true
        }
        audioSeekHit = hit?.action == .seekAudio ? hit : nil
        if let hit, hit.action == .tabSelect, let target = PaneControlTarget.decode(hit.value) {
            changeTab(target, keep: event.clickCount == 2)
            if canvas.panes.leaves.first(where: { $0.id == target.paneID })?.activeTabID
                == target.itemID
            {
                tabDrag = (target, point)
            }
            return
        }
        if let hit, hit.action == .paneDrag {
            canvas.activePane = hit.value
            paneDrag = (hit.value, point)
            needsDisplay = true
            return
        }
        if let hit, hit.action == .focusPane {
            // Text selection consumes this click, so activate its resource first.
            performHit(hit)
            selectingText = textSelection.begin(
                at: point, in: renderer.frame, clicks: event.clickCount,
                extend: event.modifierFlags.contains(.shift))
            needsDisplay = true
            return
        }
        textSelection.clear()
        guard let hit else { return }
        if hit.action == .select {
            guard let node = store.index.node(hit.value) else { return }
            activateTree(at: hit)
            if event.clickCount == 1 { resourceDrag = (hit.value, point) }
            let modified = !event.modifierFlags.intersection([.shift, .command, .control, .option]).isEmpty
            if TreeNavigation.click(node: node, count: event.clickCount, modified: modified) == .toggle {
                performHit(HitRegion(hit.rect, .expand, node.id))
                needsDisplay = true
                return
            }
            if event.clickCount > 1, ResourceTreeScope.supports(node) {
                canvas.expanded.insert(node.id)
                canvas.collapsed.remove(node.id)
            }
            let gesture: TreeSelection.Gesture =
                event.modifierFlags.contains(.shift)
                ? .extend : (event.modifierFlags.contains(.command) ? .toggle : .replace)
            if gesture == .replace, event.clickCount == 1, store.selectedIDs.count > 1,
                store.selectedIDs.contains(hit.value)
            {
                pendingSelection = hit.value  // Preserve the group until we know this isn't a drag.
            } else {
                store.selectTree(
                    hit.value, gesture: gesture, visible: treeProjection().rows.map { $0.0.id })
            }
            if let id = store.selectedID { previewResource(id, force: true) }
            if event.clickCount == 2 { keepSelectedResource() }
            synchronize()
            needsDisplay = true
            return
        }
        if hit.action == .windowDrag {
            if event.clickCount == 2 {
                window?.zoom(nil)
            } else {
                GlassHost.performWindowDrag(window, with: event)
            }
            return
        }
        performHit(hit, clickCount: event.clickCount, point: point)
    }
    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        makeFrame()
        if let hit = renderer.frame.hit(x: point.x, y: point.y),
            [.tabSelect, .tabClose, .tabKeep].contains(hit.action),
            let target = PaneControlTarget.decode(hit.value)
        {
            showTabContextMenu(target, event: event)
            return
        }
        if let region = renderer.frame.messageContextRegions?.last(where: { $0.rect.contains(point.x, point.y) }),
            let target = PaneControlTarget.decode(region.target), let node = store.index.node(target.itemID)
        {
            canvas.activePane = target.paneID
            canvas.messageRunTarget = nil
            canvas.messageRunAnchor = Rect(point.x, point.y, 1, 1)
            window?.makeFirstResponder(self)
            let menu = NSMenu()
            menu.autoenablesItems = false
            for entry in MessageContextMenu.items(for: node) {
                if entry.action == .followUp || entry.action == .pin { menu.addItem(.separator()) }
                let item = NSMenuItem(title: entry.title,
                    action: #selector(messageContextAction(_:)), keyEquivalent: "")
                item.target = self
                item.isEnabled = entry.enabled
                item.representedObject = [region.target, entry.action.rawValue]
                menu.addItem(item)
            }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        guard let hit = renderer.frame.hit(x: point.x, y: point.y) else {
            super.rightMouseDown(with: event)
            return
        }
        let resourceID: String?
        switch hit.action {
        case .select, .expand, .breadcrumb: resourceID = hit.value
        default: resourceID = nil
        }
        guard let node = store.index.node(resourceID) else {
            super.rightMouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)
        activateTree(at: hit)
        store.selectedID = node.id
        let menu = NSMenu()
        menu.autoenablesItems = false
        func item(_ title: String, _ action: String) {
            let item = NSMenuItem(
                title: title, action: #selector(resourceContextAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [node.id, action]
            menu.addItem(item)
        }
        item("Open", "open")
        item("Open in New Window", "window")
        if ConversationExport.supports(node) {
            let export = NSMenuItem(title: "Export chat", action: nil, keyEquivalent: "")
            let formats = NSMenu(title: "Export chat")
            for (title, action) in [("Markdown…", "exportMarkdown"), ("JSON…", "exportJSON")] {
                let option = NSMenuItem(title: title, action: #selector(resourceContextAction(_:)), keyEquivalent: "")
                option.target = self
                option.representedObject = [node.id, action]
                formats.addItem(option)
            }
            export.submenu = formats
            menu.addItem(export)
        }
        if node.remoteFileSource == nil, WorkspaceFolderReference.path(of: node) != nil {
            item("Add to Workspace…", "workspace")
        }
        if [.workspace, .conversation, .agent, .message].contains(node.content.kind) {
            item("Review in Notifications", "notifications")
        }
        menu.addItem(.separator())
        item(node.content.kind == .process ? "Copy Command" : "Copy Name", "copy")
        item("Rename…", "rename")
        if node.status == .running { item("Stop", "stop") }
        menu.addItem(.separator())
        item("Remove…", "remove")
        needsDisplay = true
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func messageContextAction(_ sender: NSMenuItem) {
        guard let values = sender.representedObject as? [String], values.count == 2,
            let target = PaneControlTarget.decode(values[0]), let action = MessageContextMenu.Action(rawValue: values[1]),
            let node = store.index.node(target.itemID)
        else { return }
        let anchor = canvas.messageRunAnchor ?? .init(0, 0, 1, 1)
        switch action {
        case .info:
            performHit(HitRegion(anchor, .messageRunInfo, values[0]))
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(
                node.content.kind == .process ? node.content.text + "\n" + node.output : node.content.text,
                forType: .string)
        case .pin: performHit(HitRegion(anchor, .chatPinToggle, node.id))
        case .open: performHit(HitRegion(anchor, .chatOutputOpen, node.id))
        case .edit:
            canvas.activePane = target.paneID
            store.selectedID = node.id
            insertOrChat(editingMessage: true)
        case .delete: store.requestMessageDeletion(node.id)
        case .followUp:
            canvas.activePane = target.paneID
            store.selectedID = node.id
            showComposer(askAI: true, paneID: target.paneID, preservingTab: true)
        case .branch: branchConversation(from: node)
        }
        needsDisplay = true
    }
    @objc private func resourceContextAction(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? [String], target.count == 2,
            let node = store.index.node(target[0])
        else { return }
        store.selectedID = node.id
        switch target[1] {
        case "exportMarkdown": exportConversation(node, format: .markdown)
        case "exportJSON": exportConversation(node, format: .json)
        case "open": keepSelectedResource()
        case "window": store.perform(.window)
        case "workspace": store.perform(.addToWorkspace)
        case "notifications": store.reviewInNotifications(node.id)
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(
                node.content.kind == .process ? node.content.text : node.title, forType: .string)
        case "rename": store.perform(.rename)
        case "stop": if node.status == .running { store.send(.cancel(id: node.id)) }
        case "remove": store.perform(.remove)
        default: return
        }
        synchronize()
        needsDisplay = true
    }
}
