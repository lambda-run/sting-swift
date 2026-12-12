import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

// Synchronize model state before rendering a frame.
extension MetalWorkspaceView {
    func synchronize() {
        attachPendingSession()
        synchronizeCanvasState()
        synchronizeResourcePanes()
        synchronizeInputHeight()
        prepareSessionNotebook()
        // Wheel events save once after momentum ends. Explicit layout changes
        // can still call rememberPaneLayout directly during a scroll burst.
        if scrollSaveTask == nil { rememberPaneLayout() }
    }

    func revealNewSessions() {
        let sessions = store.snapshot.nodes.filter { [.conversation, .agent].contains($0.content.kind) }
        let ids = Set(sessions.map(\.id))
        defer { knownSessionIDs = ids }
        guard let previous = knownSessionIDs else { return }
        for session in sessions where !previous.contains(session.id) {
            for ancestor in store.index.ancestors(of: session.id) {
                canvas.expanded.insert(ancestor.id)
                canvas.collapsed.remove(ancestor.id)
            }
        }
    }

    @discardableResult func presentResource(
        _ id: String, kind: ResourceViewKind, in preferredPane: String? = nil, restoreTabScroll: Bool = false
    ) -> Bool {
        guard store.snapshot.node(id) != nil else { return false }
        canvas.tubeInspection = nil
        let isConversation = SessionIdentity.root(
            for: id, snapshot: store.snapshot, index: store.index) != nil
        guard let pane = preferredPane.flatMap({ id in canvas.panes.leaves.contains { $0.id == id } ? id : nil })
            ?? destinationPane(for: id, view: kind, preview: false) else { return false }
        let preserveDraft = isConversation && pane == sessionPaneID && floating?.hasUnsentWork == true
        if !preserveDraft,
            let current = canvas.panes.leaves.first(where: { $0.id == pane }),
            current.resourceID != id || current.view != kind
        {
            guard
                preparePaneTransition(
                    pane,
                    onReady: { [weak self] in
                        _ = self?.presentResource(id, kind: kind, in: preferredPane, restoreTabScroll: restoreTabScroll)
                    })
            else { return false }
        }
        if restoreTabScroll, let current = canvas.panes.leaves.first(where: { $0.id == pane }) {
            let offset = canvas.paneScroll[pane] ?? current.activeTab?.scroll ?? 0
            canvas.panes = canvas.panes.updating(pane) { $0.saveScroll(offset) }
        }
        canvas.panes = canvas.panes.opening(
            pane, resource: id, view: kind, activate: !preserveDraft)
        guard
            canvas.panes.leaves.first(where: { $0.id == pane })?.tabs.contains(where: {
                $0.resourceID == id && $0.view == kind
            }) == true
        else { return false }
        if !preserveDraft {
            fullTextPreviews.retryUnavailable(id)
            store.selectedID = id
            canvas.activePane = pane
            lastPreviewedResourceID = id
            lastResourcePaneID = pane
            if restoreTabScroll, let active = canvas.panes.leaves.first(where: { $0.id == pane }) {
                canvas.paneScroll[pane] = active.activeTab?.scroll ?? 0
                window?.makeFirstResponder(self)
            }
        }
        if kind == .hex { loadHex(id, editing: false, pane: pane) }
        if isConversation, kind == .automatic, !preserveDraft { pendingSession = (id, pane) }
        needsDisplay = true
        return true
    }

    func openMeetingTab(_ id: String) -> Bool {
        // Keep the selection and scroll position of an already open transcript.
        if let pane = canvas.panes.leaves.first(where: { $0.resourceID == id && $0.view == .automatic }),
            let tabID = pane.activeTabID
        {
            changeTab(PaneControlTarget(pane.id, tabID))
            window?.makeFirstResponder(self)
            return true
        }
        guard let paneID = resourcePane(for: id, preview: false, browsingFrom: nil),
            canvas.panes.leaves.contains(where: { $0.id == paneID && $0.content == .resource })
        else {
            guard let pane = canvas.panes.leaves.first(where: { $0.content == .resource && $0.tabs.count < 128 })
            else { return false }
            canvas.panes = canvas.panes.opening(pane.id, resource: id, activate: false)
            rememberPaneLayout()
            needsDisplay = true
            return true
        }
        return presentResource(id, kind: .automatic, in: paneID, restoreTabScroll: true)
    }

