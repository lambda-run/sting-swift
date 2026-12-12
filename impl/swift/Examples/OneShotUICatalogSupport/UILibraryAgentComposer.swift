import StingRender
import Foundation
@testable import OneShotUI

/// Card175. The showcase host returns only deterministic data. Native file
/// pick/paste/focus requests remain effects for the platform adapter.
public struct UILibraryAgentComposerState: Sendable {
    public static let id = "ai.composer"
    public static let caption =
        "A composer that doubles as a control panel: attach (+, drag, paste), add context from the workspace, pick a permission mode, configure the model, toggle connectors. Keep typing while it works and follow-ups queue. The first send glides it into the conversation."
    public private(set) var model: UIAgentComposer, height = 0.0, lastTime = 0.0, available = false
    public var fields: [UILibraryAIField] {
        var fields = model.fields.map { field in
            UILibraryAIField(
                id: field.id, rect: field.contentFrame, text: field.text, label: field.label,
                placeholder: field.placeholder, generation: field.generation,
                selection: field.selection, opacity: field.opacity, multiline: field.multiline,
                fontSize: field.fontSize, enabled: field.enabled,
                overlay: field.id == Self.id + ".connectorSearch")
        }
        if model.visible, let layout = model.layout, !model.document.isEmpty,
            (!layout.narrow || model.workspaceOpen), layout.document.height > 0
        {
            var field = UILibraryAIField(
                id: Self.id + ".document", rect: layout.document, text: model.document,
                label: "Workspace document", generation: documentGeneration,
                selection: documentSelection, multiline: true, fontSize: 13, enabled: true)
            field.editable = false
            fields.append(field)
        }
        return fields
    }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? {
        guard !disposed, model.visible else { return nil }
        return [model.nextDeadline, scheduledReply?.deadline, scheduledApproval?.deadline]
            .compactMap { $0 }.min()
    }
    public var overlayPanels: [Rect] { model.overlayPanels }
    public var generation: UInt64 { model.fileGeneration }
    public var attachmentBounds: Rect? { model.visible ? model.layout?.composer : nil }
    public var dropBounds: Rect? { attachmentBounds }
    public var documentSelectionBounds: Rect? {
        fields.first { $0.id == Self.id + ".document" }?.rect
    }
    private struct ScheduledReply: Sendable {
        let request: UIAgentComposer.Request, deadline: Double
    }
    private struct ScheduledApproval: Sendable {
        let request: UIAgentComposer.ApprovalRequest, deadline: Double
    }
    private var scheduledReply: ScheduledReply?, scheduledApproval: ScheduledApproval?,
        effects: [UIAgentComposer.Effect] = []
    private var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), viewportWidth = 0.0,
        width = 0.0, reduced = false, coarse = false, contentY = 76.0, captionLines: [String] = [],
        disposed = false, documentGeneration: UInt64 = 1,
        documentSelection = NSRange(location: 0, length: 0)
    public init() { model = UIAgentComposerFixtures.model() }
    public init(model: UIAgentComposer) {
        self.model = model
        lastTime = model.lastTime
    }
    private func accepts(_ time: Double) -> Bool {
        !disposed && time.isFinite && time >= lastTime && time >= model.lastTime
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at time: Double? = nil, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, width <= 16384,
            viewportWidth >= 0, time.map({ $0.isFinite && $0 >= lastTime }) ?? true
        else { return height }
        if self.width != width || captionLines.isEmpty {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        self.width = width
        self.viewportWidth = viewportWidth
        self.coarse = coarse
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
        height =
            contentY
            + model.recommendedHeight(width: width, viewportWidth: viewportWidth, coarse: coarse)
            + 20
        return height
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, height - contentY - 20))
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy({ $0.isFinite }), body.width >= 0, body.height >= 0, viewport.width >= 0,
            viewport.height >= 0
        else { return }
        lastTime = time
        self.body = body
        self.viewport = viewport
        self.available = available
        reduced = reducedMotion
        self.coarse = coarse
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        if let reply = scheduledReply, time >= reply.deadline {
            scheduledReply = nil
            _ = model.complete(
                generation: reply.request.generation,
                reply: UIAgentComposerFixtures.response(to: reply.request), at: time)
        }
        if let approval = scheduledApproval, time >= approval.deadline {
            scheduledApproval = nil
            _ = model.completeApproval(
                generation: approval.request.generation, confirmed: true, at: time)
        }
        model.prepare(
            id: Self.id, in: contentBounds(in: body), viewport: viewport,
            viewportWidth: viewportWidth, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
        collect()
    }
    private mutating func collect() {
        for effect in model.takeEffects() {
            switch effect {
            case .send(let request): scheduledReply = .init(request: request, deadline: lastTime)
            case .approval(let request):
                scheduledApproval = .init(
                    request: request,
                    deadline: lastTime
                        + UIAgentComposerFixtures.approvalDelay(approved: request.approved))
            case .cancel(let generation):
                if scheduledReply?.request.generation == generation { scheduledReply = nil }
                if scheduledApproval?.request.generation == generation { scheduledApproval = nil }
            case .addConnector:
                effects.append(
                    .announcement(
                        "Connector directory. This would open the MCP / connector directory"))
            default: effects.append(effect)
            }
        }
        if !model.visible {
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
        }
    }
    private mutating func refresh(at time: Double) {
        _ = measure(width: width, viewportWidth: viewportWidth, coarse: coarse)
        model.prepare(
            id: Self.id, in: contentBounds(in: body), viewport: viewport,
            viewportWidth: viewportWidth, at: time, available: available, reducedMotion: reduced,
            coarse: coarse)
        collect()
    }
    public mutating func takeEffects() -> [UIAgentComposer.Effect] {
        collect()
        defer { effects = [] }
        return effects
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        let handled = model.activate(value, at: time)
        if handled, value == Self.id + ".addSelection" { collapseDocumentSelection() }
        collect()
        if handled { refresh(at: time) }
        return handled
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        let handled = model.key(
            key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
            isComposing: isComposing)
        if handled, focused == Self.id + ".addSelection",
            ["enter", "return", "\r", "\n", " ", "space"].contains(key.lowercased()),
            model.selectionText.isEmpty
        {
            collapseDocumentSelection()
        }
        collect()
        if handled { refresh(at: time) }
        return handled
    }
    private mutating func collapseDocumentSelection() {
        documentSelection = NSRange(location: documentSelection.location, length: 0)
        documentGeneration &+= 1
    }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.focus(id, at: time)
        collect()
    }
    public mutating func hover(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.hover(id, at: time)
        refresh(at: time)
    }
    @discardableResult public mutating func prepareFocus(id: String, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        let handled = model.prepareFocus(id: id, at: time)
        collect()
        return handled
    }
    public mutating func updateField(
        _ id: String, text: String, selection: NSRange? = nil, isComposing: Bool = false,
        generation: UInt64? = nil, at time: Double
    ) {
        guard accepts(time) else { return }
        if id == Self.id + ".document" {
            guard generation == nil || generation == documentGeneration, text == model.document,
                let selection
            else { return }
            lastTime = time
            let length = model.document.utf16.count,
                start = min(length, max(0, selection.location)),
                count = min(length - start, max(0, selection.length))
            documentSelection = NSRange(location: start, length: count)
            let selected = (model.document as NSString).substring(with: documentSelection)
            model.setDocumentSelection(selected, at: time)
        } else {
            lastTime = time
            model.updateField(
                id, text: text, isComposing: isComposing, generation: generation,
                selection: selection, at: time)
        }
        collect()
        refresh(at: time)
    }
    @discardableResult public mutating func commitField(_ id: String, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        let handled = model.commitField(id, at: time)
        collect()
        if handled { refresh(at: time) }
        return handled
    }
    public mutating func blurField(_ id: String, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.blurField(id, at: time)
        collect()
    }
    public mutating func setDocumentSelection(_ text: String, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.setDocumentSelection(text, at: time)
        refresh(at: time)
    }
    @discardableResult public mutating func addFiles(
        _ files: [UIAIFilePart], generation: UInt64? = nil, at time: Double
    ) -> Bool {
        guard accepts(time), generation == nil || generation == model.fileGeneration else {
            return false
        }
        lastTime = time
        let prior = model.files
        model.addFiles(
            files.map {
                .init(
                    id: $0.id, name: $0.name, mimeType: $0.mediaType, bytes: $0.size ?? 0,
                    url: $0.url)
            }, generation: generation, at: time)
        collect()
        refresh(at: time)
        return prior != model.files
    }
    public mutating func setDropActive(_ active: Bool, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.setDropActive(active, at: time)
    }
    public mutating func acknowledgeCopy(generation: UInt64, success: Bool, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.acknowledgeCopy(generation: generation, success: success, at: time)
        refresh(at: time)
    }
    @discardableResult public mutating func pasteContent(
        text: String, files: [UIAIFilePart] = [], generation: UInt64? = nil, at time: Double
    ) -> Bool {
        guard accepts(time), generation == nil || generation == model.fileGeneration else {
            return false
        }
        lastTime = time
        model.paste(
            text: text,
            files: files.map {
                .init(
                    id: $0.id, name: $0.name, mimeType: $0.mediaType, bytes: $0.size ?? 0,
                    url: $0.url)
            }, generation: generation ?? model.fileGeneration, at: time)
        collect()
        refresh(at: time)
        return true
    }
    public mutating func setAttachmentPreview(
        id: String, key: String?, generation: UInt64, at time: Double
    ) {
        guard accepts(time) else { return }
        lastTime = time
        model.setAttachmentPreview(id: id, key: key, generation: generation, at: time)
        refresh(at: time)
    }
    public mutating func providerEvent(_ event: UIAIChatExecution.Event, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        switch event {
        case .chunk(let generation, let chunk):
            _ = model.receive(chunk, generation: generation, at: time)
        case .end(let generation, let error):
            _ = model.finish(generation: generation, error: error, at: time)
        case .approval(let request, let result, let error):
            _ = model.completeToolApproval(request, result: result, error: error, at: time)
        }
        collect()
        refresh(at: time)
    }
    @discardableResult public mutating func setSlider(_ id: String, value: Double, at time: Double)
        -> Bool
    {
        guard accepts(time), available else { return false }
        lastTime = time
        let handled = model.setSlider(id, value: value, at: time)
        if handled { refresh(at: time) }
        return handled
    }
    @discardableResult public mutating func scroll(
        by dy: Double, horizontal dx: Double = 0, x: Double, y: Double, at time: Double
    ) -> UIAgentComposer.ScrollResult {
        guard accepts(time), available else {
            return .init(
                remainderVertical: dy.isFinite ? dy : 0, remainderHorizontal: dx.isFinite ? dx : 0)
        }
        lastTime = time
        let result = model.scroll(by: dy, horizontal: dx, x: x, y: y, at: time)
        if result.handled { refresh(at: time) }
        return result
    }
    @discardableResult public mutating func scrollResult(
        by dy: Double, horizontal dx: Double = 0, x: Double, y: Double, at time: Double
    ) -> UIAgentComposer.ScrollResult { scroll(by: dy, horizontal: dx, x: x, y: y, at: time) }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        model.navigationCandidates(hits: hits)
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout DisplayList
    ) {
        guard body == self.body, !disposed else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init("Chat composer", .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            id: Self.id, focused: focused, hovered: hovered, nativeInputs: nativeInputs, into: &list
        )
    }
    public func drawOverlays(
        viewport: Rect? = nil, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout DisplayList
    ) {
        guard !disposed else { return }
        model.drawOverlays(
            id: Self.id, focused: focused, hovered: hovered, nativeInputs: nativeInputs, into: &list
        )
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        effects = []
        scheduledReply = nil
        scheduledApproval = nil
        model.unmount(at: time)
        collect()
        disposed = true
        available = false
        documentGeneration &+= 1
    }
}
