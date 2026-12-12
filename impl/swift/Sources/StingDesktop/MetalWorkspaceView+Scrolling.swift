import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    override func magnify(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !imagePreviews.magnify(by: 1 + Double(event.magnification), at: point, in: renderer.frame) {
            super.magnify(with: event)
        }
    }
    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if imagePreviews.scroll(event, at: point, in: renderer.frame) { return }
        guard event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else { return }
        if lineNumberCapture.isActive { resetNavigationKeys() }
        deferScrollSave()
        if let target = canvas.messageRunTarget,
            let panel = renderer.frame.hits.last(where: { $0.action == .messageRunSurface })?.rect,
            panel.contains(point.x, point.y), let owner = PaneControlTarget.decode(target),
            let node = store.index.node(owner.itemID)
        {
            canvas.messageRunScroll = MessageRunDetails.scrollOffset(
                canvas.messageRunScroll - Double(event.scrollingDeltaY),
                summary: MessageRunSummary(node), panel: panel)
            requestScrollFrame()
            return
        }
        canvas.messageRunTarget = nil
        let eventStart = ProcessInfo.processInfo.systemUptime
        let hovered = canvas.panes.leaves.first {
            motion.current[$0.id]?.contains(point.x, point.y) == true
        }
        let before = hovered.flatMap { canvas.paneScroll[$0.id] } ?? 0
        let sequence = diagnostics.beginScroll()
        var route = "no-pane"
        defer {
            diagnostics.expectFrame(sequence)
            requestScrollFrame()
            let position =
                hovered.flatMap { pane in canvas.panes.leaves.firstIndex { $0.id == pane.id } }.map
            { $0 + 1 } ?? 0
            let after = hovered.flatMap { canvas.paneScroll[$0.id] } ?? 0
            recordScrollDebug(
                String(
                    format:
                        "wheel sequence=%d pane=%d route=%@ x=%.1f y=%.1f deltaY=%.2f before=%.2f after=%.2f cpu_ms=%.2f",
                    sequence, position, route, point.x, point.y, event.scrollingDeltaY, before,
                    after, (ProcessInfo.processInfo.systemUptime - eventStart) * 1000))
        }
        if let pane = hovered, let frame = motion.current[pane.id] {
            let base = WorkspaceStyle.content(
                frame, gap: canvas.paneGap, workspace: workspaceRect(),
                edgeInsets: canvas.surfaceInsets)
            let tabs = PaneTabsLayout(
                pane: pane, content: base, scroll: canvas.tabScroll[pane.id] ?? 0, index: store.index)
            if tabs.strip.width > 0, tabs.strip.contains(point.x, point.y) {
                route = "tabs"
                let delta =
                    tabs.vertical
                    ? event.scrollingDeltaY
                    : (abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
                        ? event.scrollingDeltaX : event.scrollingDeltaY)
                canvas.tabScroll[pane.id] = min(
                    tabs.maximumScroll, max(0, tabs.scroll - Double(delta)))
                return
            }
            if pane.content == .navigation {
                route = "navigation"
                let layout = WorkspaceNavigation.Layout(
                    in: tabs.content,
                    scroll: (canvas.navigatorScroll[pane.id] ?? 0) - Double(event.scrollingDeltaY))
                guard layout.body.contains(point.x, point.y) else { return }
                canvas.navigatorScroll[pane.id] = layout.list.scroll
                return
            }
            if pane.content == .tree, canvas.navigationMode(for: pane) == .openViews {
                route = "open-views"
                let body = OpenViewsLayout(in: paneContent(frame)).body
                guard body.contains(point.x, point.y) else { return }
                canvas.navigatorScroll[pane.id] =
                    canvas.openViewsProjection?.clampedScroll(
                        (canvas.navigatorScroll[pane.id] ?? 0) - Double(event.scrollingDeltaY),
                        in: body) ?? 0
                return
            }
        }
        let navigator = canvas.panes.leaves.first(where: {
            ($0.content == .tree || canvas.showsTree(in: $0, index: store.index))
                && motion.current[$0.id]?.contains(point.x, point.y) == true
        })
        let tree =
            navigator.flatMap { pane in
                motion.current[pane.id].map { treeViewport(for: pane, in: $0) }
            } ?? treeFrame()
        if let navigator, tree.contains(point.x, point.y) {
            route = "tree"
            if navigator.content == .tree, canvas.navigationMode(for: navigator) == .tube {
                if store.activeTaskID == nil {
                    let maximum = max(
                        0,
                        Double(TaskFlowLayout.scopes(snapshot: store.snapshot, graphs: store.tubeGraphs).count) * 82
                            - max(0, tree.height - 60))
                    canvas.tasksScroll = min(
                        maximum, max(0, canvas.tasksScroll - Double(event.scrollingDeltaY)))
                    return
                }
                guard let pane = motion.current[navigator.id] else { return }
                let body = TaskFlowLayout.bodyRect(paneContent(pane))
                guard body.contains(point.x, point.y) else { return }
                if canvas.taskTraceVisible {
                    guard let graph = canvas.tubeGraphs[canvas.tubeMap.workspaceID],
                          let trace = TaskTraceLayout.presentation(graph, state: canvas, now: Date())
                    else { return }
                    let sideways = event.modifierFlags.contains(.shift)
                    let layout = trace.layout(
                        in: body,
                        scroll: canvas.taskTraceScroll - (sideways ? 0 : Double(event.scrollingDeltaY)),
                        horizontal: canvas.taskTraceHorizontal - Double(event.scrollingDeltaX)
                            - (sideways ? Double(event.scrollingDeltaY) : 0))
                    canvas.taskTraceScroll = layout.scroll
                    canvas.taskTraceHorizontal = layout.horizontal
                    return
                }
                canvas.tubeMap.automaticallyFits = false
                let sideways = event.modifierFlags.contains(.shift)
                canvas.tubeMap.offsetX -=
                    Double(event.scrollingDeltaX) + (sideways ? Double(event.scrollingDeltaY) : 0)
                if !sideways { canvas.tubeMap.offsetY -= Double(event.scrollingDeltaY) }
                canvas.tubeMap.clamp(in: AgentTubeLayout.viewport(in: tubeMapFrame()))
                return
            }
            let body = ResourceListLayout(in: tree).body
            guard body.contains(point.x, point.y) else { return }
            let offset =
                TreeRowsLayout(
                    projection: treeProjection(for: navigator), index: store.index, selectedID: canvas.selectedID,
                    in: body, scroll: canvas.treeScroll(in: navigator) - Double(event.scrollingDeltaY),
                    numbered: canvas.workspaceLineNumbers != .off
                ).scroll
            canvas.setTreeScroll(offset, in: navigator)
        } else if let pane = motion.current.first(where: { $0.value.contains(point.x, point.y) }) {
            route = "chrome"
            // Pane chrome and gutters are not part of the scrollable content.
            guard paneContent(pane.value).contains(point.x, point.y) else { return }
            let proposed = max(
                0, (canvas.paneScroll[pane.key] ?? 0) - Double(event.scrollingDeltaY))
            if let geometry = inspectorGeometry(pane.key) {
                route = "inspector"
                guard geometry.body.contains(point.x, point.y) else { return }
                canvas.paneScroll[pane.key] = geometry.clampedScroll(proposed)
            } else if let inspection = canvas.tubeInspection, inspection.paneID == pane.key {
                route = "activity"
                let graph = canvas.tubeGraphs[inspection.workspaceID] ?? AgentTubeGraph()
                canvas.paneScroll[pane.key] = AgentTubeInspector.scrollOffset(
                    proposed, inspection: inspection, graph: graph, index: store.index,
                    snapshot: store.snapshot, in: paneContent(pane.value))
            } else if let table = activeCSV(in: pane.key, at: point), scrollCSV(table, with: event) {
                route = "csv"
                return
            } else if let group = canvas.panes.leaves.first(where: { $0.id == pane.key }),
                let notebook = canvas.notebook(for: group)
            {
                route = "notebook"
                let viewport = sessionLayout(for: pane.key, in: pane.value).transcript
                guard viewport.contains(point.x, point.y) else { return }
                let before = notebook.scrollOffset(canvas.paneScroll[pane.key] ?? group.activeTab?.scroll ?? 0, in: viewport)
                let offset =
                    canvas.scrollNotebook(
                        in: pane.key, viewport: viewport, by: -Double(event.scrollingDeltaY)) ?? 0
                if pane.key == sessionPaneID {
                    followSessionOutput =
                        offset >= notebook.scrollOffset(.greatestFiniteMagnitude, in: viewport) - 1
                }
                meetingDidScroll(in: pane.key, notebook: notebook, viewport: viewport, from: before, to: offset)
            } else {
                route = "resource"
                canvas.paneScroll[pane.key] = proposed
            }
            let offset = canvas.paneScroll[pane.key] ?? 0
            canvas.panes = canvas.panes.updating(pane.key) { $0.saveScroll(offset) }
        }
    }
    private func requestScrollFrame() {
        if let scheduler = renderer.drawableFrameScheduler {
            scheduler.requestFrame()
        } else {
            needsDisplay = true
        }
    }

    private func deferScrollSave() {
        // Reset the quiet period without cancelling and allocating a task on
        // every trackpad or momentum event.
        scrollSaveDeadline = ContinuousClock.now + .milliseconds(250)
        guard scrollSaveTask == nil else { return }
        scrollSaveTask = Task { [weak self] in
            while let deadline = self?.scrollSaveDeadline {
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard let self, !Task.isCancelled else { return }
                guard scrollSaveDeadline <= ContinuousClock.now else { continue }
                scrollSaveTask = nil
                rememberPaneLayout()
                return
            }
        }
    }

    private func scrollCSV(_ table: WorkspaceCSVTable, with event: NSEvent) -> Bool {
        let sideways = event.modifierFlags.contains(.shift)
        let dx = Double(event.scrollingDeltaX), dy = Double(event.scrollingDeltaY)
        let scale = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
        let x = canvas.csvHorizontalScroll[table.tab] ?? 0
        let y = (table.inline ? canvas.csvInlineScroll[table.tab] : canvas.paneScroll[table.paneID]) ?? 0
        let next = table.viewport.scrolled(x: x, y: y,
            dx: -(sideways && dx == 0 ? dy : dx) * scale, dy: sideways ? 0 : -dy * scale)
        // An inline table at its vertical boundary hands the wheel back to the transcript.
        if table.inline && !sideways && dx == 0 && next.y == y { return false }
        setCSVScroll(table, x: next.x, y: next.y)
        return true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if imagePreviews.dragPan(to: point) { return }
        if let resize = csvResize {
            canvas.csvResizeGuide = (resize.tab, resize.drag.guide(at: point.x))
            needsDisplay = true
            return
        }
        if csvDragTab != nil {
            dragCSVSelection(to: point)
            return
        }
        if let hit = audioSeekHit {
            performHit(hit, point: point)
            return
        }
        handlePointer = point
        if let drag = sessionInputDrag, let frame = motion.current[drag.paneID] {
            let layout = sessionLayout(for: drag.paneID, in: frame)
            sessionInputHeights[drag.paneID] = layout.resizedInputHeight(
                draggingTo: point.y, grabOffset: drag.grabOffset,
                minimumInputHeight: floating?.preferredDockHeight ?? SessionLayout.inputHeight)
            needsDisplay = true
            return
        }
        if let junction = junctionDrag {
            if junction.handle.sidebar {
                DesktopAppearance.shared.update(persist: false) {
                    $0.sidebarWidth = min(
                        Appearance.sidebarWidthRange.upperBound,
                        max(
                            Appearance.sidebarWidthRange.lowerBound,
                            junction.startWidth + (point.x - junction.startX)
                                * (canvas.sidebarPlacement == .left ? 1 : -1)))
                }
            }
            let width = DesktopAppearance.shared.value.sidebarWidth
            let workspace = workspaceRect(sidebarWidth: width)
            canvas.panes = junction.drag.tree(atX: point.x, y: point.y, in: workspace)
            needsDisplay = true
            return
        }
        if resizingSidebar {
            DesktopAppearance.shared.update(persist: false) {
                $0.sidebarWidth = min(
                    Appearance.sidebarWidthRange.upperBound,
                    max(
                        Appearance.sidebarWidthRange.lowerBound,
                        canvas.sidebarPlacement == .left
                            ? point.x - sidebarGrabOffset
                            : bounds.width - point.x + sidebarGrabOffset))
            }
            needsDisplay = true
            return
        }
        if let divider = dividerDrag {
            canvas.panes = canvas.panes.resizing(
                path: divider.path, fraction: divider.fraction(atX: point.x, y: point.y))
            needsDisplay = true
            return
        }
        if let drag = tabDrag {
            guard
                hypot(point.x - drag.point.x, point.y - drag.point.y)
                    >= WorkspaceViewMetrics.dragThreshold
            else { return }
            tabDrag = nil
            WorkspaceTabDrag.current?.finish()
            let transfer = WorkspaceTabDrag(source: self, tab: drag.target)
            WorkspaceTabDrag.current = transfer
            let item = NSPasteboardItem()
            item.setString(transfer.token, forType: .stingTab)
            let dragging = NSDraggingItem(pasteboardWriter: item)
            let title =
                canvas.panes.leaves.flatMap(\.tabs).first(where: { $0.id == drag.target.itemID })?
                .title(in: store.index) ?? "View"
            let preview = ContextDrop.dragPreview(title: title)
            dragging.setDraggingFrame(
                NSRect(
                    x: point.x - 12, y: point.y - 12, width: preview.size.width,
                    height: preview.size.height), contents: preview)
            let session = beginDraggingSession(with: [dragging], event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = false
            return
        }
        if let drag = paneDrag {
            if hypot(point.x - drag.point.x, point.y - drag.point.y)
                >= WorkspaceViewMetrics.dragThreshold
            {
                paneDropTarget =
                    canvas.panes.leaves.first {
                        $0.id != drag.id
                            && motion.current[$0.id]?.contains(point.x, point.y) == true
                    }?.id
                if let target = paneDropTarget, let frame = motion.current[target] {
                    paneDropPosition = PaneDropPosition.at(x: point.x, y: point.y, in: frame)
                }
                needsDisplay = true
            }
            return
        }
        if selectingText {
            if let pendingTextAction {
                guard hypot(point.x - pendingTextAction.origin.x, point.y - pendingTextAction.origin.y)
                    >= WorkspaceViewMetrics.dragThreshold else { return }
                self.pendingTextAction = nil
            }
            textSelection.drag(to: point, in: renderer.frame)
            needsDisplay = true
            return
        }
        guard let origin = resourceDrag,
            hypot(point.x - origin.point.x, point.y - origin.point.y)
                >= WorkspaceViewMetrics.dragThreshold,
            let node = store.snapshot.node(origin.id)
        else { return }
        resourceDrag = nil
        pendingSelection = nil
        let selection = store.selectedIDs.contains(node.id) ? store.selectedIDs : [node.id]
        let ids = treeProjection().rows.map(\.id).filter { id in
            selection.contains(id)
                && !store.index.ancestors(of: id).contains(where: { selection.contains($0.id) })
        }
        let item = NSPasteboardItem()
        item.setString(node.id, forType: .stingResource)
        if let data = try? JSONEncoder().encode(ids) {
            item.setData(data, forType: .stingResources)
        }
        item.setString(node.title, forType: .string)
        let localPaths = ids.compactMap { id -> String? in
            guard let resource = store.index.node(id), LocalFileDrop.isLocal(resource, in: store.index),
                let path = resource.filePath, path.hasPrefix("/")
            else { return nil }
            return path
        }
        if localPaths.count == ids.count, let path = localPaths.first {
            item.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
        }
        let dragging = NSDraggingItem(pasteboardWriter: item)
        let preview = ContextDrop.dragPreview(
            title: ids.count > 1 ? WorkspaceViewCopy.resources(ids.count) : node.title)
        dragging.setDraggingFrame(
            NSRect(
                x: point.x - 16, y: point.y - 16, width: preview.size.width,
                height: preview.size.height), contents: preview)
        var items = [dragging]
        if localPaths.count == ids.count {
            for path in localPaths.dropFirst() {
                let file = NSPasteboardItem()
                file.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
                let extra = NSDraggingItem(pasteboardWriter: file)
                extra.setDraggingFrame(NSRect(x: point.x, y: point.y, width: 1, height: 1), contents: nil)
                items.append(extra)
            }
        }
        beginDraggingSession(with: items, event: event, source: self)
    }
    override func mouseUp(with event: NSEvent) {
        let previewPoint = convert(event.locationInWindow, from: nil)
        if imagePreviews.endPan(at: previewPoint, in: renderer.frame, click: {
            performHit($0, point: previewPoint)
        }) { return }
        if let pending = pendingTextAction {
            pendingTextAction = nil
            selectingText = false
            textSelection.end()
            let point = convert(event.locationInWindow, from: nil)
            if let hit = renderer.frame.hit(x: point.x, y: point.y),
                hit.action == pending.hit.action, hit.value == pending.hit.value {
                performHit(hit, point: point)
            }
            needsDisplay = true
            return
        }
        if csvResize != nil {
            finishCSVResize(at: convert(event.locationInWindow, from: nil).x)
            return
        }
        if let csvDragTab {
            dragCSVSelection(to: convert(event.locationInWindow, from: nil))
            canvas.csvSelections[csvDragTab]?.isAdjusting = false
            self.csvDragTab = nil
            needsDisplay = true
            return
        }
        hexPressedControl = nil
        audioSeekHit = nil
        tabDrag = nil
        tabDropTarget = nil
        sessionInputDrag = nil
        if let drag = paneDrag, let target = paneDropTarget {
            canvas.panes = canvas.panes.docking(drag.id, beside: target, at: paneDropPosition)
        }
        paneDrag = nil
        paneDropTarget = nil
        paneDropPosition = .center
        if resizingSidebar {
            resizingSidebar = false
            DesktopAppearance.shared.save()
        }
        if junctionDrag?.handle.sidebar == true { DesktopAppearance.shared.save() }
        junctionDrag = nil
        dividerDrag = nil
        rememberPaneLayout()
        handlePointer = convert(event.locationInWindow, from: nil)
        hoveredPaneHandle = PaneHandles.target(
            x: handlePointer.x, y: handlePointer.y, workspace: workspaceRect(),
            sidebar: canvas.sidebar, dividers: paneDividers(), headers: renderer.frame.hits,
            paneGap: canvas.paneGap, sidebarPlacement: canvas.sidebarPlacement)
        if let drag = resourceDrag, drag.toggleOnClick,
            let hit = renderer.frame.hit(x: previewPoint.x, y: previewPoint.y),
            hit.action == .select, hit.value == drag.id {
            performHit(HitRegion(hit.rect, .expand, drag.id))
        } else if let pendingSelection {
            previewPolicy.navigate(to: pendingSelection)
            store.selectedID = pendingSelection
            previewTreeSelection()
        }
        pendingSelection = nil
        resourceDrag = nil
        if selectingText,
            let selection = textSelection.selection, let target = sourceEditTarget(.normal, selection: selection) {
            canvas.sourceLines[target.tabID] = target.focus.line
            insertOrChat(source: target)
        }
        selectingText = false
        textSelection.end()
        needsDisplay = true
    }
}