    private func attachPendingSession() {
        guard let pending = pendingSession,
            let session = SessionSurface(
                submittedID: pending.id, index: store.index, continuing: sessionSurface)
        else { return }
        pendingSession = nil
        if let pane = pending.pane {
            guard canvas.panes.leaves.contains(where: {
                $0.id == pane && $0.resourceID == pending.id && $0.view == .automatic
            }), floating?.protectsDraft != true || sessionSurface?.inputID == session.inputID
            else { return }
        }
        // A response can arrive while the next draft already owns its input
        // branch. Preserve that branch and native selection until explicit reply.
        let input: SessionSurface
        if let previous = sessionSurface, previous.resourceID == session.resourceID,
            floating?.hasUnsentWork == true
        {
            input = previous
        } else {
            input = session
        }
        let present = floating?.canPresentResults == true, active = canvas.activePane,
            following = followSessionOutput
        guard bindSession(
            input, in: pending.pane ?? sessionPaneID, preservingTab: pending.pane != nil) != nil
        else { return }
        if !present {
            canvas.activePane = active
            followSessionOutput = following
        }
        // The actual pane frame is applied after layout in layoutNativeOverlays().
        floating?.dock(
            in: self, frame: NSRect(x: 0, y: 0, width: 600, height: SessionLayout.inputHeight),
            resourceID: input.inputID, shellID: input.shellID, focus: present)
    }

    private func synchronizeInputHeight() {
        canvas.inputHeights = [:]
        guard let pane = sessionPaneID, floating?.isDocked == true,
            let frame = canvas.paneFrames(in: workspaceRect())[pane]
        else { return }
        let minimum = floating?.preferredDockHeight ?? SessionLayout.inputHeight
        canvas.inputHeights[pane] = SessionLayout.clampedInputHeight(
            sessionInputHeights[pane] ?? minimum,
            contentHeight: paneContent(frame).height, minimumInputHeight: minimum)
    }

    func prepareSessionNotebook() {
        let frames = canvas.paneFrames(in: workspaceRect())
        var requests: [String: WorkspaceNotebookCoordinator.Request] = [:]
        for pane in canvas.panes.leaves where pane.content == .resource && pane.view == .automatic {
            guard canvas.editing[pane.id] == nil, canvas.hexEditing[pane.id] == nil,
                let root = pane.resourceID, let node = store.index.node(root),
                Notebook.supports(node, index: store.index), let frame = frames[pane.id]
            else { continue }
            requests[pane.id] = WorkspaceNotebookCoordinator.Request(
                root: root, width: paneContent(frame).width,
                lineNumbers: canvas.transcriptLineNumbers != .off)
        }
        canvas.defersNotebookPreparation = true
        notebooks.prepare(
            requests, snapshot: store.snapshot, index: store.index,
            activityState: canvas.activityState, current: &canvas.notebooks
        ) { [weak self] id, notebook in
            guard let self,
                let pane = self.canvas.panes.leaves.first(where: { $0.id == id }),
                pane.resourceID == notebook.rootID, pane.view == .automatic,
                self.canvas.editing[id] == nil, self.canvas.hexEditing[id] == nil
            else { return }
            self.canvas.notebooks[id] = notebook
            self.needsDisplay = true
        }
    }

    func clearPreparedNotebook() {
        notebooks.cancel()
        canvas.notebooks = [:]
    }

