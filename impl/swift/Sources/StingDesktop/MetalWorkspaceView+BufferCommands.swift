import AppKit
import StingProtocol
import StingRender

extension MetalWorkspaceView {
    func showBufferCommand() {
        let paneID = canvas.activePane
        let tabID = canvas.panes.leaves.first(where: { $0.id == paneID })?.activeTabID
        resetNavigationKeys()
        let bar = bufferCommandBar ?? BufferCommandBar()
        bufferCommandBar = bar
        addSubview(bar, positioned: .above, relativeTo: nil)
        layoutBufferCommandBar(bar)
        bar.cancel = { [weak self] in self?.dismissBufferCommand() }
        bar.submit = { [weak self, weak bar] input in
            guard let self else { return }
            guard self.canvas.panes.leaves.first(where: { $0.id == paneID })?.activeTabID == tabID
            else {
                bar?.showError("Buffer changed. Esc and try again.")
                return
            }
            guard let command = BufferCommand(input: input) else {
                bar?.showError("Use :q :q! :qa :qa! :w :wq :bd :bn :bp")
                return
            }
            self.dismissBufferCommand()
            self.executeBufferCommand(command, paneID: paneID)
        }
        bar.begin()
    }

    func layoutBufferCommandBar(_ bar: BufferCommandBar) {
        let inset = canvas.outerPadding
        bar.frame = NSRect(
            x: inset, y: max(0, bounds.height - WorkspaceStyle.footerHeight - inset),
            width: max(0, bounds.width - 2 * inset), height: WorkspaceStyle.footerHeight)
        bar.refreshAppearance()
    }

    func dismissBufferCommand() {
        bufferCommandBar?.isHidden = true
        bufferCommandBar?.submit = nil
        bufferCommandBar?.cancel = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func executeBufferCommand(_ command: BufferCommand, paneID: String) {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == paneID }) else { return }
        if command == .next || command == .previous {
            guard let active = pane.activeTabID,
                let index = pane.tabs.firstIndex(where: { $0.id == active }), !pane.tabs.isEmpty
            else { return }
            let step = command == .next ? 1 : -1
            let next = (index + step + pane.tabs.count) % pane.tabs.count
            changeTab(PaneControlTarget(paneID, pane.tabs[next].id))
            return
        }
        let targets: [PaneControlTarget]
        if command.all {
            targets = canvas.panes.leaves.flatMap { group in
                group.tabs.filter { $0.content == .resource }.map {
                    PaneControlTarget(group.id, $0.id)
                }
            }
        } else if let active = pane.activeTabID {
            targets = [PaneControlTarget(paneID, active)]
        } else {
            return
        }

        let textEditor = documentEditor.flatMap { editor in
            targets.contains { $0.paneID == editor.paneID } ? editor : nil
        }
        let byteEditor = hexEditor.flatMap { editor in
            targets.contains { $0.paneID == editor.paneID } ? editor : nil
        }
        guard textEditor?.isSaving != true, byteEditor?.isSaving != true else {
            store.announce("A save is in progress. Wait before closing this buffer.")
            return
        }
        let close: () -> Void = { [weak self] in self?.closeBuffers(targets, command: command) }
        if command.writes {
            if let textEditor {
                if command == .writeQuit {
                    textEditor.save(closeAfter: true) { close() }
                } else {
                    textEditor.save()
                }
            } else if byteEditor != nil {
                if command == .writeQuit { hexCloseCompletion = { close() } }
                saveHex()
            } else if command == .writeQuit {
                close()
            } else {
                store.announce("No editable buffer to write.")
            }
            return
        }
        // Preflight every target before changing any tab, so :qa is atomic on refusal.
        guard command.force || (textEditor?.isDirty != true && byteEditor?.isDirty != true) else {
            store.announce("Unsaved changes. Use :w to save or :\(command.rawValue)! to discard.")
            return
        }
        if targets.contains(where: { $0.paneID == sessionPaneID }),
            floating?.prepareToClose() == false
        {
            return
        }
        if command.force {
            textEditor?.discardAndClose()
            if byteEditor != nil { clearHex() }
        }
        close()
    }

    private func closeBuffers(_ targets: [PaneControlTarget], command: BufferCommand) {
        let before = canvas.panes.leaves.flatMap { $0.tabs.map(\.id) }
        for target in targets {
            guard let pane = canvas.panes.leaves.first(where: { $0.id == target.paneID }),
                pane.tabs.contains(where: { $0.id == target.itemID })
            else { continue }
            if pane.tabs.count == 1 { closePane(pane.id) } else { changeTab(target, close: true) }
        }
        // Closing a buffer does not delete its resource or stop its running job.
        store.selectedID =
            canvas.panes.leaves.first(where: { $0.id == canvas.activePane })?.resourceID
        if before != canvas.panes.leaves.flatMap({ $0.tabs.map(\.id) }) {
            store.repeatCommand.recordBufferClose(command)
        }
        lastPreviewedResourceID = store.selectedID
        canvas.normalMode = true
        rememberPaneLayout()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }
}
