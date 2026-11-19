import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    func activateWindowRouting() {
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
            self.canvas.taskTraceScroll = 0
            self.canvas.taskTraceExpanded = []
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
            self.store.createConversation(parentID: parent)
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
        lineNumberFocusObservation = window.map { window in
            LineNumberFocusObservation(window: window) { [weak self] in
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
        bufferCommandBar?.isHidden = true
        bufferCommandBar?.submit = nil
        bufferCommandBar?.cancel = nil
        presentationSuspended = true
        cancelPendingWork()
        imagePreviews.close()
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
