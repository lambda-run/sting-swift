import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    func inspectTraffic(_ selection: TubeInspection.Selection) {
        func matches(_ graph: AgentTubeGraph) -> Bool {
            switch selection {
            case .station(let id): graph.station(id) != nil
            case .message(let id): graph.message(id) != nil
            case .route(let id): graph.messages.contains { $0.routeID == id }
            case .task(let id): graph.taskID == id
            }
        }
        let current = store.tubeGraphs[canvas.tubeMap.workspaceID]
        guard
            let graph = current.flatMap({ matches($0) ? $0 : nil })
                ?? store.tubeGraphs.values.first(where: matches)
        else { return }
        var resourceID: String?, communication: AgentCommunication?, endpoint: AgentEndpoint?
        switch selection {
        case .station(let id):
            endpoint = graph.station(id)?.endpoint
            resourceID = endpoint?.resourceID
            canvas.tubeMap.selectedStation = id
            canvas.tubeMap.selectedMessage = nil
        case .message(let id):
            let message = graph.message(id)
            resourceID = message?.resourceID
            communication = message?.communication
            canvas.tubeMap.selectedMessage = id
            canvas.tubeMap.selectedStation = nil
        case .task(let id): resourceID = id
        case .route:
            canvas.tubeMap.selectedStation = nil
            canvas.tubeMap.selectedMessage = nil
        }
        // Inspection never replaces the editor which owns a live/unsent draft or
        // an unsaved file. It uses another ordinary resource pane.
        let protected = Set([documentEditor?.paneID, hexEditor?.paneID].compactMap { $0 })
        guard let pane = ensureResourcePane(excludingSession: true, excluding: protected) else { return }
        if let resourceID {
            canvas.panes = canvas.panes.opening(pane, resource: resourceID, preview: true)
            lastPreviewedResourceID = resourceID
        }
        canvas.paneScroll[pane] = 0
        canvas.tubeInspection = TubeInspection(
            paneID: pane, workspaceID: graph.scopeID, selection: selection,
            resourceID: resourceID, communication: communication, endpoint: endpoint)
        if let resourceID, store.snapshot.node(resourceID) != nil { store.selectedID = resourceID }
        if let navigation = canvas.panes.leaves.first(where: { $0.content == .tree }) {
            canvas.activePane = navigation.id
        }
        needsDisplay = true
    }

    var treeNavigationPane: Pane? {
        let trees = canvas.panes.leaves.filter { canvas.showsTree(in: $0, index: store.index) }
        return trees.first { $0.id == canvas.activePane } ?? trees.first
    }
    var activeNavigationPresentation: NavigationPresentation {
        if let pane = canvas.panes.leaves.first(where: { $0.id == canvas.activePane }),
            ResourceTreeScope.root(for: pane, index: store.index) != nil { return .tree }
        return canvas.navigationPresentation
    }
    var treeScroll: Double {
        get { treeNavigationPane.map { canvas.treeScroll(in: $0) } ?? canvas.treeScroll }
        set {
            if let pane = treeNavigationPane { canvas.setTreeScroll(newValue, in: pane) }
            else { canvas.treeScroll = newValue }
        }
    }
    func treeFrame() -> Rect {
        guard let pane = treeNavigationPane, let frame = motion.current[pane.id]
        else { return Rect(0, 0, 0, 0) }
        return treeViewport(for: pane, in: frame)
    }
    func treeViewport(for pane: Pane, in frame: Rect) -> Rect {
        let content = pane.content == .resource
            ? sessionLayout(for: pane.id, in: frame).transcript : paneContent(frame)
        return ResourceListLayout(in: content).body
    }
    func showResourceSort(_ hit: HitRegion) {
        tabsPicker?.close()
        tabsPicker = nil
        resourceSortPicker?.close()
        resourceSortPicker = nil
        canvas.activePane = hit.value
        do {
            resourceSortPicker = try ChoicePopover(
                title: "Sort resources",
                choices: ResourceSortField.choices(selected: canvas.resourceSortField), width: 380,
                searchable: true,
                choose: { [weak self] index in
                    guard let self, ResourceSortField.options.indices.contains(index) else {
                        return
                    }
                    let field = ResourceSortField.options[index]
                    if field != self.canvas.resourceSortField {
                        self.canvas.resourceSortField = field
                    }
                    self.needsDisplay = true
                },
                dismissed: { [weak self] in
                    guard let self else { return }
                    self.resourceSortPicker = nil
                    if self.window?.isVisible == true { self.window?.makeFirstResponder(self) }
                    self.needsDisplay = true
                })
            resourceSortPicker?.show(
                above: NSRect(
                    x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height),
                in: self)
        } catch { store.error = error.localizedDescription }
    }
    func showTabs(_ paneID: String, at rect: Rect) {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == paneID }), !pane.tabs.isEmpty
        else { return }
        resourceSortPicker?.close()
        resourceSortPicker = nil
        tabsPicker?.close()
        tabsPicker = nil
        let ids = pane.tabs.map(\.id)
        var choices = pane.tabs.map { tab in
            let detail =
                tab.isPreview
                ? "Preview"
                : (tab.content == .resource
                    ? (tab.view == .automatic ? "Resource" : tab.view.rawValue.capitalized)
                    : "Workspace view")
            return UIChoice(
                title: tab.title(in: store.index), detail: detail,
                selected: tab.id == pane.activeTabID)
        }
        let current = pane.activeTabID, canKeep = pane.activeTab?.isPreview == true
        if canKeep {
            choices.append(
                UIChoice(
                    title: "Keep current tab", detail: pane.activeTab?.title(in: store.index) ?? "")
            )
        }
        if current != nil {
            choices.append(
                UIChoice(
                    title: "Close current tab", detail: pane.activeTab?.title(in: store.index) ?? ""
                ))
        }
        do {
            tabsPicker = try ChoicePopover(
                title: "Open tabs", choices: choices, width: 380,
                choose: { [weak self] index in
                    guard let self else { return }
                    if ids.indices.contains(index) {
                        self.changeTab(PaneControlTarget(paneID, ids[index]))
                    } else if let current, index == ids.count, canKeep {
                        self.changeTab(PaneControlTarget(paneID, current), keep: true)
                    } else if let current, index == ids.count + (canKeep ? 1 : 0) {
                        self.changeTab(PaneControlTarget(paneID, current), close: true)
                    }
                    self.needsDisplay = true
                },
                dismissed: { [weak self] in
                    guard let self else { return }
                    self.tabsPicker = nil
                    if self.window?.isVisible == true { self.window?.makeFirstResponder(self) }
                    self.needsDisplay = true
                })
            tabsPicker?.show(
                above: NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
                in: self)
        } catch { store.error = error.localizedDescription }
    }
    func applyNavigation(_ view: QuickView, owner: String?, openWorkspace: Bool = true) {
        resetNavigationKeys()
        if openWorkspace
            || canvas.panes.leaves.contains(where: {
                $0.tabs.contains(where: BuiltinWorkspaceView.workspace.matches)
            })
        {
            reopenView(.workspace)
        }
        canvas.tubeInspection = nil
        canvas.quickView = view
        canvas.collapsed = []
        canvas.treeScroll = 0
        if let owner,
            canvas.panes.leaves.contains(where: { $0.id == owner && $0.content == .navigation })
        {
            canvas.activePane = owner
        }
        needsDisplay = true
    }
    func treePane(at hit: HitRegion) -> Pane? {
        let x = hit.rect.x + hit.rect.width / 2, y = hit.rect.y + hit.rect.height / 2
        return canvas.panes.leaves.first {
            canvas.showsTree(in: $0, index: store.index)
                && motion.current[$0.id]?.contains(x, y) == true
        }
    }

    func activateTree(at hit: HitRegion) {
        if let pane = treePane(at: hit) { canvas.activePane = pane.id }
    }
    func tubeMapFrame() -> Rect {
        let pane = canvas.panes.leaves.first(where: {
            $0.content == .tree && canvas.navigationMode(for: $0) == .tube
        })
        let frame = pane.flatMap { motion.current[$0.id] }.map { paneContent($0) } ?? treeFrame()
        return TaskFlowLayout.bodyRect(frame)
    }
    /// Explicit opens may use an existing utility pane, but never manufacture a split.
    func ensureResourcePane(excludingSession: Bool = false, excluding: Set<String> = []) -> String? {
        var excluded = excluding
        if excludingSession, let sessionPaneID { excluded.insert(sessionPaneID) }
        return destinationPane(for: store.selectedID ?? "", preview: false, excluding: excluded)
    }

    func destinationPane(
        for id: String, view: ResourceViewKind = .automatic, preview: Bool,
        excluding: Set<String> = [], browsingFrom: String? = nil
    ) -> String? {
        switch ResourceOpenPlan.resolve(
            in: canvas.panes, resourceID: id, view: view, active: canvas.activePane,
            last: lastResourcePaneID, preview: preview, excluding: excluding, index: store.index,
            browsingFrom: browsingFrom, focusHistory: canvas.paneFocusHistory)
        {
        case .reuse(let pane): return pane
        case .splitPreview(let source):
            guard canvas.panes.leaves.count < WorkspaceViewMetrics.maximumPanes,
                canvas.panes.leaves.count + canvas.hiddenNavigation.count + canvas.hiddenInspectors.count < PaneLayoutMemory.maximumPanes
            else { return nil }
            var pane = Pane()
            pane.isAutomaticPreviewPane = true
            canvas.panes = canvas.panes.splitting(source, axis: .horizontal, new: pane)
            return pane.id
        case .initialPane:
            let pane = Pane()
            canvas.panes = .leaf(pane)
            canvas.activePane = pane.id
            return pane.id
        case .unavailable: return nil
        }
    }

    func resourcePane(for id: String, preview: Bool, browsingFrom: String?) -> String? {
        if browsingFrom == nil,
            let pane = canvas.panes.leaves.first(where: { $0.id == canvas.activePane }),
            let root = ResourceTreeScope.root(for: pane, index: store.index), root != id,
            let tabID = pane.activeTabID
        {
            canvas.panes = canvas.panes.updating(pane.id) { $0.keepTab(tabID) }
        }
        var protected: Set<String> = []
        if let editor = documentEditor, browsingFrom == nil || editor.isDirty || !editor.canMove {
            protected.insert(editor.paneID)
        }
        if let editor = hexEditor, browsingFrom == nil || editor.isDirty || editor.isSaving || hexPrompt != nil {
            protected.insert(editor.paneID)
        }
        if let sessionPaneID, floating?.protectsDraft == true ||
            (browsingFrom == nil && SessionIdentity.root(for: id, snapshot: store.snapshot, index: store.index) == nil) {
            protected.insert(sessionPaneID)
        }
        return destinationPane(
            for: id, preview: preview, excluding: protected, browsingFrom: browsingFrom)
    }

    func previewTreeSelection() {
        guard let id = store.selectedID, let source = treeNavigationPane,
            source.id == canvas.activePane else { return }
        previewResource(id, force: true, browsingFrom: source.id)
    }

}