    func rememberPaneLayout(force: Bool = false) {
        // A structural change supersedes a pending scroll save. Closing a tab
        // must not lose its layout update when Quit cancels the scroll debounce.
        guard !layoutWasClosed, store.settings.file != nil else { return }
        guard force || (paneDrag == nil && tabDrag == nil && dividerDrag == nil
            && junctionDrag == nil && sessionInputDrag == nil && !resizingSidebar) else { return }
        scrollSaveTask?.cancel()
        scrollSaveTask = nil
        let saved = PaneLayoutMemory(state: canvas, inputHeights: sessionInputHeights)
        guard saved != lastSavedPaneLayout else { return }
        lastSavedPaneLayout = saved
        if let layoutID {
            store.settings.update { $0.paneWindows[layoutID] = saved }
        } else {
            store.settings.update { $0.paneLayout = saved }
        }
    }

    private func synchronizeCanvasState() {
        let appearance = DesktopAppearance.shared.value
        canvas.roundedPanes = appearance.roundedPanes
        canvas.paneGap = appearance.paneGap
        canvas.outerPadding = appearance.outerPadding
        canvas.sidebarWidth = appearance.sidebarWidth
        canvas.sidebarPlacement = appearance.sidebarPlacement
        canvas.glass = appearance.usesGlass(
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        canvas.previewLoading = store.previewLoading
        canvas.previewFailures = store.previewFailures
        canvas.selectedID = store.selectedID
        let usageResource = canvas.panes.leaves.first {
            $0.id == canvas.activePane && $0.content == .resource
        }?.resourceID ?? store.selectedID
        canvas.modelUsage = store.modelUsage(for: store.provider(for: usageResource), resourceID: usageResource)
        canvas.selectedIDs = store.selectedIDs
        canvas.visualRows = store.treeSelection.visualRows
        canvas.query = search
        if window?.isKeyWindow == true { canvas.setNavigationVisible(store.showSidebar) }
        canvas.treeGuides = store.showTreeGuides
        canvas.treeColumnDividers = store.settings.value.treeColumnDividers
        canvas.transcriptLineNumbers = store.settings.value.lineNumbers(in: .chat)
        canvas.workspaceLineNumbers = store.settings.value.lineNumbers(in: .workspace)
        canvas.editorLineNumbers = store.settings.value.lineNumbers(in: .editor)
        for pane in canvas.panes.leaves where pane.content == .tree && pane.navigationMode == nil {
            canvas.panes = canvas.panes.updating(pane.id) {
                $0.navigationMode = store.settings.value.navigationPresentation
            }
        }
        let navigator =
            canvas.panes.leaves.first(where: { $0.id == canvas.activePane && $0.content == .tree })
            ?? canvas.panes.leaves.first(where: { $0.content == .tree })
        canvas.navigationPresentation =
            navigator?.navigationMode ?? store.settings.value.navigationPresentation
        canvas.tubeGraphs = store.tubeGraphs
        if canvas.selectedTaskID != store.activeTaskID {
            canvas.taskTraceVisible = true
            canvas.taskTraceCollapsed = TaskTraceLayout.initiallyCollapsed(
                store.activeTaskID.flatMap { store.tubeGraphs[$0] })
            canvas.taskTraceScroll = 0
            canvas.taskTraceHorizontal = 0
        }
        canvas.selectedTaskID = store.activeTaskID
        let scope = store.activeTaskID ?? ""
        let graph = store.tubeGraphs[scope] ?? AgentTubeGraph(taskID: scope)
        let fitTask = canvas.tubeMap.workspaceID != scope || canvas.tubeMap.positions.isEmpty
        canvas.tubeMap.reconcile(graph, now: ProcessInfo.processInfo.systemUptime)
        if fitTask, !canvas.tubeMap.positions.isEmpty {
            canvas.tubeMap.fit(in: AgentTubeLayout.viewport(in: tubeMapFrame()))
        }
        canvas.tubeMap.clamp(in: AgentTubeLayout.viewport(in: tubeMapFrame()))
        canvas.showHiddenFiles = store.showHiddenFiles
        canvas.highlightedID = store.highlightedID
        canvas.slots = store.metricSlots
        canvas.attentionInk = appearance.theme.attentionInk
        let badge = store.inbox.badge
        if badge.needsDecision, !canvas.notificationBadge.needsDecision {
            attentionPulseUntil = ProcessInfo.processInfo.systemUptime + 3
        }
        canvas.notificationBadge = badge
        canvas.attentionPulsing =
            badge.needsDecision && ProcessInfo.processInfo.systemUptime < attentionPulseUntil
        if window?.isKeyWindow == true { canvas.setInspectorVisible(store.showInspector) }
        canvas.normalMode =
            !(floating?.ownsKeyboard ?? false) && !(window?.firstResponder is NSTextView)
            && !isEditingResource
    }

    func reopenView(_ view: BuiltinWorkspaceView, reuseOtherPanes: Bool = true) {
        if view == .navigation {
            canvas.setNavigationVisible(true)
            store.showSidebar = true
        }
        if view == .inspector {
            canvas.setInspectorVisible(true)
            store.showInspector = true
        }
        let result = canvas.panes.ensuringView(
            view, in: canvas.activePane, reuseOtherPanes: reuseOtherPanes)
        canvas.panes = result.tree
        if view == .navigation { store.showSidebar = true }
        if view == .inspector { store.showInspector = true }
        changeTab(result.target)
        rememberPaneLayout()
        needsDisplay = true
    }
    @objc func openWorkspaceView(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String,
            let view = BuiltinWorkspaceView(rawValue: value)
        else { return }
        reopenView(view)
    }

    func setNavigatorMode(_ mode: NavigationPresentation, paneID: String) {
        canvas.panes = canvas.panes.updating(paneID) { $0.navigationMode = mode }
        canvas.activePane = paneID
        canvas.navigationPresentation = mode
        canvas.navigatorScroll[paneID] = 0

        rememberPaneLayout()
        needsDisplay = true
    }

    func keepSelectedResource() {
        if let id = store.selectedID { keepResource(id) }
    }

    func keepResource(_ id: String) {
        if let source = treeNavigationPane, source.id == canvas.activePane,
            let node = store.index.node(id), !ResourceTreeScope.supports(node) {
            guard let pane = resourcePane(for: id, preview: true, browsingFrom: source.id) else { return }
            _ = presentResource(id, kind: .automatic, in: pane)
        } else {
            _ = presentResource(id, kind: .automatic)
        }
    }

    /// Every active-tab replacement must settle the current editor first.
    func preparePaneTransition(_ paneID: String, onReady: @escaping () -> Void) -> Bool {
        if sessionPaneID == paneID, floating?.prepareToChangeDestination() == false {
            return false
        }
        if let editor = documentEditor, editor.paneID == paneID {
            guard editor.prepareToClose(onReady: onReady) else { return false }
            editor.leave()
        }
        if hexEditor?.paneID == paneID {
            guard prepareHexClose(onReady) else { return false }
            clearHex()
        }
        if sessionPaneID == paneID { floating?.hide() }
        return true
    }

    func changeTab(_ target: PaneControlTarget, close: Bool = false, keep: Bool = false) {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == target.paneID }),
            let tab = pane.tabs.first(where: { $0.id == target.itemID })
        else { return }
        if close, pane.tabs.count == 1, layoutID != nil || canvas.panes.leaves.count > 1 {
            closePane(pane.id)
            return
        }
        let changesActive = target.itemID == pane.activeTabID ? close : !close
        if changesActive {
            guard
                preparePaneTransition(
                    pane.id,
                    onReady: { [weak self] in
                        self?.changeTab(target, close: close, keep: keep)
                    })
            else { return }
        }
        let offset = canvas.paneScroll[pane.id] ?? pane.activeTab?.scroll ?? 0
        canvas.panes = canvas.panes.updating(pane.id) {
            $0.saveScroll(offset)
            if close {
                $0.closeTab(tab.id)
            } else {
                $0.activateTab(tab.id)
                if keep { $0.keepTab(tab.id) }
            }
        }
        if close && (!changesActive || canvas.activePane != pane.id) {
            notebooks.invalidate()
            rememberPaneLayout()
            needsDisplay = true
            return
        }
        guard let updated = canvas.panes.leaves.first(where: { $0.id == pane.id }) else { return }
        canvas.activePane = pane.id
        if updated.content == .resource { lastResourcePaneID = pane.id }
        canvas.paneScroll[pane.id] = updated.activeTab?.scroll ?? 0
        lastPreviewedResourceID = updated.resourceID
        if store.activeWindowRouteID == routingIdentity { store.selectedID = updated.resourceID }
        canvas.tubeInspection = nil
        if let active = updated.activeTabID,
            let index = updated.tabs.firstIndex(where: { $0.id == active }),
            let frame = motion.current[pane.id]
        {
            let workspace = workspaceRect()
            let base = WorkspaceStyle.content(
                frame, gap: canvas.paneGap, workspace: workspace, edgeInsets: canvas.surfaceInsets)
            let layout = PaneTabsLayout(
                pane: updated, content: base, scroll: canvas.tabScroll[pane.id] ?? 0, index: store.index)
            canvas.tabScroll[pane.id] = layout.revealing(index)
        }
        if changesActive, let id = updated.resourceID,
            SessionIdentity.root(for: id, snapshot: store.snapshot, index: store.index) != nil
        {
            showComposer(paneID: pane.id, preservingTab: true)
            window?.makeFirstResponder(self)
        }
        if close {
            store.showSidebar = canvas.panes.leaves.flatMap(\.tabs).contains {
                $0.content == .navigation
            }
            store.showInspector = canvas.panes.leaves.flatMap(\.tabs).contains {
                $0.content == .inspector
            }
        }
        notebooks.invalidate()
        rememberPaneLayout()
        needsDisplay = true
    }

    private func synchronizeResourcePanes() {
        for var pane in canvas.panes.leaves where !store.snapshot.nodes.isEmpty {
            let oldActive = pane.activeTabID
            let wasOnlyPreview = pane.isAutomaticPreviewPane && pane.tabs.allSatisfy(\.isPreview)
            if pane.removeUnavailableResources(in: store.index) {
                if wasOnlyPreview, pane.tabs.isEmpty, canvas.panes.leaves.count > 1,
                    documentEditor?.paneID != pane.id, hexEditor?.paneID != pane.id, sessionPaneID != pane.id {
                    closePane(pane.id)
                    continue
                }
                canvas.panes = canvas.panes.updating(pane.id) { $0 = pane }
                if pane.id == canvas.activePane, oldActive != pane.activeTabID {
                    store.selectedID = pane.resourceID
                    lastPreviewedResourceID = pane.resourceID
                    canvas.paneScroll[pane.id] = pane.activeTab?.scroll ?? 0
                }
            }
        }
        if !canvas.panes.leaves.contains(where: { $0.id == canvas.activePane }) {
            canvas.activePane = canvas.panes.leaves.first?.id ?? ""
        }
        if !canvas.sourceLines.isEmpty || !canvas.csvHorizontalScroll.isEmpty
            || !canvas.csvSelections.isEmpty || !canvas.csvColumnWidths.isEmpty
            || !canvas.csvOptions.isEmpty || !canvas.csvInlineScroll.isEmpty || !canvas.csvSourceTabs.isEmpty {
            let openTabs = Set(canvas.panes.leaves.flatMap { $0.tabs.map(\.id) })
            canvas.sourceLines = canvas.sourceLines.filter { openTabs.contains($0.key) }
            canvas.csvSourceTabs.formIntersection(openTabs)
            func keepCSV(_ key: String) -> Bool {
                openTabs.contains(key) || PaneControlTarget.decode(key).map { openTabs.contains($0.paneID) } == true
            }
            canvas.csvInlineScroll = canvas.csvInlineScroll.filter { keepCSV($0.key) }
            canvas.csvHorizontalScroll = canvas.csvHorizontalScroll.filter { keepCSV($0.key) }
            canvas.csvSelections = canvas.csvSelections.filter { keepCSV($0.key) }
            canvas.csvColumnWidths = canvas.csvColumnWidths.filter { keepCSV($0.key) }
            canvas.csvOptions = canvas.csvOptions.filter { keepCSV($0.key) }
        }
        guard window?.isKeyWindow != false else { return }
        if let id = store.selectedID { previewResource(id) }
        if floating?.ownsKeyboard == true {
            canvas.executionResourceID = floating?.executionResourceID
        } else if canvas.activePane == sessionPaneID, let session = sessionSurface {
            canvas.executionResourceID = session.shellID ?? session.inputID
        } else {
            canvas.executionResourceID = nil
        }

    }
    func previewResource(_ id: String, force: Bool = false, browsingFrom: String? = nil) {
        guard let node = store.index.node(id), force || id != lastPreviewedResourceID else {
            return
        }
        guard previewPolicy.shouldPreview(id, explicit: force) else { return }
        lastPreviewedResourceID = id
        // Terminal creation selects the newly running shell through the store.
        // Keep that tab so another terminal can open alongside it.
        let keepTerminal = !force && node.execution?.isSession == true
        guard let pane = resourcePane(for: id, preview: !keepTerminal, browsingFrom: browsingFrom)
        else { return }
        if browsingFrom != nil, let current = canvas.panes.leaves.first(where: { $0.id == pane }),
            current.resourceID != id || current.view != .automatic {
            guard preparePaneTransition(pane, onReady: {}) else { return }
        }
        loadResourceIfNeeded(id)
        if browsingFrom == nil { lastResourcePaneID = pane }
        if pane == sessionPaneID,
            canvas.panes.leaves.first(where: { $0.id == pane })?.resourceID != id
        {
            floating?.hide()
        }
        let offset = canvas.paneScroll[pane] ?? 0
        canvas.panes = canvas.panes.updating(pane) { $0.saveScroll(offset) }
        canvas.panes = canvas.panes.opening(pane, resource: id, preview: !keepTerminal)
        canvas.paneScroll[pane] =
            canvas.panes.leaves.first(where: { $0.id == pane })?.activeTab?.scroll ?? 0
    }

    func loadResourceIfNeeded(_ id: String, view: ResourceViewKind = .automatic) {
        guard let node = store.index.node(id) else { return }
        let kind = view == .automatic ? ResourceViewKind.preferred(for: node) : view
        let needsPreview: Bool
        if case .artifact = node.content {
            needsPreview = (kind == .automatic || kind == .csv) && store.previewFailures[id] == nil
        } else {
            needsPreview = false
        }
        guard node.content.canDiscoverChildren || needsPreview else {
            initiallyDiscoveredIDs.remove(id)
            return
        }
        guard initiallyDiscoveredIDs.insert(id).inserted else { return }
        if needsPreview {
            canvas.previewLoading.insert(id)
            if store.previewLoading.contains(id) { return }
        }
        Task {
            await store.discover(id, reportError: !needsPreview)
            needsDisplay = true
        }
    }

    func resizeVisibleTerminals(_ viewports: [TerminalViewport]) {
        let owners = TerminalViewport.owners(viewports, snapshot: store.snapshot)
        terminals.update(owners) { [weak self] id, size in
            guard let self else { return }
            try await self.store.engine.resizeShell(
                resourceID: id, columns: size.columns, rows: size.rows)
        } onFailure: { [weak self] error in
            self?.store.error = "Could not resize terminal: " + error.localizedDescription
        }
    }
}
