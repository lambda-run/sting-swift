import AppKit
import OneShotUI
import StingProtocol
import StingRender

extension MetalWorkspaceView {
    func showTabContextMenu(_ target: PaneControlTarget, at point: NSPoint) {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == target.paneID }),
            let tab = pane.tabs.first(where: { $0.id == target.itemID })
        else { return }
        var items: [UIMenuItem] = []
        func add(_ title: String, _ action: String) {
            items.append(UIMenuItem(action, title))
        }
        func separate(_ id: String) {
            guard let last = items.last else { return }
            if case .separator = last.kind { return }
            items.append(UIMenuItem(id, "", kind: .separator))
        }
        if let id = tab.resourceID, let node = store.index.node(id) {
            items += ConversationMenuAction.items(for: node)
            separate("after-conversation")
            add("Show in Work Tree", "reveal")
            if let location = TabFileLocation.resolve(id, in: store.index) {
                add(location.resourceID == id ? "Show in Finder" : "Show Source in Finder", "finder")
                add(location.resourceID == id ? "Copy Path" : "Copy Source Path", "path")
            }
            add("Open in New Window", "window")
            separate("after-resource-actions")
        }
        if tab.isPreview { add("Keep Tab Open", "keep") }
        let destinations = canvas.panes.leaves.enumerated().filter {
            $0.element.id != pane.id && $0.element.tabs.count < 128
        }
        if !destinations.isEmpty {
            let panes = destinations.map { index, destination in
                let title = destination.activeTab?.title(in: store.index) ?? "Empty"
                return UIMenuItem("move:" + destination.id, "Pane \(index + 1) · \(title)")
            }
            items.append(UIMenuItem("move", "Move to Pane", children: panes))
        }
        if canvas.panes.leaves.count + canvas.hiddenNavigation.count + canvas.hiddenInspectors.count
            < PaneLayoutMemory.maximumPanes
        {
            add("Move to New Split Right", "right")
            add("Move to New Split Below", "below")
        }
        separate("before-close-actions")
        add("Close Tab", "close")
        if pane.tabs.count > 1 { add("Close Other Tabs", "closeOthers") }
        if let index = pane.tabs.firstIndex(where: { $0.id == tab.id }), index < pane.tabs.count - 1 {
            add(pane.tabPlacement == .vertical ? "Close Tabs Below" : "Close Tabs to the Right", "closeAfter")
        }
        showWorkspaceContextMenu(items: items, label: "Tab actions", at: point) { [weak self] action in
            self?.tabContextAction(action, target: target)
        }
    }

    private func tabContextAction(_ action: String, target: PaneControlTarget) {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == target.paneID }),
            let tab = pane.tabs.first(where: { $0.id == target.itemID })
        else { return }
        if action.hasPrefix("move:") {
            moveContextTab(target, to: String(action.dropFirst(5)))
            return
        }
        switch action {
        case "close": changeTab(target, close: true)
        case "keep": changeTab(target, keep: true)
        case "closeOthers", "closeAfter":
            guard let index = pane.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
            let ids = action == "closeOthers"
                ? pane.tabs.filter { $0.id != tab.id }.map(\.id)
                : Array(pane.tabs.dropFirst(index + 1)).map(\.id)
            closeContextTabs(ids, in: pane.id)
        case "right", "below":
            let original = canvas.panes
            let destination = Pane()
            canvas.panes = canvas.panes.inserting(
                destination, beside: pane.id, at: action == "right" ? .right : .bottom)
            guard (try? PaneLayoutMemory(state: canvas).validate()) != nil,
                transferTab(target, to: self, target: PaneControlTarget(destination.id, ""))
            else {
                canvas.panes = original
                store.announce("Couldn’t move this tab. Check for an open edit or draft.")
                return
            }
        default:
            guard let id = tab.resourceID, let node = store.index.node(id) else { return }
            switch action {
            case "reveal": revealTabResource(id)
            case "finder":
                if let location = TabFileLocation.resolve(id, in: store.index) {
                    NSWorkspace.shared.activateFileViewerSelecting([location.url])
                }
            case "path":
                if let location = TabFileLocation.resolve(id, in: store.index) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(location.url.path, forType: .string)
                }
            case "window": store.onOpenWindow?(id)
            default:
                guard let choice = ConversationMenuAction(rawValue: action) else { return }
                performConversationAction(choice, for: node, in: pane.id)
            }
        }
        rememberPaneLayout()
        needsDisplay = true
    }

    private func moveContextTab(_ target: PaneControlTarget, to paneID: String) {
        if !transferTab(target, to: self, target: PaneControlTarget(paneID, "")) {
            store.announce("Couldn’t move this tab. Check for an open edit or draft.")
        }
    }

    private func closeContextTabs(_ ids: [String], in paneID: String) {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == paneID }) else { return }
        if let active = pane.activeTabID, ids.contains(active) {
            guard preparePaneTransition(paneID, onReady: { [weak self] in
                self?.closeContextTabs(ids, in: paneID)
            }) else { return }
        }
        for id in ids { changeTab(PaneControlTarget(paneID, id), close: true) }
    }

    private func revealTabResource(_ id: String) {
        let ancestors = store.index.ancestors(of: id)
        let ancestorIDs = Set(ancestors.map(\.id))
        // Prefer an existing scoped tree containing this resource, then the full tree.
        let destination = canvas.panes.leaves.first {
            guard let root = ResourceTreeScope.root(for: $0, index: store.index) else { return false }
            return ancestorIDs.contains(root) || root == id
        } ?? canvas.panes.leaves.first {
            $0.content == .tree && canvas.navigationMode(for: $0) == .tree
        }
        if let destination { canvas.activePane = destination.id }
        else { reopenView(.workspace) }
        canvas.query = ""
        canvas.quickView = .all
        for node in ancestors {
            canvas.expanded.insert(node.id)
            canvas.collapsed.remove(node.id)
        }
        previewPolicy.navigate(to: id)
        store.selectedID = id
        lastPreviewedResourceID = id
        revealSelection()
        window?.makeFirstResponder(self)
    }
}
