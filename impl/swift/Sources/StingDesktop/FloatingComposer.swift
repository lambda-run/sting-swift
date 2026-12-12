import StingAppKit
import OneShotUI
import AppKit
import UniformTypeIdentifiers
import Darwin
import MetalKit
import QuartzCore
import StingProtocol
import StingRuntime
import StingProviders
import StingRender
import StingSpeech

private enum ComposerToolbarCopy {
    static let attach = "Add material"
    static let automatic = "Automatic"
    static let shell = "Shell command"
    static let model = "Message to model"
    static let settings = "Settings"
}

private enum ComposerAttachmentStyle {
    static let fallbackTitle = "Resource"
    static let minimumWidth = 90.0
    static let maximumWidth = 230.0
    static let averageCharacterWidth = 6.0
    static let horizontalContentWidth = 48.0
}

private extension NSAttributedString.Key { static let resourceID = stingResourceID }

/// Private atomic history writes use the platform's readable protection class.
/// An unreadable/corrupt predecessor is renamed intact, never overwritten.
@MainActor enum ComposerHistoryArchive {
    struct Loaded {
        var history: ComposerMessageHistory
        var preserved: URL?
    }
    private static func prefix(_ url: URL) -> String {
        url.deletingPathExtension().lastPathComponent + "-preserved-"
    }
    static func load(from url: URL) throws -> Loaded {
        let files = FileManager.default
        var result = Loaded(history: ComposerMessageHistory(), preserved: nil)
        if files.fileExists(atPath: url.path) {
            do {
                result.history = try JSONDecoder().decode(
                    ComposerMessageHistory.self, from: Data(contentsOf: url))
            } catch {
                let backup = url.deletingLastPathComponent().appendingPathComponent(
                    prefix(url) + UUID().uuidString + ".json")
                try files.moveItem(at: url, to: backup)
                result.preserved = backup
                try write(result.history, to: url)
            }
        }
        let candidates =
            (try? files.contentsOfDirectory(
                at: url.deletingLastPathComponent(),
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])) ?? []
        for archive in candidates
        where archive.lastPathComponent.hasPrefix(prefix(url)) && archive.pathExtension == "json" {
            guard
                let type = try? archive.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey,
                ]), type.isRegularFile == true, type.isSymbolicLink != true,
                let data = try? Data(contentsOf: archive),
                let previous = try? JSONDecoder().decode(ComposerMessageHistory.self, from: data)
            else { continue }
            result.history.merge(previous)
        }
        return result
    }
    static func record(
        text: String, attachments: [String], merging memory: ComposerMessageHistory, at url: URL
    ) throws -> Loaded {
        var result = try load(from: url)
        result.history.merge(memory)
        result.history.record(text: text, attachments: attachments)
        try write(result.history, to: url)
        return result
    }
    private static func write(_ history: ComposerMessageHistory, to url: URL) throws {
        let files = FileManager.default, directory = url.deletingLastPathComponent()
        if !files.fileExists(atPath: directory.path) {
            try files.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        let temporary = directory.appendingPathComponent(
            ".composer-history-" + UUID().uuidString + ".tmp")
        let descriptor = Darwin.open(temporary.path, O_CREAT | O_EXCL | O_WRONLY, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var closed = false
        defer {
            if !closed { try? handle.close() }
            try? files.removeItem(at: temporary)
        }
        try handle.write(contentsOf: JSONEncoder().encode(history))
        try handle.synchronize()
        try handle.close()
        closed = true
        guard Darwin.rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

@MainActor struct ComposerOperations {
    var destination: @MainActor () async throws -> String
    var execute: @MainActor (WorkspaceCommand) async throws -> String?
}

@MainActor
private final class ComposerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class ComposerTextView: NSTextView, DictationDraftOwner {
    private let editingHistory = UndoManager()
    override var undoManager: UndoManager? { editingHistory }
    var dictationDraftID = UUID()
    var dictationPreview: ((String, [Float]) -> Bool)?
    var dictationEnded: (() -> Void)?
    func previewDictation(_ text: String, levels: [Float]) -> Bool {
        dictationPreview?(text, levels) ?? false
    }
    func endDictationPreview() { dictationEnded?() }
    var focused: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            DictationDestination.rememberComposer(self)
            focused?()
        }
        return accepted
    }
    var authoredAttributes: (() -> [NSAttributedString.Key: Any])?
    var terminalText: ((String) -> Bool)?
    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let text = (insertString as? NSAttributedString)?.string ?? insertString as? String
        if let text, terminalText?(text) == true { return }
        insertDraftText(insertString, replacementRange: replacementRange)
    }
    /// Restoring history, suggestions or attachments edits the draft only. Those
    /// programmatic changes must never become input to an executing program.
    func insertDraftText(_ text: Any, replacementRange: NSRange) {
        if let plain = text as? String, let attributes = authoredAttributes?() {
            super.insertText(NSAttributedString(string: plain, attributes: attributes), replacementRange: replacementRange)
        } else {
            super.insertText(text, replacementRange: replacementRange)
        }
    }
    var specialKey: ((NSEvent) -> Bool)?
    var placeholder = "Message or command…  @ to reference"
    var showsDropTarget = false
    var dropped: (([URL], [String]) -> Void)?
    var pasted: ((ComposerPaste.Content) -> Void)?
    var dragHover: ((String?) -> Void)?
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let payload = ContextDrop.payload(sender.draggingPasteboard)
        guard payload.count > 0 else { return super.draggingEntered(sender) }
        dragHover?(ContextDrop.hint(payload))
        return .copy
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        dragHover?(nil)
        super.draggingExited(sender)
    }
    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        dragHover?(nil)
        super.concludeDragOperation(sender)
    }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dragHover?(nil)
        let payload = ContextDrop.payload(sender.draggingPasteboard)
        guard payload.count > 0 else { return super.performDragOperation(sender) }
        dropped?(payload.urls, payload.ids)
        return true
    }
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) { return editingHistory.canUndo }
        if item.action == #selector(redo(_:)) { return editingHistory.canRedo }
        if item.action == #selector(paste(_:)), isEditable,
            (NSPasteboard.general.availableType(from: [
                .png, .tiff, .pdf, .rtf, .rtfd, .html, .stingResource, .stingResources, .fileURL,
            ]) != nil
                || NSPasteboard.general.types?.contains(where: {
                    UTType($0.rawValue)?.conforms(to: .image) == true
                }) == true)
        {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }
    override func paste(_ sender: Any?) {
        let payload = ContextDrop.payload(.general)
        if payload.count > 0 {
            dropped?(payload.urls, payload.ids)
            return
        }
        let content = ComposerPaste.content(.general)
        if let text = content.text { insertText(text, replacementRange: selectedRange()) }
        if !content.files.isEmpty { pasted?(content) }
        if content.text == nil && content.files.isEmpty { super.paste(sender) }
    }
    override func draw(_ dirtyRect: NSRect) {
        if showsDropTarget { return }
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        // Native glyph layout and insertion point share the same font, padding and inset.
        let origin = NSPoint(
            x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
            y: textContainerInset.height)
        NSAttributedString(
            string: placeholder,
            attributes: [
                .font: font ?? NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                .foregroundColor: NSColor.placeholderTextColor,
            ]
        ).draw(at: origin)
    }
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        if (modifiers == .control || modifiers == .command),
            event.charactersIgnoringModifiers?.lowercased() == "z"
        {
            if event.modifierFlags.contains(.shift) {
                editingHistory.redo()
            } else {
                editingHistory.undo()
            }
            return
        }
        if specialKey?(event) == true { return }
        super.keyDown(with: event)
    }
    @objc func undo(_ sender: Any?) { editingHistory.undo() }
    @objc func redo(_ sender: Any?) { editingHistory.redo() }
}

@MainActor
private final class ComposerSurface: MTKView {
    var clicked: ((CGPoint) -> Void)?
    var hovered: ((CGPoint?) -> Void)?
    var rightClicked: ((CGPoint) -> Void)?
    private var hoverArea: NSTrackingArea?
    override var mouseDownCanMoveWindow: Bool { false }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseMoved(with event: NSEvent) {
        hovered?(convert(event.locationInWindow, from: nil))
    }
    override func mouseExited(with event: NSEvent) { hovered?(nil) }
    let accessibilityHits = HitAccessibility()
    var dropped: ((ContextDrop.Payload) -> Void)?
    var dragHover: ((String?) -> Void)?
    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) {
        clicked?(convert(event.locationInWindow, from: nil))
    }
    override func rightMouseDown(with event: NSEvent) {
        rightClicked?(convert(event.locationInWindow, from: nil))
    }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let payload = ContextDrop.payload(sender.draggingPasteboard)
        guard payload.count > 0 else {
            dragHover?(nil)
            return []
        }
        dragHover?(ContextDrop.hint(payload))
        return .copy
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { dragHover?(nil) }
    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) { dragHover?(nil) }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dragHover?(nil)
        let payload = ContextDrop.payload(sender.draggingPasteboard)
        guard payload.count > 0 else { return false }
        dropped?(payload)
        return true
    }
}

