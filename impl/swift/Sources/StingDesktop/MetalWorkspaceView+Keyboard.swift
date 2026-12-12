import StingAppKit
import AppKit
import Carbon.HIToolbox
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

struct WorkspaceTreeTypeahead {
    var typing = TreeTypeahead()
    private var trie = TreeNameTrie()
    private var projectionKey: TreeProjectionKey?
    private var paneID: String?
    private var rootID: String?

    mutating func focus(pane: String, root: String?) {
        guard paneID != pane || rootID != root else { return }
        typing = TreeTypeahead()
        projectionKey = nil
        paneID = pane
        rootID = root
    }

    mutating func matchedRow(in projection: TreeProjection, key: TreeProjectionKey?, index: WorkspaceIndex) -> Int? {
        if key == nil || projectionKey != key {
            trie = TreeNameTrie()
            for (row, entry) in projection.rows.enumerated() {
                if let title = index.node(entry.id)?.displayTitle {
                    trie.insert(title, row: row)
                }
            }
            projectionKey = key
        }
        return trie.firstRow(withPrefix: typing.prefix)
    }
}

extension MetalWorkspaceView {
    var isEditingResource: Bool { hexEditor?.paneID == canvas.activePane }
    var activeDocumentEditor: DocumentEditor? {
        guard let editor = documentEditor, canvas.panes.leaves.contains(where: {
            $0.id == canvas.activePane && $0.id == editor.paneID && $0.resourceID == editor.document.resourceID
        }) else { return nil }
        return editor
    }
    @objc func undo(_ sender: Any?) { applyHistory(redo: false) }
    @objc func redo(_ sender: Any?) { applyHistory(redo: true) }
    private func applyHistory(redo: Bool) {
        guard canvas.messageRunTarget == nil,
            let pane = canvas.panes.leaves.first(where: { $0.id == canvas.activePane })
        else { return }
        if let documentEditor, documentEditor.paneID == pane.id,
            documentEditor.document.resourceID == pane.resourceID
        {
            if redo { documentEditor.redoEdit() } else { documentEditor.undoEdit() }
        } else if let hexEditor, hexEditor.paneID == pane.id,
            hexEditor.document.resourceID == pane.resourceID
        {
            if redo { hexEditor.redo() } else { hexEditor.undo() }
            scrollHexSelectionIntoView(hexEditor)
            canvas.hexBytes[hexEditor.document.resourceID] = hexEditor.bytes
            canvas.hexSelections[hexEditor.document.resourceID] = hexEditor.selection
            needsDisplay = true
        } else if sessionPaneID == pane.id, floating?.undoDockedDraft(redo: redo) == true {
            return
        } else if let target = canvas.undoTarget(in: pane, index: store.index) {
            store.undoChange(target, redo: redo)
        }
    }
    override func keyDown(with event: NSEvent) {
        defer { needsDisplay = true }
        if let editor = activeDocumentEditor,
            event.modifierFlags.intersection([.shift, .command, .control, .option]) == .shift,
            [kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow].contains(Int(event.keyCode)) {
            resetNavigationKeys()
            editor.extendSelection(keyCode: event.keyCode)
            return
        }
        if handleTreeTypeahead(event) { return }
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
        if navigateCSV(event) { return }
        if WorkspaceKey.isControlRedo(event) { redo(nil); return }
        if WorkspaceKey.isControlUndo(event) {
            undo(nil)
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
                if hexEditor.isDirty { keepEditedPreview(paneID: hexEditor.paneID, resourceID: hexEditor.document.resourceID) }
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
            if csvResize != nil {
                finishCSVResize(at: nil)
                return
            }
            if let table = activeCSV(), canvas.csvSelections.removeValue(forKey: table.tab) != nil {
                focusedInlineCSV = nil
                csvDragTab = nil
                return
            }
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
        let editor = activeDocumentEditor
        let resolution = normalKeys.consume(chord, registry: store.commandRegistry, scope: editor?.commandScope ?? .normal)
        canvas.pendingKeys = normalKeys.pending
        if resolution == nil { scheduleLineNumberJump() }
        let commandID = resolution?.id
        recordDebug(
            "Key " + chord + " → "
                + (commandID?.rawValue ?? (normalKeys.pending.isEmpty ? "unbound" : "pending")))
        if let resolution, let editor, let shortcut = SourceShortcut(resolution.id) {
            editor.performSourceShortcut(shortcut, count: resolution.count)
            return
        }
        if let resolution, let shortcut = NavigationShortcut(rawValue: resolution.id.rawValue) {
            performNavigationShortcut(shortcut, count: resolution.count, explicitCount: resolution.explicitCount)
            return
        }
        switch commandID {
        case .repeatLast:
            repeatLastChange(count: resolution?.explicitCount == true ? resolution?.count : nil)
        case .remove, .removeLine:
            if let resolution { performWorkspaceChange(resolution.id, count: resolution.count) }
        case .focus: insertOrChat(source: sourceEditTarget())
        case .askAI: showComposer(askAI: true)
        case .visualRows:
            guard treeNavigationPane?.id == canvas.activePane else { return }
            if store.selectedID == nil, let first = treeProjection().rows.first {
                previewPolicy.navigate(to: first.id)
                store.selectedID = first.id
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
            if let editor = documentEditor, editor.paneID == canvas.activePane { editor.moveColumn(by: -(resolution?.count ?? 1)) }
            else if !moveTranscript(columns: -(resolution?.count ?? 1)), treeNavigationPane?.id == canvas.activePane { navigateBranch(forward: false) }
        case .expand, .expandArrow:
            if let editor = documentEditor, editor.paneID == canvas.activePane { editor.moveColumn(by: resolution?.count ?? 1) }
            else if !moveTranscript(columns: resolution?.count ?? 1), treeNavigationPane?.id == canvas.activePane { navigateBranch(forward: true) }
        case .nextPane:
            performNavigationShortcut(.paneNext)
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
                if hit.action == .csvColumnMenu {
                    guard let id = pane.resourceID else { return false }
                    return CSVColumnControl.decode(hit.value)?.owner == PaneControlTarget(pane.id, id).encoded
                }
                if ChatPinLayout.isControl(hit.action) {
                    return motion.current[pane.id]?.contains(hit.rect) == true
                }
                if hit.action == .copyText || hit.action == .openLink {
                    return UIDocumentControls.isNavigable(hit)
                        && motion.current[pane.id]?.contains(hit.rect) == true
                }
                if [.imageRetry, .previewNavigation, .mediaRetry, .playAudio, .audioPlayback, .playVideo, .seekAudio,
                    .meetingSeek, .meetingFollow, .meetingRecording, .meetingRenameSpeaker]
                    .contains(hit.action)
                {
                    return motion.current[pane.id]?.contains(hit.rect) == true
                }
                guard
                    hit.action == .resourceRetry || hit.action == .resourceText || hit.action == .resourceCSVTable
                        || hit.action == .resourceEdit || hit.action == .sessionCompose
                        || hit.action == .responseCompose
                else { return false }
                return PaneControlTarget.decode(hit.value)?.paneID == pane.id
            })
    }

    private func handleTreeTypeahead(_ event: NSEvent) -> Bool {
        guard canvas.messageRunTarget == nil, !rowJump.isActive, normalKeys.pending.isEmpty,
            !store.treeSelection.visualRows,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            let pane = treeNavigationPane, pane.id == canvas.activePane
        else {
            treeTypeahead.typing = TreeTypeahead()
            return false
        }
        let root = ResourceTreeScope.root(for: pane, index: store.index)
        treeTypeahead.focus(pane: pane.id, root: root)
        let time = event.timestamp
        let active = treeTypeahead.typing.isActive(at: time)
        if active, event.keyCode == UInt16(kVK_Escape) {
            treeTypeahead.typing = TreeTypeahead()
            return true
        }
        if active, event.keyCode == UInt16(kVK_Delete) {
            treeTypeahead.typing.backspace(at: time)
        } else {
            guard let text = event.characters, text.count == 1,
                text.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0)
                    || CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0) || $0 == " " })
            else {
                treeTypeahead.typing = TreeTypeahead()
                return false
            }
            if !active {
                let chord = WorkspaceKey.chord(for: event, key: WorkspaceKey.name(for: event))
                guard text != ":", text != " ", text.first?.isNumber != true,
                    store.commandRegistry.resolve(chord, scope: .normal) == nil,
                    !store.commandRegistry.hasContinuation(after: chord, scope: .normal)
                else { return false }
                // Quote a name whose initial is also a normal-mode binding.
                if text == "'" {
                    treeTypeahead.typing.begin(at: time)
                    return true
                }
            }
            treeTypeahead.typing.append(text, at: time)
        }

        let projection = treeProjection(for: pane)
        let key = root == nil ? projectionKey : scopedProjectionKey
        if let row = treeTypeahead.matchedRow(in: projection, key: key, index: store.index) {
            selectTreeRow(row, projection: projection, extending: false)
        } else if !active {
            treeTypeahead.typing = TreeTypeahead()
            return false
        }
        return true
    }

    func resetNavigationKeys() {
        treeTypeahead.typing = TreeTypeahead()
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
        if treeNavigationPane?.id == canvas.activePane, store.treeSelection.visualRows {
            store.toggleVisualRows()
            resetNavigationKeys()
            lastEscape = ProcessInfo.processInfo.systemUptime
            return
        }
        if activeDocumentEditor?.clearSelection() == true { resetNavigationKeys(); return }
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
    func moveSelection(_ delta: Int, extend: Bool = false) {
        if extend, let editor = activeDocumentEditor {
            for _ in 0..<abs(delta) { editor.extendSelection(keyCode: UInt16(delta < 0 ? kVK_UpArrow : kVK_DownArrow)) }
            return
        }
        if !extend, moveTranscript(rows: delta) || moveSourceLine(by: delta) { return }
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
            if canvas.taskTraceVisible {
                guard var trace = TaskTraceLayout.presentation(graph, state: canvas, now: Date()),
                      let id = trace.move(delta < 0 ? .up : .down) else { return }
                inspectTraffic(.message(id))
                canvas.taskTraceScroll = trace.revealSelected(
                    in: tubeMapFrame(), scroll: canvas.taskTraceScroll)
                return
            }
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
        guard treeNavigationPane?.id == canvas.activePane else { return }
        let projection = treeProjection()
        let rows = projection.rows
        guard !rows.isEmpty else { return }
        let current =
            store.selectedID.flatMap { projection.rowIndices[$0] }
            ?? (delta >= 0 ? -1 : rows.count)
        let index = max(0, min(rows.count - 1, current + delta))
        selectTreeRow(index, projection: projection, extending: extend || store.treeSelection.visualRows)
    }

    private func selectTreeRow(_ index: Int, projection: TreeProjection, extending: Bool) {
        let destination = projection.rows[index].id
        let changed = store.selectedID != destination
        previewPolicy.navigate(to: destination)
        if extending {
            store.selectTree(destination, gesture: .extend, visible: projection.rows.map(\.id))
        } else {
            store.selectedID = destination
            if changed { previewTreeSelection() }
        }
        let tree = treeFrame()
        treeScroll = TreeRowsLayout(
            projection: projection, index: store.index, selectedID: store.selectedID,
            in: tree, scroll: treeScroll, numbered: canvas.workspaceLineNumbers != .off
        ).revealing(index)
    }
    func jumpToRow(_ requested: Int) {
        if let editor = activeDocumentEditor {
            let origin = SourceJumpLocation(editor)
            editor.moveLine(by: 0, to: requested)
            recordSourceJump(from: origin, to: SourceJumpLocation(editor))
            return
        }
        if moveTranscript(goTo: requested) || moveSourceLine(to: requested) { return }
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
            if canvas.taskTraceVisible {
                guard var trace = TaskTraceLayout.presentation(graph, state: canvas, now: Date()) else { return }
                let rows = trace.visibleRows
                guard !rows.isEmpty else { return }
                let id = trace.entries[rows[min(rows.count - 1, max(0, requested))]].span.id
                trace.select(id)
                inspectTraffic(.message(id))
                canvas.taskTraceScroll = trace.revealSelected(
                    in: tubeMapFrame(), scroll: canvas.taskTraceScroll)
                return
            }
            let current =
                graph.stations.firstIndex(where: { $0.id == canvas.tubeMap.selectedStation }) ?? -1
            moveSelection(min(graph.stations.count - 1, max(0, requested)) - current)
            return
        }
        guard treeNavigationPane?.id == canvas.activePane else { return }
        let rows = treeProjection().rows
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == store.selectedID } ?? -1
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
        let projection = treeProjection()
        switch TreeNavigation.action(
            forward: forward, node: node, expanded: canvas.isExpanded(node,
                rootID: treeNavigationPane.flatMap { ResourceTreeScope.root(for: $0, index: store.index) }),
            projection: projection)
        {
        case .expand, .collapse: toggle(id)
        case .select(let destination):
            previewPolicy.navigate(to: destination)
            store.selectedID = destination
            if !store.treeSelection.visualRows { previewTreeSelection() }
            revealSelection()
        case .none: break
        }
    }

    func revealSelection() {
        let rows = treeProjection().rows
        guard let row = rows.firstIndex(where: { $0.id == store.selectedID }) else { return }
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
