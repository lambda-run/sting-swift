import StingRender
import Foundation
@testable import OneShotUI

/// Card168, FormsSection's full-width Rich text editor specimen. NSTextView is
/// owned by the gallery host; this value stores no native view or responder.
public struct UILibraryRichTextEditorState: Sendable {
    public static let cardIndex = 168, id = "forms.richtext", title = "Rich text editor"
    public static let caption =
        "Toolbar plus a floating bubble on selection. Type “# ” for a heading, “- ” for a list."
    public static let sample =
        "<h2>Launch notes</h2><p>We’re shipping the new <b>pricing page</b> on Thursday. The yearly plan now saves <i>20%</i>, and the toggle sits above the cards.</p><ul><li>Legal review is done</li><li>Images are final</li></ul><blockquote>Ship small, ship often.</blockquote>"
    public struct NativeRegion: Sendable {
        public let id: String, rect: Rect, generation: UInt64, label: String
    }
    public struct Field: Sendable {
        public let id: String, rect: Rect, text: String, placeholder: String, label: String,
            generation: UInt64, selection: NSRange, opacity: Double
    }
    public enum Effect: Sendable, Equatable {
        case focus(String)
        case nativeCommand(UIRichTextEditor.Command)
        case nativeLink(String)
        case nativeCancelLink(restoringFocus: Bool)
        case change(UIRichTextEditor.Delivery)
    }
    public private(set) var model: UIRichTextEditor, height = 0.0, lastTime = 0.0,
        generation: UInt64 = 1
    public private(set) var layout: UIRichTextEditor.Layout?, selectionRect: Rect?
    public private(set) var motion = UIRichTextEditorMotion()
    public var isAnimating: Bool { mounted && motion.isAnimating }
    public var nextDeadline: Double? {
        mounted ? [model.nextDeadline, motion.nextDeadline].compactMap { $0 }.min() : nil
    }
    public var available: Bool { mounted && visible && enabled }
    public var nativeInputIDs: Set<String> {
        available
            ? Set([Self.id + ".body"] + (model.linkDraft == nil ? [] : [Self.id + ".link"])) : []
    }
    public var nativeRegions: [NativeRegion] {
        guard available, let layout else { return [] }
        return [
            .init(
                id: Self.id + ".body", rect: layout.body, generation: generation,
                label: model.accessibilityLabel)
        ]
    }
    public var fields: [Field] {
        guard available, let draft = model.linkDraft, let bubble = overlayPanel else { return [] }
        return [
            .init(
                id: Self.id + ".link",
                rect: Rect(bubble.x + 4, bubble.y + 4, max(0, bubble.width - 8), bubble.height - 8),
                text: draft, placeholder: "Paste a link, Enter to apply", label: "Link URL",
                generation: generation, selection: NSRange(location: draft.utf16.count, length: 0),
                opacity: motion.bubblePose.opacity)
        ]
    }
    private var targetOverlayPanel: Rect? {
        guard available, model.bubbleVisible, let layout, let prepared else { return nil }
        let rect =
            selectionRect
            ?? UIRichTextEditorDrawing.selectionRect(
                model.selection, prepared: prepared, body: layout.body)
        return UIRichTextEditorDrawing.bubbleRect(
            selection: rect, host: layout.bounds, viewport: viewport, link: model.linkDraft != nil,
            coarse: coarse)
    }
    public var overlayPanel: Rect? {
        guard available, let rect = motion.bubbleRect else { return nil }
        return Rect(rect.x, rect.y + motion.bubblePose.offsetY, rect.width, rect.height)
    }
    public var overlayPanels: [Rect] { overlayPanel.map { [$0] } ?? [] }
    public var toolbarNavigationID: String {
        Self.id + ".tool." + UIRichTextEditor.Command.allCases[model.toolbarIndex].rawValue
    }
    private var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), width = -1.0, contentY = 76.0
    private var captionLines: [String] = [], prepared: UIRichTextEditorDrawing.Prepared?,
        preparedDocument: UIRichTextDocument?
    private var coarse = false, enabled = true, visible = false, mounted = true,
        effects: [Effect] = [], focusedID: String?, reducedMotion = false,
        overlayRevision: UInt64 = 0, overlayStamp = ""
    public init() { model = .init(defaultValue: Self.sample) }
    public init(model: UIRichTextEditor) { self.model = model }
    private func accepts(_ now: Double) -> Bool { mounted && now.isFinite && now >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at now: Double? = nil, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, width <= 16384, viewportWidth.isFinite, viewportWidth >= 0
        else { return height }
        if self.width != width {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        let metricChange =
            self.width != width || self.coarse != coarse
            || preparedDocument?.blocks != model.document.blocks
        self.width = width
        self.coarse = coarse
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
        if metricChange {
            prepared = UIRichTextEditorDrawing.prepare(model.document, width: width, coarse: coarse)
            preparedDocument = model.document
        }
        let layout = model.layout(
            in: Rect(0, 0, width, 0), coarse: coarse, bodyHeight: prepared?.height ?? 200)
        height = contentY + layout.bounds.height + 20
        return height
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, height - contentY - 20))
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.height >= 0, viewport.width >= 0,
            viewport.height >= 0
        else { return }
        lastTime = now
        let deltaX = body.x - self.body.x, deltaY = body.y - self.body.y
        if let rect = selectionRect {
            selectionRect = Rect(rect.x + deltaX, rect.y + deltaY, rect.width, rect.height)
        }
        self.body = body
        self.viewport = viewport
        enabled = available
        self.reducedMotion = reducedMotion
        let clipped = body.clipped(to: viewport)
        visible = clipped.width > 0 && clipped.height > 0
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        layout = model.layout(
            in: contentBounds(in: body), coarse: coarse, bodyHeight: prepared?.height ?? 200)
        model.advance(at: now)
        collect()
        if !self.available {
            model.focus(false)
            if model.linkDraft != nil { model.cancelLink() }
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
        }
        motion.advance(
            bubble: targetOverlayPanel, save: model.visibleSaveState, at: now,
            available: self.available, reducedMotion: reducedMotion)
        let stamp =
            (model.linkDraft ?? "[tools]") + model.active.map(\.rawValue).sorted().joined() + "|"
            + (focusedID ?? "")
        if stamp != overlayStamp {
            overlayStamp = stamp
            overlayRevision &+= 1
        }
    }
    private mutating func refresh() {
        prepare(
            in: body, viewport: viewport, at: lastTime, available: enabled,
            reducedMotion: reducedMotion, coarse: coarse)
    }
    private mutating func collect() { effects += model.takeDeliveries().map(Effect.change) }
    public mutating func takeEffects() -> [Effect] {
        collect()
        defer { effects = [] }
        return effects
    }
    /// The host converts NSTextView's selection rect into catalog coordinates.
    /// Echoes preserve both native typing attributes and a collapsed caret.
    public mutating func setNativeSnapshot(
        document: UIRichTextDocument, selection: UIRichTextRange, isComposing: Bool,
        typingMarks: UIRichTextMarks? = nil, linkDraft: String? = nil,
        synchronizeLinkDraft: Bool = false, selectionRect: Rect? = nil, at now: Double
    ) {
        guard accepts(now) else { return }
        lastTime = now
        model.acceptNative(
            document: document, selection: selection, composing: isComposing,
            typingMarks: typingMarks, at: now)
        if synchronizeLinkDraft, !isComposing {
            let opened = model.linkDraft == nil && linkDraft != nil
            model.acceptNativeLinkDraft(linkDraft)
            if opened { effects.append(.focus(Self.id + ".link")) }
        }
        if let selectionRect,
            [selectionRect.x, selectionRect.y, selectionRect.width, selectionRect.height]
                .allSatisfy(\.isFinite)
        {
            self.selectionRect = selectionRect
        }
        refresh()
    }
    /// Useful for deterministic headless fixtures; production uses the snapshot
    /// path above so native text geometry and composition remain authoritative.
    public mutating func select(_ range: UIRichTextRange, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.select(range)
        selectionRect = nil
        refresh()
    }
    public mutating func focus(_ actualID: String?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        focusedID = actualID
        let inside =
            actualID == Self.id + ".body" || actualID?.hasPrefix(Self.id + ".tool.") == true
            || actualID?.hasPrefix(Self.id + ".bubble.") == true || actualID == Self.id + ".link"
        model.focus(inside)
        if !inside, model.linkDraft != nil {
            model.cancelLink()
            effects.append(.nativeCancelLink(restoringFocus: false))
        }
        refresh()
    }
    public func preservesNativeFocus(_ value: String) -> Bool {
        value.hasPrefix(Self.id + ".tool.") || value.hasPrefix(Self.id + ".bubble.")
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hits.filter { hit in
            guard hit.value.hasPrefix(Self.id + ".") else { return true }
            if hit.value.hasPrefix(Self.id + ".bubble.") || hit.value == Self.id + ".toolbar"
                || hit.value == Self.id + ".bubble"
            {
                return false
            }
            if hit.value.hasPrefix(Self.id + ".tool.") { return hit.value == toolbarNavigationID }
            return hit.acceptsInput
        }
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available else { return false }
        lastTime = now
        if value == Self.id + ".body" {
            model.focus(true)
            effects.append(.focus(value))
            return true
        }
        let prefix = value.hasPrefix(Self.id + ".tool.") ? Self.id + ".tool." : Self.id + ".bubble."
        guard value.hasPrefix(prefix),
            let command = UIRichTextEditor.Command(rawValue: String(value.dropFirst(prefix.count))),
            model.perform(command, at: now)
        else { return false }
        if prefix.contains(".tool.") {
            let target = UIRichTextEditor.Command.allCases.firstIndex(of: command) ?? 0
            _ = model.moveToolbar(0, home: true)
            _ = model.moveToolbar(target)
        }
        model.focus(true)
        effects.append(.nativeCommand(command))
        effects.append(.focus(Self.id + (model.linkDraft == nil ? ".body" : ".link")))
        refresh()
        return true
    }
    @discardableResult public mutating func updateField(
        id: String, text: String, isComposing: Bool = false, generation: UInt64? = nil,
        at now: Double
    ) -> Bool {
        guard accepts(now), id == Self.id + ".link",
            generation == nil || generation == self.generation, model.linkDraft != nil
        else { return false }
        lastTime = now
        model.setLinkDraft(text)
        return true
    }
    @discardableResult public mutating func commitField(_ id: String, at now: Double) -> Bool {
        guard accepts(now), id == Self.id + ".link", let value = model.linkDraft else {
            return false
        }
        lastTime = now
        guard model.applyLink(value, at: now) else { return false }
        effects.append(.nativeLink(value))
        effects.append(.focus(Self.id + ".body"))
        refresh()
        return true
    }
    public mutating func cancelField(_ id: String, at now: Double) {
        guard accepts(now), id == Self.id + ".link" else { return }
        lastTime = now
        model.cancelLink()
        effects.append(.nativeCancelLink(restoringFocus: true))
        effects.append(.focus(Self.id + ".body"))
        refresh()
    }
    public mutating func blurField(_ id: String, at now: Double) {
        guard accepts(now), id == Self.id + ".link", model.linkDraft != nil else { return }
        lastTime = now
        model.cancelLink()
        model.focus(false)
        effects.append(.nativeCancelLink(restoringFocus: false))
        refresh()
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at now: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), available, !isComposing, !model.isComposing else { return false }
        if focused == Self.id + ".link" {
            if key == "Enter" { return commitField(Self.id + ".link", at: now) }
            if key == "Escape" {
                cancelField(Self.id + ".link", at: now)
                return true
            }
            return false
        }
        if focused == Self.id + ".body", !modifiers.contains(.shift), !modifiers.contains(.option),
            !modifiers.intersection([.command, .control]).isEmpty,
            let command = UIRichTextEditor.Command.shortcut(key)
        {
            return activate(Self.id + ".tool." + command.rawValue, at: now)
        }
        guard let focused, focused.hasPrefix(Self.id + ".tool."), !modifiers.reservesNavigation
        else { return false }
        lastTime = now
        let command: UIRichTextEditor.Command
        switch key {
        case "ArrowLeft": command = model.moveToolbar(-1)
        case "ArrowRight": command = model.moveToolbar(1)
        case "Home": command = model.moveToolbar(0, home: true)
        case "End": command = model.moveToolbar(0, end: true)
        case "Enter", " ": return activate(focused, at: now)
        default: return false
        }
        effects.append(.focus(Self.id + ".tool." + command.rawValue))
        return true
    }
    public mutating func setSaveState(_ value: UIRichTextEditor.SaveState?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.saveState = value
        refresh()
    }
    public mutating func beginSaving(revision: UInt64) { model.beginSaving(revision: revision) }
    public mutating func completeSaving(revision: UInt64, succeeded: Bool) {
        model.completeSaving(revision: revision, succeeded: succeeded)
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.unmount()
        collect()
        effects.removeAll {
            if case .focus = $0 { return true }
            return false
        }
        mounted = false
        visible = false
        generation &+= 1
        selectionRect = nil
    }
    public func draw(
        in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard mounted, body == self.body, let layout, let prepared else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init(Self.title, .text, style: .init(bold: true))], 14, false))
        for (index, line) in captionLines.enumerated() {
            list.text(
                line, body.x, body.y + 44 + Double(index) * 16, body.width, size: 11, ink: .muted)
        }
        UIRichTextEditorDrawing.draw(
            model, prepared: prepared, layout: layout, id: Self.id, nativeInputs: nativeInputs,
            focused: focused, hovered: hovered, saveState: motion.displayedSave,
            savePose: motion.savePose, into: &list)
    }
    public func drawOverlays(
        viewport: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard mounted, let bubble = overlayPanel else { return }
        var buffer = DrawingList<HitAction>(width: bubble.width, height: bubble.height)
        buffer.commands.append(.rounded(Rect(0, 0, bubble.width, bubble.height), 8, .text))
        var region = HitRegion(
            bubble, .choose, Self.id + ".bubble",
            accessibility: .init(
                label: "Selection formatting",
                role: .toolbar))
        region.accessibility.only = true
        if model.bubbleVisible { list.hits.append(region) }
        if let field = fields.first {
            if !nativeInputs.contains(field.id) {
                buffer.text(
                    field.text.isEmpty ? field.placeholder : field.text,
                    field.rect.x - bubble.x + 8, field.rect.y - bubble.y + 5,
                    max(0, field.rect.width - 16), size: 13, ink: .onPrimary)
            }
            var hit = HitRegion(
                field.rect, .choose, field.id,
                accessibility: .init(
                    label: field.label,
                    role: .group))
            hit.accessibility.hidden = nativeInputs.contains(field.id)
            list.hits.append(hit)
        } else {
            let tools = UIRichTextEditor.Command.allCases.filter(\.isBubble), gap = 2.0,
                unit = max(
                    0, (bubble.width - 8 - Double(tools.count - 1) * gap) / Double(tools.count))
            for (index, command) in tools.enumerated() {
                UIRichTextEditorDrawing.drawTool(
                    command,
                    rect: Rect(4 + Double(index) * (unit + gap), 4, unit, bubble.height - 8),
                    id: Self.id + ".bubble." + command.rawValue, model: model, bubble: true,
                    focused: focused, hovered: hovered, into: &buffer)
            }
            if model.bubbleVisible {
                for var hit in buffer.hits {
                    hit.rect = Rect(
                        hit.rect.x + bubble.x, hit.rect.y + bubble.y, hit.rect.width,
                        hit.rect.height)
                    list.hits.append(hit)
                }
            }
        }
        var hasher = Hasher()
        hasher.combine(overlayRevision)
        hasher.combine(nativeInputs.contains(Self.id + ".link"))
        hasher.combine(focused)
        hasher.combine(hovered)
        let stamp = UInt64(bitPattern: Int64(hasher.finalize()))
        list.commands.append(
            .layer(
                .init(
                    id: Self.id + ".bubble", revision: stamp, width: bubble.width,
                    height: bubble.height, in: bubble, opacity: motion.bubblePose.opacity,
                    commands: buffer.commands)))
    }
    public func drawOverlays(
        nativeInputs: Set<String> = [], focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        drawOverlays(
            viewport: viewport, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
            into: &list)
    }
}
