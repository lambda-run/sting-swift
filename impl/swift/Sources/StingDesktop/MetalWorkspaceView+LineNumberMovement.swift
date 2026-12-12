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

struct SourceEditTarget {
    enum Intent { case insert, normal, selectAll, deleteLines(Int) }
    let intent: Intent
    let paneID: String
    let tabID: String
    let resourceID: String
    let focus: DocumentTextPosition
    let anchor: DocumentTextPosition?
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
            pane.content == .resource, canvas.tubeInspection?.paneID != pane.id,
            let node = store.index.node(pane.resourceID),
            (pane.view == .automatic ? ResourceViewKind.preferred(for: node) : pane.view) == .text
        else { return nil }
        return (pane, node.withFullPreviewText(canvas.fullPreviewText[node.id]))
    }
    func sourceEditTarget(_ intent: SourceEditTarget.Intent = .insert, selection: TextSelection? = nil) -> SourceEditTarget? {
        guard canvas.deleteTarget(for: .deleteTextLine, index: store.index) == .documentLines,
            let (pane, node) = sourceForLineMovement, let tab = pane.activeTabID else { return nil }
        let document = renderer.frame.textDocuments.first { $0.id.hasPrefix(pane.id + ":") }
        let current = selection ?? textSelection.selection
        var anchor: DocumentTextPosition?
        let focus: DocumentTextPosition
        if let current, current.documentID.hasPrefix(pane.id + ":"),
            renderer.frame.textDocuments.contains(where: { $0.id == current.documentID && $0.text == current.text }) {
            focus = DocumentTextPosition(text: current.text, utf16Offset: current.focus)
            if current.anchor != current.focus {
                anchor = DocumentTextPosition(text: current.text, utf16Offset: current.anchor)
            }
        } else if selection != nil {
            return nil
        } else if let line = canvas.sourceLines[tab] {
            focus = DocumentTextPosition(line: line)
        } else if let document, let first = document.lines.first {
            focus = DocumentTextPosition(text: document.text, utf16Offset: first.start)
        } else {
            focus = DocumentTextPosition(line: 0)
        }
        return SourceEditTarget(intent: intent, paneID: pane.id, tabID: tab, resourceID: node.id,
            focus: focus, anchor: anchor)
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
                if let row { jumpToRow(row) }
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
            if let row { self.jumpToRow(row) }
            self.needsDisplay = true
        }
    }
    func moveSourceLine(by delta: Int = 0, to target: Int? = nil, halfPages: Int = 0, center: Bool = false) -> Bool {
        if let editor = documentEditor, editor.paneID == canvas.activePane {
            if halfPages != 0 { editor.scrollSourceHalfPage(halfPages.signum(), count: abs(halfPages)) }
            else if center { editor.centerSourceCaret() }
            else { editor.moveLine(by: delta, to: target) }
            return true
        }
        guard let (pane, node) = sourceForLineMovement else { return false }
        guard let tab = pane.activeTabID,
            let frame = motion.current[pane.id] ?? targetFrames[pane.id]
        else { return true }
        let isAction = node.actionCall != nil || node.actionResult != nil
        let viewport = sessionLayout(for: pane.id, in: frame).transcript
        let csvSource = canvas.csvSourceTabs.contains(tab) || ResourceViewKind.preferred(for: node) == .csv
        guard let position = UISourcePreview.moveLine(
            in: isAction ? ActionPresentation.raw(node) : node.content.text,
            path: isAction ? "action.json" : node.filePath,
            viewport: csvSource ? CSVPreview.sourceContent(in: viewport) : viewport,
            truncated: !isAction && (node.textPreviewTruncated == true
                || (node.remoteFileSource != nil && node.output == "Remote file preview truncated.")),
            lineNumbers: canvas.editorLineNumbers, currentLine: canvas.sourceLines[tab],
            scroll: canvas.paneScroll[pane.id] ?? 0, by: delta, to: target, halfPages: halfPages, center: center)
        else { return true }
        textSelection.clear()
        canvas.sourceLines[tab] = position.line
        canvas.paneScroll[pane.id] = position.scroll
        canvas.panes = canvas.panes.updating(pane.id) { $0.saveScroll(position.scroll) }
        canvas.contentActionFocus = nil
        needsDisplay = true
        return true
    }
    override func resignFirstResponder() -> Bool {
        treeTypeahead.typing = TreeTypeahead()
        if lineNumberCapture.isActive { resetNavigationKeys() }
        return super.resignFirstResponder()
    }
}
