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
            self?.pendingSession = (id, nil)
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
        let active = canvas.panes.leaves.first { $0.id == (paneID ?? canvas.activePane) }
        let isEmptyPane = active?.content == .resource && active?.resourceID == nil
            && paneID == nil && preferredRoute == nil && !askAI
        let selectedID = useSelection && !isEmptyPane ? store.selectedID : nil
        guard let id = selectedID,
            SessionIdentity.root(for: id, snapshot: store.snapshot, index: store.index) != nil,
            let session = SessionSurface(
                submittedID: id, index: store.index, continuing: sessionSurface)
        else {
            let target = selectedID
            guard floating?.prepareToChangeDestination(to: target) != false else { return }
            floating?.show(
                relativeTo: window, targetID: target,
                preferredRoute: route, initialText: initialText)
            return
        }

        guard floating?.prepareToChangeDestination(to: session.inputID) != false else { return }
        guard let pane = bindSession(session, in: paneID, preservingTab: preservingTab) else { return }
        guard let frame = canvas.paneFrames(in: workspaceRect())[pane] else { return }
        let input = SessionLayout(
            content: paneContent(frame), inputHeight: SessionLayout.inputHeight
        ).input
        floating?.resume(
            in: self,
            frame: NSRect(x: input.x, y: input.y, width: input.width, height: input.height),
            session: session, preferredRoute: route, initialText: initialText)
    }
    func insertOrChat(editingMessage: Bool = false, conversationFormat: ConversationSourceFormat? = nil,
        source: SourceEditTarget? = nil) {
        if let source {
            guard canvas.activePane == source.paneID, canvas.panes.leaves.contains(where: {
                $0.id == source.paneID && $0.activeTabID == source.tabID && $0.resourceID == source.resourceID
            }) else { return }
        }
        documentOpenGeneration = UUID()
        documentOpenTask?.cancel()
        documentOpenTask = nil
        guard let id = source?.resourceID ?? store.selectedID else {
            showComposer()
            return
        }
        let location = CommandLocation.resolve(
            resourceID: id, index: store.index,
            localFallback: store.workingDirectory)
        if location.isRemote, source != nil { store.announce("This source is read-only"); return }
        if location.isRemote && !editingMessage && conversationFormat == nil {
            showComposer(askAI: true)
            return
        }
        let selectionBeforeEditing = store.treeSelection
        let scrollBeforeEditing = canvas.treeScroll
        let treePaneBeforeEditing = treeNavigationPane.flatMap { $0.id == canvas.activePane ? $0.id : nil }
        if let documentEditor {
            if documentEditor.document.resourceID == id, documentEditor.conversationFormat == conversationFormat,
                source == nil || source?.paneID == documentEditor.paneID {
                floating?.hide()
                documentEditor.focus(in: self)
                return
            }
            guard documentEditor.prepareToClose(onReady: { [weak self] in self?.insertOrChat(editingMessage: editingMessage, conversationFormat: conversationFormat, source: source) })
            else { return }
            documentEditor.leave()
        }
        if let hexEditor {
            if hexEditor.document.resourceID == id {
                floating?.hide()
                window?.makeFirstResponder(self)
                return
            }
            guard prepareHexClose({ [weak self] in self?.insertOrChat(editingMessage: editingMessage, conversationFormat: conversationFormat, source: source) }) else { return }
            clearHex()
        }
        // Conversations and other non-documents can accept typing immediately.
        // Do not put an unrelated daemon round trip between the shortcut and focus.
        if let node = store.snapshot.node(id) {
            switch node.content {
            case _ where conversationFormat != nil: break
            case .note, .textFile, .artifact: break
            case .message where editingMessage: break
            default:
                showComposer()
                return
            }
        }
        guard let paneID = source?.paneID ?? ensureResourcePane() else { return }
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
                let opened: EditableDocument?
                if let conversationFormat, let root = store.index.node(id) {
                    let document = ConversationDocument.make(root: root, snapshot: store.snapshot, index: store.index)
                    opened = EditableDocument(resourceID: id, originalText: try conversationFormat.text(for: document),
                        path: nil, conversationJSON: conversationFormat == .json)
                } else { opened = try await store.openDocument(id) }
                try Task.checkCancellation()
                guard let self, documentOpenGeneration == request, window === owner,
                    (source == nil ? store.selectedID == id :
                        canvas.activePane == paneID && owner?.isKeyWindow == true && owner?.firstResponder === self),
                    documentEditor == nil, hexEditor == nil,
                    canvas.panes.leaves.contains(where: {
                        $0.id == paneID && $0.resourceID == id && $0.activeTabID == tabID
                            && $0.view == openingView
                    })
                else { return }
                guard let document = opened else {
                    if source != nil { store.announce("This source is read-only"); return }
                    if store.snapshot.node(id)?.filePath != nil {
                        loadHex(id, editing: true, pane: paneID)
                    } else {
                        showComposer()
                    }
                    return
                }
                guard document.resourceID == id else {
                    throw WorkspaceError.editorResponseMismatch
                }
                let sourceScroll = source.flatMap { _ in canvas.paneScroll[paneID] } ?? 0
                try installDocumentEditor(document, paneID: paneID, conversationFormat: conversationFormat,
                    sourceTabID: source?.tabID) { workspace in
                    if workspace.canvas.activePane == paneID, let treePaneBeforeEditing,
                        workspace.canvas.panes.leaves.contains(where: { $0.id == treePaneBeforeEditing })
                    {
                        workspace.store.restoreTreeSelection(selectionBeforeEditing)
                        workspace.canvas.treeScroll = scrollBeforeEditing
                        workspace.canvas.activePane = treePaneBeforeEditing
                    }
                }
                if let source, let editor = documentEditor {
                    editor.placeSelection(focus: source.focus, anchor: source.anchor, scrollOffset: sourceScroll)
                    textSelection.clear()
                    switch source.intent {
                    case .insert: break
                    case .normal: editor.beginNormalMode()
                    case .selectAll:
                        editor.selectAllText()
                        editor.beginNormalMode()
                    case .deleteLines(let count):
                        editor.beginNormalMode()
                        if editor.deleteLines(count) { store.repeatCommand.record(.deleteTextLine, count: count) }
                    }
                }
            } catch is CancellationError {} catch {
                if !Task.isCancelled, self?.documentOpenGeneration == request {
                    store.error = error.localizedDescription
                }
            }
        }
    }

    func installDocumentEditor(
        _ document: EditableDocument, paneID: String, conversationFormat: ConversationSourceFormat? = nil,
        sourceTabID: String? = nil,
        onClose: @escaping (MetalWorkspaceView) -> Void = { _ in }
    ) throws {
        let editor = try DocumentEditor(document: document, paneID: paneID, store: store, conversationFormat: conversationFormat) {
            [weak self] in
            guard let self else { return }
            if let sourceTabID, let editor = documentEditor, editor.document.resourceID == document.resourceID,
                canvas.panes.leaves.contains(where: {
                    $0.id == paneID && $0.resourceID == document.resourceID && $0.activeTabID == sourceTabID
                })
            {
                canvas.sourceLines[sourceTabID] = editor.sourcePosition.line
                let offset = editor.sourceScrollOffset
                canvas.paneScroll[paneID] = offset
                canvas.panes = canvas.panes.updating(paneID) { $0.saveScroll(offset) }
            }
            documentEditor = nil
            canvas.editing.removeValue(forKey: paneID)
            onClose(self)
            resetNavigationKeys()
            lastEscape = -.infinity
            canvas.normalMode = true
            window?.makeFirstResponder(self)
            needsDisplay = true
        }
        editor.openDefinition = { [weak self, weak editor] url, position in
            guard let self, let editor else { return }
            jumpToDefinition(url, position: position, from: editor)
        }
        configureDocumentFocus(editor)
        floating?.hide()
        documentEditor = editor
        canvas.activePane = paneID
        canvas.editing[paneID] = document.resourceID
        canvas.normalMode = false
        addSubview(editor.host)
        makeFrame()
        window?.makeKeyAndOrderFront(nil)
        editor.focus(in: self)
        needsDisplay = true
    }

    func keepEditedPreview(paneID: String, resourceID: String) {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == paneID }),
            let tab = pane.activeTab, tab.resourceID == resourceID, tab.isPreview else { return }
        canvas.panes = canvas.panes.updating(paneID) { $0.keepTab(tab.id) }
        needsDisplay = true
    }

    func configureDocumentFocus(_ editor: DocumentEditor) {
        editor.onJumpShortcut { [weak self, weak editor] event in
            guard let self, let editor, activeDocumentEditor === editor,
                event.modifierFlags.contains(.control), !event.modifierFlags.contains(.command) else { return false }
            let chord = WorkspaceKey.chord(for: event, key: WorkspaceKey.name(for: event))
            guard let id = store.commandRegistry.resolve(chord, scope: .source),
                let shortcut = NavigationShortcut(rawValue: id.rawValue),
                shortcut == .jumpBack || shortcut == .jumpForward else { return false }
            performNavigationShortcut(shortcut)
            return true
        }
        editor.didEdit = { [weak self, weak editor] in
            guard let editor else { return }
            self?.keepEditedPreview(paneID: editor.paneID, resourceID: editor.document.resourceID)
        }
        editor.enterNormalMode = { [weak self, weak editor] in
            guard let self, let editor else { return }
            resetNavigationKeys()
            canvas.activePane = editor.paneID
            canvas.normalMode = true
            window?.makeFirstResponder(self)
            needsDisplay = true
        }
        editor.onFocus = { [weak self, weak editor] in
            guard let self, let editor, documentEditor === editor else { return }
            canvas.activePane = editor.paneID
            canvas.normalMode = false
            lastResourcePaneID = editor.paneID
            if store.activeWindowRouteID == routingIdentity {
                let id = editor.document.resourceID
                lastPreviewedResourceID = id
                store.selectedID = id
            }
            needsDisplay = true
        }
    }
}
