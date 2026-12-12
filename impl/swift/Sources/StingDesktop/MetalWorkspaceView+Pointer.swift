import StingAppKit
import AppKit
import MetalKit
import OneShotUI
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
        let regions = renderer.frame.messageContextRegions ?? []
        let previous = canvas.transcriptPointer.flatMap { p in
            regions.last { $0.rect.contains(p.x, p.y) }?.target
        }
        canvas.transcriptPointer = (point.x, point.y)
        if previous != regions.last(where: { $0.rect.contains(point.x, point.y) })?.target {
            needsDisplay = true
        }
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
            return PaneTabsLayout(pane: pane, content: base, scroll: canvas.tabScroll[pane.id], index: store.index)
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
        if canvas.transcriptPointer != nil { canvas.transcriptPointer = nil; needsDisplay = true }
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
        pendingTextAction = nil
        let point = convert(event.locationInWindow, from: nil)
        let togglesCSV = event.modifierFlags.contains(.control) && canvas.messageRunTarget == nil
            && renderer.frame.hit(x: point.x, y: point.y)?.action == .focusPane
            && renderer.frame.csvViewports?.contains(where: { $0.cell(atX: point.x, y: point.y) != nil }) == true
        if event.modifierFlags.contains(.control), !togglesCSV {
            rightMouseDown(with: event)
            return
        }
        if let hit = renderer.frame.hit(x: point.x, y: point.y), hit.action == .editorCopy {
            performHit(hit, point: point)
            return
        }
        resetNavigationKeys()
        canvas.contentActionFocus = nil
        window?.makeFirstResponder(self)
        focusedInlineCSV = nil
        if canvas.messageRunTarget != nil {
            if let hit = renderer.frame.hit(x: point.x, y: point.y) {
                performHit(hit, point: point)
            }
            needsDisplay = true
            return
        }
        resourceDrag = nil
        csvDragTab = nil
        if csvResize != nil { finishCSVResize(at: nil) }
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
        if imagePreviews.beginPan(at: point, in: renderer.frame, hit: hit) {
            if let focus = renderer.frame.hits.last(where: {
                $0.action == .focusPane && $0.rect.contains(point.x, point.y)
            }) { performHit(focus) }
            return
        }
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
        let selectableAction = hit?.action == .openLink || hit?.action == .activityFailure || hit?.action == .meetingSeek
        if let hit, hit.action == .focusPane || selectableAction {
            // Text selection consumes this click, so activate its resource first.
            if let focus = renderer.frame.hits.last(where: {
                $0.action == .focusPane && $0.rect.contains(point.x, point.y)
            }) { performHit(focus) }
            if !togglesCSV, beginCSVResize(at: point, clickCount: event.clickCount) { return }
            if beginCSVSelection(
                at: point, clickCount: event.clickCount, extend: event.modifierFlags.contains(.shift), toggle: togglesCSV)
            {
                needsDisplay = true
                return
            }
            selectingText = textSelection.begin(
                at: point, in: renderer.frame, clicks: event.clickCount,
                extend: event.modifierFlags.contains(.shift))
            if selectableAction {
                if !selectingText { performHit(hit, point: point) }
                else if event.clickCount == 1 && !event.modifierFlags.contains(.shift) {
                    pendingTextAction = (hit, point)
                }
            }
            needsDisplay = true
            return
        }
        textSelection.clear()
        guard let hit else { return }
        if hit.action == .select {
            guard let node = store.index.node(hit.value) else { return }
            activateTree(at: hit)
            let modified = !event.modifierFlags.intersection([.shift, .command, .control, .option]).isEmpty
            if event.clickCount == 1 {
                let toggle = TreeNavigation.click(node: node, count: 1, modified: modified) == .toggle
                resourceDrag = (hit.value, point, toggle)
                if toggle { return }
            }
            if event.clickCount > 1, ResourceTreeScope.supports(node) {
                canvas.expanded.insert(node.id)
                canvas.collapsed.remove(node.id)
            }
            let gesture: RowSelection.Gesture =
                event.modifierFlags.contains(.shift)
                ? .extend : (event.modifierFlags.contains(.command) ? .toggle : .replace)
            if gesture == .replace, event.clickCount == 1, store.selectedIDs.count > 1,
                store.selectedIDs.contains(hit.value)
            {
                pendingSelection = hit.value  // Preserve the group until we know this isn't a drag.
            } else {
                previewPolicy.navigate(to: hit.value)
                store.selectTree(
                    hit.value, gesture: gesture, visible: treeProjection().rows.map(\.id))
                previewPolicy.navigate(to: store.selectedID)
                if event.clickCount == 2 { keepSelectedResource() }
                else if gesture == .replace, !store.treeSelection.visualRows {
                    previewTreeSelection()
                }
            }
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
        let hit = renderer.frame.hit(x: point.x, y: point.y)
        if let hit,
            [.tabSelect, .tabClose, .tabKeep].contains(hit.action),
            let target = PaneControlTarget.decode(hit.value)
        {
            showTabContextMenu(target, at: point)
            return
        }
        if let hit, hit.action == .csvColumnMenu {
            showCSVColumnMenu(hit)
            return
        }
        if let hit, [.select, .expand, .breadcrumb].contains(hit.action), presentResourceMenu(at: point) {
            return
        }
        if let region = renderer.frame.messageContextRegions?.last(where: { $0.rect.contains(point.x, point.y) }),
            let target = PaneControlTarget.decode(region.target), let node = store.index.node(target.itemID)
        {
            showMessageContextMenu(for: node, target: target, at: point)
            return
        }
        super.rightMouseDown(with: event)
    }

    func presentResourceMenu(at point: NSPoint) -> Bool {
        guard !presentationSuspended, !layoutWasClosed,
            let row = renderer.frame.resourceRow(x: point.x, y: point.y),
            let node = store.index.node(row.value)
        else { return false }
        resourceDrag = nil
        pendingSelection = nil
        let target = ResourceMenuTarget(
            node: node, tree: treePane(at: row), index: store.index,
            canAddResourcePane: canAddResourcePane, conversationActions: ConversationMenuAction.items(for: node))
        showWorkspaceContextMenu(items: target.items, label: "Resource actions", at: point) { [weak self] action in
            self?.resourceContextAction(action, target: target)
        }
        return true
    }

    private func showMessageContextMenu(for node: ResourceNode, target: PaneControlTarget, at point: NSPoint) {
        canvas.activePane = target.paneID
        canvas.messageRunTarget = nil
        let anchor = Rect(point.x, point.y, 1, 1)
        canvas.messageRunAnchor = anchor
        window?.makeFirstResponder(self)
        var items: [UIMenuItem] = []
        for entry in MessageContextMenu.items(for: node) {
            if entry.action == .followUp || entry.action == .pin {
                items.append(.init("before-" + entry.action.rawValue, "", kind: .separator))
            }
            items.append(.init(entry.action.rawValue, entry.title,
                enabled: entry.enabled && (entry.action != .open || canAddResourcePane),
                danger: entry.action == .delete))
        }
        showWorkspaceContextMenu(items: items, label: "Message actions", at: point) { [weak self] id in
            guard let action = MessageContextMenu.Action(rawValue: id) else { return }
            self?.messageContextAction(action, target: target, anchor: anchor)
        }
    }

    private func messageContextAction(_ action: MessageContextMenu.Action, target: PaneControlTarget, anchor: Rect) {
        guard let node = store.index.node(target.itemID),
            canvas.panes.leaves.contains(where: { $0.id == target.paneID }),
            MessageContextMenu.items(for: node).contains(where: { $0.action == action && $0.enabled }),
            action != .open || canAddResourcePane
        else { return }
        switch action {
        case .rerunDiarization: store.rerunMeetingDiarization(for: node)
        case .conversationJSON, .conversationYAML, .copyConversationJSON:
            conversationSource(for: node, format: action == .conversationYAML ? .yaml : .json, copy: action == .copyConversationJSON)
        case .info:
            canvas.messageRunAnchor = anchor
            performHit(HitRegion(anchor, .messageRunInfo, target.encoded))
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(
                node.content.kind == .process ? node.content.text + "\n" + node.output : node.content.text,
                forType: .string)
        case .pin: performHit(HitRegion(anchor, .chatPinToggle, node.id))
        case .open:
            let output = ChatPin.outputResource(node, in: store.snapshot)
            let view: ResourceViewKind = [.message, .note].contains(output.content.kind) ? .markdown : .automatic
            openInNewPane(output.id, view: view, beside: target.paneID)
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
    private var canAddResourcePane: Bool {
        canvas.panes.leaves.count < WorkspaceViewMetrics.maximumPanes
            && canvas.panes.leaves.count + canvas.hiddenNavigation.count + canvas.hiddenInspectors.count < PaneLayoutMemory.maximumPanes
    }
    private func openInNewPane(_ resourceID: String, view: ResourceViewKind, beside paneID: String) {
        guard canAddResourcePane, canvas.panes.leaves.contains(where: { $0.id == paneID }) else { return }
        let original = canvas.panes
        let destination = Pane()
        canvas.panes = original.inserting(destination, beside: paneID, at: .right)
        guard presentResource(resourceID, kind: view, in: destination.id) else {
            canvas.panes = original
            return
        }
        rememberPaneLayout()
    }
    private func resourceContextAction(_ action: String, target: ResourceMenuTarget) {
        guard let node = store.index.node(target.resourceID) else { return }
        switch action {
        case "open":
            window?.makeFirstResponder(self)
            if let id = target.paneID, canvas.panes.leaves.contains(where: { $0.id == id }) {
                canvas.activePane = id
            }
            keepResource(node.id)
        case "pane":
            if let id = target.paneID { openInNewPane(node.id, view: .automatic, beside: id) }
        case "window": store.onOpenWindow?(node.id)
        case "workspace": store.chooseWorkspace(for: node)
        case "notifications": store.reviewInNotifications(node.id)
        case "finder":
            if let url = target.location?.finderURL {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        case "path", "relativePath", "copy":
            let text: String?
            switch action {
            case "path": text = target.location?.path
            case "relativePath": text = target.location?.relativePath
            default: text = node.content.kind == .process ? node.content.text : node.title
            }
            if let text {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        case "moveUp":
            if let drop = ResourceDrop.moveUp(node, in: store.index) {
                if let paneID = target.paneID { canvas.activePane = paneID }
                window?.makeFirstResponder(self)
                transferDiskItems(drop)
            }
        case "rename": store.promptToRename(node)
        case "stop": if node.status == .running { store.send(.cancel(id: node.id)) }
        case "remove": store.requestRemoval(store.selectedIDs.contains(node.id) ? Array(store.selectedIDs) : [node.id])
        default:
            guard let choice = ConversationMenuAction(rawValue: action) else { return }
            performConversationAction(choice, for: node)
        }
        synchronize()
        needsDisplay = true
    }
}
