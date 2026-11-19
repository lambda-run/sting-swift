import StingAppKit
import AppKit
import StingProtocol
import StingRender

private func isDocumentSaveShortcut(_ event: NSEvent) -> Bool {
    event.modifierFlags.intersection([.command, .control, .option]) == .command
        && event.charactersIgnoringModifiers?.lowercased() == "s"
}

@MainActor private final class EditingTextView: NSTextView {
    private let editingHistory = UndoManager()
    override var undoManager: UndoManager? { editingHistory }
    var escape: (() -> Void)?
    var save: (() -> Void)?
    var workspaceDropView: (() -> MetalWorkspaceView?)?

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if let workspace = fileDropDestination(sender) { return workspace.draggingEntered(sender) }
        return super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if let workspace = fileDropDestination(sender) { return workspace.draggingUpdated(sender) }
        return super.draggingUpdated(sender)
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if let sender, let workspace = fileDropDestination(sender) {
            workspace.draggingExited(sender)
        } else {
            workspaceDropView?()?.clearDrop()
            super.draggingExited(sender)
        }
    }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let workspace = fileDropDestination(sender) {
            return workspace.draggingUpdated(sender) == .copy
        }
        return super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let workspace = fileDropDestination(sender) {
            return workspace.performDragOperation(sender)
        }
        return super.performDragOperation(sender)
    }
    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        if let sender, let workspace = fileDropDestination(sender) {
            workspace.concludeDragOperation(sender)
        } else {
            super.concludeDragOperation(sender)
        }
    }
    private func fileDropDestination(_ sender: any NSDraggingInfo) -> MetalWorkspaceView? {
        guard ContextDrop.isExternalFileDrag(sender.draggingPasteboard) else { return nil }
        return workspaceDropView?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            escape?()
            return
        }
        super.keyDown(with: event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isDocumentSaveShortcut(event) {
            save?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
@MainActor private final class DocumentEditorHost: NSView { override var isFlipped: Bool { true } }

/// Native text/undo remain owned by AppKit. The shared toolbar owns status and
/// actions; one captured save is in flight, with close intent checked at return.
@MainActor final class DocumentEditor: NSObject, NSTextViewDelegate {
    private(set) var document: EditableDocument
    var paneID: String
    let host: NSView = DocumentEditorHost()
    let scroll = NSScrollView()
    let toolbar: SurfaceCanvas
    private let text = EditingTextView()
    private var lineNumberRuler: EditorLineNumberRuler?
    private var syntaxTask: Task<Void, Never>?
    private var syntax: SourceEditorSyntax?
    private var syntaxViewport: (bounds: NSRect, width: CGFloat, theme: ColorTheme)?
    private var stylingSyntax = false
    private let store: WorkspaceStore
    var closed: () -> Void
    var enterNormalMode: (() -> Void)?
    private var confirmation: NoticeWindow?
    private var operation: Task<Void, Never>?
    private var generation = UUID()
    private var closeCompletion: (() -> Void)?
    private var lastError: String?
    private var saved = false
    private var saveCompletions: [() -> Void] = []
    private var queuedText: String?
    private var isClosed = false
    private var focusedAction: HitAction?
    private var motion = ControlMotion()
    private var nextFrame = false
    var isDirty: Bool { text.string != document.originalText }
    var isSaving: Bool { operation != nil }
    var canMove: Bool { !isSaving && confirmation == nil && closeCompletion == nil }
    var status: UIEditorStatus {
        isSaving
            ? .saving
            : (lastError.map(UIEditorStatus.failure)
                ?? (isDirty ? .modified : (saved ? .saved : .clean)))
    }
    init(
        document: EditableDocument, paneID: String, store: WorkspaceStore,
        closed: @escaping () -> Void
    ) throws {
        self.document = document
        self.paneID = paneID
        self.store = store
        self.closed = closed
        toolbar = try SurfaceCanvas(width: 400, height: 44)
        super.init()
        host.wantsLayer = true
        host.layer?.masksToBounds = true
        toolbar.layer?.cornerRadius = 0
        toolbar.identifier = .stingDocument
        toolbar.compose = { [weak self] width, height in
            self?.chrome(width: width, height: height) ?? DisplayList(width: width, height: height)
        }
        toolbar.action = { [weak self] hit in
            if hit.action == .editorSave {
                self?.save()
            } else if hit.action == .editorDone {
                if self?.closeCompletion != nil { self?.keepOpen() } else { self?.leave() }
            }
        }
        toolbar.keyAction = { [weak self] event in self?.toolbarKey(event) ?? false }
        toolbar.keyEquivalentAction = { [weak self] event in
            guard isDocumentSaveShortcut(event) else { return false }
            self?.save()
            return true
        }
        toolbar.mouseAction = { [weak self] _, hit in
            guard hit == nil else { return false }
            self?.focusEditor()
            return true
        }
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.masksToBounds = true
        text.identifier = .stingDocument
        text.delegate = self
        text.isRichText = false
        text.registerForDraggedTypes(text.registeredDraggedTypes + [.fileURL])
        text.workspaceDropView = { [weak host = self.host] in host?.superview as? MetalWorkspaceView }
        text.drawsBackground = false
        text.string = document.originalText
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: 16, height: 12)
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.setAccessibilityLabel(
            "Document editor, " + (store.snapshot.node(document.resourceID)?.title ?? "document"))
        scroll.documentView = text
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(styleVisibleSyntax(_:)),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        let ruler = EditorLineNumberRuler(editor: text, scroll: scroll)
        lineNumberRuler = ruler
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        store.settings.observe(self) { [weak self] in self?.refresh() }
        host.addSubview(toolbar)
        host.addSubview(scroll)
        text.escape = { [weak self] in
            guard let self else { return }
            if let enterNormalMode { enterNormalMode() } else { leave() }
        }
        text.save = { [weak self] in self?.save() }
        updateSyntax(debounce: false)
    }
    func focus(in parent: NSView) { parent.window?.makeFirstResponder(text) }
    func goToLine(_ line: Int) {
        let range = NSRange(location: LineNumberCapture.utf16Offset(in: text.string, line: line), length: 0)
        text.setSelectedRange(range)
        text.scrollRangeToVisible(range)
        lineNumberRuler?.needsDisplay = true
    }
    private func focusEditor() { host.window?.makeFirstResponder(text) }
    func layout(_ frame: NSRect) {
        let mode = store.settings.value.lineNumbers(in: .editor)
        lineNumberRuler?.mode = mode
        scroll.rulersVisible = mode != .off
        lineNumberRuler?.needsDisplay = true
        host.frame = frame
        let height = min(frame.height, UIEditorLayout.height(for: status))
        toolbar.frame = NSRect(x: 0, y: 0, width: frame.width, height: height)
        scroll.frame = NSRect(
            x: 0, y: height, width: frame.width, height: max(0, frame.height - height))
        text.frame.size.width = scroll.contentSize.width
        text.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        scroll.isHidden = scroll.frame.height < 20
        if scroll.isHidden, host.window?.firstResponder === text {
            host.window?.makeFirstResponder(toolbar)
        }
        let theme = DesktopAppearance.shared.value.theme
        let ink = theme.resolve(.text), accent = theme.resolve(.accent)
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let textColor = NSColor(calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: 1)
        if text.font != font { text.font = font }
        if text.textColor != textColor { text.textColor = textColor }
        text.insertionPointColor = NSColor(
            calibratedRed: accent.r, green: accent.g, blue: accent.b, alpha: 1)
        styleVisibleSyntax()
        toolbar.needsDisplay = true
    }
    private func refresh() {
        guard !isClosed else { return }
        layout(host.frame)
        toolbar.needsDisplay = true
    }
    func textDidChange(_ notification: Notification) {
        saved = false
        if !isDirty { lastError = nil }
        updateSyntax(debounce: true)
        refresh()
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        lineNumberRuler?.needsDisplay = true
    }

    private func updateSyntax(debounce: Bool) {
        let path = document.path
        guard SourceHighlighter(path: path).isEnabled else { return }
        let previous = syntaxTask
        previous?.cancel()
        syntax = nil
        syntaxTask = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            if debounce {
                do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            }
            guard let source = self?.text.string, !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) {
                SourceEditorSyntax(source, path: path)
            }
            let syntax = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self, !isClosed, !Task.isCancelled else { return }
            self.syntax = syntax
            syntaxViewport = nil
            styleVisibleSyntax()
        }
    }

    @objc private func styleVisibleSyntax(_ notification: Notification? = nil) {
        guard !isClosed, !stylingSyntax, let syntax, !scroll.isHidden, let layout = text.layoutManager,
            let container = text.textContainer, let length = text.textStorage?.length, length > 0
        else { return }
        let origin = text.textContainerOrigin
        let visible = text.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        guard !visible.isEmpty else { return }
        let theme = DesktopAppearance.shared.value.theme
        let width = container.containerSize.width
        if let syntaxViewport, syntaxViewport.width == width, syntaxViewport.theme == theme,
            syntaxViewport.bounds.contains(visible)
        { return }

        // Buffer around the viewport so a short scroll can reuse the existing colors.
        let bounds = visible.insetBy(dx: 0, dy: -visible.height / 2)
        stylingSyntax = true
        defer { stylingSyntax = false }
        let glyphs = layout.glyphRange(forBoundingRect: bounds, in: container)
        guard glyphs.length > 0 else { return }
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        layout.removeTemporaryAttribute(
            .foregroundColor, forCharacterRange: NSRange(location: 0, length: length))
        syntax.apply(in: characters, to: layout, theme: theme)
        syntaxViewport = (bounds, width, theme)
    }

    private func chrome(width: Double, height: Double) -> DisplayList {
        let now = ProcessInfo.processInfo.systemUptime,
            reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        motion.beginFrame(at: now, reducedMotion: reduced)
        let success = motion.value(status == .saved ? 1 : 0, for: "saved", style: .gentle)
        var presses: [HitAction: Double] = [:], hovers: [HitAction: Double] = [:]
        for action in [HitAction.editorSave, .editorDone] {
            presses[action] = motion.value(
                toolbar.pressedHit?.action == action ? 1 : 0, for: action.rawValue + ".press",
                style: .press)
            hovers[action] = motion.value(
                toolbar.hoveredHit?.action == action ? 1 : 0, for: action.rawValue + ".hover",
                style: .gentle)
        }
        var list = DisplayList(width: width, height: height)
        UIEditorChrome.draw(
            status: status, dirty: isDirty, closing: closeCompletion != nil,
            in: Rect(0, 0, width, height), at: now, reduceMotion: reduced,
            success: success, focused: focusedAction, presses: presses, hovers: hovers, into: &list)
        motion.endFrame()
        if !reduced, (isSaving || motion.isAnimating), host.window?.isVisible == true, !nextFrame,
            !isClosed
        {
            nextFrame = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
                guard let self else { return }
                self.nextFrame = false
                if !self.isClosed { self.toolbar.needsDisplay = true }
            }
        }
        return list
    }
    private func toolbarKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            focusedAction = nil
            focusEditor()
            return true
        }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        let actions: [HitAction] =
            isDirty && !isSaving ? [.editorSave, .editorDone] : [.editorDone]
        if event.keyCode == 48 {
            let index = focusedAction.flatMap { actions.firstIndex(of: $0) }
            let step = event.modifierFlags.contains(.shift) ? -1 : 1
            let next = index.map { $0 + step } ?? (step > 0 ? 0 : actions.count - 1)
            if actions.indices.contains(next) {
                focusedAction = actions[next]
            } else {
                focusedAction = nil
                focusEditor()
            }
            toolbar.needsDisplay = true
            return true
        }
        if event.keyCode == 36 || event.keyCode == 49, let action = focusedAction {
            if action == .editorSave {
                save()
            } else if closeCompletion != nil {
                keepOpen()
            } else {
                leave()
            }
            return true
        }
        if !event.modifierFlags.contains(.command), event.characters?.isEmpty == false {
            focusedAction = nil
            focusEditor()
            text.keyDown(with: event)
            return true
        }
        return false
    }
    func save(closeAfter: Bool = false, completion: (() -> Void)? = nil) {
        guard !isClosed else { return }
        if closeAfter, let completion {
            closeCompletion = completion
        } else if closeAfter, closeCompletion == nil {
            closeCompletion = {}
        }
        if !closeAfter, let completion { saveCompletions.append(completion) }
        if isSaving {
            queuedText = text.string
            refresh()
            return
        }
        if let confirmation {
            confirmation.showWindow(nil)
            return
        }
        guard isDirty else {
            if closeCompletion != nil { finishClose() } else { completeSaves() }
            return
        }
        beginSave(text.string)
    }
    private func beginSave(_ submitted: String) {
        let source = document, token = UUID(), store = store
        generation = token
        lastError = nil
        saved = false
        operation = Task { [weak self] in
            guard self?.isClosed == false, self?.generation == token else { return }
            if source.path != nil && store.approvalMode == .ask {
                guard
                    await store.approve(
                        title: "Save file?",
                        message: "Write your edits to \(source.path ?? "this file")?",
                        confirmLabel: "Save")
                else {
                    self?.finishFailure(nil, token: token)
                    return
                }
            }
            guard !Task.isCancelled else { return }
            do {
                let result = try await store.saveDocument(source, text: submitted)
                self?.finishSave(result, submitted: submitted, source: source, token: token)
            } catch is CancellationError { self?.finishFailure(nil, token: token) } catch {
                self?.finishFailure(error.localizedDescription, token: token)
            }
        }
        refresh()
    }
    private func finishSave(
        _ result: EditableDocument, submitted: String, source: EditableDocument, token: UUID
    ) {
        guard !isClosed, generation == token else { return }
        operation = nil
        guard result.resourceID == source.resourceID, result.path == source.path,
            result.encoding == source.encoding, result.originalText == submitted
        else {
            finishFailure(
                "The save response did not match this document. Your edits remain open.",
                token: token)
            return
        }
        document = result
        saved = !isDirty
        let queued = queuedText
        queuedText = nil
        if let queued, queued != result.originalText {
            beginSave(queued)
            return
        }
        completeSaves()
        guard !isClosed, generation == token else { return }
        if isDirty {
            closeCompletion = nil
            refresh()
            focusEditor()
            return
        }
        if closeCompletion != nil { finishClose() } else { refresh() }
    }
    private func completeSaves() {
        let callbacks = saveCompletions
        saveCompletions = []
        callbacks.forEach { $0() }
    }
    private func finishFailure(_ message: String?, token: UUID) {
        guard !isClosed, generation == token else { return }
        operation = nil
        closeCompletion = nil
        saveCompletions = []
        queuedText = nil
        lastError = message
        refresh()
        focusEditor()
    }
    func prepareToClose(onReady: @escaping () -> Void) -> Bool {
        guard !isClosed else { return true }
        if isSaving {
            closeCompletion = onReady
            refresh()
            return false
        }
        guard isDirty else {
            closeCompletion = nil
            confirmation?.close()
            confirmation = nil
            return true
        }
        closeCompletion = onReady
        if let confirmation {
            confirmation.showWindow(nil)
            return false
        }
        do {
            confirmation = try NoticeWindow(
                title: "Save changes?",
                message:
                    "Your edits to \(store.snapshot.node(document.resourceID)?.title ?? "this document") have not been saved.",
                choices: ["Save", "Keep editing", "Discard"], destructiveIndex: 2
            ) { [weak self] choice in
                guard let self else { return }
                self.confirmation = nil
                if choice == 0 {
                    self.save(closeAfter: true)
                } else if choice == 2 {
                    self.finishClose()
                } else {
                    self.keepOpen()
                }
            }
            if let prompt = confirmation {
                prompt.didClose = { [weak self, weak prompt] in
                    guard let self, self.confirmation === prompt else { return }
                    self.confirmation = nil
                    self.keepOpen()
                }
                prompt.showWindow(nil)
            }
        } catch {
            closeCompletion = nil
            lastError = error.localizedDescription
            refresh()
        }
        return false
    }
    private func keepOpen() {
        closeCompletion = nil
        focusedAction = nil
        refresh()
        focusEditor()
    }
    func leave() {
        if isSaving, closeCompletion != nil {
            keepOpen()
            return
        }
        if prepareToClose(onReady: {}) { finishClose() }
    }
    func discardAndClose() {
        guard !isSaving else { return }
        finishClose()
    }
    private func finishClose() {
        guard !isClosed else { return }
        isClosed = true
        syntaxTask?.cancel()
        generation = UUID()
        operation?.cancel()
        operation = nil
        saveCompletions = []
        confirmation?.close()
        confirmation = nil
        let completion = closeCompletion
        closeCompletion = nil
        host.removeFromSuperview()
        closed()
        completion?()
    }
}
