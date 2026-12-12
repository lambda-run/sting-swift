import StingAppKit
import AppKit
import Carbon
import OneShotUI
import StingProtocol
import StingRender

private func isDocumentSaveShortcut(_ event: NSEvent) -> Bool {
    event.modifierFlags.intersection([.command, .control, .option]) == .command
        && event.charactersIgnoringModifiers?.lowercased() == "s"
}

@MainActor final class EditingTextView: NSTextView {
    private let editingHistory = UndoManager()
    override var undoManager: UndoManager? { editingHistory }
    var onFocus: (() -> Void)?
    var escape: (() -> Void)?
    var save: (() -> Void)?
    var jumpShortcut: ((NSEvent) -> Bool)?
    var workspaceDropView: (() -> MetalWorkspaceView?)?

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if let workspace = paneDropDestination(sender) { return workspace.draggingEntered(sender) }
        return super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if let workspace = paneDropDestination(sender) { return workspace.draggingUpdated(sender) }
        return super.draggingUpdated(sender)
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if let sender, let workspace = paneDropDestination(sender) {
            workspace.draggingExited(sender)
        } else {
            workspaceDropView?()?.clearDrop()
            super.draggingExited(sender)
        }
    }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let workspace = paneDropDestination(sender) {
            return workspace.draggingUpdated(sender) == .copy
        }
        return super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let workspace = paneDropDestination(sender) {
            return workspace.performDragOperation(sender)
        }
        return super.performDragOperation(sender)
    }
    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        if let sender, let workspace = paneDropDestination(sender) {
            workspace.concludeDragOperation(sender)
        } else {
            super.concludeDragOperation(sender)
        }
    }
    private func paneDropDestination(_ sender: any NSDraggingInfo) -> MetalWorkspaceView? {
        let board = sender.draggingPasteboard
        guard ContextDrop.isExternalFileDrag(board) || ContextDrop.isResourceDrag(board) else { return nil }
        return workspaceDropView?()
    }

    weak var languageTools: DocumentLanguageTools? {
        didSet {
            if languageTools != nil { window?.acceptsMouseMovedEvents = true }
            updateTrackingAreas()
        }
    }
    weak var speech: DocumentSpeechPlayback?
    private var pointerTracking: NSTrackingArea?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if languageTools != nil { window?.acceptsMouseMovedEvents = true }
        if window == nil { languageTools?.pointerMoved(to: nil) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerTracking { removeTrackingArea(pointerTracking) }
        pointerTracking = nil
        guard languageTools != nil else { return }
        let area = NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerTracking = area
    }

    private func character(at event: NSEvent) -> NSRange? {
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point), let layoutManager, let textContainer else { return nil }
        let origin = textContainerOrigin
        let location = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layoutManager.glyphIndex(for: location, in: textContainer)
        guard glyph != NSNotFound, layoutManager.isValidGlyphIndex(glyph) else { return nil }
        let glyphRange = NSRange(location: glyph, length: 1)
        guard layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer).contains(location) else {
            return nil
        }
        return layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        languageTools?.pointerMoved(to: character(at: event)?.location)
    }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        languageTools?.pointerMoved(to: character(at: event)?.location)
    }
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        languageTools?.pointerMoved(to: nil)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        languageTools?.beginInteraction()
        let selection = selectedRange()
        let offset = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        let menu = (super.menu(for: event)?.copy() as? NSMenu) ?? NSMenu()
        speech?.addMenuItems(to: menu, at: character(at: event)?.location ?? offset, selection: selection)
        if let languageTools {
            if offset != NSNotFound, !NSLocationInRange(offset, selectedRange()) { setSelectedRange(NSRange(location: offset, length: 0)) }
            languageTools.addMenuItems(to: menu)
        }
        return menu
    }

    override func startSpeaking(_ sender: Any?) {
        speech?.stopGeminiSpeech()
        super.startSpeaking(sender)
    }

    var normalMode = false
    var activeLineColor = NSColor.clear {
        didSet { if activeLineColor != oldValue { needsDisplay = true } }
    }
    private var previousActiveLine = NSRect.zero
    var activeLineFrame: NSRect {
        guard let manager = layoutManager, let container = textContainer else { return .zero }
        let source = string as NSString
        let caret = min(selectedRange().location, source.length)
        let line = source.lineRange(for: NSRange(location: caret, length: 0))
        let fragment: NSRect
        if line.length == 0, manager.extraLineFragmentTextContainer === container {
            fragment = manager.extraLineFragmentRect
        } else if line.length > 0 {
            let glyphs = manager.glyphRange(forCharacterRange: line, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return .zero }
            let first = manager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let last = manager.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            fragment = first.union(last)
        } else {
            return .zero
        }
        return NSRect(x: bounds.minX, y: fragment.minY + textContainerOrigin.y,
            width: bounds.width, height: fragment.height)
    }
    func updateActiveLine() {
        let frame = activeLineFrame
        guard frame != previousActiveLine else { return }
        setNeedsDisplay(previousActiveLine.union(frame))
        previousActiveLine = frame
    }
    var showsNormalCaret = false {
        didSet { if showsNormalCaret != oldValue { needsDisplay = true } }
    }
    override func draw(_ dirtyRect: NSRect) {
        let active = activeLineFrame.intersection(dirtyRect)
        if !active.isEmpty {
            activeLineColor.setFill()
            NSBezierPath(rect: active).fill()
        }
        super.draw(dirtyRect)
        languageTools?.drawDiagnostics(in: dirtyRect)
        guard showsNormalCaret, selectedRange().length == 0, let window, window.isKeyWindow else { return }
        let selection = selectedRange()
        let screen = firstRect(forCharacterRange: NSRange(location: selection.location, length: 0),
            actualRange: nil)
        guard screen.height > 0 else { return }
        var caret = convert(window.convertFromScreen(screen), from: nil)
        caret.size.width = 3
        insertionPointColor.setFill()
        NSBezierPath(rect: caret).fill()
    }
    override func mouseDown(with event: NSEvent) {
        languageTools?.beginInteraction()
        if let languageTools, event.modifierFlags.intersection([.command, .control, .shift, .option]) == .option,
            let range = character(at: event), range.length > 0,
            !(string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            languageTools.jumpToDefinition(at: range.location)
            return
        }
        let normal = normalMode
        super.mouseDown(with: event)
        if normal { escape?() }
    }

    override func becomeFirstResponder() -> Bool {
        let focused = super.becomeFirstResponder()
        if focused { onFocus?() }
        return focused
    }

    override func keyDown(with event: NSEvent) {
        if jumpShortcut?(event) == true { return }
        if let languageTools {
            languageTools.beginInteraction()
            let flags = event.modifierFlags.intersection([.command, .control, .shift, .option])
            if flags == .control, event.keyCode == UInt16(kVK_Space) { languageTools.complete(); return }
            if flags.isEmpty, event.keyCode == UInt16(kVK_F12) { languageTools.goToDefinition(); return }
        }
        if event.keyCode == 53, let escape {
            escape()
            return
        }
        if WorkspaceKey.isControlRedo(event) { redo(nil); return }
        if WorkspaceKey.isControlUndo(event) {
            undo(nil)
            return
        }
        super.keyDown(with: event)
    }
    @objc func undo(_ sender: Any?) { editingHistory.undo() }
    @objc func redo(_ sender: Any?) { editingHistory.redo() }
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(redo(_:)) { return editingHistory.canRedo }
        if item.action == #selector(undo(_:)) { return editingHistory.canUndo }
        return super.validateUserInterfaceItem(item)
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

