import OneShotUIAppKit
import StingAppKit
import AppKit
import MetalKit
import QuartzCore
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    func activateWindowRouting() {
        // Restoring focus from a menu panel must preserve the tree's multi-selection.
        if actionMenu.isPresenting, store.activeWindowRouteID == routingIdentity { return }
        resumePresentation()
        configureStoreCallbacks()
        lastPreviewedResourceID =
            canvas.panes.leaves.first(where: { $0.id == canvas.activePane })?.resourceID
        store.selectedID = lastPreviewedResourceID
        store.showSidebar = canvas.panes.leaves.contains {
            $0.tabs.contains { $0.content == .navigation }
        }
        store.showInspector = canvas.panes.leaves.contains {
            $0.tabs.contains { $0.content == .inspector }
        }
        needsDisplay = true
    }
    func configureStoreCallbacks() {
        store.activeWindowRouteID = routingIdentity
        if knownSessionIDs == nil, store.receivedFirstSnapshot {
            knownSessionIDs = Set(
                store.snapshot.nodes.filter { [.conversation, .agent].contains($0.content.kind) }.map(\.id))
        }
        store.onDebugReport = { [weak self] in self?.debugReport() ?? WorkspaceViewCopy.unavailable
        }
        store.onToggleFPS = { [weak self] in
            guard let self else { return }
            DesktopAppearance.shared.update { $0.showsWindowFPS = !$0.displaysFPS }
            self.diagnostics.resetStatistics()
            self.needsDisplay = true
        }
        store.onPaneAction = { [weak self] action in self?.paneAction(action) }
        store.onNavigationChanged = { [weak self] in
            guard let self else { return }
            let mode = self.store.settings.value.navigationPresentation
            let view: BuiltinWorkspaceView =
                mode == .tube ? .tasks : (mode == .openViews ? .openViews : .workspace)
            self.reopenView(view)
        }
        store.onTaskSelected = { [weak self] in
            guard let self else { return }
            self.canvas.tubeInspection = nil
            self.canvas.tubeMap.selectedMessage = nil
            self.canvas.tubeMap.selectedStation = nil
            self.canvas.taskTraceVisible = true
            self.canvas.taskTraceHorizontal = 0
            self.canvas.taskTraceScroll = 0
            self.canvas.taskTraceCollapsed = TaskTraceLayout.initiallyCollapsed(
                self.store.activeTaskID.flatMap { self.store.tubeGraphs[$0] })
            self.reopenView(.tasks)
            self.needsDisplay = true
        }
        store.onDictationText = { [weak self] text in
            guard let self else { return }
            self.showComposer(
                useSelection: NSApp.isActive && NSApp.keyWindow === self.window, initialText: text)
        }
        store.onShowComposer = { [weak self] in
            guard let self else { return }
            self.showComposer(useSelection: NSApp.keyWindow === self.window)
        }
        store.onNewConversation = { [weak self] in
            guard let self else { return }
            let parent =
                self.floating?.hasDestination == true
                ? self.floating?.conversationParentID
                : ConversationPlacement.parent(
                    selectedID: self.store.selectedID, snapshot: self.store.snapshot)
            self.store.createConversation(parentID: parent) { [weak self] in
                guard let self, self.floating?.clearSavedDraft() != false else { return }
                self.showComposer(preferredRoute: .model)
            }
        }
        store.onInsert = { [weak self] in self?.insertOrChat() }
        store.onSaveDocument = { [weak self] in
            if let editor = self?.documentEditor {
                editor.save()
            } else if self?.isEditingResource == true {
                self?.saveHex()
            }
        }
        store.onViewKind = { [weak self] kind in
            guard let self, let id = self.store.selectedID else { return }
            _ = self.presentResource(id, kind: kind)
        }
        store.onPresentResource = { [weak self] id, kind in
            self?.presentResource(id, kind: kind) ?? false
        }
        store.onArrangePanes = { [weak self] arrangement in
            guard let self, self.paneDrag == nil, self.tabDrag == nil, self.dividerDrag == nil,
                self.junctionDrag == nil, self.sessionInputDrag == nil
            else { return false }
            do {
                var next = self.canvas
                next.setNavigationVisible(self.store.showSidebar)
                next.setInspectorVisible(self.store.showInspector)
                try next.arrange(arrangement, chatPaneID: self.sessionPaneID)
                self.canvas = next
                self.store.showSidebar = next.panes.leaves.contains {
                    $0.tabs.contains { $0.content == .navigation }
                }
                self.store.showInspector = next.panes.leaves.contains {
                    $0.tabs.contains { $0.content == .inspector }
                }
                self.rememberPaneLayout()
                self.needsDisplay = true
                return true
            } catch { return false }
        }
        store.onViewIntent = { [weak self] intent in self?.store.setSlots(intent.columns) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        drawableReleaseTask?.cancel()
        drawableReleaseTask = nil
        renderer.drawableFrameScheduler?.reset()
        lineNumberFocusObservation = window.map { window in
            LineNumberFocusObservation(window: window) { [weak self] in
                self?.treeTypeahead.typing = TreeTypeahead()
                if self?.lineNumberCapture.isActive == true { self?.resetNavigationKeys() }
            }
        }
        if let window = window as? PointerScrollWindow {
            window.onScrollRoute = { [weak self] event, target in
                guard let self else { return }
                if self.lineNumberCapture.isActive { self.resetNavigationKeys() }
                self.recordScrollDebug(
                    "route target=\(target.map { String(describing:type(of:$0)) } ?? "none") deltaY=\(event.scrollingDeltaY) phase=\(event.phase.rawValue) momentum=\(event.momentumPhase.rawValue)"
                )
            }
        }
        documentOpenGeneration = UUID()
        documentWindowObservation = nil
        chartMotion.reset()
        if let window {
            documentWindowObservation = WindowCloseObservation(window) { [weak self] in
                self?.suspendPresentation()
            }
        }
        imagePreviews.observeWindow(window)
        if window != nil { documentPreviews.reopen() } else { documentPreviews.close() }
        if window != nil { chatContentActions.reopen() } else { chatContentActions.close() }
        window?.makeFirstResponder(self)
        if window != nil {
            resumePresentation()
            synchronize()
            needsDisplay = true
        } else {
            suspendPresentation()
        }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            scrollSaveTask?.cancel()
            scrollSaveTask = nil
            rememberPaneLayout()
        }
        if newWindow !== window {
            actionMenu.close()
            resourceSortPicker?.close()
            resourceSortPicker = nil
            tabsPicker?.close()
            tabsPicker = nil
            documentPreviews.close()
            fullTextPreviews.reset()
        }
        if newWindow == nil { suspendPresentation() }
        super.viewWillMove(toWindow: newWindow)
    }
    func suspendPresentation() {
        guard !presentationSuspended else { return }
        actionMenu.close()
        bufferCommandBar?.isHidden = true
        bufferCommandBar?.submit = nil
        bufferCommandBar?.cancel = nil
        presentationSuspended = true
        renderer.drawableFrameScheduler?.reset()
        cancelPendingWork()
        imagePreviews.close()
        markupPopover.close()
        documentPreviews.close()
        fullTextPreviews.reset()
        chatContentActions.close()
        chartMotion.reset()
    }

    func resumePresentation() {
        guard presentationSuspended else { return }
        presentationSuspended = false
        imagePreviews.observeWindow(window)
        documentPreviews.reopen()
        chatContentActions.reopen()
        needsDisplay = true
    }

    func updateDrawableVisibility() {
        guard let window else { return }
        if window.occlusionState.contains(.visible), !window.isMiniaturized {
            drawableReleaseTask?.cancel()
            drawableReleaseTask = nil
            needsDisplay = true
            return
        }
        guard drawableReleaseTask == nil else { return }
        // Menus, Space transitions and brief window overlaps should keep the pool warm.
        drawableReleaseTask = Task { [weak self, weak window] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self else { return }
            drawableReleaseTask = nil
            guard let window, self.window === window,
                window.isMiniaturized || !window.occlusionState.contains(.visible)
            else { return }
            releaseDrawablePool()
        }
    }

    private func releaseDrawablePool() {
        guard let previous = layer as? CAMetalLayer else { return }
        renderer.drawableFrameScheduler?.reset()
        renderer.discardBackdropCache()
        // MetalKit's releaseDrawables() only clears depth and multisample textures.
        // Replacing the layer drops the color pool while keeping the workspace and its editors.
        let replacement = CAMetalLayer()
        replacement.device = previous.device
        replacement.pixelFormat = previous.pixelFormat
        replacement.framebufferOnly = previous.framebufferOnly
        replacement.maximumDrawableCount = previous.maximumDrawableCount
        replacement.colorspace = previous.colorspace
        replacement.contentsScale = previous.contentsScale
        replacement.isOpaque = previous.isOpaque
        replacement.cornerRadius = previous.cornerRadius
        replacement.backgroundColor = previous.backgroundColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer = replacement
        CATransaction.commit()
    }

    func cancelPendingWork() {
        resetNavigationKeys()
        scrollSaveTask?.cancel()
        scrollSaveTask = nil
        diagnostics.cancel()
        clearDrop()
        clearPreparedNotebook()
        terminals.cancel()
        documentOpenGeneration = UUID()
        documentOpenTask?.cancel()
        documentOpenTask = nil
        for load in binaryLoads.values { load.task.cancel() }
        binaryLoads.removeAll()
        binaryEditRequests.removeAll()
    }

}
