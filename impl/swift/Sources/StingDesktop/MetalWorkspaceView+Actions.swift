import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    func performHit(_ hit: HitRegion, clickCount: Int = 1, point: CGPoint? = nil) {
        if hit.action == .editorCopy {
            guard let editor = documentEditor, hit.value == editor.copyControlID,
                window?.isVisible == true, canvas.messageRunTarget == nil, !editor.host.isHidden,
                renderer.frame.hits.contains(where: { $0.action == .editorCopy && $0.value == hit.value })
            else { return }
            editor.copySource()
            return
        }
        if hit.action == .copyText || hit.action == .openLink {
            makeFrame()
            guard window?.isVisible == true,
                renderer.frame.hits.contains(where: {
                    $0.action == hit.action && $0.value == hit.value
                        && (hit.keyboardID == nil || $0.keyboardID == hit.keyboardID)
                })
            else { return }
        }
        window?.makeFirstResponder(self)
        if imagePreviews.perform(hit, in: renderer.frame) {
            needsDisplay = true
            return
        }
        if chatContentActions.perform(
            hit, in: self, frame: renderer.frame,
            resolveAudio: { self.store.snapshot.node($0)?.filePath },
            conversationAudio: { id in
                let snapshot = self.store.snapshot
                guard let source = snapshot.node(id)?.meetingSource else { return [] }
                let recordingID = "meeting:" + source.id + ":recording"
                if id == recordingID { return [] }
                return snapshot.nodes.filter {
                    $0.meetingSource?.id == source.id && $0.content.kind == .artifact && $0.id != recordingID
                }.compactMap(\.filePath)
            }, at: point)
        {
            return
        }
        switch hit.action {
        case .messageRunInfo:
            guard let target = PaneControlTarget.decode(hit.value),
                let node = store.index.node(target.itemID), MessageRunSummary.supports(node)
            else { return }
            canvas.messageRunTarget = hit.value
            canvas.messageRunScroll = 0
        case .messageRunClose:
            canvas.messageRunTarget = nil
        case .messageRunSurface: break
        case .breadcrumb:
            guard store.index.node(hit.value) != nil else { return }
            let inResourceView = canvas.panes.leaves.contains {
                $0.id == canvas.activePane && $0.content == .resource
            }
            if inResourceView {
                store.selectedID = hit.value
                lastPreviewedResourceID = nil
                previewResource(hit.value, force: true)
                break
            }
            for ancestor in store.index.ancestors(of: hit.value) {
                canvas.expanded.insert(ancestor.id)
                canvas.collapsed.remove(ancestor.id)
            }
            store.selectedID = hit.value
            reopenView(.workspace)
            revealSelection()
        case .transcriptLine:
            guard let target = PaneControlTarget.decode(hit.value), let row = Int(target.itemID) else { return }
            canvas.activePane = target.paneID
            _ = moveTranscript(goTo: row)
        case .meetingRenameSpeaker:
            store.renameMeetingSpeaker(messageID: hit.value)
        case .meetingRecording:
            guard let target = MeetingRecordingTarget.decode(hit.value),
                renderer.frame.hits.contains(where: { $0.action == hit.action && $0.value == hit.value }),
                store.performMeetingRecording(target)
            else { return }
            if target.action == .resume, let recording = store.index.node(target.rootID + ":recording")?.filePath {
                chatContentActions.stopMeetingAudio(recording)
            }
        case .meetingSeek, .meetingFollow:
            performMeetingPlayback(hit)
        case .chatGPTUsage:
            NSWorkspace.shared.open(URL(string: ModelRequestFailure.chatGPTUsageURL)!)
        case .connections: store.perform(.proxies)
        case .windowClose: window?.performClose(nil)
        case .windowMinimize: window?.miniaturize(nil)
        case .windowZoom: window?.zoom(nil)
        case .markupPreview:
            showMarkupPreview(hit)
        case .csvColumnMenu:
            showCSVColumnMenu(hit)
        case .resourceEdit:
            makeFrame()
            guard window?.isVisible == true, let owner = PaneControlTarget.decode(hit.value),
                renderer.frame.hits.contains(where: {
                    $0.action == .resourceEdit && $0.value == hit.value
                }),
                canvas.panes.leaves.contains(where: {
                    $0.id == owner.paneID && $0.resourceID == owner.itemID
                }),
                let node = store.snapshot.node(owner.itemID), node.remoteFileSource == nil
            else { return }
            canvas.activePane = owner.paneID
            store.selectedID = node.id
            insertOrChat()
        case .resourceRetry, .resourceText, .resourceCSVTable:
            guard let target = PaneControlTarget.decode(hit.value),
                let pane = canvas.panes.leaves.first(where: { $0.id == target.paneID }),
                pane.resourceID == target.itemID
            else { return }
            guard let node = store.index.node(target.itemID) else { return }
            let preferred = ResourceViewKind.preferred(for: node)
            let kind = pane.view == .automatic ? preferred : pane.view
            if hit.action == .resourceCSVTable {
                guard kind == .text, canvas.editing[pane.id] == nil,
                    preferred == .csv || pane.activeTabID.map(canvas.csvSourceTabs.contains) == true
                else { return }
                textSelection.clear()
                canvas.contentActionFocus = nil
                canvas.activePane = pane.id
                lastPreviewedResourceID = node.id
                store.selectedID = node.id
                canvas.panes = canvas.panes.updating(pane.id) {
                    $0.view = .csv
                    $0.saveScroll(0)
                }
                canvas.paneScroll[pane.id] = 0
                rememberPaneLayout()
                break
            }
            let svg =
                node.filePath.map { URL(fileURLWithPath: $0).pathExtension.lowercased() == "svg" }
                == true
            guard
                hit.action == .resourceRetry
                    ? (kind == .hex || store.previewFailures[target.itemID] != nil)
                    : (kind == .chart || kind == .csv || kind == .image && svg)
            else { return }
            canvas.contentActionFocus = nil
            canvas.activePane = pane.id
            if hit.action == .resourceRetry {
                if kind == .hex {
                    loadHex(target.itemID, editing: false, pane: nil)
                } else {
                    Task {
                        await store.discover(target.itemID, reportError: false)
                        needsDisplay = true
                    }
                }
            } else {
                if kind == .csv {
                    if preferred != .csv, let tab = pane.activeTabID {
                        canvas.csvSourceTabs.insert(tab)
                    }
                    lastPreviewedResourceID = node.id
                    store.selectedID = node.id
                }
                canvas.panes = canvas.panes.displaying(pane.id, as: .text)
                canvas.paneScroll[pane.id] = 0
                if let tab = pane.activeTabID {
                    canvas.csvHorizontalScroll[tab] = nil
                    canvas.csvSelections[tab] = nil
                }
                rememberPaneLayout()
                if svg {
                    Task {
                        await store.discover(target.itemID, reportError: false)
                        needsDisplay = true
                    }
                }
            }
            needsDisplay = true
        case .responseCompose:
            makeFrame()
            guard window?.isVisible == true, let owner = PaneControlTarget.decode(hit.value),
                renderer.frame.hits.contains(where: {
                    $0.action == .responseCompose && $0.value == hit.value
                }),
                let pane = canvas.panes.leaves.first(where: {
                    $0.id == owner.paneID && $0.content == .resource
                }),
                let displayed = pane.resourceID, documentEditor?.paneID != pane.id,
                hexEditor?.paneID != pane.id,
                let node = store.snapshot.node(owner.itemID),
                case .message(.assistant, _) = node.content, ResponseStatus(node).needsRecovery,
                let root = SessionIdentity.root(
                    for: node.id, snapshot: store.snapshot, index: store.index),
                SessionIdentity.root(for: displayed, snapshot: store.snapshot, index: store.index)
                    == root
            else { return }
            canvas.activePane = pane.id
            store.selectedID = node.id
            showComposer(paneID: pane.id, preferredRoute: .model)
        case .sessionCompose:
            makeFrame()
            guard window?.isVisible == true, let owner = PaneControlTarget.decode(hit.value),
                renderer.frame.hits.contains(where: {
                    $0.action == .sessionCompose && $0.value == hit.value
                }),
                canvas.panes.leaves.contains(where: {
                    $0.id == owner.paneID && $0.resourceID == owner.itemID
                }),
                documentEditor?.paneID != owner.paneID, hexEditor?.paneID != owner.paneID,
                let node = store.snapshot.node(owner.itemID),
                SessionIdentity.root(for: node.id, snapshot: store.snapshot, index: store.index)
                    != nil
            else { return }
            canvas.activePane = owner.paneID
            store.selectedID = owner.itemID
            showComposer(paneID: owner.paneID)
        case .editorSave, .editorDone:
            makeFrame()
            guard visibleHexHit(hit), let editor = hexEditor,
                let owner = UIHexEditor.owner(of: hit),
                owner == PaneControlTarget(editor.paneID, editor.document.resourceID),
                canvas.hexEditing[owner.paneID] == owner.itemID,
                canvas.panes.leaves.contains(where: {
                    $0.id == owner.paneID && $0.resourceID == owner.itemID
                })
            else { return }
            canvas.activePane = owner.paneID
            if hit.action == .editorSave {
                guard editor.isDirty, !editor.isSaving else { return }
                if canvas.contentActionFocus == hit.value {
                    canvas.contentActionFocus = UIHexEditor.controlValue(.editorDone, owner: owner)
                }
                saveHex()
            } else if hexCloseCompletion != nil {
                hexCloseCompletion = nil
            } else {
                finishHex()
            }
            needsDisplay = true
        case .hexSelect:
            makeFrame()
            guard visibleHexHit(hit), let target = HexByteTarget.decode(hit.value),
                target.offset >= 0,
                let pane = canvas.panes.leaves.first(where: {
                    $0.id == target.owner.paneID && $0.resourceID == target.owner.itemID
                }),
                let data = canvas.binary[target.owner.itemID],
                data.bytes.indices.contains(target.offset)
            else { return }
            canvas.activePane = pane.id
            if let editor = hexEditor, editor.paneID == pane.id,
                editor.document.resourceID == target.owner.itemID,
                editor.bytes.indices.contains(target.offset)
            {
                editor.selection = target.offset
                canvas.hexSelections[editor.document.resourceID] = target.offset
                scrollHexSelectionIntoView(editor)
            }
            needsDisplay = true
        case .activityGroup, .activityItem, .activityGraph, .activityFailure:
            // Inspecting a row should not jump to the bottom as it grows.
            followSessionOutput = false
            switch hit.action {
            case .activityGroup:
                canvas.activityState.toggleGroup(hit.value, isExpanded: hit.accessibility.expanded == true)
            case .activityFailure:
                guard let group = hit.accessibility.parentID else { return }
                canvas.activityState.toggleGroup(group, isExpanded: false)
                if hit.accessibility.expanded == true { canvas.activityState.expandedItems.remove(hit.value) }
                else { canvas.activityState.expandedItems.insert(hit.value) }
            case .activityItem:
                if !canvas.activityState.expandedItems.insert(hit.value).inserted {
                    canvas.activityState.expandedItems.remove(hit.value)
                }
            default:
                if !canvas.activityState.graphGroups.insert(hit.value).inserted {
                    canvas.activityState.graphGroups.remove(hit.value)
                }
            }
            notebooks.invalidate()
            prepareSessionNotebook()
        case .chatPinToggle:
            guard let node = store.snapshot.node(hit.value) else { return }
            store.send(.setChatPin(id: node.id, pinned: node.chatPin?.isPinned != true))
        case .chatPinSelect:
            guard let target = PaneControlTarget.decode(hit.value) else { return }
            canvas.selectedChatPins[target.paneID] = target.itemID
        case .actionRaw, .actionResource, .chatOutputOpen:
            guard let node = store.snapshot.node(hit.value) else { return }
            if hit.action == .actionResource, [.conversation, .agent].contains(node.content.kind) {
                presentResource(node.id, kind: .automatic)
                return
            }
            let output =
                hit.action == .chatOutputOpen
                ? ChatPin.outputResource(node, in: store.snapshot) : node
            let view: ResourceViewKind =
                hit.action == .actionRaw
                ? .text
                : (hit.action == .chatOutputOpen
                    && (output.content.kind == .message || output.content.kind == .note)
                    ? .markdown : .automatic)
            _ = presentResource(output.id, kind: view)
        case .settings: store.perform(.settings)
        case .palette: store.perform(.palette)
        case .notifications: store.perform(.notifications)
        case .attention: store.onShowNotifications?(nil)
        case .sort:
            if let column = MetricColumn(rawValue: hit.value) {
                let descending = canvas.sortColumn == column ? !canvas.sortDescending : true
                canvas.resourceSortField = .metric(column)
                canvas.sortDescending = descending
            }
        case .resourceSort: showResourceSort(hit)
        case .openViewsSearch:
            focusOpenViewsSearch(hit.value)
        case .openViewsClear: clearOpenViews(hit.value)
        case .browseResources:
            if canvas.panes.leaves.isEmpty {
                reopenView(.workspace)
                return
            }
            guard
                canvas.panes.leaves.contains(where: {
                    $0.id == hit.value && $0.content == .resource
                })
            else { return }
            canvas.activePane = hit.value
            lastResourcePaneID = hit.value
            reopenView(.workspace, reuseOtherPanes: false)
            window?.makeFirstResponder(self)
        case .resourceSortDirection:
            canvas.activePane = hit.value
            if canvas.resourceSortField != .source { canvas.sortDescending.toggle() }
        case .inspectorUp, .inspectorDown:
            if let geometry = inspectorGeometry(hit.value) {
                canvas.activePane = hit.value
                let delta =
                    max(38, geometry.body.height * 0.8) * (hit.action == .inspectorUp ? -1 : 1)
                canvas.paneScroll[hit.value] = geometry.clampedScroll(
                    (canvas.paneScroll[hit.value] ?? 0) + delta)
            }
        case .clearResourceSearch:
            activateTree(at: hit)
            search = ""
            canvas.query = ""
            treeScroll = 0
        case .select:
            guard store.index.node(hit.value) != nil else { return }
            canvas.tubeInspection = nil
            canvas.tubeMap.selectedStation = nil
            canvas.tubeMap.selectedMessage = nil
            activateTree(at: hit)
            previewPolicy.navigate(to: hit.value)
            store.selectedID = hit.value
            if clickCount == 2 { keepSelectedResource() }
            else { previewTreeSelection() }
        case .expand:
            activateTree(at: hit)
            if clickCount > 1, let node = store.index.node(hit.value), ResourceTreeScope.supports(node) {
                canvas.expanded.insert(node.id)
                canvas.collapsed.remove(node.id)
                store.selectedID = hit.value
                previewResource(hit.value, force: true)
                keepSelectedResource()
                break
            }
            lastPreviewedResourceID = hit.value
            store.selectedID = hit.value
            toggle(hit.value)
        case .focusPane:
            canvas.activePane = hit.value
            if let pane = canvas.panes.leaves.first(where: { $0.id == hit.value }),
                pane.content == .resource
            {
                store.selectedID = pane.resourceID
            }
        case .closePane: closePane(hit.value)
        case .tabSelect, .tabClose, .tabKeep:
            if let target = PaneControlTarget.decode(hit.value) {
                changeTab(
                    target, close: hit.action == .tabClose,
                    keep: hit.action == .tabKeep || clickCount == 2)
            }
        case .tabList:
            if let target = PaneControlTarget.decode(hit.value) {
                showTabs(target.paneID, at: hit.rect)
            }
        case .tabPlacement:
            canvas.panes = canvas.panes.updating(hit.value) {
                $0.tabPlacement = $0.tabPlacement == .horizontal ? .vertical : .horizontal
            }
            canvas.tabScroll[hit.value] = 0
            notebooks.invalidate()
        case .paneNavigationMode:
            if let target = PaneControlTarget.decode(hit.value),
                let mode = NavigationPresentation(rawValue: target.itemID)
            {
                setNavigatorMode(mode, paneID: target.paneID)
            }
        case .composer: showComposer()
        case .followOutput: followSessionOutput = true
        case .navigationMode:
            store.perform(
                hit.value == NavigationPresentation.tube.rawValue
                    ? .navigationTube : .navigationTree)
        case .tubeNewAgent: store.perform(.newAgent)
        case .taskSelect: store.selectTask(hit.value)
        case .taskList:
            store.activeTaskID = nil
            canvas.tubeInspection = nil
        case .taskOverview: inspectTraffic(.task(hit.value))
        case .taskTraceToggle:
            if !canvas.taskTraceCollapsed.insert(hit.value).inserted {
                canvas.taskTraceCollapsed.remove(hit.value)
            }
        case .taskTracePanel:
            let showTrace = hit.value == "trace"
            guard showTrace != canvas.taskTraceVisible else { break }
            canvas.taskTraceVisible = showTrace
            if showTrace, let graph = canvas.tubeGraphs[canvas.tubeMap.workspaceID],
               let selected = graph.traceSpanID(for: canvas.tubeMap.selectedMessage),
               let trace = graph.trace,
               let row = trace.entries.first(where: { $0.span.id == selected }) {
                var parent = row.parent
                while let index = parent {
                    canvas.taskTraceCollapsed.remove(trace.entries[index].span.id)
                    parent = trace.entries[index].parent
                }
                if let view = TaskTraceLayout.presentation(graph, state: canvas, now: Date()) {
                    let frame = tubeMapFrame()
                    canvas.taskTraceScroll = view.revealSelected(in: frame, scroll: canvas.taskTraceScroll)
                    canvas.taskTraceHorizontal = view.revealSelectedHorizontal(in: frame, horizontal: canvas.taskTraceHorizontal)
                }
            }
        case .tubeStation: inspectTraffic(.station(hit.value))
        case .tubeMessage: inspectTraffic(.message(hit.value))
        case .tubeRoute: inspectTraffic(.route(hit.value))
        case .tubeZoomIn, .tubeZoomOut, .tubeFit:
            let viewport = AgentTubeLayout.viewport(in: tubeMapFrame())
            if hit.action == .tubeFit {
                canvas.tubeMap.fit(in: viewport)
                break
            }
            canvas.tubeMap.automaticallyFits = false
            let old = canvas.tubeMap.zoom
            let zoom = min(1.8, max(0.35, old + (hit.action == .tubeZoomIn ? 0.15 : -0.15)))
            canvas.tubeMap.offsetX =
                (canvas.tubeMap.offsetX + viewport.width / 2) * zoom / old - viewport.width / 2
            canvas.tubeMap.offsetY =
                (canvas.tubeMap.offsetY + viewport.height / 2) * zoom / old - viewport.height / 2
            canvas.tubeMap.zoom = zoom
            canvas.tubeMap.clamp(in: viewport)
        case .tubeOpenResource:
            canvas.tubeInspection = nil
            store.selectedID = hit.value
        case .split, .splitDown: paneAction(hit.action == .splitDown ? .splitDown : .split)
        case .ungroupPane: ungroupPanes(hit.value)
        case .`new`: store.perform(.conversation)
        case .nav:
            let x = hit.rect.x + hit.rect.width / 2, y = hit.rect.y + hit.rect.height / 2
            let owner = canvas.panes.leaves.first {
                $0.content == .navigation && motion.current[$0.id]?.contains(x, y) == true
            }?.id
            if let view = QuickView(rawValue: hit.value) { applyNavigation(view, owner: owner) }
        default: break
        }
        synchronize()
        needsDisplay = true
    }
}