/// AppKit owns text input and undo. One captured save is in flight at a time.
@MainActor final class DocumentEditor: NSObject, NSTextViewDelegate {
    private static let sourceFont = TextTypography.font(size: UISourceTextMetrics.fontSize, mono: true) as NSFont
    let conversationFormat: ConversationSourceFormat?
    private(set) var document: EditableDocument
    var paneID: String
    let host: NSView = DocumentEditorHost()
    let scroll = NSScrollView()
    let saveFeedback: SurfaceCanvas
    private let text = EditingTextView()
    private var visual: (kind: SourceTextNavigation.Selection, anchor: Int, focus: Int, column: Int?)?
    private var findQuery = ""
    private var findBackward = false
    private var languageTools: DocumentLanguageTools?
    private var registration: LanguageServerOverride?
    private lazy var speech = DocumentSpeechPlayback(store: store, editor: text)
    var openDefinition: ((URL, DocumentTextPosition) -> Void)?
    private var lineNumberRuler: EditorLineNumberRuler?
    private var semanticTask: Task<Void, Never>?
    private var semanticSyntax: SourceSyntax?
    private var syntaxViewport: (bounds: NSRect, width: CGFloat, appearance: Appearance)?
    private var stylingSyntax = false
    private let store: WorkspaceStore
    var closed: () -> Void
    var didEdit: (() -> Void)?
    var enterNormalMode: (() -> Void)?
    var onFocus: (() -> Void)? { didSet { text.onFocus = onFocus } }
    private var confirmation: NoticeWindow?
    private var operation: Task<Void, Never>?
    private var generation = UUID()
    private var closeCompletion: (() -> Void)?
    private var lastError: String?
    private var saveCompletions: [() -> Void] = []
    private var queuedText: String?
    private var isClosed = false
    let copyControlID = UUID().uuidString
    private var paneFrame = NSRect.zero
    private var sourceLineCount: Int
    var previewText: String { text.string }
    var sourceScrollOffset: Double { scroll.contentView.bounds.minY }
    var isDirty: Bool { text.string != document.originalText }
    var isSaving: Bool { operation != nil }
    var canMove: Bool { !isSaving && confirmation == nil && closeCompletion == nil }
    init(
        document: EditableDocument, paneID: String, store: WorkspaceStore, conversationFormat: ConversationSourceFormat? = nil,
        closed: @escaping () -> Void
    ) throws {
        self.conversationFormat = conversationFormat
        self.document = document
        self.paneID = paneID
        self.store = store
        self.closed = closed
        sourceLineCount = LineNumberCapture.lineIndex(in: document.originalText, utf16Offset: .max) + 1
        saveFeedback = try SurfaceCanvas(width: 400, height: 50)
        super.init()
        host.wantsLayer = true
        host.layer?.masksToBounds = true
        saveFeedback.layer?.cornerRadius = 0
        saveFeedback.isHidden = true
        saveFeedback.compose = { [weak self] width, height in
            var list = DisplayList(width: width, height: height)
            if let error = self?.lastError {
                let bounds = Rect(0, 0, width, height)
                list.fill(bounds, .panel)
                UIControls.inlineFeedback(
                    "Couldn’t save. Your edits are still here. " + error, tone: .danger,
                    in: bounds.inset(4), into: &list)
            }
            return list
        }
        saveFeedback.mouseAction = { [weak self] _, _ in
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
        text.speech = speech
        text.isRichText = false
        text.isEditable = conversationFormat != .yaml
        text.isSelectable = true
        text.registerForDraggedTypes(text.registeredDraggedTypes + [.fileURL, .stingResource, .stingResources])
        text.workspaceDropView = { [weak host = self.host] in host?.superview as? MetalWorkspaceView }
        text.drawsBackground = false
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = UISourceTextMetrics.rowHeight
        paragraph.maximumLineHeight = UISourceTextMetrics.rowHeight
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.tabStops = []
        paragraph.defaultTabInterval = (" " as NSString).size(withAttributes: [.font: Self.sourceFont]).width
            * CGFloat(UISourceTextMetrics.tabColumns)
        text.defaultParagraphStyle = paragraph
        text.string = document.originalText
        let sourceAttributes: [NSAttributedString.Key: Any] = [.font: Self.sourceFont, .paragraphStyle: paragraph]
        text.textStorage?.setAttributes(sourceAttributes, range: NSRange(location: 0, length: text.string.utf16.count))
        text.typingAttributes = sourceAttributes
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.textContainerInset = NSSize(width: UISourceTextMetrics.inset, height: UISourceTextMetrics.inset)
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
            self, selector: #selector(viewportChanged(_:)),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        let ruler = EditorLineNumberRuler(editor: text, scroll: scroll)
        ruler.activeLineFrame = { [weak text] in text?.activeLineFrame ?? .zero }
        lineNumberRuler = ruler
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        store.settings.observe(self) { [weak self] in
            self?.configureLanguageTools()
            self?.refresh()
        }
        host.addSubview(scroll)
        host.addSubview(saveFeedback)
        text.escape = { [weak self] in
            guard let self else { return }
            if enterNormalMode != nil { beginNormalMode() } else { leave() }
        }
        text.save = { [weak self] in self?.save() }
        configureLanguageTools(initial: true)
    }

    private func configureLanguageTools(initial: Bool = false) {
        guard !isClosed, conversationFormat == nil, let path = document.path,
            store.index.node(document.resourceID)?.remoteFileSource == nil else { return }
        let next = store.settings.languageServers[(path as NSString).pathExtension.lowercased()]
        guard initial || next != registration else { return }
        registration = next
        semanticTask?.cancel()
        languageTools?.close()
        if !initial {
            let all = NSRange(location: 0, length: text.string.utf16.count)
            text.layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
            text.layoutManager?.removeTemporaryAttribute(.obliqueness, forCharacterRange: all)
            semanticSyntax = nil
            syntaxViewport = nil
            text.needsDisplay = true
        }
        languageTools = DocumentLanguageTools(editor: text, host: host, path: path, workspace: store.workingDirectory,
            registration: next) { [weak self] message in self?.store.error = message }
        text.languageTools = languageTools
        languageTools?.definition = { [weak self] url, position in self?.openDefinition?(url, position) }
        updateSyntax(debounce: false)
    }
    func focus(in parent: NSView) {
        visual = nil
        text.normalMode = false
        parent.window?.makeFirstResponder(text)
    }
    func beginNormalMode() {
        text.normalMode = true
        enterNormalMode?()
    }
    func moveColumn(by delta: Int) {
        if let visual {
            moveSourceCaret(sourceNavigation.movingHorizontally(from: visual.focus, by: delta))
            return
        }
        for _ in 0..<abs(delta) {
            let previous = text.selectedRange()
            if delta < 0 { text.moveLeft(nil) } else { text.moveRight(nil) }
            if text.selectedRange() == previous { break }
        }
        text.needsDisplay = true
    }
    func showNormalCaret(_ visible: Bool) { text.showsNormalCaret = visible }
    func placeSelection(focus position: DocumentTextPosition, anchor: DocumentTextPosition?, scrollOffset: Double? = nil) {
        visual = nil
        let focus = position.offset(in: text.string)
        let start = anchor?.offset(in: text.string) ?? focus
        text.setSelectedRange(NSRange(location: min(start, focus), length: abs(start - focus)),
            affinity: focus < start ? .upstream : .downstream, stillSelecting: false)
        let range = NSRange(location: focus, length: 0)
        text.scrollRangeToVisible(range)
        if let scrollOffset {
            let clip = scroll.contentView
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: scrollOffset))
            scroll.reflectScrolledClipView(clip)
            text.scrollRangeToVisible(range)
        }
        text.needsDisplay = true
    }
    func copySelection() { text.copy(nil) }
    func copySource() {
        guard !text.string.isEmpty else { return }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text.string, forType: .string) { store.announce("Copied source") }
    }
    func cutSelection() { if text.isEditable { text.cut(nil) } }
    func pasteText() { if text.isEditable { text.paste(nil) } }
    func selectAllText() { text.selectAll(nil) }
    func clearSelection() -> Bool {
        if let visual {
            self.visual = nil
            moveSourceCaret(visual.focus)
            return true
        }
        let range = text.selectedRange()
        guard range.length > 0 else { return false }
        text.setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
        text.needsDisplay = true
        return true
    }
    func extendSelection(keyCode: UInt16) {
        switch keyCode {
        case UInt16(kVK_LeftArrow): text.moveLeftAndModifySelection(nil)
        case UInt16(kVK_RightArrow): text.moveRightAndModifySelection(nil)
        case UInt16(kVK_DownArrow): text.moveDownAndModifySelection(nil)
        case UInt16(kVK_UpArrow): text.moveUpAndModifySelection(nil)
        default: return
        }
        text.needsDisplay = true
    }
    @discardableResult func deleteLines(_ count: Int) -> Bool {
        guard text.isEditable, let range = DocumentLineEdit.deletion(in: text.string,
            at: text.selectedRange().location, count: count) else { return false }
        text.breakUndoCoalescing()
        text.insertText("", replacementRange: range)
        text.breakUndoCoalescing()
        text.moveToBeginningOfParagraph(nil)
        text.scrollRangeToVisible(text.selectedRange())
        text.needsDisplay = true
        return true
    }
    func undoEdit() { text.undo(nil) }
    func redoEdit() { text.redo(nil) }
    func moveLine(by delta: Int, to target: Int?) {
        if let visual {
            let column = visual.column ?? sourceNavigation.column(at: visual.focus)
            let focus = target.map { LineNumberCapture.utf16Offset(in: text.string, line: $0) }
                ?? sourceNavigation.movingVertically(from: visual.focus, by: delta, preservingColumn: column)
            moveSourceCaret(focus, preservingColumn: target == nil ? column : nil)
            return
        }
        let line = target ?? (LineNumberCapture.lineIndex(
            in: text.string, utf16Offset: text.selectedRange().location) + delta)
        let range = NSRange(location: LineNumberCapture.utf16Offset(in: text.string, line: line), length: 0)
        text.setSelectedRange(range)
        text.scrollRangeToVisible(range)
        text.needsDisplay = true
        lineNumberRuler?.needsDisplay = true
    }

    private var sourceNavigation: SourceTextNavigation { SourceTextNavigation(text.string) }
    private var sourceCaret: Int { visual?.focus ?? text.selectedRange().location }
    var sourcePosition: DocumentTextPosition { .init(text: text.string, utf16Offset: sourceCaret) }
    var commandScope: CommandScope { visual == nil ? .source : .sourceVisual }

    private func moveSourceCaret(_ offset: Int, preservingColumn column: Int? = nil) {
        if var selection = visual {
            selection.focus = offset
            selection.column = column
            visual = selection
            let ranges = sourceNavigation.selection(selection.kind, anchor: selection.anchor, focus: offset,
                focusColumn: column)
            text.setSelectedRanges(ranges.map { NSValue(range: $0) },
                affinity: offset < selection.anchor ? .upstream : .downstream, stillSelecting: false)
        } else {
            text.setSelectedRange(NSRange(location: offset, length: 0))
        }
        text.scrollRangeToVisible(NSRange(location: offset, length: 0))
        text.needsDisplay = true
        lineNumberRuler?.needsDisplay = true
    }

    func performSourceShortcut(_ shortcut: SourceShortcut, count: Int) {
        switch shortcut {
        case .motion(let motion):
            moveSourceCaret(sourceNavigation.offset(for: motion, from: sourceCaret, count: count))
        case .edit(let operation, let target):
            let range = sourceNavigation.editRange(target, operation: operation, from: sourceCaret, count: count)
            editSourceRanges([range], operation: operation)
        case .visualEdit(let operation):
            guard let visual else { return }
            editSourceRanges(sourceNavigation.selection(visual.kind, anchor: visual.anchor, focus: visual.focus,
                focusColumn: visual.column), operation: operation)
        case .action(let action):
            switch action {
            case .searchForward, .searchBackward:
                let backward = action == .searchBackward
                store.prompt(title: backward ? "Find Backward in Source" : "Find in Source",
                    initial: findQuery, fieldLabel: "Search") { [weak self] value in
                    guard let self, host.superview != nil else { return }
                    findQuery = value
                    findBackward = backward
                    findSourceMatch(backward: backward, count: count)
                }
            case .nextMatch, .previousMatch:
                findSourceMatch(backward: action == .nextMatch ? findBackward : !findBackward, count: count)
            case .visualCharacter: toggleVisual(.character)
            case .visualLine: toggleVisual(.line)
            case .visualBlock: toggleVisual(.block)
            }
        }
    }

    private func editSourceRanges(_ ranges: [NSRange], operation: SourceEditOperation) {
        guard operation == .yank || text.isEditable else { return }
        let ranges = ranges.filter { $0.length > 0 }
        guard let first = ranges.first else { return }
        let contents = text.string as NSString
        let copied = ranges.map { contents.substring(with: $0) }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(copied, forType: .string)
        let wasVisual = visual != nil
        visual = nil
        if operation != .yank {
            text.breakUndoCoalescing()
            let undo = text.undoManager
            undo?.beginUndoGrouping()
            for range in ranges.reversed() { text.insertText("", replacementRange: range) }
            text.breakUndoCoalescing()
            undo?.endUndoGrouping()
        }
        if wasVisual || operation != .yank { moveSourceCaret(first.location) }
        if operation == .change { focus(in: host) }
    }

    func onJumpShortcut(_ callback: @escaping (NSEvent) -> Bool) {
        text.jumpShortcut = callback
    }

    private func toggleVisual(_ kind: SourceTextNavigation.Selection) {
        if visual?.kind == kind { _ = clearSelection(); return }
        let focus = sourceCaret
        visual = (kind, visual?.anchor ?? focus, focus, nil)
        moveSourceCaret(focus)
    }

    private func findSourceMatch(backward: Bool, count: Int) {
        guard !findQuery.isEmpty else { return }
        guard let match = sourceNavigation.match(findQuery, from: sourceCaret, backward: backward, count: count) else {
            NSSound.beep()
            return
        }
        moveSourceCaret(match.location)
        if visual == nil { text.showFindIndicator(for: match) }
    }

    func scrollSourceHalfPage(_ direction: Int, count: Int) {
        let clip = scroll.contentView
        let origin = clip.bounds.origin
        let distance = clip.bounds.height / 2 * CGFloat(direction) * CGFloat(count)
        let lineHeight = UISourceTextMetrics.rowHeight
        let rows = max(1, Int(clip.bounds.height / lineHeight / 2))
        let focus = sourceNavigation.movingVertically(from: sourceCaret, by: direction * rows * count)
        moveSourceCaret(focus)
        clip.scroll(to: NSPoint(x: origin.x, y: origin.y + distance))
        scroll.reflectScrolledClipView(clip)
        text.scrollRangeToVisible(NSRange(location: focus, length: 0))
    }

    func centerSourceCaret() {
        guard let layout = text.layoutManager, let container = text.textContainer else { return }
        layout.ensureLayout(for: container)
        let caret = sourceCaret
        let y: CGFloat
        if caret == (text.string as NSString).length, layout.extraLineFragmentTextContainer === container {
            y = layout.extraLineFragmentRect.midY
        } else if caret < (text.string as NSString).length {
            let glyph = layout.glyphIndexForCharacter(at: caret)
            y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).midY
        } else if layout.numberOfGlyphs > 0 {
            y = layout.lineFragmentRect(forGlyphAt: layout.numberOfGlyphs - 1, effectiveRange: nil).midY
        } else { return }
        let clip = scroll.contentView
        let target = NSPoint(x: clip.bounds.minX, y: y + text.textContainerOrigin.y - clip.bounds.height / 2)
        clip.scroll(to: target)
        scroll.reflectScrolledClipView(clip)
    }
    private func focusEditor() { host.window?.makeFirstResponder(text) }
    func drawHeader(in rect: Rect, into list: inout DisplayList) {
        UISourcePreview.drawHeader(path: document.path, lineCount: sourceLineCount,
            copyValue: text.string.isEmpty ? "" : copyControlID, in: rect, copyAction: .editorCopy, into: &list)
    }
    func layout(_ frame: NSRect) {
        paneFrame = frame
        let mode = store.settings.value.lineNumbers(in: .editor)
        let numbered = mode != .off
        lineNumberRuler?.mode = mode
        lineNumberRuler?.ruleThickness = UISourceTextMetrics.gutter(lineCount: sourceLineCount, numbered: true)
        scroll.rulersVisible = numbered
        lineNumberRuler?.needsDisplay = true
        let header = UISourcePreview.headerHeight(in: Rect(frame.minX, frame.minY, frame.width, frame.height))
        let body = NSRect(x: frame.minX, y: frame.minY + header,
            width: frame.width, height: max(0, frame.height - header))
        host.frame = body
        let feedbackHeight: CGFloat = lastError != nil && body.height >= 70 && body.width > 56
            ? 50 : 0
        let contentHeight = max(0, body.height - feedbackHeight)
        let leadingSpace = numbered ? 0 : UISourceTextMetrics.gutter(lineCount: sourceLineCount, numbered: false)
        scroll.frame = NSRect(x: leadingSpace, y: 0, width: max(0, body.width - leadingSpace), height: contentHeight)
        saveFeedback.frame = NSRect(
            x: 0, y: contentHeight, width: body.width, height: feedbackHeight)
        saveFeedback.isHidden = feedbackHeight == 0
        text.frame.size.width = scroll.contentSize.width
        text.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        let theme = DesktopAppearance.shared.value.theme
        func color(_ ink: Ink) -> NSColor {
            let resolved = theme.resolve(ink)
            return NSColor(calibratedRed: resolved.r, green: resolved.g, blue: resolved.b, alpha: resolved.a)
        }
        let textColor = color(.text), accent = color(.accent), activeLine = color(.selected.opacity(0.4))
        if text.font != Self.sourceFont { text.font = Self.sourceFont }
        if text.textColor != textColor { text.textColor = textColor }
        text.insertionPointColor = accent
        text.activeLineColor = activeLine
        lineNumberRuler?.activeLineColor = activeLine
        lineNumberRuler?.accentColor = accent
        lineNumberRuler?.mutedColor = color(.muted)
        lineNumberRuler?.dividerColor = color(.line)
        styleVisibleSyntax()
        if !saveFeedback.isHidden { saveFeedback.needsDisplay = true }
    }
    private func refresh() {
        guard !isClosed else { return }
        layout(paneFrame)
    }
    func textDidChange(_ notification: Notification) {
        sourceLineCount = LineNumberCapture.lineIndex(in: text.string, utf16Offset: .max) + 1
        if isDirty { didEdit?() } else { lastError = nil }
        languageTools?.changed()
        updateSyntax(debounce: true)
        refresh()
        host.superview?.needsDisplay = true
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        text.updateActiveLine()
        lineNumberRuler?.needsDisplay = true
    }

    private func updateSyntax(debounce: Bool) {
        guard let languageTools else { return }
        let previous = semanticTask
        previous?.cancel()
        semanticSyntax = nil
        syntaxViewport = nil
        styleVisibleSyntax()
        semanticTask = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            if debounce {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            }
            guard let source = self?.text.string,
                let result = await languageTools.semanticSyntax(for: source),
                let self, !Task.isCancelled, !isClosed, text.string == source else { return }
            semanticSyntax = result
            syntaxViewport = nil
            styleVisibleSyntax()
        }
    }

    @objc private func viewportChanged(_ notification: Notification) {
        languageTools?.viewportChanged()
        styleVisibleSyntax()
    }

    private func styleVisibleSyntax() {
        guard !isClosed, !stylingSyntax, languageTools != nil, !scroll.isHidden, let layout = text.layoutManager,
            let container = text.textContainer, let length = text.textStorage?.length, length > 0
        else { return }
        let origin = text.textContainerOrigin
        let visible = text.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        guard !visible.isEmpty else { return }
        let appearance = DesktopAppearance.shared.value
        let width = container.containerSize.width
        if let syntaxViewport, syntaxViewport.width == width, syntaxViewport.appearance == appearance,
            syntaxViewport.bounds.contains(visible)
        { return }

        // Buffer around the viewport so a short scroll can reuse the existing colors.
        let bounds = visible.insetBy(dx: 0, dy: -visible.height / 2)
        stylingSyntax = true
        defer { stylingSyntax = false }
        let glyphs = layout.glyphRange(forBoundingRect: bounds, in: container)
        guard glyphs.length > 0 else { return }
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: characters)
        layout.removeTemporaryAttribute(.obliqueness, forCharacterRange: characters)
        semanticSyntax?.apply(in: characters, to: layout, appearance: appearance)
        syntaxViewport = (bounds, width, appearance)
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
        guard conversationFormat != .yaml, isDirty else {
            if closeCompletion != nil { finishClose() } else { completeSaves() }
            return
        }
        beginSave(text.string)
    }
    private func beginSave(_ submitted: String) {
        let source = document, token = UUID(), store = store
        generation = token
        lastError = nil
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
            result.encoding == source.encoding, result.originalText == submitted || source.conversationJSON == true
        else {
            finishFailure(
                "The save response did not match this document. Your edits remain open.",
                token: token)
            return
        }
        if source.conversationJSON == true, text.string == submitted, result.originalText != submitted {
            text.string = result.originalText
            sourceLineCount = LineNumberCapture.lineIndex(in: text.string, utf16Offset: .max) + 1
        }
        document = result
        languageTools?.saved(submitted)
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
        if closeCompletion != nil {
            finishClose()
        } else {
            store.announce("Saved")
            refresh()
        }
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
        languageTools?.close()
        speech.stopGeminiSpeech()
        semanticTask?.cancel()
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
