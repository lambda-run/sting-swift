import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    func loadHex(_ id: String, editing: Bool, pane: String?) {
        if editing, let pane,
            let current = canvas.panes.leaves.first(where: { $0.id == pane && $0.resourceID == id })
        {
            binaryEditRequests[id] = BinaryEditRequest(
                pane: pane, view: current.view, tabID: current.activeTabID,
                generation: documentOpenGeneration, window: window)
        }
        guard binaryLoads[id] == nil else { return }
        canvas.binaryFailures.removeValue(forKey: id)
        let token = UUID(), store = store
        let task = Task { [weak self, store] in
            defer {
                if self?.binaryLoads[id]?.token == token {
                    self?.binaryLoads.removeValue(forKey: id)
                    self?.binaryEditRequests.removeValue(forKey: id)
                    self?.needsDisplay = true
                }
            }
            do {
                let document = try await store.openBinary(id)
                try Task.checkCancellation()
                guard let self, binaryLoads[id]?.token == token else { return }
                canvas.binary[id] = document
                store.previewFailures.removeValue(forKey: id)
                if let request = binaryEditRequests[id], store.selectedID == id,
                    request.generation == documentOpenGeneration, window === request.window,
                    documentEditor == nil, hexEditor == nil,
                    canvas.panes.leaves.contains(where: {
                        $0.id == request.pane && $0.resourceID == id && $0.view == request.view
                            && $0.activeTabID == request.tabID
                    })
                {
                    canvas.panes = canvas.panes.displaying(request.pane, as: .hex)
                    if document.isComplete {
                        floating?.hide()
                        hexEditor = HexEditor(document: document, paneID: request.pane)
                        canvas.hexSelections[id] = 0
                        canvas.hexBytes[id] = document.bytes
                        canvas.hexEditing[request.pane] = id
                        canvas.normalMode = false
                        canvas.activePane = request.pane
                        window?.makeKeyAndOrderFront(nil)
                        window?.makeFirstResponder(self)
                    } else {
                        store.announce(WorkspaceViewCopy.hexPreview)
                    }
                }
            } catch {
                guard !Task.isCancelled, let self, binaryLoads[id]?.token == token else { return }
                canvas.binaryFailures[id] =
                    error is CancellationError
                    ? "File access was cancelled. Try again when you’re ready."
                    : error.localizedDescription
            }
        }
        binaryLoads[id] = BinaryLoad(token: token, task: task)
    }

    func visibleHexHit(_ hit: HitRegion) -> Bool {
        let bounds = Rect(0, 0, self.bounds.width, self.bounds.height)
        return renderer.frame.hits.contains {
            guard $0.action == hit.action, $0.value == hit.value else { return false }
            let rect = $0.rect.clipped(to: bounds)
            return rect.width >= (hit.action == .hexSelect ? 18 : 24)
                && rect.height >= (hit.action == .hexSelect ? 16 : 24)
        }
    }
    func hexViewport(_ editor: HexEditor) -> Rect? {
        guard let frame = motion.current[editor.paneID] else { return nil }
        return UIHexEditor.content(
            in: sessionLayout(for: editor.paneID, in: frame).transcript, status: editor.status)
    }
    func scrollHexSelectionIntoView(_ editor: HexEditor) {
        guard let body = hexViewport(editor), body.height >= 34 else { return }
        let row = Double(editor.selection / HexRenderer.columns(width: body.width)) * 22
        let scroll = canvas.paneScroll[editor.paneID] ?? 0
        if row < scroll {
            canvas.paneScroll[editor.paneID] = row
        } else if row + 34 > scroll + body.height {
            canvas.paneScroll[editor.paneID] = max(0, ceil((row + 34 - body.height) / 22) * 22)
        }
    }
    func saveHex(submitted: Data? = nil) {
        guard let editor = hexEditor else { return }
        if editor.isSaving {
            editor.queuedBytes = editor.bytes
            return
        }
        let bytes = submitted ?? editor.bytes
        guard bytes != editor.document.bytes else {
            if let completion = hexCloseCompletion {
                hexCloseCompletion = nil
                clearHex()
                completion()
            }
            return
        }
        let source = editor.document
        editor.isSaving = true
        editor.error = nil
        editor.saved = false
        needsDisplay = true
        Task {
            do {
                let saved = try await store.saveBinary(source, data: bytes)
                guard hexEditor === editor else {
                    editor.isSaving = false
                    return
                }
                editor.isSaving = false
                guard saved.resourceID == source.resourceID, saved.path == source.path,
                    saved.bytes == bytes, saved.isComplete
                else {
                    throw WorkspaceError.invalid(
                        "The save response did not match these byte edits. Your edits remain open.")
                }
                editor.document = saved
                editor.saved = !editor.isDirty
                canvas.binary[saved.resourceID] = saved
                let queued = editor.queuedBytes
                editor.queuedBytes = nil
                if let queued, queued != saved.bytes {
                    saveHex(submitted: queued)
                    return
                }
                if editor.isDirty {
                    hexCloseCompletion = nil
                    store.announce(WorkspaceViewCopy.earlierByteEditsSaved)
                } else if let completion = hexCloseCompletion {
                    hexCloseCompletion = nil
                    clearHex()
                    completion()
                } else if store.toast == WorkspaceViewCopy.earlierByteEditsSaved {
                    store.toast = nil
                }
            } catch {
                editor.isSaving = false
                editor.queuedBytes = nil
                guard hexEditor === editor else { return }
                hexCloseCompletion = nil
                if !(error is CancellationError) {
                    editor.error = error.localizedDescription
                    scrollHexSelectionIntoView(editor)
                    store.recordNotice(
                        kind: .error, title: "Couldn’t save bytes",
                        detail: error.localizedDescription)
                }
            }
            needsDisplay = true
        }
    }
    func prepareHexClose(_ completion: @escaping () -> Void) -> Bool {
        defer { needsDisplay = true }
        guard let editor = hexEditor else { return true }
        if editor.isSaving {
            hexCloseCompletion = completion
            return false
        }
        guard editor.isDirty else {
            hexCloseCompletion = nil
            hexPrompt?.close()
            hexPrompt = nil
            return true
        }
        hexCloseCompletion = completion
        if let hexPrompt {
            hexPrompt.showWindow(nil)
            return false
        }
        do {
            hexPrompt = try NoticeWindow(
                title: WorkspaceViewCopy.saveByteEdits, message: WorkspaceViewCopy.unsavedChanges,
                choices: ByteEditChoice.allCases.map(\.title), destructiveIndex: 2
            ) { [weak self] choice in
                guard let self, self.hexEditor === editor else { return }
                self.hexPrompt = nil
                switch ByteEditChoice(rawValue: choice) {
                case .save: self.saveHex()
                case .discard:
                    let done = self.hexCloseCompletion
                    self.canvas.hexBytes.removeValue(forKey: editor.document.resourceID)
                    self.clearHex()
                    done?()
                case .keepEditing, nil: self.hexCloseCompletion = nil
                }
            }
            if let prompt = hexPrompt {
                prompt.didClose = { [weak self, weak prompt] in
                    guard let self, self.hexPrompt === prompt else { return }
                    self.hexPrompt = nil
                    self.hexCloseCompletion = nil
                }
                prompt.showWindow(nil)
            }
        } catch {
            hexCloseCompletion = nil
            store.error = error.localizedDescription
        }
        return false
    }
    func clearHex() {
        if store.toast == WorkspaceViewCopy.earlierByteEditsSaved { store.toast = nil }
        if let editor = hexEditor {
            canvas.hexSelections.removeValue(forKey: editor.document.resourceID)
            canvas.hexBytes.removeValue(forKey: editor.document.resourceID)
            canvas.hexEditing.removeValue(forKey: editor.paneID)
        }
        hexEditor = nil
        hexCloseCompletion = nil
        hexPrompt?.close()
        hexPrompt = nil
        hexHoveredControl = nil
        hexPressedControl = nil
        canvas.contentActionFocus = nil
        canvas.hexEditorChrome = [:]
        canvas.normalMode = true
        needsDisplay = true
    }
    func finishHex() {
        guard hexEditor != nil else { return }
        guard prepareHexClose({ [weak self] in self?.finishHex() }) else { return }
        clearHex()
    }
    func prepareToClose(onReady: @escaping () -> Void) -> Bool {
        if window?.isKeyWindow == true { canvas.setNavigationVisible(store.showSidebar) }
        if window?.isKeyWindow == true { canvas.setInspectorVisible(store.showInspector) }
        rememberPaneLayout()
        guard floating?.prepareToClose() != false else { return false }
        guard prepareHexClose(onReady) else { return false }
        return documentEditor?.prepareToClose(onReady: onReady) ?? true
    }
}
