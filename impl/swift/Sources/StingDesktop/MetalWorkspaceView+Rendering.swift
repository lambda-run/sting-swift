import OneShotUIAppKit
import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    func makeFrame() {
        guard !presentationSuspended else { return }
        let scrollFrameStart = ProcessInfo.processInfo.systemUptime
        defer {
            if let sequence = diagnostics.takePendingFrame() {
                recordScrollDebug(
                    String(
                        format: "frame sequence=%d cpu_ms=%.2f", sequence,
                        (ProcessInfo.processInfo.systemUptime - scrollFrameStart) * 1000))
            }
        }
        synchronize()
        let inlineCSVs = canvas.panes.leaves.flatMap { pane in
            canvas.notebook(for: pane)?.csvAttachments.values.map { ($0, ResourceViewKind.csv) } ?? []
        }
        for (node, view) in inlineCSVs where node.content.kind == .artifact { loadResourceIfNeeded(node.id, view: view) }
        fullTextPreviews.update(
            canvas.panes.leaves.compactMap { pane in
                guard pane.content == .resource, canvas.editing[pane.id] == nil,
                    let node = store.index.node(pane.resourceID) else { return nil }
                return (node, pane.view)
            } + inlineCSVs, store: store
        ) { [weak self] in self?.needsDisplay = true }
        canvas.previewSyntax = fullTextPreviews.syntax
        canvas.fullPreviewText = fullTextPreviews.text
        canvas.previewLoading.formUnion(fullTextPreviews.loading)
        for pane in canvas.panes.leaves where pane.content == .resource {
            if let id = pane.resourceID { loadResourceIfNeeded(id, view: pane.view) }
        }
        // Every visible resource pane owns a preview, including restored panes
        // that are not the global resource selection. Failures await explicit retry.
        for pane in canvas.panes.leaves where pane.content == .resource {
            guard let id = pane.resourceID, let node = store.index.node(id),
                node.remoteFileSource == nil,
                (pane.view == .automatic ? ResourceViewKind.preferred(for: node) : pane.view)
                    == .hex,
                canvas.binary[id] == nil, canvas.binaryFailures[id] == nil,
                binaryLoads[id] == nil
            else { continue }
            loadHex(id, editing: false, pane: nil)
        }
        let rect = workspaceRect()
        let targets = canvas.paneFrames(in: rect)
        let now = ProcessInfo.processInfo.systemUptime
        if targets != targetFrames {
            window?.invalidateCursorRects(for: self)
            targetFrames = targets
            motion.retarget(
                targets, time: now,
                reducedMotion: inLiveResize || resizingSidebar || dividerDrag != nil
                    || junctionDrag != nil
                    || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        let animating = motion.update(time: now)
        if canvas.navigationPresentation == .tube, canvas.tubeMap.automaticallyFits,
            !canvas.tubeMap.positions.isEmpty
        {
            canvas.tubeMap.fit(in: AgentTubeLayout.viewport(in: tubeMapFrame()))
        }
        updateNotebookScroll()
        canvas.animationTime = now
        canvas.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        updateChrome(at: now)
        let previousProjection = projectionKey
        let projection = globalTreeProjection()
        updateTreeMotion(projection, changed: previousProjection != projectionKey, at: now)
        refreshScopedProjections()
        updateOpenViews(at: now)
        updateInspectors()
        canvas.preparedDocuments = documentPreviews.prepared
        canvas.defersDocumentPreparation = true
        let previousCSVDividers = renderer.frame.csvViewports?.flatMap(\.columnDividers)
        renderer.frame = layoutEngine.draw(
            snapshot: store.snapshot, state: canvas, width: bounds.width, height: bounds.height,
            frames: motion.current, index: store.index, projection: projection,
            scopedProjections: scopedProjections)
        if previousCSVDividers != renderer.frame.csvViewports?.flatMap(\.columnDividers) {
            window?.invalidateCursorRects(for: self)
        }
        if canvas.messageRunTarget != nil,
            !renderer.frame.hits.contains(where: { $0.action == .messageRunSurface }) {
            canvas.messageRunTarget = nil
        }
        resizeVisibleTerminals(renderer.frame.terminalViewports ?? [])
        documentPreviews.update(&renderer.frame, in: self)
        chartMotion.apply(
            to: &renderer.frame, at: now, reduceMotion: canvas.reduceMotion,
            active: window?.isVisible == true && window?.occlusionState.contains(.visible) == true)
        let editorContent = documentEditor.flatMap { editor -> Rect? in
            guard !canvas.paneIsZoomed || canvas.zoomedPaneID == editor.paneID else { return nil }
            return motion.current[editor.paneID].map(paneContent)
        }
        if let editorContent { documentEditor?.drawHeader(in: editorContent, into: &renderer.frame) }
        decorateFrame(in: rect)
        layoutNativeOverlays(editorContent: editorContent)
        chatContentActions.update(
            &renderer.frame, in: self, at: now, reduceMotion: canvas.reduceMotion,
            focused: canvas.contentActionFocus, focusViewport: motion.current[canvas.activePane],
            retainedAudioSource: canvas.meetingPlayback.isEmpty ? nil : chatContentActions.audioPosition?.source)
        imagePreviews.update(
            &renderer.frame, in: self, at: now, reduceMotion: canvas.reduceMotion,
            focused: canvas.contentActionFocus,
            focusViewport: motion.current[canvas.activePane], prepare: renderer.prepareImage)
        renderer.retainPreparedImages(in: renderer.frame)
        let loading = LoadingIndicatorPainter.apply(
            to: &renderer.frame, at: now, reduceMotion: canvas.reduceMotion)
        if canvas.contentActionFocus != nil, contentRecoveryAction() == nil {
            canvas.contentActionFocus = nil
        }
        accessibilityHits.update(view: self, hits: renderer.frame.hits) { [weak self] hit in
            self?.performHit(hit)
        }
        scheduleNextFrame(
            if: animating || treeMotion.isAnimating || openViewsMotion.isAnimating
                || chromeMotion.isAnimating || chartMotion.isAnimating || imagePreviews.isAnimating
                || chatContentActions.isAnimating, loading: loading)
    }
    private func updateChrome(at time: Double) {
        chromeMotion.beginFrame(at: time, reducedMotion: canvas.reduceMotion)
        let ids = Set(canvas.panes.leaves.map(\.id))
        tabRevealKeys = tabRevealKeys.filter { ids.contains($0.key) }
        canvas.tabSelectionPositions = canvas.tabSelectionPositions.filter { ids.contains($0.key) }
        let oldNavPositions = canvas.navigationSelectionPositions
        canvas.navigationSelectionPositions = [:]
        let navIDs = Set(canvas.panes.leaves.filter { $0.content == .navigation }.map(\.id))
        navigationRevealKeys = navigationRevealKeys.filter { navIDs.contains($0.key) }
        for pane in canvas.panes.leaves {
            guard let frame = motion.current[pane.id] else { continue }
            let base = WorkspaceStyle.content(
                frame, gap: canvas.paneGap, workspace: workspaceRect(),
                edgeInsets: canvas.surfaceInsets)
            let layout = PaneTabsLayout(
                pane: pane, content: base, scroll: canvas.tabScroll[pane.id], index: store.index)
            let key = TabRevealKey(
                ids: pane.tabs.map(\.id), active: pane.activeTabID, vertical: layout.vertical,
                extent: layout.extent,
                length: layout.vertical ? layout.viewport.height : layout.viewport.width)
            let previous = tabRevealKeys[pane.id]
            var scroll = layout.scroll
            if let active = pane.tabs.firstIndex(where: { $0.id == pane.activeTabID }) {
                if previous != key { scroll = layout.revealing(active) }
                let target = Double(active) * layout.extent
                let old = canvas.tabSelectionPositions[pane.id] ?? target
                let snap =
                    previous?.vertical != key.vertical || previous?.extent != key.extent
                    || abs(old - target) > key.length || inLiveResize
                canvas.tabSelectionPositions[pane.id] = chromeMotion.value(
                    target, for: "tab." + pane.id, style: .gentle, snap: snap)
            }
            canvas.tabScroll[pane.id] = scroll
            tabRevealKeys[pane.id] = key
            if pane.content == .navigation {
                let navigation = WorkspaceNavigation.Layout(
                    in: layout.content, scroll: canvas.navigatorScroll[pane.id] ?? 0)
                let key = NavigationRevealKey(
                    value: canvas.quickView, height: navigation.list.viewport.height)
                let previous = navigationRevealKeys[pane.id]
                canvas.navigatorScroll[pane.id] =
                    previous != key
                    ? navigation.list.revealing(WorkspaceNavigation.index(of: canvas.quickView))
                    : navigation.list.scroll
                let target = Double(WorkspaceNavigation.index(of: canvas.quickView)) * 38
                canvas.navigationSelectionPositions[pane.id] = chromeMotion.value(
                    target, for: "nav." + pane.id, style: .gentle,
                    snap: previous?.height != key.height
                        || abs((oldNavPositions[pane.id] ?? target) - target) > key.height)
                navigationRevealKeys[pane.id] = key
            }
        }
        canvas.hexEditorChrome = [:]
        if let editor = hexEditor {
            let owner = PaneControlTarget(editor.paneID, editor.document.resourceID)
            let focused = canvas.contentActionFocus.flatMap { value -> HitAction? in
                if value == UIHexEditor.controlValue(.editorSave, owner: owner) {
                    return .editorSave
                }
                if value == UIHexEditor.controlValue(.editorDone, owner: owner) {
                    return .editorDone
                }
                return nil
            }
            var presentation = UIHexEditorState(
                status: editor.status, dirty: editor.isDirty, closing: hexCloseCompletion != nil,
                focused: focused)
            presentation.success = chromeMotion.value(
                editor.status == .saved ? 1 : 0, for: "hex." + owner.encoded + ".saved",
                style: .gentle)
            for action in [HitAction.editorSave, .editorDone] {
                presentation.presses[action] = chromeMotion.value(
                    hexPressedControl == action ? 1 : 0, for: "hex." + action.rawValue + ".press",
                    style: .press)
                presentation.hovers[action] = chromeMotion.value(
                    hexHoveredControl == action ? 1 : 0, for: "hex." + action.rawValue + ".hover",
                    style: .gentle)
            }
            canvas.hexEditorChrome[editor.paneID] = presentation
        }
        chromeMotion.endFrame()
    }
    var openViewsPanes: [Pane] {
        canvas.panes.leaves.filter {
            $0.content == .tree && canvas.navigationMode(for: $0) == .openViews
        }
    }
    private func updateOpenViews(at time: Double) {
        let panes = openViewsPanes, ids = Set(panes.map(\.id))
        for id in Array(openViewsInputs.keys) where !ids.contains(id) {
            openViewsInputs.removeValue(forKey: id)?.remove()
        }
        canvas.nativeOpenViewsSearch = []
        guard !panes.isEmpty else {
            canvas.openViewsRowPositions = openViewsMotion.positions(for: [:], at: time)
            canvas.openViewsSearchFocused = nil
            return
        }
        let key = OpenViewsProjection.Key(state: canvas, revision: store.structureRevision)
        let changed = openViewsKey != key
        if changed {
            canvas.openViewsProjection = OpenViewsProjection(state: canvas, index: store.index)
            openViewsKey = key
        }
        guard let projection = canvas.openViewsProjection else { return }
        if !projection.tabs.contains(where: { $0.id == canvas.openViewsCursor }) {
            let current = panes.first(where: { $0.id == canvas.activePane }).flatMap { pane in
                pane.activeTabID.map { PaneControlTarget(pane.id, $0).encoded }
            }
            canvas.openViewsCursor =
                SearchQuery(canvas.openViewsQuery).isEmpty
                ? current.flatMap { id in projection.tabs.first(where: { $0.id == id })?.id }
                    ?? projection.tabs.first?.id : projection.tabs.first?.id
        }
        var candidates = openViewsMotion.movingIDs
        if changed { candidates.formUnion(openViewsMotion.trackedIDs) }
        canvas.openViewsSearchFocused = nil
        for pane in panes {
            guard let frame = motion.current[pane.id] else { continue }
            let geometry = OpenViewsLayout(in: paneContent(frame))
            let scroll = projection.clampedScroll(
                canvas.navigatorScroll[pane.id] ?? 0, in: geometry.body)
            canvas.navigatorScroll[pane.id] = scroll
            for i in projection.visibleIndices(scroll: scroll, height: geometry.body.height) {
                candidates.insert(projection.entries[i].id)
            }
            let input: NativeTextInput
            if let existing = openViewsInputs[pane.id] {
                input = existing
            } else {
                input = NativeTextInput(
                    in: self, id: "openViews." + pane.id, label: "Find open views", placeholder: "Find an open view…")
                input.field.setAccessibilityHelp(
                    "Type to filter open views. Use Up and Down to choose a view, then Return to open it."
                )
                input.changed = { [weak self, weak input] in
                    guard let self, let input else { return }
                    self.canvas.activePane = pane.id
                    self.canvas.openViewsQuery = input.text
                    self.canvas.openViewsCursor = nil
                    self.canvas.navigatorScroll[pane.id] = 0
                    self.resetNavigationKeys()
                    self.needsDisplay = true
                }
                input.focusChanged = { [weak self] focused in
                    if focused { self?.canvas.activePane = pane.id }
                    self?.needsDisplay = true
                }
                input.command = { [weak self] selector in
                    self?.openViewsCommand(selector, paneID: pane.id) ?? false
                }
                openViewsInputs[pane.id] = input
            }
            input.synchronize(canvas.openViewsQuery)
            let editor = UIControls.searchEditor(
                in: geometry.search, hasQuery: !canvas.openViewsQuery.isEmpty)
            let hidden = geometry.search.height < 30 || editor.width < 20
            input.place(editor, font: 13, ink: DesktopAppearance.shared.value.theme.resolve(.text), hidden: hidden)
            if !hidden { canvas.nativeOpenViewsSearch.insert(pane.id) }
            if input.focused { canvas.openViewsSearchFocused = pane.id }
        }
        let targets = Dictionary(
            candidates.compactMap { id -> (String, Double)? in
                projection.byID[id].map { (id, projection.entries[$0].y) }
            }, uniquingKeysWith: { first, _ in first })
        canvas.openViewsRowPositions = openViewsMotion.positions(
            for: targets, at: time, reducedMotion: canvas.reduceMotion,
            snap: openViewsMotionQuery != canvas.openViewsQuery)
        openViewsMotionQuery = canvas.openViewsQuery
    }
    private func openViewsCommand(_ selector: Selector, paneID: String) -> Bool {
        canvas.activePane = paneID
        switch selector {
        case #selector(NSResponder.moveDown(_:)): moveOpenView(1, paneID: paneID)
        case #selector(NSResponder.moveUp(_:)): moveOpenView(-1, paneID: paneID)
        case #selector(NSResponder.insertNewline(_:)): activateOpenView()
        case #selector(NSResponder.cancelOperation(_:)):
            if canvas.openViewsQuery.isEmpty {
                window?.makeFirstResponder(self)
            } else {
                clearOpenViews(paneID)
            }
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            window?.makeFirstResponder(self)
        default: return false
        }
        needsDisplay = true
        return true
    }
    func clearOpenViews(_ paneID: String) {
        guard openViewsPanes.contains(where: { $0.id == paneID }) else { return }
        canvas.activePane = paneID
        canvas.openViewsQuery = ""
        canvas.openViewsCursor = nil
        canvas.navigatorScroll[paneID] = 0
        openViewsInputs[paneID]?.synchronize("")
        openViewsInputs[paneID]?.focus()
        needsDisplay = true
    }
    func focusOpenViewsSearch(_ paneID: String) {
        guard openViewsPanes.contains(where: { $0.id == paneID }) else { return }
        canvas.activePane = paneID
        if let input = openViewsInputs[paneID], !input.field.isHidden {
            input.focus()
        } else {
            store.prompt(
                title: "Find open view", initial: canvas.openViewsQuery, fieldLabel: "Search",
                allowsEmpty: true
            ) { [weak self] text in
                guard let self, self.openViewsPanes.contains(where: { $0.id == paneID }) else {
                    return
                }
                self.canvas.openViewsQuery = text
                self.canvas.openViewsCursor = nil
                self.canvas.navigatorScroll[paneID] = 0
                self.needsDisplay = true
            }
        }
    }
    func moveOpenView(_ delta: Int, paneID: String) {
        resetNavigationKeys()
        guard let projection = canvas.openViewsProjection else { return }
        canvas.openViewsCursor = projection.moved(from: canvas.openViewsCursor, by: delta)
        if let id = canvas.openViewsCursor, let frame = motion.current[paneID] {
            let body = OpenViewsLayout(in: paneContent(frame)).body
            canvas.navigatorScroll[paneID] = projection.revealing(
                id, scroll: canvas.navigatorScroll[paneID] ?? 0, in: body)
        }
        needsDisplay = true
    }
    func activateOpenView() {
        resetNavigationKeys()
        guard let id = canvas.openViewsCursor,
            canvas.openViewsProjection?.tabs.contains(where: { $0.id == id }) == true,
            let target = PaneControlTarget.decode(id)
        else { return }
        window?.makeFirstResponder(self)
        changeTab(target)
    }

    private func updateTreeMotion(_ projection: TreeProjection, changed: Bool, at time: Double) {
        let navigators = canvas.panes.leaves.filter {
            $0.content == .tree && canvas.navigationMode(for: $0) == .tree
        }
        let viewports = navigators.compactMap {
            motion.current[$0.id].map { ResourceListLayout(in: paneContent($0)).body }
        }
        let activeViewport = navigators.first(where: { $0.id == canvas.activePane }).flatMap {
            motion.current[$0.id]
        }.map { ResourceListLayout(in: paneContent($0)).body }
        if let viewport = activeViewport ?? viewports.first {
            canvas.treeScroll =
                TreeRowsLayout(
                    projection: projection, index: store.index, selectedID: canvas.selectedID,
                    in: viewport, scroll: canvas.treeScroll, numbered: canvas.workspaceLineNumbers != .off
                ).scroll
        }
        var ids = treeMotion.movingIDs
        if changed { ids.formUnion(treeMotion.trackedIDs) }
        for viewport in viewports {
            let layout = TreeRowsLayout(
                projection: projection, index: store.index, selectedID: canvas.selectedID,
                in: viewport, scroll: canvas.treeScroll, numbered: canvas.workspaceLineNumbers != .off)
            for i in layout.visibleRange { ids.insert(projection.rows[i].id) }
        }
        let layout = TreeRowsLayout(
            projection: projection, index: store.index, selectedID: canvas.selectedID,
            in: activeViewport ?? viewports.first ?? Rect(0, 0, 0, 0), scroll: canvas.treeScroll, numbered: canvas.workspaceLineNumbers != .off)
        let targets = Dictionary(
            ids.compactMap { id -> (String, Double)? in
                projection.rowIndices[id].map { (id, layout.offset($0)) }
            }, uniquingKeysWith: { first, _ in first })
        let filter =
            canvas.query + "|" + canvas.quickView.rawValue + "|" + (canvas.selectedID ?? "") + "|"
            + String(layout.extraHeight)
        canvas.treeRowPositions = treeMotion.positions(
            for: viewports.isEmpty ? [:] : targets, at: time,
            reducedMotion: canvas.reduceMotion, snap: treeMotionFilter != filter)
        treeMotionFilter = filter
    }
    private func updateInspectors() {
        let panes = canvas.panes.leaves.filter { $0.content == .inspector }
        let ids = Set(panes.map(\.id))
        canvas.inspectorContents = canvas.inspectorContents.filter { ids.contains($0.key) }
        for pane in panes {
            guard let node = store.index.node(store.selectedID), let frame = motion.current[pane.id]
            else {
                canvas.inspectorContents.removeValue(forKey: pane.id)
                canvas.paneScroll[pane.id] = 0
                continue
            }
            let rect = paneContent(frame)
            let key = ResourceInspectorContent.Key(
                node: node, index: store.index, width: rect.width)
            if canvas.inspectorContents[pane.id]?.key != key {
                if canvas.inspectorContents[pane.id]?.key.resourceID != node.id {
                    canvas.paneScroll[pane.id] = 0
                }
                canvas.inspectorContents[pane.id] = ResourceInspectorContent(key: key)
            }
            if let content = canvas.inspectorContents[pane.id] {
                let geometry = ResourceInspectorLayout(in: rect, contentHeight: content.height)
                canvas.paneScroll[pane.id] = geometry.clampedScroll(canvas.paneScroll[pane.id] ?? 0)
            }
        }
    }
    func inspectorGeometry(_ id: String) -> ResourceInspectorLayout? {
        guard canvas.panes.leaves.contains(where: { $0.id == id && $0.content == .inspector }),
            let content = canvas.inspectorContents[id], let frame = motion.current[id]
        else { return nil }
        return ResourceInspectorLayout(in: paneContent(frame), contentHeight: content.height)
    }

    private func updateNotebookScroll() {
        let playback = chatContentActions.audioPosition
        canvas.meetingPlayback.removeAll(keepingCapacity: true)
        canvas.meetingCapture = store.meetingCapture
        for pane in canvas.panes.leaves {
            guard let frame = motion.current[pane.id] else { continue }
            let viewport = sessionLayout(for: pane.id, in: frame).transcript
            let notebook = canvas.notebook(for: pane)
            let meetingPlayback = playback.map { $0.source == notebook?.meetingRecording?.path } == true
            canvas.scrollNotebook(
                in: pane.id, viewport: viewport,
                followOutput: !meetingPlayback && pane.id == sessionPaneID && followSessionOutput)
            if meetingPlayback, let playback, let notebook {
                updateMeetingPlayback(in: pane.id, notebook: notebook, viewport: viewport, position: playback)
            }
        }
        if !meetingFollows.isEmpty {
            meetingFollows = meetingFollows.filter { canvas.notebooks[$0.key]?.meetingRecording?.path == $0.value.source }
        }
    }

    private func decorateFrame(in rect: Rect) {
        textSelection.decorate(&renderer.frame)
        if let (_, layout) = dockedSessionLayout() {
            layout.drawDividerHandle(
                active: hoveringSessionDivider || sessionInputDrag != nil,
                into: &renderer.frame)
            layout.drawFollowOutput(isFollowing: followSessionOutput, into: &renderer.frame)
        }
        if let paneID = openDropPaneID ?? tabDropTarget?.paneID,
            let frame = motion.current[paneID]
        {
            let position = openDropPaneID == nil ? tabDropPosition : .center
            let surface = WorkspaceStyle.surface(
                position.preview(in: frame), gap: canvas.paneGap, workspace: rect,
                edgeInsets: canvas.surfaceInsets)
            renderer.frame.commands.append(.roundedStroke(surface, 6, 2, .accent))
        }
        if let target = paneDropTarget, let frame = motion.current[target] {
            let preview = paneDropPosition.preview(in: frame)
            let surface = WorkspaceStyle.surface(
                preview, gap: canvas.paneGap, workspace: rect, edgeInsets: canvas.surfaceInsets)
            renderer.frame.commands.append(
                .roundedStroke(
                    surface, canvas.roundedPanes ? WorkspaceStyle.paneRadius : 0, 2, .accent))
        }
        if let handle = activePaneHandle(in: rect) {
            PaneHandles.draw(
                handle, x: handlePointer.x, y: handlePointer.y, workspace: rect,
                dividers: paneDividers(), headers: renderer.frame.hits, into: &renderer.frame,
                paneGap: canvas.paneGap, sidebarPlacement: canvas.sidebarPlacement)
        }
        if let target = dropTarget {
            renderer.frame.commands.append(.roundedStroke(target.rect.inset(1), 6, 2, .accent))
            if let label = dropLabel, target.rect.width > 42, rect.width > 58, rect.height > 34 {
                let labelWidth = min(360, target.rect.width - 24, rect.width - 16)
                let labelRect = Rect(
                    min(max(rect.x + 8, target.rect.x + 12), rect.x + rect.width - labelWidth - 8),
                    min(target.rect.y + target.rect.height + 3, rect.y + rect.height - 30),
                    labelWidth, 26)
                renderer.frame.commands.append(.rounded(labelRect, 6, .raised))
                renderer.frame.text(
                    label, labelRect.x + 9, labelRect.y + 5, labelRect.width - 18, size: 11, ink: .text)
            }
        }
        window?.invalidateCursorRects(for: self)
        if let toast = store.toast {
            ToastPresentation.draw(
                toast, outerPadding: canvas.outerPadding, rounded: canvas.roundedPanes,
                glass: canvas.glass, into: &renderer.frame)
        }
    }

    private func activePaneHandle(in workspace: Rect) -> PaneHandle? {
        if let drag = junctionDrag {
            let current = PaneJunction.all(
                in: workspace, sidebar: canvas.sidebar, dividers: paneDividers(),
                sidebarPlacement: canvas.sidebarPlacement
            )
            .first { $0.paths == drag.handle.paths && $0.sidebar == drag.handle.sidebar }
            return .junction(current ?? drag.handle)
        }
        if resizingSidebar { return .sidebar }
        if let dividerDrag { return .divider(dividerDrag.path) }
        if let paneDrag { return .header(paneDrag.id) }
        guard hoveredPaneHandle != nil else { return nil }
        // Hover geometry must follow the layout, not the position cached before a drag.
        return PaneHandles.target(
            x: handlePointer.x, y: handlePointer.y, workspace: workspace,
            sidebar: canvas.sidebar, dividers: paneDividers(), headers: renderer.frame.hits,
            paneGap: canvas.paneGap, sidebarPlacement: canvas.sidebarPlacement)
    }

    private func layoutNativeOverlays(editorContent: Rect?) {
        if let editor = documentEditor {
            editor.host.isHidden = editorContent == nil
            if let content = editorContent {
                editor.showNormalCaret(window?.firstResponder === self && canvas.activePane == editor.paneID)
                editor.layout(
                    NSRect(x: content.x, y: content.y, width: content.width, height: content.height))
            }
        }
        if let pane = sessionPaneID {
            floating?.setDockHidden(canvas.paneIsZoomed && canvas.zoomedPaneID != pane)
            if let frame = motion.current[pane], canvas.inputHeights[pane] != nil {
                let input = sessionLayout(for: pane, in: frame).input
                floating?.layoutDock(
                    NSRect(x: input.x, y: input.y, width: input.width, height: input.height))
            }
        }
        if let bar = bufferCommandBar, !bar.isHidden {
            layoutBufferCommandBar(bar)
            addSubview(bar, positioned: .above, relativeTo: nil)
        }
    }

    private func scheduleNextFrame(if animating: Bool, loading: Bool = false) {
        let attentionIsVisible =
            canvas.attentionPulsing && !canvas.reduceMotion
            && window?.occlusionState.contains(.visible) == true
        let contentLoading =
            loading && !canvas.reduceMotion && window?.occlusionState.contains(.visible) == true
        let graph = canvas.tubeGraphs[canvas.tubeMap.workspaceID]
        let flowVisible = canvas.selectedTaskID != nil && window?.occlusionState.contains(.visible) == true
            && canvas.panes.leaves.contains { $0.content == .tree && canvas.navigationMode(for: $0) == .tube }
        let traceClock = flowVisible && canvas.taskTraceVisible && graph?.trace?.isLive == true
        let trafficVisible = flowVisible && !canvas.taskTraceVisible && !canvas.reduceMotion
            && graph.map { canvas.tubeMap.animates($0, now: ProcessInfo.processInfo.systemUptime) } == true
        let fastFrame = animating || attentionIsVisible || trafficVisible || contentLoading
        if fastFrame {
            renderer.drawableFrameScheduler?.requestFrame()
            return
        }
        guard traceClock, !traceFrameScheduled else { return }
        traceFrameScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.traceFrameScheduled = false
            if !self.presentationSuspended { self.needsDisplay = true }
        }
    }

    func treeProjection(for pane: Pane? = nil) -> TreeProjection {
        if let pane = pane ?? treeNavigationPane,
            let rootID = ResourceTreeScope.root(for: pane, index: store.index)
        {
            refreshScopedProjections()
            if let projection = scopedProjections[rootID] { return projection }
        }
        return globalTreeProjection()
    }
    private func refreshScopedProjections() {
        let roots = Set(canvas.panes.leaves.compactMap {
            ResourceTreeScope.root(for: $0, index: store.index)
        })
        let key = TreeProjectionKey(revision: store.snapshot.revision, state: canvas)
        if scopedProjectionKey != key {
            scopedProjections.removeAll(keepingCapacity: true)
            scopedProjectionKey = key
        } else {
            for root in scopedProjections.keys where !roots.contains(root) {
                scopedProjections.removeValue(forKey: root)
            }
        }
        for root in roots where scopedProjections[root] == nil {
            scopedProjections[root] = layoutEngine.projection(
                snapshot: store.snapshot, state: canvas, index: store.index, rootID: root)
        }
    }
    private func globalTreeProjection() -> TreeProjection {
        let revision =
            canvas.query.isEmpty && canvas.quickView != .running && canvas.sortColumn == nil
            ? store.structureRevision : store.snapshot.revision
        let key = TreeProjectionKey(revision: revision, state: canvas)
        if projectionKey != key {
            cachedProjection = layoutEngine.projection(snapshot: store.snapshot, state: canvas, index: store.index)
            projectionKey = key
        }
        return cachedProjection
    }
}