@MainActor
final class FloatingComposer: NSObject, NSTextViewDelegate {
    private let store: WorkspaceStore
    private let operations: ComposerOperations
    var displayList: DisplayList { renderer.frame }
    var hasAuthoredDraft: Bool { !promptText.isEmpty || !attached.isEmpty }
    var hasDestination: Bool { isVisible }
    var conversationParentID: String? {
        ConversationPlacement.parent(selectedID: parentID, snapshot: store.snapshot)
    }
    var hasUnsentWork: Bool {
        hasAuthoredDraft || pendingAttachments > 0 || voiceDraft != nil || popover != nil
    }
    var protectsDraft: Bool { hasUnsentWork || sending }
    var canMove: Bool { voiceDraft == nil }
    var ownsKeyboard: Bool { surface.window?.firstResponder === editor }
    @discardableResult func undoDockedDraft(redo: Bool = false) -> Bool {
        guard isDocked, isVisible, surface.bounds.height > 0,
            (redo ? editor.undoManager?.canRedo : editor.undoManager?.canUndo) == true
        else { return false }
        if redo { editor.redo(nil) } else { editor.undo(nil) }
        return true
    }
    var mayPresentResults: () -> Bool = { true }
    var canPresentResults: Bool {
        isVisible && ownsKeyboard && hostWindow?.isKeyWindow == true
            && (NSApp.isActive || !isDocked) && popover == nil && mayPresentResults()
    }
    var onFocus: (() -> Void)?
    var onSubmitted: ((String, InputRoute) -> Void)?
    var onClose: (() -> Void)?
    var onDockChanged: (() -> Void)?
    private(set) var isDocked = false
    var preferredDockHeight: Double { preferredHeight(docked: true) }
    private var sessionResourceID: String?
    private var shellContextID: String?
    private var isVisible: Bool {
        isDocked ? (!surface.isHidden && surface.superview != nil && surface.window?.isVisible == true) : panel.isVisible
    }
    private var hostWindow: NSWindow? { surface.window ?? panel }
    private let panel: ComposerPanel
    private let surface: ComposerSurface
    private let renderer: MetalBackend
    private let editor = ComposerTextView()
    private let scroll = NSScrollView()
    var onEscape: () -> Void
    private var draftContext = ComposerDraftContext()
    private var parentID: String? { draftContext.parentID }
    private var observedSelectionID: String?
    private var orchestratorContext = false
    private var suggestions: [ResourceNode] = []
    private var suggestionIndex = 0
    private var mentionRange: NSRange?
    private var overrideRoute: InputRoute?
    private var runningID: String?
    private var implicitContext: Set<String> = []
    private var ready = false
    private var attached: [String] = []
    private var inlineAttachmentIDs: Set<String> = []
    private var dropHint: String?
    private var popover: ChoicePopover?
    private var popoverKind: HitAction?
    private var modelCatalogTask: Task<Void, Never>?
    private struct ModelPickerState: Equatable {
        let provider: String
        let model: ModelDescriptor
        let catalog: [ModelDescriptor]
        let providers: [String]
    }
    private var modelPickerState: ModelPickerState?
    private var modelPickerAnchor: Rect?
    private var currentModelPickerState: ModelPickerState {
        .init(provider: store.selectedProvider, model: store.currentModel,
            catalog: store.availableModels, providers: store.connectedProviders)
    }
    private var completionTask: Task<Void, Never>?
    private var queueContextID: String?
    private var queueSeen: [String: QueuedMessage.Status] = [:]
    private var queueAnimations: [String: Double] = [:]
    private var presentedQueueIDs: Set<String> = []
    private var pendingQueuePresentations: Set<String> = []
    private var reportedQueueFailures: Set<String> = []
    private var lastQueueHeight = 0.0
    private var pendingSends = 0
    private var sending: Bool { pendingSends > 0 }
    private var pendingAttachments = 0
    private struct ArchivedCloseDraft: Equatable {
        let revision: UInt64
        let text: String
        let attachments: [String]
    }
    private var archivedCloseDraft: ArchivedCloseDraft?
    private var attachmentGeneration: UInt64 = 0 {
        didSet {
            endDictationPreview()
            editor.dictationDraftID = UUID()
        }
    }
    private struct VoiceDraft {
        let original: NSAttributedString
        let insertion: DictationInsertion
        var levels: [Float]
        var hypothesis: String
        var flash = UITextChangeFlash()
    }
    private var messageHistory = ComposerMessageHistory()
    private var historyIndex: Int?
    private var voiceDraft: VoiceDraft?
    private var voiceFlashTask: Task<Void, Never>?
    private var draftRevision: UInt64 = 0
    private let globalEscape = GlobalEscape()
    private var visibility = ComposerVisibility()
    private var hideTask: Task<Void, Never>?
    private var restoreDraftOnActivation = false
    private struct Reveal {
        var from: Double
        var to: Double
        var began: Double
        func value(at time: Double) -> Double {
            from + (to - from) * ComposerToolbar.eased((time - began) / 0.28)
        }
    }
    private struct IconChange {
        let previous: IconName
        let current: IconName
        let began: Double
    }
    private var iconChanges: [HitAction: IconChange] = [:]
    private var lastIcons: [HitAction: IconName] = [:]
    private var reveals: [HitAction: Reveal] = [:]
    private var hoveredControl: HitAction?
    private var focusedControl: HitAction?
    private var animationTimer: Timer?
    private var contentLayout: ComposerContentLayout {
        ComposerContentLayout(
            width: surface.bounds.width, height: surface.bounds.height, docked: isDocked,
            attachmentWidths: attachmentWidths, suggestionCount: suggestions.count, hasStatus: false,
            queueCount: visibleQueueEntries.count
        )
    }
    private var attachmentWidths: [Double] {
        attached.map { id in
            let title = store.snapshot.node(id)?.title ?? ComposerAttachmentStyle.fallbackTitle
            return min(
                ComposerAttachmentStyle.maximumWidth,
                max(
                    ComposerAttachmentStyle.minimumWidth,
                    Double(title.count) * ComposerAttachmentStyle.averageCharacterWidth
                        + ComposerAttachmentStyle.horizontalContentWidth))
        }
    }
    private func preferredHeight(docked: Bool) -> Double {
        ComposerContentLayout.preferredHeight(
            width: surface.bounds.width, docked: docked,
            attachmentWidths: attachmentWidths, suggestionCount: suggestions.count, hasStatus: false,
            queueCount: visibleQueueEntries.count
        ) + (ComposerDraftContext.attachmentIDs(in: editor.attributedString()).isEmpty ? 0 : 148)
    }
    private var toolbar: ComposerToolbar {
        ComposerToolbar(
            width: surface.bounds.width, height: surface.bounds.height,
            labels: [
                .attach: ComposerToolbarCopy.attach,
                .route: overrideRoute == nil
                    ? ComposerToolbarCopy.automatic
                    : (overrideRoute == .shell
                        ? ComposerToolbarCopy.shell : ComposerToolbarCopy.model),
                .approval: store.approvalMode.title,
                .model: store.provider(for: parentID) == BuiltinProvider.chatGPTPlan.rawValue
                    ? "ChatGPT plan" : ComposerToolbarCopy.settings,
            ],
            expansion: reveals.mapValues { $0.value(at: CACurrentMediaTime()) },
            hasSendOptions: route == .model && terminalInputID == nil)
    }

