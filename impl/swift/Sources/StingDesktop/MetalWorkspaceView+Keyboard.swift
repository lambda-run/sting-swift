import StingAppKit
import AppKit
import Carbon.HIToolbox
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    var isEditingResource: Bool { hexEditor?.paneID == canvas.activePane }
    @objc func undo(_ sender: Any?) {
        if let hexEditor, isEditingResource {
            hexEditor.undo()
            scrollHexSelectionIntoView(hexEditor)
            canvas.hexBytes[hexEditor.document.resourceID] = hexEditor.bytes
            canvas.hexSelections[hexEditor.document.resourceID] = hexEditor.selection
            needsDisplay = true
        } else {
            store.send(.undo, select: true)
        }
    }
    override func keyDown(with event: NSEvent) {
        defer { needsDisplay = true }
        if handleLineNumberCapture(event) { return }
        if canvas.messageRunTarget != nil {
            if event.keyCode == UInt16(kVK_Escape) {
                canvas.messageRunTarget = nil
            } else if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "c",
                let hit = renderer.frame.hits.last(where: { $0.action == .copyText }) {
                performHit(hit)
            }
            return
        }
        if event.characters == ":",
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        {
            showBufferCommand()
            return
        }
        if event.keyCode == UInt16(kVK_Escape), chatContentActions.dismissVideo() { return }
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            let actions = contentRecoveryActions()
            if event.keyCode == UInt16(kVK_Tab), !actions.isEmpty {
                let current = actions.firstIndex {
                    contentFocusMatches($0, canvas.contentActionFocus)
                }
                let step = event.modifierFlags.contains(.shift) ? -1 : 1
                let next = current.map { $0 + step } ?? (step > 0 ? 0 : actions.count - 1)
                if actions.indices.contains(next) {
                    canvas.contentActionFocus = actions[next].keyboardID ?? actions[next].value
                    return
                }
                canvas.contentActionFocus = nil
            } else if let action = contentRecoveryAction(),
                contentFocusMatches(action, canvas.contentActionFocus)
            {
                if action.action == .seekAudio,
                    [
                        UInt16(kVK_LeftArrow), UInt16(kVK_RightArrow), UInt16(kVK_Home),
                        UInt16(kVK_End),
                    ].contains(
                        event.keyCode)
                {
                    let parts = action.value.split(
                        separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                    if parts.count == 2, let progress = Double(parts[0]) {
                        let next =
                            event.keyCode == UInt16(kVK_Home)
                            ? 0
                            : (event.keyCode == UInt16(kVK_End)
                                ? 1
                                : min(
                                    1,
                                    max(
                                        0,
                                        progress
                                            + (event.keyCode == UInt16(kVK_RightArrow)
                                                ? 0.05 : -0.05))))
                        performHit(HitRegion(action.rect, .seekAudio, "\(next)\n\(parts[1])"))
                        return
                    }
                }
                if event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_Space) {
                    performHit(action)
                    return
                }
                if event.keyCode == UInt16(kVK_Escape) {
                    canvas.contentActionFocus = nil
                    return
                }
            }
        } else {
            canvas.contentActionFocus = nil
        }
        if let pane = canvas.panes.leaves.first(where: {
            $0.id == canvas.activePane && $0.content == .navigation
        }),
            event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        {
            switch event.keyCode {
            case UInt16(kVK_DownArrow):
                applyNavigation(
                    WorkspaceNavigation.moved(from: canvas.quickView, by: 1), owner: pane.id,
                    openWorkspace: false)
                return
            case UInt16(kVK_UpArrow):
                applyNavigation(
                    WorkspaceNavigation.moved(from: canvas.quickView, by: -1), owner: pane.id,
                    openWorkspace: false)
                return
            case UInt16(kVK_Home):
                applyNavigation(.all, owner: pane.id, openWorkspace: false)
                return
            case UInt16(kVK_End):
                applyNavigation(.files, owner: pane.id, openWorkspace: false)
                return
            case UInt16(kVK_Return):
                applyNavigation(canvas.quickView, owner: nil)
                return
            default: break
            }
        }
        if let pane = openViewsPanes.first(where: { $0.id == canvas.activePane }),
            event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        {
            switch event.keyCode {
            case UInt16(kVK_DownArrow):
                moveOpenView(1, paneID: pane.id)
                return
            case UInt16(kVK_UpArrow):
                moveOpenView(-1, paneID: pane.id)
                return
            case UInt16(kVK_Return):
                activateOpenView()
                return
            case UInt16(kVK_Home):
                canvas.openViewsCursor = nil
                moveOpenView(1, paneID: pane.id)
                return
            case UInt16(kVK_End):
                canvas.openViewsCursor = nil
                moveOpenView(-1, paneID: pane.id)
                return
            case UInt16(kVK_PageUp), UInt16(kVK_PageDown):
                if let frame = motion.current[pane.id] {
                    let step = max(
                        1, Int(OpenViewsLayout(in: paneContent(frame)).body.height / 34) - 1)
                    moveOpenView(
                        event.keyCode == UInt16(kVK_PageDown) ? step : -step, paneID: pane.id)
                }
                return
            default: break
            }
        }
        if event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
            let geometry = inspectorGeometry(canvas.activePane)
        {
            let offset = canvas.paneScroll[canvas.activePane] ?? 0
            let proposed: Double?
            switch event.keyCode {
            case UInt16(kVK_Home): proposed = 0
            case UInt16(kVK_End): proposed = Double.greatestFiniteMagnitude
            case UInt16(kVK_PageUp): proposed = offset - max(38, geometry.body.height * 0.8)
            case UInt16(kVK_PageDown): proposed = offset + max(38, geometry.body.height * 0.8)
            case UInt16(kVK_UpArrow): proposed = offset - 38
            case UInt16(kVK_DownArrow): proposed = offset + 38
            default: proposed = nil
            }
            if let proposed {
                canvas.paneScroll[canvas.activePane] = geometry.clampedScroll(proposed)
                return
            }
        }
        if let hexEditor, isEditingResource {
            if event.keyCode == WorkspaceKey.escape {
                finishHex()
                return
            }
            if !event.modifierFlags.contains(.command) {
                let rect = hexViewport(hexEditor) ?? Rect(0, 0, 700, 400)
                guard rect.width >= 82, rect.height >= 34 else { return }
                let columns = HexRenderer.columns(width: rect.width)
                _ = hexEditor.key(event, columns: columns)
                scrollHexSelectionIntoView(hexEditor)
                canvas.contentActionFocus = nil
                canvas.hexBytes[hexEditor.document.resourceID] = hexEditor.bytes
                canvas.hexSelections[hexEditor.document.resourceID] = hexEditor.selection
                return
            }
        }
        if event.keyCode == UInt16(kVK_Return), !rowJump.isActive,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        {
            keepSelectedResource()
            return
        }
        canvas.normalMode = true
        if event.keyCode == WorkspaceKey.escape {
            handleEscape()
            return
        }
        if event.modifierFlags.intersection([.control, .command, .option]) == .control,
            event.charactersIgnoringModifiers?.lowercased() == "a",
            canvas.panes.leaves.first(where: { $0.id == canvas.activePane })?.content == .resource
        {
            selectAll(nil)
            return
        }
        if event.modifierFlags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        let key = WorkspaceKey.name(for: event)
        if rowJump.isActive {
            switch rowJump.consume(key) {
            case .editing:
                canvas.pendingKeys = rowJump.label
                return
            case .jump(let row):
                canvas.pendingKeys = ""
                normalKeys.reset()
                jumpToRow(row)
                recordDebug("Complete row jump")
                return
            case .cancelled:
                canvas.pendingKeys = ""
                normalKeys.reset()
                return
            case .pass:
                canvas.pendingKeys = ""
                normalKeys.reset()
            }
        }
        let chord = WorkspaceKey.chord(for: event, key: key)
        let resolution = normalKeys.consume(chord, registry: store.commandRegistry)
        canvas.pendingKeys = normalKeys.pending
        if resolution == nil { scheduleLineNumberJump() }
        let commandID = resolution?.id
        recordDebug(
            "Key " + chord + " → "
                + (commandID?.rawValue ?? (normalKeys.pending.isEmpty ? "unbound" : "pending")))
        switch commandID {
        case .repeatLast:
            repeatLastChange(count: resolution?.explicitCount == true ? resolution?.count : nil)
        case .remove, .removeLine:
            performWorkspaceChange(.removeLine, count: resolution?.count ?? 1)
        case .focus: insertOrChat()
        case .askAI: showComposer(askAI: true)
        case .visualRows:
            if store.selectedID == nil, let first = treeProjection().rows.first {
                previewPolicy.navigate(to: first.0.id)
                store.selectedID = first.0.id
            }
            store.toggleVisualRows()
        case .next, .nextArrow: moveSelection(resolution?.count ?? 1)
        case .previous, .previousArrow: moveSelection(-(resolution?.count ?? 1))
        case .extendNext, .extendDown: moveSelection(resolution?.count ?? 1, extend: true)
        case .extendPrevious, .extendUp: moveSelection(-(resolution?.count ?? 1), extend: true)
        case .firstRow: jumpToRow(0)
        case .lastRow:
            jumpToRow(resolution?.explicitCount == true ? (resolution!.count - 1) : Int.max)
        case .goRow:
            rowJump.begin()
            canvas.pendingKeys = rowJump.label
        case .search:
            if let pane = openViewsPanes.first(where: { $0.id == canvas.activePane }) {
                focusOpenViewsSearch(pane.id)
                return
            }
            if activeNavigationPresentation == .tube { store.perform(.navigationTree) }
            store.prompt(
                title: WorkspaceViewCopy.findResource, initial: search, fieldLabel: "Search",
                allowsEmpty: true
            ) { [weak self] value in
                self?.search = value
                self?.canvas.query = value
                self?.treeScroll = 0
                self?.needsDisplay = true
            }
        case .collapse, .collapseArrow:
            if !moveTranscript(columns: -(resolution?.count ?? 1)) { navigateBranch(forward: false) }
        case .expand, .expandArrow:
            if !moveTranscript(columns: resolution?.count ?? 1) { navigateBranch(forward: true) }
        case .nextPane:
            let panes = canvas.panes.leaves
            guard !panes.isEmpty else { return }
            let next = ((panes.firstIndex { $0.id == canvas.activePane } ?? 0) + 1) % panes.count
            canvas.activePane = panes[next].id
            previewPolicy.navigate(to: panes[next].resourceID)
            store.selectedID = panes[next].resourceID
        default:
            if let commandID {
                if CommandRepeatState.isRepeatable(commandID) {
                    performWorkspaceChange(commandID, count: resolution?.count ?? 1)
                } else { store.perform(commandID) }
            }
        }
    }

    /// Resource controls form a bounded keyboard sequence. Crossing its edge
    /// continues through the existing pane navigation bindings.
    private func contentFocusMatches(_ hit: HitRegion, _ value: String?) -> Bool {
        guard let value else { return false }
        if let id = hit.keyboardID { return id == value }
        if hit.value == value { return true }
        guard hit.action == .seekAudio else { return false }
        let a = hit.value.split(separator: "\n", maxSplits: 1),
            b = value.split(separator: "\n", maxSplits: 1)
        return a.count == 2 && b.count == 2 && a[1] == b[1]
    }
    func contentRecoveryAction() -> HitRegion? {
        let actions = contentRecoveryActions()
        if let focus = canvas.contentActionFocus {
            return actions.first { contentFocusMatches($0, focus) }
        }
        return actions.first
    }
    private func contentRecoveryActions() -> [HitRegion] {
        guard documentEditor?.paneID != canvas.activePane,
            let pane = canvas.panes.leaves.first(where: {
                $0.id == canvas.activePane && $0.content == .resource
            })
        else { return [] }
        if let editor = hexEditor, editor.paneID == pane.id {
            let owner = PaneControlTarget(pane.id, editor.document.resourceID)
            return renderer.frame.hits.filter { UIHexEditor.owner(of: $0) == owner }
        }
        return UIDocumentControls.navigation(
            renderer.frame.hits.filter { hit in
                if hit.action == .browseResources { return hit.value == pane.id }
                if ChatPinLayout.isControl(hit.action) {
                    return motion.current[pane.id]?.contains(hit.rect) == true
                }
                if hit.action == .copyText || hit.action == .openLink {
                    return UIDocumentControls.isNavigable(hit)
                        && motion.current[pane.id]?.contains(hit.rect) == true
                }
                if [.imageRetry, .mediaRetry, .playAudio, .audioPlayback, .playVideo, .seekAudio]
                    .contains(hit.action)
                {
                    return motion.current[pane.id]?.contains(hit.rect) == true
                }
                guard
                    hit.action == .resourceRetry || hit.action == .resourceText
                        || hit.action == .resourceEdit || hit.action == .sessionCompose
                        || hit.action == .responseCompose
                else { return false }
                return PaneControlTarget.decode(hit.value)?.paneID == pane.id
            })
    }

    func resetNavigationKeys() {
        cancelLineNumberCapture()
        rowJump.cancel()
        normalKeys.reset()
        canvas.pendingKeys = ""
    }

    private func handleEscape() {
        if rowJump.isActive {
            resetNavigationKeys()
            recordDebug("Cancel row jump")
            return
        }
        if store.treeSelection.visualRows {
            store.toggleVisualRows()
            resetNavigationKeys()
            lastEscape = ProcessInfo.processInfo.systemUptime
            return
        }
        if textSelection.hasSelection {
            textSelection.clear()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastEscape < WorkspaceViewMetrics.doubleEscapeInterval {
            store.selectedID = nil
            floating?.useOrchestrator()
            canvas.pendingKeys = WorkspaceViewCopy.orchestrator
        } else {
            normalKeys.reset()
            floating?.hide()
        }
        lastEscape = now
    }
    private func moveSelection(_ delta: Int, extend: Bool = false) {
        if !extend, moveTranscript(rows: delta) { return }
        if let pane = canvas.panes.leaves.first(where: {
            $0.id == canvas.activePane && $0.content == .navigation
        }) {
            applyNavigation(
                WorkspaceNavigation.moved(from: canvas.quickView, by: delta), owner: pane.id,
                openWorkspace: false)
            return
        }
        if let pane = openViewsPanes.first(where: { $0.id == canvas.activePane }) {
            moveOpenView(delta, paneID: pane.id)
            return
        }
        if activeNavigationPresentation == .openViews {
            let entries = canvas.panes.leaves.flatMap { pane in
                pane.tabs.map { PaneControlTarget(pane.id, $0.id) }
            }
            guard !entries.isEmpty else { return }
            let current =
                entries.firstIndex { entry in
                    entry.paneID == canvas.activePane
                        && canvas.panes.leaves.first(where: { $0.id == entry.paneID })?.activeTabID
                            == entry.itemID
                } ?? (delta > 0 ? -1 : entries.count)
            changeTab(entries[max(0, min(entries.count - 1, current + delta))])
            return
        }
        if activeNavigationPresentation == .tube,
            let graph = store.tubeGraphs[canvas.tubeMap.workspaceID], !graph.stations.isEmpty
        {
            let current =
                graph.stations.firstIndex(where: { $0.id == canvas.tubeMap.selectedStation })
                ?? (delta > 0 ? -1 : graph.stations.count)
            let target = graph.stations[min(graph.stations.count - 1, max(0, current + delta))]
            inspectTraffic(.station(target.id))
            if let slot = canvas.tubeMap.positions[target.id] {
                let viewport = AgentTubeLayout.viewport(in: tubeMapFrame())
                canvas.tubeMap.offsetX = max(
                    0, (55 + Double(slot.column) * 215) * canvas.tubeMap.zoom - viewport.width / 2)
                canvas.tubeMap.offsetY = max(
                    0, 46 + Double(slot.row) * 120 * canvas.tubeMap.zoom - viewport.height / 2)
                canvas.tubeMap.clamp(in: viewport)
            }
            return
        }
        let rows = treeProjection().rows
        guard !rows.isEmpty else { return }
        let current =
            rows.firstIndex { $0.0.id == store.selectedID }
            ?? (delta >= 0 ? -1 : rows.count)
        let index = max(0, min(rows.count - 1, current + delta))
        previewPolicy.navigate(to: rows[index].0.id)
        store.selectTree(
            rows[index].0.id,
            gesture: (extend || store.treeSelection.visualRows) ? .extend : .replace,
            visible: rows.map { $0.0.id })
        let tree = treeFrame()
        treeScroll = TreeRowsLayout(
            projection: treeProjection(), index: store.index, selectedID: store.selectedID,
            in: tree, scroll: treeScroll, numbered: canvas.workspaceLineNumbers != .off
        ).revealing(index)
    }
    func jumpToRow(_ requested: Int) {
        if moveTranscript(goTo: requested) { return }
        if let pane = canvas.panes.leaves.first(where: {
            $0.id == canvas.activePane && $0.content == .navigation
        }) {
            applyNavigation(
                WorkspaceNavigation.items[
                    min(WorkspaceNavigation.items.count - 1, max(0, requested))
                ].value, owner: pane.id, openWorkspace: false)
            return
        }
        if let pane = openViewsPanes.first(where: { $0.id == canvas.activePane }),
            let projection = canvas.openViewsProjection, !projection.tabs.isEmpty
        {
            let i = min(projection.tabs.count - 1, max(0, requested))
            canvas.openViewsCursor = projection.tabs[i].id
            if let frame = motion.current[pane.id] {
                canvas.navigatorScroll[pane.id] = projection.revealing(
                    projection.tabs[i].id, scroll: canvas.navigatorScroll[pane.id] ?? 0,
                    in: OpenViewsLayout(in: paneContent(frame)).body)
            }
            return
        }
        if activeNavigationPresentation == .tube,
            let graph = store.tubeGraphs[canvas.tubeMap.workspaceID], !graph.stations.isEmpty
        {
            let current =
                graph.stations.firstIndex(where: { $0.id == canvas.tubeMap.selectedStation }) ?? -1
            moveSelection(min(graph.stations.count - 1, max(0, requested)) - current)
            return
        }
        let rows = treeProjection().rows
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.0.id == store.selectedID } ?? -1
        moveSelection(min(rows.count - 1, max(0, requested)) - current)
    }
    private func navigateBranch(forward: Bool) {
        if activeNavigationPresentation == .openViews { return }
        if activeNavigationPresentation == .tube {
            moveSelection(forward ? 1 : -1)
            return
        }
        guard let id = store.selectedID, let node = store.index.node(id) else { return }
        previewPolicy.navigate(to: id)
        let rows = treeProjection().rows
        switch TreeNavigation.action(
            forward: forward, node: node, expanded: canvas.isExpanded(node,
                rootID: treeNavigationPane.flatMap { ResourceTreeScope.root(for: $0, index: store.index) }),
            rows: rows)
        {
        case .expand, .collapse: toggle(id)
        case .select(let destination):
            previewPolicy.navigate(to: destination)
            store.selectedID = destination
            revealSelection()
        case .none: break
        }
    }

    func revealSelection() {
        let rows = treeProjection().rows
        guard let row = rows.firstIndex(where: { $0.0.id == store.selectedID }) else { return }
        treeScroll = TreeRowsLayout(
            projection: treeProjection(), index: store.index, selectedID: store.selectedID,
            in: treeFrame(), scroll: treeScroll, numbered: canvas.workspaceLineNumbers != .off
        ).revealing(row)
    }
    func toggle(_ id: String) {
        guard let node = store.snapshot.node(id) else { return }
        let rootID = treeNavigationPane.flatMap { ResourceTreeScope.root(for: $0, index: store.index) }
        if canvas.isExpanded(node, rootID: rootID) {
            canvas.expanded.remove(id)
            canvas.collapsed.insert(id)
        } else {
            canvas.expanded.insert(id)
            canvas.collapsed.remove(id)
            Task { await store.discover(id) }
        }
    }
}
