import AppKit
import StingProtocol
import StingRender

/// Cancels a capture as soon as its window loses focus, even if focus returns before the timeout.
final class LineNumberFocusObservation {
    private let token: NSObjectProtocol
    init(window: NSWindow, cancel: @escaping @MainActor @Sendable () -> Void) {
        token = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
            object: window, queue: .main) { _ in Task { @MainActor in cancel() } }
    }
    deinit { NotificationCenter.default.removeObserver(token) }
}

extension MetalWorkspaceView {
    var capturesLineNumbers: Bool {
        guard store.settings.value.experimentalLineNumberMovement, canvas.normalMode,
            !presentationSuspended, canvas.messageRunTarget == nil, !rowJump.isActive,
            let pane = canvas.panes.leaves.first(where: { $0.id == canvas.activePane })
        else { return false }
        if documentEditor?.paneID == pane.id { return canvas.editorLineNumbers != .off }
        if canvas.notebook(for: pane) != nil { return canvas.transcriptLineNumbers != .off }
        if canvas.showsTree(in: pane, index: store.index) { return canvas.workspaceLineNumbers != .off }
        return sourceForLineMovement != nil && canvas.editorLineNumbers != .off
    }
    private var sourceForLineMovement: (Pane, ResourceNode)? {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == canvas.activePane }),
            pane.content == .resource, let node = store.index.node(pane.resourceID),
            (pane.view == .automatic ? ResourceViewKind.preferred(for: node) : pane.view) == .text
        else { return nil }
        return (pane, node.withFullPreviewText(canvas.fullPreviewText[node.id]))
    }
    func cancelLineNumberCapture() {
        lineNumberJumpTask?.cancel()
        lineNumberJumpTask = nil
        lineNumberCapture.cancel()
    }
    /// Called before other key routes so a pending number never survives a focus/command change.
    func handleLineNumberCapture(_ event: NSEvent) -> Bool {
        lineNumberJumpTask?.cancel()
        lineNumberJumpTask = nil
        let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        let key = WorkspaceKey.name(for: event)
        if lineNumberCapture.isActive, plain, key == "escape" {
            resetNavigationKeys()
            return true
        }
        if lineNumberCapture.isActive, capturesLineNumbers, plain {
            if key == "return" {
                let row = lineNumberCapture.take(at: ProcessInfo.processInfo.systemUptime, immediately: true)
                resetNavigationKeys()
                if let row { jumpToCapturedLine(row) }
                return true
            }
            if key == "backspace" {
                normalKeys.removeCountDigit()
                scheduleLineNumberJump()
                return true
            }
        }
        if lineNumberCapture.isActive, event.modifierFlags.contains(.command) || !capturesLineNumbers {
            normalKeys.reset()
            canvas.pendingKeys = ""
        }
        lineNumberCapture.cancel()
        return false
    }
    func scheduleLineNumberJump() {
        guard capturesLineNumbers, normalKeys.sequence.isEmpty, !normalKeys.digits.isEmpty else {
            lineNumberCapture.cancel()
            canvas.pendingKeys = normalKeys.pending
            return
        }
        lineNumberCapture.arm(normalKeys.digits, at: ProcessInfo.processInfo.systemUptime)
        canvas.pendingKeys = "Line " + normalKeys.digits
        let paneID = canvas.activePane
        let pane = canvas.panes.leaves.first { $0.id == paneID }
        let tabID = pane?.activeTabID, resourceID = pane?.resourceID
        lineNumberJumpTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(LineNumberCapture.delay)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            guard self.capturesLineNumbers, self.window?.isKeyWindow == true,
                self.window?.firstResponder === self, self.canvas.activePane == paneID,
                self.canvas.panes.leaves.first(where: { $0.id == paneID })?.activeTabID == tabID,
                self.canvas.panes.leaves.first(where: { $0.id == paneID })?.resourceID == resourceID
            else { self.resetNavigationKeys(); return }
            let row = self.lineNumberCapture.take(at: ProcessInfo.processInfo.systemUptime)
            self.resetNavigationKeys()
            if let row { self.jumpToCapturedLine(row) }
            self.needsDisplay = true
        }
    }
    private func jumpToCapturedLine(_ row: Int) {
        if let editor = documentEditor, editor.paneID == canvas.activePane {
            editor.goToLine(row)
        } else if let (pane, node) = sourceForLineMovement,
            let frame = motion.current[pane.id] ?? targetFrames[pane.id] {
            let content = paneContent(frame)
            let source = node.actionCall == nil && node.actionResult == nil
                ? node.content.text : ActionPresentation.raw(node)
            let header = content.height >= 88 && content.width >= 120
                ? (node.textPreviewTruncated == true ? 60.0 : 40.0) : 0
            let layout = SourcePreviewLayout(source, path: node.filePath, width: content.width, numbered: true)
            let offset = layout.scrollOffset(forLine: row, height: max(0, content.height - header))
            canvas.paneScroll[pane.id] = offset
            canvas.panes = canvas.panes.updating(pane.id) { $0.saveScroll(offset) }
        } else { jumpToRow(row) }
        needsDisplay = true
    }
    override func resignFirstResponder() -> Bool {
        if lineNumberCapture.isActive { resetNavigationKeys() }
        return super.resignFirstResponder()
    }
}