    private func setHoveredControl(_ point: CGPoint?) {
        let action = point.flatMap { point in
            toolbar.items.first { $0.rect.contains(point.x, point.y) }?.action
        }
        guard hoveredControl != action else { return }
        hoveredControl = action
        updateToolbarReveal()
    }
    private func updateToolbarReveal() {
        let now = CACurrentMediaTime(),
            reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for action in ComposerToolbar.actions where action != .send {
            let value = reveals[action]?.value(at: now) ?? 0
            let target =
                (action == hoveredControl || action == focusedControl || action == popoverKind)
                ? 1.0 : 0.0
            guard reveals[action]?.to != target else { continue }
            reveals[action] = Reveal(from: reduced ? target : value, to: target, began: now)
        }
        draw()
        startToolbarAnimation()
    }
    private func startToolbarAnimation() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, animationTimer == nil
        else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                guard self.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                else {
                    self.animationTimer?.invalidate()
                    self.animationTimer = nil
                    return
                }
                self.draw()
                if self.reveals.values.allSatisfy({ CACurrentMediaTime() - $0.began >= 0.28 })
                    && self.queueAnimations.values.allSatisfy({ CACurrentMediaTime() - $0 >= 0.28 })
                    && self.iconChanges.values.allSatisfy({ CACurrentMediaTime() - $0.began >= 0.2 }
                    )
                {
                    self.animationTimer?.invalidate()
                    self.animationTimer = nil
                }
            }
        }
        animationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func drawIcon(
        _ icon: IconName, action: HitAction, rect: Rect, ink: Ink, into list: inout DisplayList
    ) {
        let now = CACurrentMediaTime()
        if let previous = lastIcons[action], previous != icon {
            iconChanges[action] = IconChange(previous: previous, current: icon, began: now)
            startToolbarAnimation()
        }
        lastIcons[action] = icon
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            let change = iconChanges[action], now - change.began < 0.2
        else {
            list.commands.append(.icon(rect, icon, ink))
            return
        }
        let t = ComposerToolbar.eased((now - change.began) / 0.2)
        var oldInk = ink
        oldInk.a *= 1 - t
        var newInk = ink
        newInk.a *= t
        list.commands.append(.rotatedIcon(rect, change.previous, oldInk, 0.08 * t))
        let size = rect.width * (0.86 + 0.14 * t)
        let animated = Rect(
            rect.x + (rect.width - size) / 2, rect.y + (rect.height - size) / 2 - 3 * (1 - t), size,
            size)
        list.commands.append(.rotatedIcon(animated, icon, newInk, -0.08 * (1 - t)))
    }

    init(
        store: WorkspaceStore, operations: ComposerOperations? = nil, onEscape: @escaping () -> Void
    ) throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw MetalBackend.RenderError.unavailable
        }
        self.store = store
        self.onEscape = onEscape
        self.operations =
            operations
            ?? ComposerOperations(
                destination: { try await store.orchestratorID() },
                execute: { try await store.execute($0) })
        renderer = try MetalBackend(device: device)
        surface = ComposerSurface(
            frame: NSRect(x: 0, y: 0, width: 900, height: 184), device: device)
        panel = ComposerPanel(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 184),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        do {
            let loaded = try ComposerHistoryArchive.load(from: store.composerHistoryURL)
            messageHistory = loaded.history
            if loaded.preserved != nil { historyPreserved() }
        } catch {
            store.recordNotice(
                kind: .error, title: "Message history is unavailable",
                detail: error.localizedDescription)
        }

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        surface.colorPixelFormat = .bgra8Unorm
        surface.clearColor = MTLClearColorMake(1, 1, 1, 1)
        surface.delegate = renderer
        renderer.beforeDraw = { [weak self] in
            guard let self, self.renderer.frame.width != self.surface.bounds.width
                || self.renderer.frame.height != self.surface.bounds.height else { return }
            self.draw(requestDisplay: false)
        }
        surface.preferredFramesPerSecond = 30
        surface.isPaused = true
        surface.enableSetNeedsDisplay = true
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 24
        surface.layer?.masksToBounds = true
        surface.clicked = { [weak self] point in self?.click(point) }
        surface.rightClicked = { [weak self] point in self?.queueContextMenu(point) }
        surface.hovered = { [weak self] point in self?.setHoveredControl(point) }
        panel.contentView = GlassHost(surface, layered: true, scalesWindow: true)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        editor.focused = { [weak self] in self?.onFocus?() }
        editor.terminalText = { [weak self] text in
            guard let self, let id = self.terminalInputID else { return false }
            self.sendTerminalInput(text, to: id)
            return true
        }
        editor.identifier = DictationDestination.composerIdentifier
        editor.dictationPreview = { [weak self] text, levels in
            self?.previewDictation(text, levels: levels) ?? false
        }
        editor.dictationEnded = { [weak self] in self?.endDictationPreview() }
        editor.authoredAttributes = { [weak self] in
            [.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
             .foregroundColor: self?.editorColor ?? NSColor.textColor]
        }
        editor.allowsUndo = true
        editor.isRichText = true
        editor.importsGraphics = true
        editor.drawsBackground = false
        editor.textColor = .black
        editor.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        editor.insertionPointColor = .black
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.textContainer?.widthTracksTextView = true
        editor.textContainerInset = NSSize(width: 2, height: 4)
        editor.delegate = self
        editor.registerForDraggedTypes([.fileURL, .stingResource, .stingResources])
        editor.dropped = { [weak self] urls, ids in self?.attach(urls: urls, ids: ids) }
        editor.pasted = { [weak self] content in
            guard let self else { return }
            do {
                let directory = self.store.composerHistoryURL.deletingLastPathComponent()
                    .appendingPathComponent("clipboard", isDirectory: true)
                self.attach(urls: try ComposerPaste.save(content.files, in: directory), ids: [])
            } catch {
                self.store.recordNotice(
                    kind: .error, title: "Couldn’t paste", detail: error.localizedDescription)
            }
        }
        editor.dragHover = { [weak self] hint in self?.updateDropHint(hint) }
        surface.registerForDraggedTypes([.fileURL, .stingResource, .stingResources])
        surface.dragHover = { [weak self] hint in self?.updateDropHint(hint) }
        surface.dropped = { [weak self] payload in
            self?.attach(urls: payload.urls, ids: payload.ids)
        }
        editor.specialKey = { [weak self] event in self?.key(event) ?? false }
        scroll.documentView = editor
        surface.addSubview(scroll)
        scroll.frame = NSRect(x: 24, y: 29, width: 852, height: 100)
        editor.frame = NSRect(x: 0, y: 0, width: 852, height: 100)
        NotificationCenter.default.addObserver(
            self, selector: #selector(didActivate), name: NSApplication.didBecomeActiveNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(didDeactivate),
            name: NSApplication.didResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshAppearance), name: DesktopAppearance.changed,
            object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refreshAppearance),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        globalEscape.pressed = { [weak self] in self?.escape() }
        ready = true
        refreshAppearance()
        store.observe(self) { [weak self] in self?.refresh() }
    }
    @objc private func didActivate() {
        defer { if isVisible { refresh() } }
        hideTask?.cancel()
        hideTask = nil
        guard restoreDraftOnActivation else { return }
        restoreDraftOnActivation = false
        guard !isDocked, hasAuthoredDraft || pendingAttachments > 0 else { return }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(editor)
        globalEscape.enable()
        refresh()
    }
    @objc private func didDeactivate() { scheduleBackgroundHide() }
    private func scheduleBackgroundHide() {
        hideTask?.cancel()
        guard !isDocked, panel.isVisible, !NSApp.isActive else { return }
        let delay = visibility.hideDelay(afterLeavingAt: ProcessInfo.processInfo.systemUptime)
        if delay <= 0 {
            hideInBackground()
            return
        }
        hideTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !NSApp.isActive, self.panel.isVisible else { return }
            self.hideInBackground()
        }
    }
    private func hideInBackground() {
        let authored = hasAuthoredDraft || pendingAttachments > 0
        hide()
        restoreDraftOnActivation = authored
    }
    private var referenceColor: NSColor {
        let ink = DesktopAppearance.shared.value.theme.resolve(.accent)
        return NSColor(calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: 1)
    }
    private var editorColor: NSColor {
        let ink = DesktopAppearance.shared.value.theme.resolve(.text)
        return NSColor(calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: 1)
    }
    @objc private func refreshAppearance() {
        panel.appearance = NSAppearance(
            named: !DesktopAppearance.shared.value.theme.isLight ? .darkAqua : .aqua)
        editor.textColor = editorColor
        editor.insertionPointColor = editorColor
        if let storage = editor.textStorage {
            var ranges: [(NSRange, Bool)] = []
            storage.enumerateAttribute(
                .resourceID, in: NSRange(location: 0, length: storage.length)
            ) { value, range, _ in ranges.append((range, value != nil)) }
            for (range, reference) in ranges {
                storage.addAttribute(
                    .foregroundColor, value: reference ? referenceColor : editorColor, range: range)
                if reference {
                    storage.addAttribute(
                        .backgroundColor, value: referenceColor.withAlphaComponent(0.1),
                        range: range)
                }
            }
        }
        editor.typingAttributes = [
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .foregroundColor: editorColor,
        ]
        draw()
    }
    private func prepareContext(targetID: String?, preferredRoute: InputRoute?) {
        observedSelectionID = store.selectedID
        orchestratorContext = targetID == nil
        let target = store.snapshot.node(targetID)
        shellContextID = targetID.flatMap {
            SessionSurface(submittedID: $0, index: store.index)?.shellID
        }
        if let preferredRoute {
            overrideRoute = preferredRoute
        } else if parentID != targetID || !isVisible {
            overrideRoute = target?.execution?.isSession == true ? .shell : nil
        }
        let activeSession = (target?.execution?.sessionID ?? shellContextID).flatMap {
            store.snapshot.node($0)?.status == .running ? $0 : nil
        }
        let destination =
            target?.execution?.isSession == true ? (activeSession ?? targetID) : targetID
        if !isDocked || sessionResourceID != destination || parentID != destination {
            retarget(to: destination)
        }
        let sessionID = activeSession ?? (target?.execution?.isSession == true ? targetID : nil)
        runningID =
            sessionID.flatMap { id in
                store.snapshot.children(of: id).first(where: { $0.status == .running })?.id
            }
            ?? (target?.status == .running && target?.execution?.isSession != true ? targetID : nil)
    }
    func resume(
        in host: NSView, frame: NSRect, session: SessionSurface, preferredRoute: InputRoute?,
        initialText: String? = nil
    ) {
        prepareContext(targetID: session.inputID, preferredRoute: preferredRoute)
        dock(in: host, frame: frame, resourceID: session.inputID, shellID: session.shellID)
        if let initialText { appendDictation(initialText) }
    }
    func show(
        relativeTo window: NSWindow?, targetID: String?, preferredRoute: InputRoute? = nil,
        initialText: String? = nil
    ) {
        restoreDraftOnActivation = false
        hideTask?.cancel()
        hideTask = nil
        if isDocked, sessionResourceID == targetID {
            surface.isHidden = false
            if let preferredRoute { overrideRoute = preferredRoute }
            if let initialText { appendDictation(initialText) }
            focusEditor()
            return
        }
        if isDocked {
            surface.removeFromSuperview()
            isDocked = false
            onDockChanged?()
        }
        surface.isHidden = false
        sessionResourceID = nil
        shellContextID = nil
        if surface.window !== panel {
            panel.contentView = GlassHost(surface, layered: true, scalesWindow: true)
        }
        prepareContext(targetID: targetID, preferredRoute: preferredRoute)
        if let initialText { appendDictation(initialText) }
        if !panel.isVisible {
            let screen =
                window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
            let anchor = window?.frame ?? screen
            let width = min(900, min(screen.width - 64, anchor.width - 48))
            let x = min(screen.maxX - width - 24, max(screen.minX + 24, anchor.midX - width / 2))
            let y = max(screen.minY + 24, min(screen.maxY - 208, anchor.minY + 34))
            let scale = DesktopAppearance.shared.value.textScale
            let height = ComposerContentLayout.preferredHeight(
                width: width / scale, docked: false,
                attachmentWidths: attachmentWidths, suggestionCount: suggestions.count,
                hasStatus: false, queueCount: visibleQueueEntries.count)
            (panel.contentView as? GlassHost)?.setLogicalContentSize(
                NSSize(width: width / scale, height: height))
            panel.setFrameOrigin(NSPoint(x: x, y: y))
            resizeEditor()
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(editor)
        globalEscape.enable()
        refresh()
    }
    /// Move the same editor into the session pane; no draft copy or second input owner.
    func dock(
        in host: NSView, frame: NSRect, resourceID: String, shellID: String?, focus: Bool = true
    ) {
        let preservesContext = isDocked && sessionResourceID == resourceID && parentID == resourceID
        if sessionResourceID != resourceID, parentID != resourceID {
            overrideRoute = resourceID == shellID ? .shell : nil
        }
        if isDocked, surface.superview === host, !focus {
            sessionResourceID = resourceID
            shellContextID = shellID
            if !preservesContext { bindSession(resourceID) }
            layoutDock(frame)
            return
        }
        restoreDraftOnActivation = false
        hideTask?.cancel()
        hideTask = nil
        globalEscape.disable()
        popover?.close()
        popover = nil
        popoverKind = nil
        panel.orderOut(nil)
        surface.removeFromSuperview()
        panel.contentView = nil
        isDocked = true
        sessionResourceID = resourceID
        shellContextID = shellID
        surface.autoresizingMask = []
        surface.isHidden = false
        host.addSubview(surface)
        if !preservesContext { bindSession(resourceID) }
        layoutDock(frame)
        if focus { focusEditor() }
    }
    func bindSession(_ id: String) {
        if parentID != id { attachmentGeneration &+= 1 }
        sessionResourceID = id
        guard let storage = editor.textStorage else { return }
        let draft = draftContext.retarget(
            parentID: id, reference: nil, draft: storage, hasAttachments: !attached.isEmpty)
        storage.setAttributedString(draft)
        editor.setSelectedRange(NSRange(location: storage.length, length: 0))
        editor.typingAttributes = [
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .foregroundColor: editorColor,
        ]
    }
    func layoutDock(_ frame: NSRect) {
        guard isDocked else { return }
        guard surface.frame != frame || surface.bounds.size != frame.size else { return }
        surface.frame = frame
        surface.bounds = NSRect(origin: .zero, size: frame.size)
        surface.layer?.cornerRadius = 0
        resizeEditor()
        draw()
    }
    func setDockHidden(_ hidden: Bool) {
        if isDocked { surface.isHidden = hidden }
    }
    private func focusEditor() {
        hostWindow?.makeKeyAndOrderFront(nil)
        hostWindow?.makeFirstResponder(editor)
    }
    private func restoreEditorFocus() {
        let previous = hostWindow
        Task { @MainActor [weak self, weak previous] in
            await Task.yield()
            guard let self, let previous, self.hostWindow === previous, self.isVisible,
                self.popover == nil, self.mayPresentResults(),
                (NSApp.isActive || (!self.isDocked && previous.isKeyWindow)),
                (NSApp.keyWindow == nil || NSApp.keyWindow === previous)
            else { return }
            self.focusEditor()
        }
    }
    func appendDictation(_ text: String) {
        let separator = editor.string.isEmpty || editor.string.hasSuffix(" ") ? "" : " "
        editor.insertDraftText(
            separator + text,
            replacementRange: NSRange(location: (editor.string as NSString).length, length: 0))
        draw()
    }
    private func previewDictation(_ text: String, levels: [Float]) -> Bool {
        guard isVisible else { return false }
        if voiceDraft == nil {
            // NSTextView may return its live text storage. Keep an immutable snapshot
            // so partial hypotheses cannot change the text restored before commit.
            voiceDraft = VoiceDraft(
                original: NSAttributedString(attributedString: editor.attributedString()),
                insertion: DictationInsertion(
                    original: editor.string, range: editor.selectedRange()),
                levels: levels, hypothesis: "")
            suggestions = []
            mentionRange = nil
            popover?.close()
            popover = nil
            popoverKind = nil
            editor.isEditable = false
        }
        guard var draft = voiceDraft else { return false }
        draft.levels = levels
        let changed = draft.hypothesis != text
        if changed || editor.string == draft.original.string {
            let value = NSMutableAttributedString(attributedString: draft.original)
            if !text.isEmpty {
                value.replaceCharacters(
                    in: draft.insertion.range,
                    with: NSAttributedString(
                        string: draft.insertion.replacement(for: text),
                        attributes: [
                            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                            .foregroundColor: editorColor,
                        ]))
            }
            editor.textStorage?.setAttributedString(value)
            editor.setSelectedRange(
                NSRange(
                    location: min(
                        value.length,
                        draft.insertion.range.location
                            + draft.insertion.replacement(for: text).utf16.count), length: 0))
            editor.scrollRangeToVisible(editor.selectedRange())
        }
        draft.flash.update(
            text, at: CACurrentMediaTime(),
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        draft.hypothesis = text
        voiceDraft = draft
        if changed {
            voiceFlashTask?.cancel()
            voiceFlashTask = nil
            if refreshDictationFlash() {
                voiceFlashTask = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                        guard let self else { return }
                        if !self.refreshDictationFlash() { return }
                    }
                }
            }
        }
        draw()
        return true
    }
    @discardableResult
    private func refreshDictationFlash() -> Bool {
        guard let draft = voiceDraft, let storage = editor.textStorage else { return false }
        let replacement = draft.insertion.replacement(for: draft.hypothesis)
        let range = NSRange(
            location: draft.insertion.range.location, length: replacement.utf16.count)
        guard NSMaxRange(range) <= storage.length else { return false }
        storage.addAttribute(.foregroundColor, value: editorColor, range: range)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return false }
        let leading = (replacement as NSString).range(of: draft.hypothesis).location
        guard leading != NSNotFound else { return false }
        let highlights = draft.flash.highlights(at: CACurrentMediaTime())
        for highlight in highlights {
            let color =
                editorColor.blended(withFraction: highlight.amount, of: referenceColor)
                ?? referenceColor
            storage.addAttribute(
                .foregroundColor, value: color,
                range: NSRange(
                    location: range.location + leading + highlight.range.location,
                    length: highlight.range.length))
        }
        return !highlights.isEmpty
    }
    private func endDictationPreview() {
        voiceFlashTask?.cancel()
        voiceFlashTask = nil
        guard let draft = voiceDraft else { return }
        voiceDraft = nil
        editor.textStorage?.setAttributedString(draft.original)
        editor.setSelectedRange(draft.insertion.range)
        editor.isEditable = true
        draw()
    }
    private func historyPreserved() {
        store.recordNotice(
            kind: .error, title: "Earlier message history is unavailable",
            detail: "The original file has been kept. New messages will be saved normally.")
    }
    @discardableResult
    private func saveHistory(text: String, attachments: [String]) -> Bool {
        let previous = messageHistory
        // Keep a recoverable in-memory entry even if persistence is unavailable.
        messageHistory.record(text: text, attachments: attachments)
        do {
            let saved = try ComposerHistoryArchive.record(
                text: text, attachments: attachments, merging: previous,
                at: store.composerHistoryURL)
            messageHistory = saved.history
            if saved.preserved != nil { historyPreserved() }
            return true
        } catch {
            store.error = "Couldn’t save message history: " + error.localizedDescription
            return false
        }
    }

    @discardableResult
    private func closeSavingDraft() -> Bool {
        guard clearSavedDraft() else { return false }
        hide()
        onClose?()
        return true
    }

    func clearSavedDraft() -> Bool {
        guard prepareToClose() else { return false }
        attachmentGeneration &+= 1
        draftRevision &+= 1
        editor.string = ""
        editor.undoManager?.removeAllActions()
        attached = []
        historyIndex = nil
        return true
    }

    /// Window/application closure can be cancelled by another editor. Archive
    /// this draft without clearing it, and do not append it again on a retry.
    func prepareToClose() -> Bool {
        endDictationPreview()
        guard pendingAttachments == 0 else {
            store.recordNotice(
                kind: .error, title: "Attachments are still loading",
                detail: "Wait for attachments to finish before closing this window.")
            return false
        }
        return archiveDraftForClose()
    }

    /// Pending files belong to the current draft destination until attachment completes.
    func prepareToChangeDestination(to destination: String?) -> Bool {
        destination == parentID || prepareToChangeDestination()
    }

    func prepareToChangeDestination() -> Bool {
        guard pendingAttachments == 0 else {
            store.recordNotice(
                kind: .error, title: "Attachments are still loading",
                detail: "Wait for attachments to finish before changing the draft’s destination.")
            return false
        }
        return true
    }

    private func archiveDraftForClose() -> Bool {
        let draft = ArchivedCloseDraft(
            revision: draftRevision, text: promptText, attachments: attached)
        guard draft != archivedCloseDraft else { return true }
        guard !draft.text.isEmpty || !draft.attachments.isEmpty else {
            archivedCloseDraft = draft
            return true
        }
        guard saveHistory(text: draft.text, attachments: draft.attachments) else { return false }
        archivedCloseDraft = draft
        return true
    }

    private func restoreHistory(_ index: Int) {
        guard messageHistory.entries.indices.contains(index) else { return }
        restoreHistory(messageHistory.entries[index])
    }
    private func restoreHistory(_ entry: ComposerMessageHistory.Entry) {
        if historyIndex == nil, hasAuthoredDraft,
            !saveHistory(text: promptText, attachments: attached)
        {
            return
        }
        attachmentGeneration &+= 1
        draftRevision &+= 1
        editor.typingAttributes = [
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .foregroundColor: editorColor,
        ]
        editor.insertDraftText(
            entry.text,
            replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        editor.breakUndoCoalescing()
        attached = entry.attachments.filter { store.snapshot.node($0) != nil }
        insertImagePreviews(for: attached)
        historyIndex = messageHistory.entries.firstIndex(of: entry)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        updateSuggestions()
        layoutPanel()
        focusEditor()
    }

    private func showMessageHistory(anchor: Rect) {
        popover?.close()
        popover = nil
        let selected = historyIndex.flatMap {
            messageHistory.entries.indices.contains($0) ? messageHistory.entries[$0] : nil
        }
        do {
            let loaded = try ComposerHistoryArchive.load(from: store.composerHistoryURL)
            messageHistory.merge(loaded.history)
            historyIndex = selected.flatMap { messageHistory.entries.firstIndex(of: $0) }
            if loaded.preserved != nil { historyPreserved() }
        } catch {
            store.recordNotice(
                kind: .error, title: "Message history is unavailable",
                detail: error.localizedDescription)
        }
        guard !messageHistory.entries.isEmpty else { return }
        do {
            let entries = messageHistory.entries
            popover = try ChoicePopover(
                title: "Message history",
                choices: entries.map {
                    PopoverChoice(
                        title: $0.text.isEmpty
                            ? "Attachments" : $0.text.replacingOccurrences(of: "\n", with: " "),
                        detail: $0.date.formatted(date: .abbreviated, time: .shortened))
                },
                choose: { [weak self] index in
                    guard entries.indices.contains(index) else { return }
                    self?.restoreHistory(entries[index])
                },
                dismissed: { [weak self] in
                    self?.popover = nil
                    self?.restoreEditorFocus()
                })
            popover?.show(
                above: NSRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height),
                in: surface)
        } catch { store.error = error.localizedDescription }
    }

    /// Suspend presentation without abandoning the draft or its pending attachments.
    /// Closing, replacing, retargeting, and sending a draft invalidate attachment
    /// ownership at their respective transitions instead.
    func hide() {
        completionTask?.cancel()
        completionTask = nil
        restoreDraftOnActivation = false
        endDictationPreview()
        editor.dictationDraftID = UUID()
        hideTask?.cancel()
        hideTask = nil
        globalEscape.disable()
        popoverKind = nil
        animationTimer?.invalidate()
        animationTimer = nil
        focusedControl = nil
        hoveredControl = nil
        reveals = [:]
        modelCatalogTask?.cancel()
        popover?.close()
        popover = nil
        panel.orderOut(nil)
        suggestions = []
        store.highlightedID = nil
        if isDocked {
            surface.removeFromSuperview()
            isDocked = false
            onDockChanged?()
        }
    }
    func useOrchestrator() {
        orchestratorContext = true
        if promptText.isEmpty && attached.isEmpty { overrideRoute = nil }
        retarget(to: nil)
        draw()
    }
    func refresh() {
        refreshQueue()
        if popoverKind == .model, popover != nil, let anchor = modelPickerAnchor,
            modelPickerState != currentModelPickerState
        {
            showPopover(.model, anchor: anchor, refreshing: true)
        }
        if voiceDraft != nil {
            draw()
            return
        }
        if isVisible && sessionResourceID == nil {
            if observedSelectionID != store.selectedID {
                observedSelectionID = store.selectedID
                orchestratorContext = false
            }
            injectScopeReference()
        }
        draw()
    }
    private func resizeEditor() {
        let frame = contentLayout.editor
        scroll.frame = NSRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
        editor.frame.size.width = scroll.contentSize.width
    }
    private var attachmentChips: [(id: String, rect: Rect)] {
        Array(zip(attached, contentLayout.attachments))
    }
    private func updateDropHint(_ hint: String?) {
        dropHint = hint
        // A single destination, including the text area. Keep its feedback unobscured.
        editor.showsDropTarget = hint != nil
        editor.needsDisplay = true
        draw()
    }
    private func layoutPanel() {
        if isDocked {
            onDockChanged?()
            resizeEditor()
            draw()
            return
        }
        let height = preferredHeight(docked: false)
        let physicalHeight = ceil(height * DesktopAppearance.shared.value.textScale)
        var frame = panel.frame
        frame.origin.y -= physicalHeight - frame.height
        frame.size.height = physicalHeight
        panel.setFrame(frame, display: true, animate: false)
        resizeEditor()
        draw()
    }
    private var promptText: String {
        ComposerDraftContext.promptText(in: editor.attributedString())
    }
    private func retarget(to id: String?, pin: Bool = false) {
        if parentID != id {
            attachmentGeneration &+= 1
            runningID = nil
        }
        guard let storage = editor.textStorage else { return }
        let target = store.snapshot.node(id)
        let draft = draftContext.retarget(
            parentID: id, reference: target.map { .init(id: $0.id, title: $0.title) },
            draft: storage, hasAttachments: !attached.isEmpty, pin: pin,
            attributes: [
                .foregroundColor: referenceColor,
                .backgroundColor: referenceColor.withAlphaComponent(0.1),
                .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            ])
        storage.setAttributedString(draft)
        implicitContext = []
        editor.setSelectedRange(NSRange(location: storage.length, length: 0))
        editor.typingAttributes = [
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .foregroundColor: editorColor,
        ]
        draftRevision &+= 1
    }
    private func injectScopeReference(force: Bool = false) {
        // Passive tree changes must preserve both sides of the draft's edit history.
        if !force, editor.window?.firstResponder === editor,
            let history = editor.undoManager, history.canUndo || history.canRedo
        {
            return
        }
        let previousParentID = parentID
        let selectedID = orchestratorContext ? nil : store.selectedID
        let target = store.snapshot.node(selectedID)
        guard let storage = editor.textStorage,
            let replacement = draftContext.follow(
                parentID: selectedID,
                reference: target.map { .init(id: $0.id, title: $0.title) }, draft: storage,
                hasAttachments: !attached.isEmpty, force: force,
                attributes: [
                    .foregroundColor: referenceColor,
                    .backgroundColor: referenceColor.withAlphaComponent(0.1),
                    .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                ])
        else { return }
        if previousParentID != parentID { attachmentGeneration &+= 1 }
        guard replacement != editor.attributedString() else { return }
        storage.setAttributedString(replacement)
        implicitContext = []
        editor.setSelectedRange(NSRange(location: storage.length, length: 0))
        editor.typingAttributes = [
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .foregroundColor: editorColor,
        ]
    }
    var executionResourceID: String? { shellContextID ?? parentID }
    private var location: CommandLocation {
        CommandLocation.resolve(
            resourceID: executionResourceID, index: store.index,
            localFallback: store.workingDirectory)
    }
    private var terminalInputID: String? {
        guard voiceDraft == nil, promptText.isEmpty, attached.isEmpty, pendingAttachments == 0,
            InputRouter.acceptsTerminalInput(overrideRoute: overrideRoute)
        else { return nil }
        if let runningID, let node = store.snapshot.node(runningID),
            node.status == .running, node.execution?.sessionID != nil
        {
            return runningID
        }
        guard let shellContextID else { return nil }
        return store.snapshot.children(of: shellContextID).first {
            $0.status == .running && $0.execution?.sessionID == shellContextID
        }?.id
    }
    private var terminalInputTask: Task<Void, Never>?
    private func sendTerminalInput(_ text: String, to id: String) {
        let previous = terminalInputTask
        terminalInputTask = Task {
            await previous?.value
            do { try await store.engine.writeShellInput(resourceID: id, text: text) } catch {
                store.error = error.localizedDescription
            }
        }
    }
    private var route: InputRoute {
        if terminalInputID != nil { return .shell }
        if overrideRoute == nil, !attached.isEmpty { return .model }
        if let overrideRoute { return overrideRoute }
        if ChatCompactionCommand.matches(promptText) || TaskChatCommand.parse(promptText) != nil { return .model }
        let task = parentID.flatMap { AgentTask.owner(of: $0, index: store.index)?.task }
        if task?.isolation != nil { return .model }
        return InputRouter.route(
            promptText, directory: location.isRemote ? store.workingDirectory : location.directory,
            prefersModel: task != nil)
    }
    private var allowsAutomaticShellLookup: Bool {
        overrideRoute == nil && attached.isEmpty
            && parentID.flatMap { AgentTask.owner(of: $0, index: store.index) } == nil
            && TaskChatCommand.parse(promptText) == nil && !ChatCompactionCommand.matches(promptText)
    }

    private var canCompleteShell: Bool {
        if route == .shell { return true }
        return allowsAutomaticShellLookup && suggestions.isEmpty
            && InputRouter.isPartialCommand(promptText)
    }

    private func draw(requestDisplay: Bool = true) {
        guard ready else { return }
        resizeEditor()
        editor.placeholder =
            terminalInputID != nil
            ? "Type to send input · Control-C to interrupt"
            : "Message or command…  @ to reference"
        let w = surface.bounds.width, h = surface.bounds.height
        let geometry = contentLayout
        var list = DisplayList(width: w, height: h)
        let dark = Ink.text, muted = Ink.muted
        SessionLayout.drawInputBackground(in: Rect(0, 0, w, h), docked: isDocked, into: &list)
        for (id, rect) in attachmentChips {
            let title = store.snapshot.node(id)?.title ?? ComposerAttachmentStyle.fallbackTitle
            list.commands.append(.rounded(rect, 7, .raised))
            list.text(title, rect.x + 9, rect.y + 7, rect.width - 34, size: 10, ink: dark)
            list.commands.append(
                .icon(Rect(rect.x + rect.width - 20, rect.y + 8, 10, 10), .close, muted))
            list.hits.append(
                HitRegion(
                    Rect(rect.x + rect.width - 28, rect.y, 28, rect.height), .detach, id,
                    accessibility: .init(label: "Remove attachment, " + title)))
        }
        list.commands.append(.icon(geometry.close.inset(max(0, (geometry.close.width - 12) / 2)), .close, muted))
        list.hits.append(HitRegion(geometry.close, .close))
        ComposerQueue.draw(visibleQueueEntries, in: geometry.queue,
            progress: queueAnimations.mapValues {
                NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1
                    : ComposerToolbar.eased((CACurrentMediaTime() - $0) / 0.28)
            }, into: &list)
        let isRunning = activeComposerRunID != nil
        let hasMessage = !promptText.isEmpty || !attached.isEmpty
        toolbar.drawSendOptions(automatic: store.settings.value.autoQueue,
            focused: focusedControl == .queueAuto, into: &list)
        for item in toolbar.items {
            let rect = item.rect
            if item.action == .send {
                let available =
                    voiceDraft == nil
                    && (isRunning
                        || ((!promptText.isEmpty || (!attached.isEmpty && route == .model))
                            && pendingAttachments == 0))
                var fill = Ink.text
                if !available { fill.a = 0.3 }
                list.commands.append(.ellipse(rect, fill))
                drawIcon(
                    isRunning && !hasMessage ? .stop : .send, action: .send, rect: item.iconRect,
                    ink: .onPrimary,
                    into: &list)
                if available {
                    let label: String
                    if isRunning && !hasMessage {
                        label = "Stop current run"
                    } else if sending || isRunning {
                        label = "Queue follow-up"
                    } else {
                        label = "Send message"
                    }
                    list.hits.append(.init(rect, .send, accessibility: .init(label: label)))
                }
                continue
            }
            if item.expansion > 0.01 {
                var fill = Ink.raised
                fill.a = item.expansion
                list.commands.append(.rounded(rect, 12, fill))
            }
            let icon: IconName
            switch item.action {
            case .attach: icon = .add
            case .route: icon = route == .shell ? .process : .conversation
            case .approval: icon = store.approvalMode == .ask ? .hand : .shield
            default: icon = .settings
            }
            drawIcon(icon, action: item.action, rect: item.iconRect, ink: .text, into: &list)
            item.drawLabel(into: &list)
            if focusedControl == item.action {
                list.commands.append(.roundedStroke(rect.inset(-2), 14, 1.5, .accent))
            }
            list.hits.append(.init(rect, item.action))
        }
        if let draft = voiceDraft {
            VoiceWaveform.draw(draft.levels, in: toolbar.voiceRect, into: &list)
        } else if toolbar.voiceRect.width >= 64 {
            list.commands.append(.centerText(toolbar.voiceRect, "History", ComposerToolbar.labelFontSize, .muted, false))
            list.hits.append(.init(toolbar.voiceRect, .composerHistory))
        }
        for (i, item) in suggestions.enumerated() {
            let rect = geometry.suggestions[i]
            if i == suggestionIndex { list.fill(rect, .selected) }
            list.text(
                "@" + item.title, rect.x + 10, rect.y + 5, rect.width - 135, size: 12, ink: dark)
            list.text(
                item.content.kind.rawValue, rect.x + rect.width - 110, rect.y + 6, 100, size: 10,
                ink: muted)
            list.hits.append(HitRegion(rect, .mention, String(i)))
        }
        if let hint = dropHint {
            let target = geometry.dropTarget
            list.commands.append(.rounded(target, 14, .selected))
            list.commands.append(.roundedStroke(target, 14, 1.5, Ink(0.16, 0.57, 0.78)))
            list.commands.append(.icon(Rect(w / 2 - 12, target.y + 16, 24, 24), .add, dark))
            list.text(hint, 32, target.y + 49, w - 64, size: 14, ink: dark)
            list.text(
                "Drop to add context · your draft stays here", 32, target.y + 73, w - 64, size: 11,
                ink: muted)
        }
        renderer.frame = list
        surface.accessibilityHits.update(view: surface, hits: list.hits) { [weak self] hit in
            self?.click(
                CGPoint(x: hit.rect.x + hit.rect.width / 2, y: hit.rect.y + hit.rect.height / 2))
        }
        if requestDisplay { surface.needsDisplay = true }
    }
    func textDidChange(_ notification: Notification) {
        let current = ComposerDraftContext.attachmentIDs(in: editor.attributedString())
        attached.removeAll { inlineAttachmentIDs.contains($0) && !current.contains($0) }
        for id in current where !attached.contains(id) { attached.append(id) }
        inlineAttachmentIDs = Set(current)
        historyIndex = nil
        completionTask?.cancel()
        completionTask = nil
        if focusedControl != nil {
            focusedControl = nil
            updateToolbarReveal()
        }
        draftRevision &+= 1
        visibility.edited(at: ProcessInfo.processInfo.systemUptime)
        if !NSApp.isActive { scheduleBackgroundHide() }
        editor.needsDisplay = true
        updateSuggestions()
    }
    private func updateSuggestions() {
        let text = editor.string as NSString
        let caret = min(editor.selectedRange().location, text.length)
        let before = text.substring(to: caret)
        suggestions = []
        mentionRange = nil
        if route == .shell {
            store.highlightedID = nil
            layoutPanel()
            return
        }
        if let at = before.lastIndex(of: "@") {
            let offset = before[..<at].utf16.count
            let isAlreadyMention =
                offset < editor.textStorage!.length
                && editor.textStorage!.attribute(.resourceID, at: offset, effectiveRange: nil)
                    != nil
            let query = String(before[before.index(after: at)...])
            if !isAlreadyMention && !query.contains("\n") && query.count < 60 {
                suggestions = Array(
                    store.snapshot.nodes.filter {
                        query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                    }.prefix(6))
                mentionRange = NSRange(location: offset, length: caret - offset)
            }
        }
        suggestionIndex = min(suggestionIndex, max(0, suggestions.count - 1))
        store.highlightedID = suggestions.isEmpty ? nil : suggestions[suggestionIndex].id
        layoutPanel()
    }
    private func acceptMention(_ index: Int) {
        draftRevision &+= 1
        guard suggestions.indices.contains(index), let range = mentionRange else { return }
        let node = suggestions[index]
        let label = "@" + node.title
        let token = NSMutableAttributedString(
            string: label,
            attributes: [
                .resourceID: node.id, .foregroundColor: referenceColor,
                .backgroundColor: referenceColor.withAlphaComponent(0.1),
                .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            ])
        token.append(
            NSAttributedString(
                string: " ",
                attributes: [
                    .foregroundColor: editorColor,
                    .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                ]))
        editor.textStorage?.replaceCharacters(in: range, with: token)
        editor.setSelectedRange(NSRange(location: range.location + token.length, length: 0))
        editor.typingAttributes = [
            .foregroundColor: editorColor,
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
        ]
        updateSuggestions()
    }
    private func escape() {
        if let popover {
            popover.close()
            self.popover = nil
            return
        }
        if NSApp.isActive, let key = NSApp.keyWindow, key !== hostWindow,
            key.identifier != .stingWorkspace
        {
            key.performClose(nil)
            return
        }
        if !suggestions.isEmpty {
            suggestions = []
            mentionRange = nil
            store.highlightedID = nil
            layoutPanel()
            return
        }
        let active = NSApp.isActive
        guard closeSavingDraft() else { return }
        if active { onEscape() }
    }
    private func key(_ event: NSEvent) -> Bool {
        // The global dictation controller owns Escape while an utterance is active.
        if voiceDraft != nil { return event.keyCode != 53 }
        if let id = terminalInputID, !event.modifierFlags.contains(.command) {
            let text: String?
            if event.modifierFlags.contains(.control),
                let scalar = event.charactersIgnoringModifiers?.lowercased().unicodeScalars.first,
                (64...127).contains(scalar.value)
            {
                text = String(Unicode.Scalar(scalar.value & 31)!)
            } else {
                switch event.keyCode {
                case 36, 76: text = "\r"
                case 48: text = "\t"
                case 51: text = "\u{7f}"
                case 53: text = "\u{1b}"
                case 123: text = "\u{1b}[D"
                case 124: text = "\u{1b}[C"
                case 125: text = "\u{1b}[B"
                case 126: text = "\u{1b}[A"
                case 115: text = "\u{1b}[H"
                case 119: text = "\u{1b}[F"
                case 116: text = "\u{1b}[5~"
                case 121: text = "\u{1b}[6~"
                case 117: text = "\u{1b}[3~"
                default: text = nil
                }
            }
            if let text {
                sendTerminalInput(text, to: id)
                return true
            }
        }
        if event.keyCode == 53 {
            if focusedControl != nil {
                focusedControl = nil
                updateToolbarReveal()
            } else {
                escape()
            }
            return true
        }
        if event.keyCode == 48, canCompleteShell, focusedControl == nil,
            event.modifierFlags.intersection([.shift, .command, .control, .option]).isEmpty
        {
            completeShell()
            return true
        }
        if !suggestions.isEmpty {
            if event.keyCode == 125 {
                suggestionIndex = (suggestionIndex + 1) % suggestions.count
                store.highlightedID = suggestions[suggestionIndex].id
                draw()
                return true
            }
            if event.keyCode == 126 {
                suggestionIndex = (suggestionIndex + suggestions.count - 1) % suggestions.count
                store.highlightedID = suggestions[suggestionIndex].id
                draw()
                return true
            }
            if event.keyCode == 36 || event.keyCode == 48 {
                acceptMention(suggestionIndex)
                return true
            }
        }
        if event.keyCode == 126, focusedControl == nil,
            event.modifierFlags.intersection([.shift, .command, .control, .option]).isEmpty,
            promptText.isEmpty || (historyIndex != nil && editor.selectedRange().location == 0)
        {
            let next = (historyIndex ?? -1) + 1
            if messageHistory.entries.indices.contains(next) { restoreHistory(next) }
            return true
        }
        if event.keyCode == 48 {
            let actions = toolbar.focusActions
            if let focusedControl, let index = actions.firstIndex(of: focusedControl) {
                let next = index + (event.modifierFlags.contains(.shift) ? -1 : 1)
                self.focusedControl = actions.indices.contains(next) ? actions[next] : nil
            } else {
                focusedControl = event.modifierFlags.contains(.shift) ? actions.last : actions.first
            }
            updateToolbarReveal()
            return true
        }
        if let focusedControl, [36, 49].contains(event.keyCode),
            let rect = toolbar.rect(for: focusedControl)
        {
            click(CGPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2))
            return true
        }
        if event.keyCode == 36 && !event.modifierFlags.contains(.shift) {
            submit()
            return true
        }
        return false
    }
    private func completeShell() {
        guard completionTask == nil, editor.selectedRange().length == 0 else { return }
        let original = editor.string, selection = editor.selectedRange(), revision = draftRevision,
            resourceID = executionResourceID
        let source = NSMutableString(string: original)
        editor.attributedString().enumerateAttribute(
            .stingAutomaticReference, in: NSRange(location: 0, length: source.length)
        ) { value, range, _ in
            if value != nil {
                source.replaceCharacters(
                    in: range, with: String(repeating: " ", count: range.length))
            }
        }
        let input = source as String, directory = location.directory
        completionTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled { self.completionTask = nil }
            }
            do {
                let result = try await self.store.engine.completeShell(
                    resourceID: resourceID, directory: directory, text: input,
                    cursor: selection.location)
                guard !Task.isCancelled, self.isVisible, self.canCompleteShell,
                    self.draftRevision == revision,
                    self.editor.string == original, self.editor.selectedRange() == selection,
                    self.executionResourceID == resourceID
                else { return }
                let range = NSRange(location: result.start, length: result.length)
                guard range.location >= 0,
                    NSMaxRange(range) <= (self.editor.textStorage?.length ?? 0)
                else { return }
                if let replacement = result.replacement {
                    self.editor.insertDraftText(replacement, replacementRange: range)
                } else if !result.candidates.isEmpty {
                    self.popover?.close()
                    self.popover = try ChoicePopover(
                        title: "Shell completions",
                        choices: result.candidates.map { .init(title: $0, detail: "") },
                        tabSelects: true,
                        choose: { [weak self] index in
                            guard let self, self.editor.string == original,
                                self.draftRevision == revision,
                                result.candidates.indices.contains(index)
                            else { return }
                            self.editor.insertDraftText(
                                result.candidates[index], replacementRange: range)
                        },
                        dismissed: { [weak self] in
                            self?.popover = nil
                            self?.restoreEditorFocus()
                        })
                    self.popover?.show(above: self.scroll.frame, in: self.surface)
                } else {
                    NSSound.beep()
                }
            } catch is CancellationError {} catch {
                if !Task.isCancelled, self.draftRevision == revision {
                    self.store.recordNotice(
                        kind: .error, title: "Couldn’t complete command",
                        detail: error.localizedDescription)
                }
            }
        }
    }
    private func click(_ point: CGPoint) {
        guard isVisible else { return }
        if voiceDraft != nil { return }
        guard let hit = renderer.frame.hit(x: point.x, y: point.y) else {
            focusEditor()
            return
        }
        switch hit.action {
        case .connections: store.perform(.proxies)
        case .close: closeSavingDraft()
        case .queueAuto: showPopover(.queueAuto, anchor: hit.rect)
        case .queueMessage: showQueueActions(id: hit.value, anchor: hit.rect)
        case .queueList: showQueueList(anchor: hit.rect)
        case .composerHistory: showMessageHistory(anchor: hit.rect)
        case .composerDestination: showDestinationPicker(anchor: hit.rect)
        case .send:
            if let id = activeComposerRunID,
                promptText.isEmpty, attached.isEmpty
            {
                store.send(.cancel(id: id))
            } else {
                submit()
            }
        case .mention: if let i = Int(hit.value) { acceptMention(i) }
        case .attach:
            focusedControl = nil
            updateToolbarReveal()
            let picker = NSOpenPanel()
            picker.allowsMultipleSelection = true
            picker.canChooseDirectories = true
            picker.prompt = "Add context"
            if picker.runModal() == .OK { attach(urls: picker.urls, ids: []) }
        case .detach:
            draftRevision &+= 1
            if let storage = editor.textStorage {
                var ranges: [NSRange] = []
                storage.enumerateAttribute(
                    .stingComposerAttachment, in: NSRange(location: 0, length: storage.length)
                ) { value, range, _ in
                    if value as? String == hit.value { ranges.append(range) }
                }
                for range in ranges.reversed() {
                    editor.insertDraftText("", replacementRange: range)
                }
            }
            attached.removeAll { $0 == hit.value }
            layoutPanel()
        case .route, .model, .approval: showPopover(hit.action, anchor: hit.rect)
        default: break
        }
    }
    private func showPopover(
        _ kind: HitAction, anchor: Rect, refreshing: Bool = false
    ) {
        if !refreshing {
            popover?.close()
            popover = nil
            popoverKind = kind
            updateToolbarReveal()
        }
        let choices: [PopoverChoice], title: String
        let availableModels = store.availableModels
        let otherProviders = store.connectedProviders.filter { $0 != store.selectedProvider }
        if kind == .model {
            modelPickerState = currentModelPickerState
            modelPickerAnchor = anchor
        }
        switch kind {
        case .queueAuto:
            title = "Follow-up handling"
            choices = [
                PopoverChoice(title: "Wait for current reply",
                    detail: "Send each follow-up after the current work finishes",
                    selected: !store.settings.value.autoQueue),
                PopoverChoice(title: "Automatic",
                    detail: "Choose Update, Wait, Interrupt or Subtask based on the new message",
                    selected: store.settings.value.autoQueue),
            ]
        case .approval:
            title = "How should actions be approved?"
            choices = ApprovalMode.allCases.map {
                PopoverChoice(
                    title: $0.title, detail: $0.detail, selected: $0 == store.approvalMode)
            }
        case .route:
            title = "Input mode"
            choices = [
                PopoverChoice(
                    title: "Automatic", detail: "Run valid shell commands; send other text to the model",
                    selected: overrideRoute == nil),
                PopoverChoice(
                    title: "Shell command", detail: "Run commands or send input to a running program",
                    selected: overrideRoute == .shell),
                PopoverChoice(
                    title: "Message to model", detail: "Send to the connected model",
                    selected: overrideRoute == .model),
            ]
        default:
            let modelTitle = store.selectedProvider == LocalModel.route ? LocalModel.title : store.connectedModel
            title = modelTitle.isEmpty ? "Model settings" : "Selected: " + modelTitle
            choices =
                availableModels.map {
                    PopoverChoice(title: store.selectedProvider == LocalModel.route ? LocalModel.title : $0.id, detail: "", selected: $0.id == store.connectedModel)
                }
                + otherProviders.map {
                    PopoverChoice(
                        title: LocalModel.providerTitle($0),
                        detail: $0 == store.selectedProvider
                            ? store.connectedModel : "Saved connection",
                        selected: $0 == store.selectedProvider)
                } + [
                    PopoverChoice(
                        title: "Manage model accounts…", detail: "Choose Default, Vision, and Decisions models")
                ]
        }
        let choose: (Int) -> Void = { [weak self] index in
            guard let self else { return }
            if kind == .queueAuto {
                self.store.settings.update { $0.autoQueue = index == 1 }
            } else if kind == .approval {
                self.store.approvalMode = ApprovalMode.allCases[index]
            } else if kind == .route {
                self.overrideRoute = index == 0 ? nil : (index == 1 ? .shell : .model)
            } else if index < availableModels.count {
                self.store.selectInferenceModel(availableModels[index].id)
            } else {
                let providerIndex = index - availableModels.count
                if otherProviders.indices.contains(providerIndex) {
                    self.store.selectProvider(otherProviders[providerIndex])
                } else {
                    self.hide()
                    self.store.perform(.proxies)
                    return
                }
            }
            self.draw()
        }
        if refreshing {
            if kind == .model {
                let model = store.currentModel
                popover?.updateModelSettings(title: title,
                    controls: ModelControls(efforts: model.efforts, speeds: model.speeds,
                        options: store.inferenceOptions))
            }
            popover?.updateChoices(choices, choose: choose)
            return
        }
        do {
            let model = store.currentModel
            let controls =
                kind == .model
                ? ModelControls(
                    efforts: model.efforts, speeds: model.speeds, options: store.inferenceOptions)
                : nil
            popover = try ChoicePopover(
                title: title, choices: choices, controls: controls,
                controlsChanged: { [weak self] options in self?.store.setInferenceOptions(options)
                }, searchable: kind == .model,
                indicator: (kind == .approval || kind == .queueAuto) ? .radio : .check,
                dismissOnSelection: kind != .model,
                choose: choose,
                dismissed: { [weak self] in
                    guard let self else { return }
                    self.popover = nil
                    self.popoverKind = nil
                    self.updateToolbarReveal()
                    self.restoreEditorFocus()
                })
            popover?.show(
                above: NSRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height),
                in: surface)
        } catch { store.error = error.localizedDescription }
        if kind == .model, modelCatalogTask == nil, popover != nil {
            modelCatalogTask = Task { [weak self] in
                guard let self else { return }
                defer { self.modelCatalogTask = nil }
                do {
                    try await self.store.loadModelCatalog()
                    guard !Task.isCancelled, self.popover != nil,
                        self.popoverKind == .model, self.isVisible else { return }
                    self.showPopover(.model, anchor: anchor, refreshing: true)
                } catch {
                    if !Task.isCancelled, self.isVisible {
                        self.store.recordNotice(
                            kind: .error, title: "Couldn’t load models",
                            detail: error.localizedDescription)
                    }
                }
            }
        }
    }

    private func showDestinationPicker(anchor: Rect) {
        popover?.close()
        popover = nil
        popoverKind = .composerDestination
        var ids: [String?] = [nil]
        if let workspace = store.snapshot.primaryWorkspace?.id { ids.append(workspace) }
        for id in [parentID, store.selectedID].compactMap({ $0 }) where !ids.contains(id) {
            ids.append(id)
        }
        for node in store.snapshot.nodes
        where node.isHidden != true
            && [NodeKind.conversation, .agent, .machine, .folder, .project].contains(
                node.content.kind)
            && !ids.contains(node.id)
        {
            ids.append(node.id)
        }
        let destinations = ids
        let choices = destinations.map { id -> PopoverChoice in
            guard let id, let node = store.snapshot.node(id) else {
                return PopoverChoice(
                    title: "New chat", detail: "Start a conversation in this workspace",
                    selected: parentID == nil)
            }
            let location = CommandLocation.resolve(
                resourceID: id, index: store.index, localFallback: store.workingDirectory)
            let detail =
                node.content == .workspace
                ? "Workspace root"
                : ((location.host.map { "SSH \($0)" } ?? "Local") + " · " + location.directory)
            return PopoverChoice(title: node.title, detail: detail, selected: parentID == id)
        }
        do {
            popover = try ChoicePopover(
                title: "Conversation destination", choices: choices, searchable: true,
                choose: { [weak self] index in
                    guard let self, destinations.indices.contains(index) else { return }
                    let id = destinations[index]
                    self.orchestratorContext = id == nil
                    self.observedSelectionID = self.store.selectedID
                    self.shellContextID = id.flatMap {
                        SessionSurface(submittedID: $0, index: self.store.index)?.shellID
                    }
                    self.retarget(to: id, pin: true)
                    self.draw()
                },
                dismissed: { [weak self] in
                    self?.popover = nil
                    self?.popoverKind = nil
                    self?.restoreEditorFocus()
                })
            popover?.show(
                above: NSRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height),
                in: surface)
        } catch { store.error = error.localizedDescription }
    }

    /// Native text attachments behave like inline images: selection, Delete and undo
    /// operate on the preview, while only the resource is sent to the model.
    private func insertImagePreviews(for ids: [String]) {
        let existing = Set(ComposerDraftContext.attachmentIDs(in: editor.attributedString()))
        for id in ids where !existing.contains(id) {
            guard let path = store.snapshot.node(id)?.filePath,
                let image = NSImage(contentsOfFile: path), image.size.width > 0,
                image.size.height > 0
            else { continue }
            let width = max(1, min(240, scroll.contentSize.width - 12))
            let scale = min(1, min(width / image.size.width, 140 / image.size.height))
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = NSRect(
                x: 0, y: -4, width: image.size.width * scale, height: image.size.height * scale)
            let preview = NSMutableAttributedString(attachment: attachment)
            preview.addAttribute(
                .stingComposerAttachment, value: id,
                range: NSRange(location: 0, length: preview.length))
            editor.insertDraftText(preview, replacementRange: editor.selectedRange())
            inlineAttachmentIDs.insert(id)
            editor.typingAttributes = [
                .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                .foregroundColor: editorColor,
            ]
        }
    }

    private func attach(urls: [URL], ids: [String], refocus: Bool = true) {
        draftRevision &+= 1
        updateDropHint(nil)
        for id in ids where store.snapshot.node(id) != nil && !attached.contains(id) {
            attached.append(id)
        }
        insertImagePreviews(for: ids)
        visibility.edited(at: ProcessInfo.processInfo.systemUptime)
        guard !urls.isEmpty else {
            layoutPanel()
            focusEditor()
            return
        }
        pendingAttachments += 1
        draw()
        let generation = attachmentGeneration, parent = parentID
        Task {
            defer {
                pendingAttachments -= 1
                draw()
            }
            do {
                let destination: String
                if let parent {
                    destination = parent
                } else {
                    destination = try await operations.destination()
                }
                let added = try await store.attachChatFiles(urls, parent: destination)
                guard generation == attachmentGeneration, parent == parentID else { return }
                for id in added where !attached.contains(id) { attached.append(id) }
                insertImagePreviews(for: added)
                layoutPanel()
                if refocus, isVisible, NSApp.isActive { focusEditor() }
            } catch {
                guard generation == attachmentGeneration, parent == parentID else { return }
                store.recordNotice(
                    kind: .error, title: "Couldn’t attach", detail: error.localizedDescription)
            }
        }
    }

    private var queueEntries: [QueuedMessage] {
        guard let context = parentID ?? queueContextID else { return [] }
        let root = ConversationDestination.existing(for: context, snapshot: store.snapshot, index: store.index) ?? context
        return (store.snapshot.messageQueue ?? []).filter {
            ConversationDestination.queueRoot(for: $0, snapshot: store.snapshot, index: store.index) == root
        }
    }
    private var visibleQueueEntries: [QueuedMessage] {
        ComposerQueue.pending(queueEntries)
    }
    private var activeComposerRunID: String? {
        if let context = parentID ?? queueContextID {
            let root = ConversationDestination.existing(for: context, snapshot: store.snapshot, index: store.index) ?? context
            if let active = store.snapshot.nodes.last(where: {
                $0.isChatMessage && $0.actionCall == nil && $0.status == .running
                    && SessionIdentity.root(
                        for: $0.id, snapshot: store.snapshot, index: store.index) == root
            }) { return active.id }
        }
        return runningID.flatMap { store.snapshot.node($0)?.status == .running ? $0 : nil }
    }
    private func refreshQueue() {
        for entry in store.snapshot.messageQueue ?? [] where entry.status == .failed && entry.resultID == nil
            && !reportedQueueFailures.contains(entry.id)
            && (pendingQueuePresentations.contains(entry.id) || presentedQueueIDs.contains(entry.id)) {
            reportedQueueFailures.insert(entry.id)
            store.recordNotice(kind: .error, title: "Message couldn’t start",
                detail: entry.detail ?? "The request is saved in message history.")
        }
        let entries = visibleQueueEntries
        let now = CACurrentMediaTime()
        var changed = false
        for entry in entries where queueSeen[entry.id] != entry.status {
            queueAnimations[entry.id] = now
            changed = true
        }
        queueSeen = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.status) })
        queueAnimations = queueAnimations.filter { queueSeen[$0.key] != nil }
        if changed { startToolbarAnimation() }
        let height = ComposerQueue.height(count: entries.count)
        if height != lastQueueHeight {
            lastQueueHeight = height
            layoutPanel()
        }
        for entry in store.snapshot.messageQueue ?? [] where pendingQueuePresentations.contains(entry.id) && !presentedQueueIDs.contains(entry.id) {
            if entry.action == .subtask {
                pendingQueuePresentations.remove(entry.id)
                continue
            }
            guard isVisible, NSApp.isActive || (!isDocked && panel.isKeyWindow), mayPresentResults(),
                let id = ConversationDestination.presentation(for: entry, snapshot: store.snapshot, index: store.index)
            else { continue }
            // Sending authorizes revealing the destination even if clicking Send
            // moved keyboard focus off the editor. Only mark it shown after this point.
            presentedQueueIDs.insert(entry.id)
            pendingQueuePresentations.remove(entry.id)
            if entry.startsNewConversation == true, parentID == nil || store.snapshot.node(parentID)?.content == .workspace {
                queueContextID = entry.parentID
                bindSession(entry.parentID)
            }
            if let result = entry.resultID { runningID = result }
            if onSubmitted != nil {
                store.selectedID = id
                if parentID == nil {
                    orchestratorContext = true
                    observedSelectionID = id
                }
                onSubmitted?(id, .model)
            }
        }
    }
    private func queueContextMenu(_ point: CGPoint) {
        guard let hit = renderer.frame.hit(x: point.x, y: point.y), hit.action == .queueMessage else { return }
        showQueueActions(id: hit.value, anchor: hit.rect)
    }
    private func showQueueList(anchor: Rect) {
        let entries = visibleQueueEntries.reversed().map { $0 }
        guard !entries.isEmpty else { return }
        popover?.close()
        do {
            popover = try ChoicePopover(title: "Message queue", choices: entries.map {
                PopoverChoice(title: $0.text, detail: $0.label)
            }, choose: { [weak self] index in
                guard let self, entries.indices.contains(index) else { return }
                self.showQueueActions(id: entries[index].id, anchor: anchor)
            }, dismissed: { [weak self] in self?.restoreEditorFocus() })
            popover?.show(above: NSRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height), in: surface)
        } catch { store.error = error.localizedDescription }
    }
    private func showQueueActions(id: String, anchor: Rect) {
        guard let entry = queueEntries.first(where: { $0.id == id }) else { return }
        let canRoute = !entry.status.isTerminal && entry.resultID == nil
            && entry.status != .interrupting && entry.status != .running
        var choices = canRoute ? MessageQueueAction.allCases.map {
            PopoverChoice(title: $0.title, detail: $0.detail, selected: entry.action == $0)
        } : []
        if entry.resultID != nil { choices.append(PopoverChoice(title: "Open", detail: "Show this message’s result")) }
        if !entry.status.isTerminal { choices.append(PopoverChoice(title: entry.resultID == nil ? "Remove from queue" : "Stop", detail: "")) }
        if let decision = entry.decision {
            let metadata = [decision.modelID, decision.confidence.map { String(format: "%.0f%% confidence", $0 * 100) },
                decision.seconds.map { String(format: "%.1fs", $0) }].compactMap { $0 }.joined(separator: " · ")
            choices.append(PopoverChoice(
                title: (decision.isFallback ? "Fallback: " : "Model chose: ") + decision.action.title,
                detail: decision.reason + (metadata.isEmpty ? "" : "\n" + metadata), enabled: false))
        }
        guard !choices.isEmpty else {
            if let detail = entry.detail { store.recordNotice(kind: .error, title: entry.label, detail: detail) }
            return
        }
        popover?.close()
        do {
            popover = try ChoicePopover(title: entry.label, choices: choices, choose: { [weak self] index in
                guard let self else { return }
                let routes = canRoute ? MessageQueueAction.allCases.count : 0
                if index < routes {
                    self.store.send(.routeQueuedMessage(id: id, action: MessageQueueAction.allCases[index]))
                } else if index == routes, let result = entry.resultID {
                    self.store.selectedID = result
                    self.onSubmitted?(result, .model)
                } else { self.store.send(.cancelQueuedMessage(id: id)) }
            }, dismissed: { [weak self] in self?.restoreEditorFocus() })
            popover?.show(above: NSRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height), in: surface)
        } catch { store.error = error.localizedDescription }
    }

    private func submit() {
        guard isVisible else { return }
        guard voiceDraft == nil else { return }
        guard !promptText.isEmpty || (!attached.isEmpty && route == .model) else { return }
        let text = promptText.isEmpty ? "See attached." : promptText
        let taskCommand = overrideRoute != .shell ? TaskChatCommand.parse(text) : nil
        let compact = overrideRoute != .shell && terminalInputID == nil && ChatCompactionCommand.matches(text)
        let isChatCommand = compact || taskCommand != nil
        guard !text.isEmpty else { return }
        if overrideRoute == nil, attached.isEmpty, let intent = ViewIntent.parse(text) {
            attachmentGeneration &+= 1
            store.onViewIntent?(intent)
            editor.string = ""
            injectScopeReference(force: true)
            updateSuggestions()
            return
        }
        guard pendingAttachments == 0, !sending || route == .model || isChatCommand else { return }
        let initialRoute: InputRoute = isChatCommand ? .model : route
        let parent = parentID, provider = store.provider(for: parentID)
        let startsChat = parent == nil || store.snapshot.node(parent)?.content == .workspace
        var references = startsChat ? Set(attached) : implicitContext.union(attached)
        if let draft = editor.textStorage {
            draft.enumerateAttributes(in: NSRange(location: 0, length: draft.length)) { attributes, _, _ in
                if let id = attributes[.resourceID] as? String,
                    !startsChat || attributes[.stingAutomaticReference] == nil {
                    references.insert(id)
                }
            }
        }
        let automatic = overrideRoute == nil
        let threadParent = startsChat ? parent ?? store.snapshot.primaryWorkspace?.id : nil
        if startsChat, sending, !isChatCommand { return }
        if !startsChat {
            if let parent { references.insert(parent) }
            if let shellContextID { references.insert(shellContextID) }
        }
        let inferenceOptions =
            provider == store.defaultRequestProvider || provider == store.selectedProvider ? store.inferenceOptions : InferenceOptions()
        let requiresModel: Bool
        switch taskCommand {
        case nil, .start: requiresModel = !compact
        default: requiresModel = false
        }
        let lookupName = initialRoute == .model && allowsAutomaticShellLookup
            ? InputRouter.shellLookupName(text) : nil
        let lookupResourceID = executionResourceID
        if lookupName == nil && initialRoute == .model && requiresModel && provider == BuiltinProvider.unconfigured.rawValue {
            store.perform(.proxies)
            return
        }
        let location = self.location, directory = location.directory
        let queueAction: MessageQueueAction? = store.settings.value.autoQueue ? nil : .wait
        let queueRequestID = UUID().uuidString
        let submittedAttachments = attached
        let submittedDraft = NSAttributedString(attributedString: editor.attributedString())
        // Accept the draft immediately so another follow-up can be queued.
        attachmentGeneration &+= 1
        editor.string = ""
        editor.undoManager?.removeAllActions()
        attached = []
        if sessionResourceID == nil { injectScopeReference(force: true) }
        draftRevision &+= 1
        let submittedRevision = draftRevision
        updateSuggestions()
        pendingSends += 1
        draw()
        Task {
            defer {
                pendingSends -= 1
                layoutPanel()
            }
            // Send is the user’s authorization; policy applies to subsequent model actions.
            do {
                var selectedRoute = initialRoute
                if automatic, selectedRoute == .shell {
                    selectedRoute = try await InputRouter.resolvedRoute(
                        text, configuration: location.isRemote ? .cleanBash : .user,
                        directory: location.isRemote ? store.workingDirectory : directory)
                } else if let lookupName {
                    let matches = try? await store.engine.completeShell(
                        resourceID: lookupResourceID, directory: directory,
                        text: lookupName, cursor: lookupName.utf16.count)
                    if matches?.candidates.contains(lookupName + " ") == true {
                        try await ShellSyntax.validate(text, configuration: location.isRemote ? .cleanBash : .user)
                        selectedRoute = .shell
                    }
                } else if selectedRoute == .shell, !location.isRemote {
                    try await ShellSyntax.validate(text)
                }
                if selectedRoute == .model, requiresModel, provider == BuiltinProvider.unconfigured.rawValue {
                    store.perform(.proxies)
                    throw WorkspaceError.composerModelRequired
                }
                let destination: String
                if let parent {
                    destination = parent
                } else if selectedRoute == .model {
                    guard let threadParent else { throw WorkspaceError.workspaceLoading }
                    destination = threadParent
                } else {
                    destination = try await operations.destination()
                }
                let message = QueuedMessage(
                    id: queueRequestID, parentID: destination, text: text,
                    providerID: provider == BuiltinProvider.unconfigured.rawValue ? nil : provider,
                    contextIDs: Array(references), options: inferenceOptions, conversationParentID: threadParent,
                    action: queueAction, startsNewConversation: startsChat ? true : nil)
                if isChatCommand {
                    let command: WorkspaceCommand = compact ? .queueMessage(message) : .taskChat(message)
                    guard let id = try await operations.execute(command) else {
                        throw WorkspaceError.chatCommandResultMissing
                    }
                    saveHistory(text: text, attachments: submittedAttachments)
                    if isVisible, parentID == parent, mayPresentResults(),
                        NSApp.isActive || (!isDocked && panel.isKeyWindow) {
                        if compact {
                            bindSession(id)
                        } else if let session = SessionIdentity.root(for: id, snapshot: store.snapshot, index: store.index) {
                            bindSession(session)
                        }
                        store.selectedID = id
                        onSubmitted?(id, .model)
                    }
                    return
                }
                let command: WorkspaceCommand = selectedRoute == .shell
                    ? .shell(parentID: destination, command: text, directory: directory, executionTargetID: location.targetID)
                    : .queueMessage(message)
                if selectedRoute == .model {
                    queueContextID = destination
                    pendingQueuePresentations.insert(queueRequestID)
                }
                let id = try await operations.execute(command)
                saveHistory(text: text, attachments: submittedAttachments)
                if selectedRoute == .model { refresh(); return }
                guard parentID == parent else { return }
                if let id {
                    runningID = id
                    if canPresentResults { store.selectedID = id }
                    // Revealing a global command's output must not retarget the next draft to @ls.
                    if parent == nil {
                        orchestratorContext = true
                        observedSelectionID = store.selectedID
                    }
                }
                if let id, isVisible { onSubmitted?(id, selectedRoute) }
            } catch {
                pendingQueuePresentations.remove(queueRequestID)
                if parentID == parent, draftRevision == submittedRevision {
                    editor.textStorage?.setAttributedString(submittedDraft)
                    attached = submittedAttachments
                    draftRevision &+= 1
                    updateSuggestions()
                } else {
                    saveHistory(text: text, attachments: submittedAttachments)
                }
                store.recordNotice(
                    kind: .error, title: "Message wasn’t sent", detail: error.localizedDescription)
            }
        }
    }
}
