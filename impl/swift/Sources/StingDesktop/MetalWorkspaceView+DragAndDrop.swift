import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    func restoreWindowMemory(_ memory: PaneLayoutMemory) {
        memory.restore(into: &canvas)
        sessionInputHeights = memory.inputHeights
        lastSavedPaneLayout = memory
        for pane in canvas.panes.leaves { canvas.paneScroll[pane.id] = pane.activeTab?.scroll ?? 0 }
    }

    func transferTab(
        _ reference: PaneControlTarget, to destination: MetalWorkspaceView,
        target: PaneControlTarget
    ) -> Bool {
        guard store === destination.store,
            let source = canvas.panes.leaves.first(where: { $0.id == reference.paneID }),
            var tab = source.tabs.first(where: { $0.id == reference.itemID }),
            let targetPane = destination.canvas.panes.leaves.first(where: { $0.id == target.paneID }
            ),
            targetPane.tabs.count < 128
        else { return false }
        if self === destination, reference.paneID == target.paneID,
            reference.itemID == target.itemID
        {
            return true
        }
        let movingEditor =
            documentEditor?.paneID == source.id && source.activeTabID == tab.id
            ? documentEditor : nil
        let movingHex =
            hexEditor?.paneID == source.id && source.activeTabID == tab.id ? hexEditor : nil
        if movingEditor?.canMove == false || movingHex?.isSaving == true
            || (movingHex != nil && (hexPrompt != nil || hexCloseCompletion != nil))
        {
            return false
        }
        if let editor = destination.documentEditor, editor !== movingEditor,
            editor.paneID == target.paneID
        {
            return false
        }
        if let editor = destination.hexEditor, editor !== movingHex, editor.paneID == target.paneID
        {
            return false
        }
        if self !== destination, movingEditor != nil, destination.documentEditor != nil {
            return false
        }
        if self !== destination, movingHex != nil, destination.hexEditor != nil { return false }
        let movingSession =
            sessionPaneID == source.id && source.activeTabID == tab.id ? sessionSurface : nil
        let movingFollowSessionOutput = followSessionOutput
        let movingComposer = movingSession == nil ? nil : floating
        if movingComposer?.canMove == false { return false }
        if self !== destination, movingComposer != nil, destination.floating?.protectsDraft == true
        {
            return false
        }
        if destination.sessionPaneID == target.paneID, movingSession == nil,
            destination.floating?.protectsDraft == true
        {
            return false
        }
        if self !== destination,
            destination.canvas.panes.leaves.flatMap(\.tabs).contains(where: { $0.id == tab.id })
        {
            return false
        }
        guard let preparedTab = canvas.prepareTabTransfer(reference) else { return false }
        tab = preparedTab
        tab.isPreview = false
        if self === destination {
            canvas.panes = canvas.panes.movingTab(
                tab.id, from: source.id, to: target.paneID,
                before: target.itemID.isEmpty ? nil : target.itemID)
        } else {
            destination.canvas.panes = destination.canvas.panes.updating(target.paneID) { group in
                let offset =
                    group.tabs.firstIndex(where: { $0.id == target.itemID }) ?? group.tabs.count
                group.tabs.insert(tab, at: offset)
                group.activeTabID = tab.id
            }
            canvas.panes = canvas.panes.updating(source.id) { $0.closeTab(tab.id) }
        }
        canvas.restoreActiveTabScroll(in: source.id)
        if destination.sessionPaneID == target.paneID, movingSession == nil {
            destination.floating?.hide()
        }
        if let movingComposer, let previous = destination.floating, previous !== movingComposer {
            previous.hide()
        }
        if let editor = movingEditor {
            canvas.editing.removeValue(forKey: source.id)
            if self !== destination { documentEditor = nil }
            destination.documentEditor = editor
            editor.enterNormalMode = { [weak destination, weak editor] in
                guard let destination, let editor else { return }
                destination.canvas.activePane = editor.paneID
                destination.canvas.normalMode = true
                destination.window?.makeFirstResponder(destination)
                destination.needsDisplay = true
            }
            editor.paneID = target.paneID
            editor.closed = { [weak destination] in
                guard let destination else { return }
                destination.documentEditor = nil
                destination.canvas.editing.removeValue(forKey: target.paneID)
                destination.canvas.normalMode = true
                destination.needsDisplay = true
            }
            destination.canvas.editing[target.paneID] = editor.document.resourceID
            editor.host.removeFromSuperview()
            destination.addSubview(editor.host)
        }
        if let editor = movingHex {
            canvas.hexEditing.removeValue(forKey: source.id)
            if self !== destination {
                hexEditor = nil
                hexHoveredControl = nil
                hexPressedControl = nil
                canvas.hexBytes.removeValue(forKey: editor.document.resourceID)
                canvas.hexSelections.removeValue(forKey: editor.document.resourceID)
            }
            destination.hexEditor = editor
            editor.paneID = target.paneID
            destination.canvas.binary[editor.document.resourceID] = editor.document
            destination.canvas.hexBytes[editor.document.resourceID] = editor.bytes
            destination.canvas.hexSelections[editor.document.resourceID] = editor.selection
            destination.canvas.hexEditing[target.paneID] = editor.document.resourceID
        }
        if let session = movingSession, let composer = movingComposer {
            if self !== destination {
                floating = nil
                sessionSurface = nil
                sessionPaneID = nil
                clearPreparedNotebook()
            }
            destination.floating = composer
            destination.sessionSurface = session
            destination.sessionPaneID = target.paneID
            destination.followSessionOutput = movingFollowSessionOutput
            destination.createComposerIfNeeded()
            let frame =
                destination.canvas.panes.frames(in: destination.workspaceRect())[target.paneID]
                ?? Rect(0, 0, 700, 500)
            let input = SessionLayout(
                content: destination.paneContent(frame), inputHeight: SessionLayout.inputHeight
            ).input
            composer.dock(
                in: destination,
                frame: NSRect(x: input.x, y: input.y, width: input.width, height: input.height),
                resourceID: session.inputID, shellID: session.shellID)
        }
        destination.canvas.activePane = target.paneID
        destination.canvas.paneScroll[target.paneID] = tab.scroll
        destination.lastPreviewedResourceID = tab.resourceID
        destination.lastResourcePaneID = target.paneID
        lastPreviewedResourceID = store.selectedID
        destination.activateWindowRouting()
        rememberPaneLayout()
        destination.rememberPaneLayout()
        needsDisplay = true
        destination.needsDisplay = true
        return true
    }

    func draggingSession(
        _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
        guard let transfer = WorkspaceTabDrag.current, transfer.source === self else { return }
        defer {
            transfer.finish()
            tabDropTarget = nil
            needsDisplay = true
            rememberPaneLayout()
        }
        if !transfer.handled, !transfer.cancelled, operation.isEmpty,
            !NSApp.windows.contains(where: { $0.isVisible && $0.frame.contains(screenPoint) })
        {
            transfer.handled = onTearOut?(self, transfer.tab, screenPoint) ?? false
        }
    }

    @objc func copy(_ sender: Any?) {
        if textSelection.hasSelection {
            textSelection.copy()
            return
        }
        let titles = treeProjection().rows.filter { store.selectedIDs.contains($0.0.id) }.map {
            $0.0.title
        }
        guard !titles.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(titles.joined(separator: "\n"), forType: .string)
    }
    override func selectAll(_ sender: Any?) {
        if canvas.panes.leaves.first(where: { $0.id == canvas.activePane })?.content == .tree {
            store.selectAllTree(treeProjection().rows.map { $0.0.id })
        } else {
            textSelection.selectAll(in: renderer.frame, documentPrefix: canvas.activePane + ":")
        }
        needsDisplay = true
    }
    func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        WorkspaceTabDrag.current?.source === self
            ? (context == .withinApplication ? .move : [])
            : (context == .withinApplication ? [.copy, .move] : .copy)
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if let rect = sidebarResizeRect() {
            addCursorRect(
                NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
                cursor: .resizeLeftRight)
        }
        for divider in paneDividers() {
            let r = divider.hitRect
            addCursorRect(
                NSRect(x: r.x, y: r.y, width: r.width, height: r.height),
                cursor: divider.axis == .horizontal ? .resizeLeftRight : .resizeUpDown)
        }
        let workspace = workspaceRect()
        for junction in PaneJunction.all(
            in: workspace, sidebar: canvas.sidebar, dividers: paneDividers(),
            sidebarPlacement: canvas.sidebarPlacement)
        {
            let r = junction.hitRect(
                paneGap: canvas.paneGap, sidebarPlacement: canvas.sidebarPlacement)
            addCursorRect(
                NSRect(x: r.x, y: r.y, width: r.width, height: r.height), cursor: .crosshair)
        }
        for hit in renderer.frame.hits where hit.action == .paneDrag || hit.action == .tabSelect {
            let rect = hit.rect
            addCursorRect(
                NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
                cursor: .openHand)
        }
        for document in renderer.frame.textDocuments {
            addCursorRect(
                NSRect(
                    x: document.viewport.x, y: document.viewport.y, width: document.viewport.width,
                    height: document.viewport.height), cursor: .iBeam)
        }
        if let (_, layout) = dockedSessionLayout() {
            let rect = layout.dividerHitRect
            addCursorRect(
                NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
                cursor: .resizeUpDown)
        }
    }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        updateDrop(sender)
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        updateDrop(sender)
    }
    func clearDrop() {
        tabDropTarget = nil
        fileDropPaneID = nil
        dropTarget = nil
        dropLabel = nil
        expandDropTask?.cancel()
        expandDropTask = nil
        needsDisplay = true
    }
    private func updateDrop(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if let transfer = WorkspaceTabDrag.resolve(sender.draggingPasteboard),
            transfer.source?.store === store
        {
            let point = convert(sender.draggingLocation, from: nil)
            clearDrop()
            guard
                let pane = canvas.panes.leaves.first(where: {
                    motion.current[$0.id]?.contains(point.x, point.y) == true
                }),
                let frame = motion.current[pane.id]
            else { return [] }
            let hit = renderer.frame.hit(x: point.x, y: point.y)
            let content = WorkspaceStyle.content(
                frame, gap: canvas.paneGap, workspace: workspaceRect(),
                edgeInsets: canvas.surfaceInsets)
            let strip = PaneTabsLayout(pane: pane, content: content).strip
            tabDropPosition =
                strip.contains(point.x, point.y)
                ? .center : PaneDropPosition.at(x: point.x, y: point.y, in: frame)
            if tabDropPosition != .center,
                canvas.panes.leaves.count + canvas.hiddenNavigation.count
                    + canvas.hiddenInspectors.count >= PaneLayoutMemory.maximumPanes
            {
                return []
            }
            tabDropTarget =
                hit.flatMap { $0.action == .tabSelect ? PaneControlTarget.decode($0.value) : nil }
                ?? PaneControlTarget(pane.id, "")
            needsDisplay = true
            return .move
        }
        let point = convert(sender.draggingLocation, from: nil)
        let board = sender.draggingPasteboard
        let payload = ContextDrop.payload(board)
        if ContextDrop.isExternalFileDrag(board), !payload.urls.isEmpty,
            let pane = canvas.panes.leaves.first(where: {
                motion.current[$0.id]?.contains(point.x, point.y) == true
            })
        {
            clearDrop()
            guard sender.draggingSourceOperationMask.contains(.copy),
                payload.urls.count <= ContextDrop.maximumFiles
            else { return [] }
            fileDropPaneID = pane.id
            needsDisplay = true
            return .copy
        }
        fileDropPaneID = nil
        tabDropTarget = nil
        let hit = renderer.frame.hits.last(where: {
            $0.action == .select && $0.rect.contains(point.x, point.y)
        })
        guard let hit, let target = store.snapshot.node(hit.value), payload.count > 0 else {
            if payload.ids.isEmpty, !payload.urls.isEmpty,
                payload.urls.count <= ContextDrop.maximumFiles,
                payload.urls.allSatisfy({ url in
                    var directory = ObjCBool(false)
                    return url.isFileURL
                        && FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
                        && directory.boolValue
                })
            {
                clearDrop()
                dropTarget = HitRegion(workspaceRect(), .select, "")
                dropLabel = payload.urls.count == 1 ? "Open folder" : "Open folders"
                needsDisplay = true
                return .copy
            }
            clearDrop()
            return []
        }
        let operation: NSDragOperation
        if !payload.ids.isEmpty {
            if payload.ids.allSatisfy({
                ResourceDrop.canLinkFolder($0, to: target.id, in: store.snapshot)
            }) {
                operation = .copy
                dropLabel = "Add to \(target.title)"
            } else {
                guard
                payload.ids.allSatisfy({
                    ResourceDrop.canMove($0, under: target.id, in: store.snapshot)
                })
                else {
                    clearDrop()
                    return []
                }
                operation = .move
                dropLabel = WorkspaceViewCopy.moveUnder(target.title)
            }
        } else {
            operation = .copy
            dropLabel = WorkspaceViewCopy.linkFiles(payload.urls.count, under: target.title)
        }
        if dropTarget?.value != hit.value {
            expandDropTask?.cancel()
            expandDropTask = Task { [weak self] in
                do { try await Task.sleep(for: WorkspaceViewMetrics.dropExpansionDelay) } catch {
                    return
                }
                guard let self, self.dropTarget?.value == target.id else { return }
                self.canvas.expanded.insert(target.id)
                self.canvas.collapsed.remove(target.id)
                await self.store.discover(target.id)
                self.needsDisplay = true
            }
        }
        dropTarget = hit
        needsDisplay = true
        return operation
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        clearDrop()
    }
    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) { clearDrop() }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let transfer = WorkspaceTabDrag.resolve(sender.draggingPasteboard),
            let source = transfer.source,
            updateDrop(sender) == .move, let target = tabDropTarget
        {
            let original = canvas.panes
            var destination = target
            if tabDropPosition != .center {
                let pane = Pane()
                canvas.panes = canvas.panes.inserting(
                    pane, beside: target.paneID, at: tabDropPosition)
                guard (try? PaneLayoutMemory(state: canvas).validate()) != nil else {
                    canvas.panes = original
                    tabDropTarget = nil
                    needsDisplay = true
                    return false
                }
                destination = PaneControlTarget(pane.id, "")
            }
            let moved = source.transferTab(transfer.tab, to: self, target: destination)
            if !moved { canvas.panes = original }
            transfer.handled = moved
            tabDropTarget = nil
            needsDisplay = true
            return moved
        }
        guard updateDrop(sender) != [] else { return false }
        let payload = ContextDrop.payload(sender.draggingPasteboard)
        if let paneID = fileDropPaneID {
            clearDrop()
            openDroppedFiles(payload.urls, in: paneID)
            return true
        }
        guard let parent = dropTarget?.value else { return false }
        clearDrop()
        if parent.isEmpty {
            for url in payload.urls { store.openFolder(url) }
            return true
        }
        Task {
            do {
                if !payload.ids.isEmpty {
                    if payload.ids.allSatisfy({
                        ResourceDrop.canLinkFolder($0, to: parent, in: store.snapshot)
                    }) {
                        try await store.addFoldersToWorkspace(payload.ids, workspaceID: parent)
                    } else {
                        _ = try await store.execute(.moveMany(ids: payload.ids, parentID: parent))
                        store.announce(WorkspaceViewCopy.moved)
                    }
                } else {
                    _ = try await store.attachFiles(payload.urls, parent: parent)
                    store.announce(WorkspaceViewCopy.linkedFiles)
                }
                canvas.expanded.insert(parent)
                canvas.collapsed.remove(parent)
                needsDisplay = true
            } catch { store.error = error.localizedDescription }
        }
        return true
    }

    private func openDroppedFiles(_ urls: [URL], in paneID: String) {
        Task { [weak self, weak owner = window, store] in
            do {
                let ids = try await store.linkFilesForOpening(urls)
                guard !ids.isEmpty else { return }
                // The daemon publishes its snapshot before the desktop index is ready.
                let deadline = ContinuousClock.now + .seconds(5)
                while ids.contains(where: { store.index.node($0) == nil }) {
                    guard self?.window === owner, owner != nil,
                        self?.presentationSuspended == false
                    else { return }
                    guard ContinuousClock.now < deadline else { break }
                    try await Task.sleep(for: .milliseconds(25))
                }
                guard let self, let owner, self.window === owner, !presentationSuspended
                else { return }
                let available = ids.filter { store.index.node($0) != nil }
                if available.count != ids.count {
                    store.error = "Some dropped items are no longer available."
                }
                openDroppedTabs(available, in: paneID)
            } catch is CancellationError {
            } catch {
                store.error = error.localizedDescription
            }
        }
    }

    private func openDroppedTabs(_ ids: [String], in paneID: String) {
        guard !ids.isEmpty, var pane = canvas.panes.leaves.first(where: { $0.id == paneID })
        else { return }
        let previous = pane.activeTabID
        for id in ids { pane.open(id) }
        let tabsByResource = pane.tabs.filter { $0.content == .resource && $0.view == .automatic }
        guard let first = ids.lazy.compactMap({ id in
            tabsByResource.first(where: { $0.resourceID == id })
        }).first else {
            store.error = "This pane has no room for another tab."
            return
        }
        if let previous { pane.activateTab(previous) }
        canvas.panes = canvas.panes.updating(paneID) { $0 = pane }
        changeTab(PaneControlTarget(paneID, first.id))
        // A pending editor decision can defer activation, so save the opened tabs now.
        rememberPaneLayout()
        needsDisplay = true
        if ids.contains(where: { id in !tabsByResource.contains(where: { $0.resourceID == id }) }) {
            store.error = "This pane did not have room for every dropped item."
        }
    }
}
