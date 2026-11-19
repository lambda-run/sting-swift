import AppKit
import StingProtocol
import StingRender

extension MetalWorkspaceView {
    func showTabContextMenu(_ target: PaneControlTarget, event: NSEvent) {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == target.paneID }),
            let tab = pane.tabs.first(where: { $0.id == target.itemID })
        else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: String, to parent: NSMenu? = nil) {
            let item = NSMenuItem(title: title, action: #selector(tabContextAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [target.encoded, action]
            (parent ?? menu).addItem(item)
        }
        if let id = tab.resourceID, let node = store.index.node(id) {
            add("Show in Work Tree", "reveal")
            if let location = TabFileLocation.resolve(id, in: store.index) {
                add(location.resourceID == id ? "Show in Finder" : "Show Source in Finder", "finder")
                add(location.resourceID == id ? "Copy Path" : "Copy Source Path", "path")
            }
            add("Open in New Window", "window")
            if ConversationExport.supports(node) {
                let item = NSMenuItem(title: "Export Chat", action: nil, keyEquivalent: "")
                let formats = NSMenu(title: "Export Chat")
                add("Markdown…", "markdown", to: formats)
                add("JSON…", "json", to: formats)
                item.submenu = formats
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        if tab.isPreview { add("Keep Tab Open", "keep") }
        let destinations = canvas.panes.leaves.enumerated().filter {
            $0.element.id != pane.id && $0.element.tabs.count < 128
        }
        if !destinations.isEmpty {
            let item = NSMenuItem(title: "Move to Pane", action: nil, keyEquivalent: "")
            let panes = NSMenu(title: "Move to Pane")
            for (index, destination) in destinations {
                let title = destination.activeTab?.title(in: store.index) ?? "Empty"
                add("Pane \(index + 1) · \(title)", "move:" + destination.id, to: panes)
            }
            item.submenu = panes
            menu.addItem(item)
        }
        if canvas.panes.leaves.count + canvas.hiddenNavigation.count + canvas.hiddenInspectors.count
            < PaneLayoutMemory.maximumPanes
        {
            add("Move to New Split Right", "right")
            add("Move to New Split Below", "below")
        }
        menu.addItem(.separator())
        add("Close Tab", "close")
        if pane.tabs.count > 1 { add("Close Other Tabs", "closeOthers") }
        if let index = pane.tabs.firstIndex(where: { $0.id == tab.id }), index < pane.tabs.count - 1 {
            add(pane.tabPlacement == .vertical ? "Close Tabs Below" : "Close Tabs to the Right", "closeAfter")
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func tabContextAction(_ sender: NSMenuItem) {
        guard let values = sender.representedObject as? [String], values.count == 2,
            let target = PaneControlTarget.decode(values[0]),
            let pane = canvas.panes.leaves.first(where: { $0.id == target.paneID }),
            let tab = pane.tabs.first(where: { $0.id == target.itemID })
        else { return }
        let action = values[1]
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
                store.announce("This tab cannot move while an edit or draft needs attention.")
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
            case "markdown": exportConversation(node, format: .markdown)
            case "json": exportConversation(node, format: .json)
            default: return
            }
        }
        rememberPaneLayout()
        needsDisplay = true
    }

    private func moveContextTab(_ target: PaneControlTarget, to paneID: String) {
        if !transferTab(target, to: self, target: PaneControlTarget(paneID, "")) {
            store.announce("This tab cannot move while an edit or draft needs attention.")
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
