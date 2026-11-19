import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    @discardableResult
    func bindSession(
        _ session: SessionSurface, in preferredPane: String? = nil, preservingTab: Bool = false
    ) -> String? {
        guard let pane = preferredPane
            ?? destinationPane(for: session.resourceID, preview: false) else { return nil }
        if !preservingTab, let current = canvas.panes.leaves.first(where: { $0.id == pane }),
            current.resourceID != session.resourceID,
            !preparePaneTransition(pane, onReady: { [weak self] in
                self?.showComposer(paneID: pane, preservingTab: preservingTab)
            }) { return nil }
        if canvas.tubeInspection?.paneID == pane { canvas.tubeInspection = nil }
        sessionSurface = session
        sessionPaneID = pane
        followSessionOutput = true
        let offset = canvas.paneScroll[pane] ?? 0
        canvas.panes = canvas.panes.updating(pane) {
            $0.saveScroll(offset)
            // A message or alternate resource view can own the selected tab.
            // Dock its input without replacing that explicit selection with the session root.
            if !preservingTab { $0.open(session.resourceID) }
        }
        canvas.paneScroll[pane] =
            canvas.panes.leaves.first(where: { $0.id == pane })?.activeTab?.scroll ?? 0
        lastPreviewedResourceID = store.selectedID
        lastResourcePaneID = pane
        canvas.activePane = pane
        return pane
    }

    func createComposerIfNeeded() {
        let escape: () -> Void = { [weak self] in
            guard let self else { return }
            self.lastEscape = ProcessInfo.processInfo.systemUptime
            self.canvas.normalMode = true
            self.window?.makeKeyAndOrderFront(nil)
            self.window?.makeFirstResponder(self)
        }
        if floating == nil {
            floating = try? FloatingComposer(store: store, onEscape: escape)
        } else {
            floating?.onEscape = escape
        }
        floating?.onFocus = { [weak self] in
            guard let self, self.floating?.isDocked == true, let pane = self.sessionPaneID,
                let session = self.sessionSurface
            else { return }
            self.canvas.activePane = pane
            if self.store.activeWindowRouteID == self.routingIdentity {
                let selected =
                    self.canvas.panes.leaves.first(where: { $0.id == pane })?.resourceID
                    ?? session.resourceID
                self.lastPreviewedResourceID = selected
                self.store.selectedID = selected
            }
            self.needsDisplay = true
        }
        floating?.mayPresentResults = { [weak self] in
            guard let self, self.store.activeWindowRouteID == self.routingIdentity else {
                return false
            }
            return self.floating?.isDocked != true || self.canvas.activePane == self.sessionPaneID
        }
        floating?.onSubmitted = { [weak self] id, _ in
            self?.pendingSession = id
            self?.needsDisplay = true
        }
        floating?.onDockChanged = { [weak self] in
            guard let self else { return }
            if self.floating?.isDocked != true {
                self.sessionPaneID = nil
                self.sessionSurface = nil
            }
            self.needsDisplay = true
        }
    }

    func showComposer(
        useSelection: Bool = true, askAI: Bool = false, initialText: String? = nil,
        paneID: String? = nil, preferredRoute: InputRoute? = nil, preservingTab: Bool = false
    ) {
        defer { needsDisplay = true }
        createComposerIfNeeded()
        canvas.normalMode = false
        let route: InputRoute? = preferredRoute ?? (askAI ? .model : nil)
        guard useSelection, let id = store.selectedID,
            SessionIdentity.root(for: id, snapshot: store.snapshot) != nil,
            let session = SessionSurface(
                submittedID: id, snapshot: store.snapshot, continuing: sessionSurface)
        else {
            let target = useSelection ? store.selectedID : nil
            guard floating?.prepareToChangeDestination(to: target) != false else { return }
            floating?.show(
                relativeTo: window, targetID: target,
                preferredRoute: route, initialText: initialText)
            return
        }

        guard floating?.prepareToChangeDestination(to: session.inputID) != false else { return }
        guard let pane = bindSession(session, in: paneID, preservingTab: preservingTab) else { return }
        guard let frame = canvas.panes.frames(in: workspaceRect())[pane] else { return }
        let input = SessionLayout(
            content: paneContent(frame), inputHeight: SessionLayout.inputHeight
        ).input
        floating?.resume(
            in: self,
            frame: NSRect(x: input.x, y: input.y, width: input.width, height: input.height),
            session: session, preferredRoute: route, initialText: initialText)
    }
    func insertOrChat(editingMessage: Bool = false) {
        documentOpenGeneration = UUID()
        documentOpenTask?.cancel()
        documentOpenTask = nil
        guard let id = store.selectedID else {
            showComposer()
            return
        }
        let location = CommandLocation.resolve(
            resourceID: id, index: WorkspaceIndex(store.snapshot),
            localFallback: store.workingDirectory)
        if location.isRemote && !editingMessage {
            showComposer(askAI: true)
            return
        }
        let selectionBeforeEditing = store.treeSelection
        let scrollBeforeEditing = canvas.treeScroll
        let treePaneBeforeEditing = canvas.panes.leaves.first(where: { $0.content == .tree })?.id
        if let documentEditor {
            if documentEditor.document.resourceID == id {
                floating?.hide()
                documentEditor.focus(in: self)
                return
            }
            guard documentEditor.prepareToClose(onReady: { [weak self] in self?.insertOrChat(editingMessage: editingMessage) })
            else { return }
            documentEditor.leave()
        }
        if let hexEditor {
            if hexEditor.document.resourceID == id {
                floating?.hide()
                window?.makeFirstResponder(self)
                return
            }
            guard prepareHexClose({ [weak self] in self?.insertOrChat(editingMessage: editingMessage) }) else { return }
            clearHex()
        }
        // Conversations and other non-documents can accept typing immediately.
        // Do not put an unrelated daemon round trip between the shortcut and focus.
        if let node = store.snapshot.node(id) {
            switch node.content {
            case .note, .textFile, .artifact: break
            case .message where editingMessage: break
            default:
                showComposer()
                return
            }
        }
        guard let paneID = ensureResourcePane() else { return }
        if canvas.panes.leaves.first(where: { $0.id == paneID })?.resourceID != id {
            canvas.panes = canvas.panes.opening(paneID, resource: id)
        }
        lastPreviewedResourceID = id
        let request = documentOpenGeneration,
            tabID = canvas.panes.leaves.first(where: { $0.id == paneID })?.activeTabID,
            openingView = canvas.panes.leaves.first(where: { $0.id == paneID })?.view,
            owner = window
        let store = store
        documentOpenTask = Task { [weak self, weak owner, store] in
            defer {
                if self?.documentOpenGeneration == request { self?.documentOpenTask = nil }
            }
            do {
                let opened = try await store.openDocument(id)
                try Task.checkCancellation()
                guard let self, documentOpenGeneration == request, window === owner,
                    store.selectedID == id,
                    documentEditor == nil, hexEditor == nil,
                    canvas.panes.leaves.contains(where: {
                        $0.id == paneID && $0.resourceID == id && $0.activeTabID == tabID
                            && $0.view == openingView
                    })
                else { return }
                guard let document = opened else {
                    if store.snapshot.node(id)?.filePath != nil {
                        loadHex(id, editing: true, pane: paneID)
                    } else {
                        showComposer()
                    }
                    return
                }
                guard document.resourceID == id else {
                    throw WorkspaceError.invalid("The editor response did not match this resource.")
                }
                floating?.hide()
                let editor = try DocumentEditor(document: document, paneID: paneID, store: store) {
                    [weak self] in
                    guard let self else { return }
                    self.documentEditor = nil
                    self.canvas.editing.removeValue(forKey: paneID)
                    self.store.restoreTreeSelection(selectionBeforeEditing)
                    self.canvas.treeScroll = scrollBeforeEditing
                    if let treePaneBeforeEditing,
                        self.canvas.panes.leaves.contains(where: { $0.id == treePaneBeforeEditing })
                    {
                        self.canvas.activePane = treePaneBeforeEditing
                    }
                    self.resetNavigationKeys()
                    self.lastEscape = -.infinity
                    self.canvas.normalMode = true
                    self.window?.makeFirstResponder(self)
                    self.needsDisplay = true
                }
                editor.enterNormalMode = { [weak self, weak editor] in
                    guard let self, let editor else { return }
                    self.canvas.activePane = editor.paneID
                    self.canvas.normalMode = true
                    self.window?.makeFirstResponder(self)
                    self.needsDisplay = true
                }
                documentEditor = editor
                canvas.activePane = paneID
                canvas.editing[paneID] = id
                canvas.normalMode = false
                addSubview(editor.host)
                makeFrame()
                window?.makeKeyAndOrderFront(nil)
                editor.focus(in: self)
                needsDisplay = true
            } catch is CancellationError {} catch {
                if !Task.isCancelled, self?.documentOpenGeneration == request {
                    store.error = error.localizedDescription
                }
            }
        }
    }
}
