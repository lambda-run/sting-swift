import StingRender
import Foundation
import CoreText
@testable import OneShotUI

/// Card 169: exact FormsSection MentionsInput fixture, one regular column.
public struct UILibraryMentionsState: Sendable {
    public static let cardIndex = 169, id = "forms.mentions", title = "Mentions and commands",
        caption = "Type @ to mention someone, / for a command"
    public struct NativeField: Sendable, Equatable {
        public let id: String, generation: UInt64, revision: UInt64, frame: Rect,
            document: UIMentionsDocument, selection: NSRange, placeholder: String, label: String
        public let expanded: Bool, controlsID: String?, activeDescendantID: String?
        public let tokenScales: [UInt64: Double]
    }
    public typealias Effect = UIMentionsInput.Effect
    public private(set) var model = UIMentionsFixtures.make(), lastTime = 0.0, height = 0.0,
        metricRevision = 0, descriptionLines: [String] = []
    public private(set) var editor = Rect(0, 0, 0, 0), editorContent = Rect(0, 0, 0, 0),
        sendButton = Rect(0, 0, 0, 0), popup: Rect?
    public private(set) var caret: Rect?, sentFrame: Rect?
    private var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), measuredWidth = -1.0,
        contentY = 76.0, editorHeight = 90.0
    private var mounted = true, available = false, visible = false, coarse = false,
        reducedMotion = false, shakeAt: Double?, sentAt: Double?
    private var effects: [Effect] = []
    private var documentLayout = UIMentionsLayout(document: .init(), width: 1),
        sentLayout: UIMentionsLayout?
    private struct PopupSnapshot: Sendable {
        let options: [UIMentionsInput.Suggestion], label, query: String, active: Int
    }
    private struct ExitingBubble: Sendable {
        let layout: UIMentionsLayout, frame: Rect, began: Double
    }
    private var popupSnapshot: PopupSnapshot?, popupOpenedAt: Double?, popupClosedAt: Double?,
        popupShown = false
    private var popupStart = (opacity: 0.0, scale: 0.97, y: -4.0),
        popupExit = (opacity: 1.0, scale: 1.0, y: 0.0)
    private var tokenBirth: [UInt64: Double] = [:], knownTokenIDs = Set<UInt64>(),
        exitingBubble: ExitingBubble?
    /// Scrolls the complete source panel content, including its menu label.
    public private(set) var popupScrollOffset = 0.0
    public var maximumPopupScroll: Double {
        guard let popup, let snapshot = popupSnapshot else { return 0 }
        return max(0, 32 + Double(snapshot.options.count) * 38 - popup.height)
    }
    public init() {}
    public init(model: UIMentionsInput) { self.model = model }
    public var generation: UInt64 { model.generation }
    public var isAnimating: Bool {
        mounted && visible && !reducedMotion
            && ((shakeAt.map { lastTime - $0 < 0.32 } ?? false)
                || (sentAt.map { lastTime - $0 < 0.35 } ?? false)
                || tokenBirth.values.contains { lastTime - $0 < 0.3 }
                || (popupOpenedAt.map { popupShown && lastTime - $0 < 0.3 } ?? false)
                || popupClosedAt != nil || exitingBubble != nil)
    }
    public var nextDeadline: Double? { nil }
    public var overlayPanels: [Rect] { popup.map { [$0] } ?? [] }
    public var isCapturing: Bool { false }
    private var shakeOffset: Double {
        guard !reducedMotion, visible, let start = shakeAt else { return 0 }
        let elapsed = max(0, lastTime - start)
        return elapsed < 0.32 ? sin(elapsed / 0.32 * Double.pi * 6) * 4 * (1 - elapsed / 0.32) : 0
    }
    public var nativeFields: [NativeField] {
        guard mounted, available, visible else { return [] }
        return [
            .init(
                id: Self.id + ".editor", generation: model.generation,
                revision: model.documentRevision, frame: editorContent, document: model.document,
                selection: model.selection, placeholder: model.placeholder, label: "Message",
                expanded: model.open, controlsID: model.open ? Self.id + ".list" : nil,
                activeDescendantID: model.open ? Self.id + ".option.\(model.activeIndex)" : nil,
                tokenScales: tokenScales)
        ]
    }
    public var fields: [NativeField] { nativeFields }
    private func accepts(_ now: Double) -> Bool { mounted && now.isFinite && now >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at now: Double = 0, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0 else {
            return height
        }
        if measuredWidth != width {
            measuredWidth = width
            descriptionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        self.coarse = coarse
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        documentLayout = UIMentionsLayout(document: model.document, width: max(1, width - 24))
        editorHeight = max(90, documentLayout.height + 20)
        sentLayout = model.lastSent.map {
            UIMentionsLayout(segments: $0, width: max(1, width - 24))
        }
        let sentHeight = sentLayout.map { $0.height + 16 + 12 } ?? 0
        height = contentY + editorHeight + 12 + 32 + sentHeight + 20
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now), Self.valid(body), Self.valid(viewport) else { return }
        lastTime = now
        self.body = body
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        let overlap = body.clipped(to: viewport)
        visible = available && overlap.width > 0 && overlap.height > 0
        tokenBirth = tokenBirth.filter { visible && !reducedMotion && now - $0.value < 0.3 }
        if exitingBubble.map({ !visible || reducedMotion || now - $0.began >= 0.35 }) == true {
            exitingBubble = nil
        }
        if !available || !visible {
            model.dismiss()
            caret = nil
        }
        _ = measure(width: body.width, viewportWidth: viewport.width, at: now, coarse: coarse)
        editor = Rect(body.x + shakeOffset, body.y + contentY, body.width, editorHeight)
        editorContent = Rect(
            editor.x + 12, editor.y + 10, max(0, editor.width - 24), max(0, editor.height - 20))
        sendButton = Rect(
            body.x + max(0, body.width - 63), editor.y + editor.height + 12, min(63, body.width), 32
        )
        if let sentLayout {
            let width = min(
                body.width,
                max(24, sentLayout.fragments.map { $0.frame.x + $0.frame.width + 24 }.max() ?? 24))
            sentFrame = Rect(
                body.x + body.width - width, sendButton.y + sendButton.height + 12, width,
                sentLayout.height + 16)
        } else {
            sentFrame = nil
        }
        preparePopup()
    }
    private static func valid(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite) && rect.width >= 0
            && rect.height >= 0
    }
    private mutating func refresh() {
        prepare(
            in: body, viewport: viewport, at: lastTime, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
    }
    private mutating func preparePopup() {
        guard visible, available else {
            popup = nil
            popupSnapshot = nil
            popupShown = false
            popupOpenedAt = nil
            popupClosedAt = nil
            popupScrollOffset = 0
            return
        }
        guard model.open, viewport.width > 0, viewport.height > 0 else {
            if popupShown {
                popupExit = popupPose
                popupShown = false
                popupClosedAt = lastTime
            }
            if reducedMotion || popupClosedAt.map({ lastTime - $0 >= 0.12 }) == true {
                popup = nil
                popupSnapshot = nil
                popupClosedAt = nil
                popupScrollOffset = 0
            }
            return
        }
        let opening = !popupShown
        let changedQuery =
            popupSnapshot?.query != (model.query?.term ?? "")
            || popupSnapshot?.label != model.popupLabel
            || popupSnapshot?.options.map(\.id) != model.suggestions.map(\.id)
        let changedActive = popupSnapshot?.active != model.activeIndex, oldHeight = popup?.height
        if opening {
            popupStart = popup == nil ? (0, 0.97, -4) : popupPose
            popupOpenedAt = lastTime
            popupClosedAt = nil
            popupShown = true
        }
        if opening || changedQuery { popupScrollOffset = 0 }
        popupSnapshot = .init(
            options: model.suggestions, label: model.popupLabel, query: model.query?.term ?? "",
            active: model.activeIndex)
        let local = caret ?? documentLayout.caret(at: model.selection.location),
            width = min(230, max(0, body.width), max(0, viewport.width - 16)),
            height = min(240, 32 + Double(model.suggestions.count) * 38)
        let
            x = max(
                viewport.x + 8,
                min(viewport.x + viewport.width - width - 8, editorContent.x + local.x)),
            below = editorContent.y + local.y + local.height + 6,
            above = editorContent.y + local.y - height - 6
        let y =
            below + height <= viewport.y + viewport.height - 8 ? below : max(viewport.y + 8, above)
        popup = Rect(x, y, width, min(height, max(0, viewport.y + viewport.height - 8 - y)))
        guard let popup, popup.width > 0, popup.height > 0 else {
            self.popup = nil
            popupScrollOffset = 0
            return
        }
        popupScrollOffset = min(maximumPopupScroll, max(0, popupScrollOffset))
        if opening || changedQuery || changedActive || oldHeight != popup.height {
            revealActivePopupRow()
        }
    }
    private mutating func revealActivePopupRow() {
        guard let popup, let snapshot = popupSnapshot,
            snapshot.options.indices.contains(snapshot.active)
        else { return }
        let top = 28 + Double(snapshot.active) * 38, bottom = top + 38,
            space = max(0, popup.height - 8)
        if space < 38 {
            popupScrollOffset = top - 4
        } else if top < popupScrollOffset + 4 {
            popupScrollOffset = top - 4
        } else if bottom > popupScrollOffset + popup.height - 4 {
            popupScrollOffset = bottom - popup.height + 4
        }
        popupScrollOffset = min(maximumPopupScroll, max(0, popupScrollOffset))
    }
    public struct ScrollResult: Sendable, Equatable {
        public let handled: Bool, consumedVertical: Double, remainderVertical: Double,
            remainderHorizontal: Double
        public init(
            handled: Bool, consumedVertical: Double, remainderVertical: Double,
            remainderHorizontal: Double
        ) {
            self.handled = handled
            self.consumedVertical = consumedVertical
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
        }
    }
    /// Bounded panel ownership. The host dispatches only remainderVertical once
    /// to its outer scroll owner; horizontal movement is never consumed here.
    public mutating func scrollResult(
        by delta: Double, horizontal: Double = 0, x: Double, y: Double, at now: Double
    ) -> ScrollResult {
        let vertical = delta.isFinite ? delta : 0, horizontal = horizontal.isFinite ? horizontal : 0
        guard accepts(now), available, visible, popupShown, model.open, x.isFinite, y.isFinite,
            let popup
        else {
            return .init(
                handled: false, consumedVertical: 0, remainderVertical: vertical,
                remainderHorizontal: horizontal)
        }
        let pose = popupPose,
            presented = Rect(
                popup.x + popup.width * (1 - pose.scale) / 2, popup.y + pose.y,
                popup.width * pose.scale, popup.height * pose.scale
            ).clipped(to: viewport)
        guard presented.width > 0, presented.height > 0, presented.contains(x, y) else {
            return .init(
                handled: false, consumedVertical: 0, remainderVertical: vertical,
                remainderHorizontal: horizontal)
        }
        lastTime = now
        let previous = popupScrollOffset
        popupScrollOffset = min(maximumPopupScroll, max(0, previous + vertical))
        let consumed = popupScrollOffset - previous
        refresh()
        return .init(
            handled: true, consumedVertical: consumed, remainderVertical: vertical - consumed,
            remainderHorizontal: horizontal)
    }
    public var popupPose: (opacity: Double, scale: Double, y: Double) {
        guard !reducedMotion else { return (popupShown ? 1 : 0, 1, 0) }
        if let close = popupClosedAt {
            let p = UIMentionsMotion.easeIn((lastTime - close) / 0.12)
            return (
                popupExit.opacity * (1 - p), popupExit.scale + (0.97 - popupExit.scale) * p,
                popupExit.y * (1 - p)
            )
        }
        let p = UIMentionsMotion.spring(
            elapsed: lastTime - (popupOpenedAt ?? lastTime), duration: 0.3, bounce: 0.25)
        return (
            min(1, max(0, popupStart.opacity + (1 - popupStart.opacity) * p)),
            popupStart.scale + (1 - popupStart.scale) * p, popupStart.y * (1 - p)
        )
    }
    public var tokenScales: [UInt64: Double] {
        Dictionary(
            uniqueKeysWithValues: model.document.tokens.map { token in
                (
                    token.identity,
                    tokenBirth[token.identity].map {
                        0.8 + 0.2
                            * UIMentionsMotion.spring(
                                elapsed: lastTime - $0, duration: 0.3, bounce: 0.5)
                    } ?? 1
                )
            })
    }
    public var sentPose: (opacity: Double, y: Double) {
        let p =
            reducedMotion
            ? 1
            : UIMentionsMotion.spring(
                elapsed: lastTime - (sentAt ?? lastTime), duration: 0.35, bounce: 0.3)
        return (min(1, max(0, p)), 8 * (1 - p))
    }
    private mutating func collect() {
        for effect in model.takeEffects() {
            if case .shake = effect { shakeAt = lastTime }
            if case .sent = effect {
                if let sentLayout, let sentFrame {
                    exitingBubble = .init(layout: sentLayout, frame: sentFrame, began: lastTime)
                }
                sentAt = lastTime
            }
            effects.append(effect)
        }
        let current = Set(model.document.tokens.map(\.identity))
        for id in current.subtracting(knownTokenIDs) where visible && !reducedMotion {
            tokenBirth[id] = lastTime
        }
        knownTokenIDs.formUnion(current)
    }
    public mutating func takeEffects() -> [Effect] {
        collect()
        defer { effects = [] }
        return effects
    }
    @discardableResult public mutating func updateNative(
        id: String = Self.id + ".editor", document: UIMentionsDocument, selection: NSRange,
        caret: Rect?, generation: UInt64, isComposing: Bool = false, at now: Double
    ) -> Bool {
        guard accepts(now), id == Self.id + ".editor", generation == model.generation,
            caret.map(Self.valid) ?? true
        else { return false }
        lastTime = now
        guard
            model.update(
                document: document, selection: selection, isComposing: isComposing,
                generation: generation)
        else { return false }
        self.caret = caret
        collect()
        refresh()
        return true
    }
    @discardableResult public mutating func acknowledgeFocus(
        id: String = Self.id + ".editor", generation: UInt64, at now: Double
    ) -> Bool {
        guard accepts(now), available, visible, id == Self.id + ".editor",
            generation == model.generation
        else { return false }
        lastTime = now
        model.focus(true)
        return true
    }
    public mutating func blur(generation: UInt64, at now: Double) {
        guard accepts(now), generation == model.generation else { return }
        lastTime = now
        model.focus(false)
        refresh()
    }
    /// Canvas focus can dismiss a list; only the native responder callback may
    /// acknowledge editor focus through acknowledgeFocus.
    public mutating func focus(_ actualID: String?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        if actualID != Self.id + ".editor" {
            model.dismiss()
            refresh()
        }
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at now: Double, shift: Bool = false,
        isComposing: Bool = false, generation: UInt64? = nil
    ) -> Bool {
        guard accepts(now), available, visible, focused == Self.id + ".editor",
            generation == nil || generation == model.generation
        else { return false }
        lastTime = now
        let mapped: UIMentionsInput.Key
        switch key {
        case "ArrowUp": mapped = .up
        case "ArrowDown": mapped = .down
        case "Enter": mapped = .enter
        case "Tab": mapped = .tab
        case "Escape": mapped = .escape
        default: mapped = .other
        }
        let handled = model.key(mapped, shift: shift, isComposing: isComposing)
        collect()
        refresh()
        return handled
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available, visible else { return false }
        lastTime = now
        if value == Self.id + ".editor" {
            effects.append(.focus(generation: model.generation))
            return true
        }
        let handled: Bool
        if value == Self.id + ".send" {
            handled = model.send()
        } else if value.hasPrefix(Self.id + ".option."),
            let index = Int(value.dropFirst((Self.id + ".option.").count))
        {
            handled = model.choose(index)
        } else {
            return false
        }
        collect()
        refresh()
        return handled
    }
    public mutating func hover(_ value: String?) {
        guard popupShown, model.open, let value, value.hasPrefix(Self.id + ".option."),
            let index = Int(value.dropFirst((Self.id + ".option.").count))
        else { return }
        model.hover(index)
        refresh()
    }
    public func preservesNativeFocus(_ value: String) -> Bool {
        model.open && value.hasPrefix(Self.id + ".option.")
    }
    public mutating func dismissOverlays(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.dismiss()
        refresh()
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.dismiss()
        model.focus(false)
        mounted = false
        visible = false
        available = false
        popup = nil
        caret = nil
        effects = []
        popupSnapshot = nil
        popupClosedAt = nil
        tokenBirth = [:]
        exitingBubble = nil
        popupScrollOffset = 0
    }
    public func draw(
        in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard mounted, self.body == body else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init(Self.title, .text, style: .init(bold: true))], 14, false))
        for (index, line) in descriptionLines.enumerated() {
            list.text(
                line, body.x, body.y + 44 + Double(index) * 16, body.width, size: 11, ink: .muted)
        }
        UIControls.field(
            in: editor, state: focused == Self.id + ".editor" ? .focused : .normal, into: &list)
        if !nativeInputs.contains(Self.id + ".editor") {
            list.commands.append(.clip(editorContent))
            if model.document.isEmpty {
                list.text(
                    model.placeholder, editorContent.x, editorContent.y, editorContent.width,
                    size: 14, ink: .muted)
            } else {
                drawFragments(
                    documentLayout, in: editorContent, fontSize: 14, sent: false, into: &list)
            }
            list.commands.append(.unclip)
        }
        var input = HitRegion(
            editor, .choose, Self.id + ".editor",
            accessibility: .init(
                label: "Message",
                role: .combobox,
                hidden: nativeInputs.contains(Self.id + ".editor")))
        input.keyboardID = Self.id + ".editor"
        input.accessibility.expanded = model.open
        input.accessibility.controlsID = model.open ? Self.id + ".list" : nil
        input.accessibility.activeDescendantID =
            model.open ? Self.id + ".option.\(model.activeIndex)" : nil
        input.accessibility.help =
            "Multiline message. Enter sends; Shift+Enter adds a line. ↑ ↓ choose; Enter or Tab inserts a token."
        list.hits.append(input)
        list.text(
            coarse ? "Type @ or /, then tap a name" : "↑ ↓ to choose, Enter to insert", body.x,
            sendButton.y + 9, max(0, body.width - sendButton.width - 8), size: 11, ink: .muted)
        UIControls.button(
            "Send", in: sendButton, variant: .primary,
            state: focused == Self.id + ".send"
                ? .focused : hovered == Self.id + ".send" ? .hovered : .normal, action: .choose,
            value: Self.id + ".send", into: &list)
        if let exitingBubble {
            drawBubble(
                exitingBubble.layout, in: exitingBubble.frame,
                opacity: 1
                    - min(
                        1,
                        max(
                            0,
                            UIMentionsMotion.spring(
                                elapsed: lastTime - exitingBubble.began, duration: 0.35, bounce: 0.3
                            ))), y: 0, into: &list)
        }
        if let sentFrame, let sentLayout {
            drawBubble(
                sentLayout, in: sentFrame, opacity: sentPose.opacity, y: sentPose.y, into: &list)
        }
    }
    private func drawingList(_ list: DisplayList) -> DrawingList<HitAction> {
        var result = DrawingList<HitAction>(width: list.width, height: list.height)
        result.commands = list.commands
        result.hits = list.hits
        return result
    }
    private func drawBubble(
        _ layout: UIMentionsLayout, in rect: Rect, opacity: Double, y: Double,
        into list: inout DisplayList
    ) {
        var bubble = DisplayList(width: list.width, height: list.height)
        bubble.commands.append(.rounded(rect, 10, .text))
        drawFragments(
            layout,
            in: Rect(rect.x + 12, rect.y + 8, max(0, rect.width - 24), max(0, rect.height - 16)),
            fontSize: 13, sent: true, into: &bubble)
        UIFeedbackDrawing.append(
            drawingList(bubble), dy: y, opacity: opacity, clip: viewport, into: &list)
    }
    private func drawFragments(
        _ layout: UIMentionsLayout, in bounds: Rect, fontSize: Double, sent: Bool,
        into list: inout DisplayList
    ) {
        let scales = sent ? [:] : tokenScales
        let tokens = Dictionary(model.document.tokens.map { ($0.location, $0.identity) },
            uniquingKeysWith: { first, _ in first })
        for fragment in layout.fragments {
            let rect = Rect(
                bounds.x + fragment.frame.x, bounds.y + fragment.frame.y, fragment.frame.width,
                fragment.frame.height)
            let ink: Ink =
                sent
                ? .onPrimary
                : fragment.kind == .mention ? .accent : fragment.kind == .command ? .warning : .text
            if !sent, model.selection.length > 0,
                NSIntersectionRange(model.selection, fragment.range).length > 0
            {
                list.commands.append(.rounded(rect, 2, .selected))
            }
            var part = DisplayList(width: list.width, height: list.height)
            if fragment.isToken {
                part.commands.append(
                    .rounded(rect, 4, sent ? .onPrimary.opacity(0.18) : ink.opacity(0.12)))
            }
            let padding = fragment.isToken ? (sent ? 4.0 : 6.0) : 0
            part.commands.append(
                .styledText(
                    Rect(rect.x + padding, rect.y, max(0, rect.width - padding * 2), rect.height),
                    [.init(fragment.text, ink, style: .init(bold: fragment.isToken))], fontSize,
                    false))
            UIFeedbackDrawing.append(
                drawingList(part), scale: tokens[fragment.range.location].flatMap { scales[$0] } ?? 1,
                anchor: .init(rect.x + rect.width / 2, rect.y + rect.height / 2), clip: bounds,
                into: &list)
        }
    }
    public func drawOverlays(
        nativeInputs: Set<String> = [], focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) { drawOverlays(viewport: viewport, focused: focused, hovered: hovered, into: &list) }
    public func drawOverlays(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard mounted, let popup, let snapshot = popupSnapshot else { return }
        var panel = DisplayList(width: list.width, height: list.height)
        panel.commands.append(.backdrop(popup, 8, 1))
        panel.commands.append(.rounded(popup, 8, .panel))
        panel.commands.append(.roundedStroke(popup, 8, 1, .line))
        panel.commands.append(.clipRounded(popup, 8))
        panel.text(
            snapshot.label, popup.x + 12, popup.y + 8 - popupScrollOffset, max(0, popup.width - 24),
            size: 10, ink: .muted)
        var group = HitRegion(
            popup, .choose, Self.id + ".list",
            accessibility: .init(
                label: snapshot.label,
                role: .listbox))
        group.accessibility.only = true
        panel.hits.append(group)
        for (index, option) in snapshot.options.enumerated() {
            let row = Rect(
                popup.x + 4, popup.y + 28 + Double(index) * 38 - popupScrollOffset,
                max(0, popup.width - 8), 38)
            let visibleRow = row.clipped(to: popup.inset(4)).clipped(to: viewport)
            guard visibleRow.width > 0, visibleRow.height > 0 else { continue }
            if index == snapshot.active { panel.commands.append(.rounded(row, 5, .raised)) }
            let leading = option.kind == .mention ? 30.0 : 0
            if option.kind == .mention {
                panel.commands.append(.rounded(Rect(row.x + 8, row.y + 8, 22, 22), 11, .selected))
                let initials = option.label.split(separator: " ").compactMap(\.first).map(
                    String.init
                ).joined()
                panel.text(initials, row.x + 11, row.y + 12, 20, size: 9, ink: .accent)
            }
            let x = row.x + 8 + leading
            panel.commands.append(
                .styledText(
                    Rect(x, row.y + 10, max(0, row.width - leading - 16), 20),
                    option.kind == .mention
                        ? UIAddressAutocompleteDrawing.titleRuns(
                            option.label, query: snapshot.query) : [.init(option.label, .text)], 13,
                    false))
            let hintX = x + Self.textWidth(option.label, size: 13) + 8
            if let hint = option.hint {
                panel.text(
                    hint, hintX, row.y + 11, max(0, row.x + row.width - hintX - 8), size: 11,
                    ink: .muted)
            }
            var hit = HitRegion(
                visibleRow, .choose, Self.id + ".option.\(index)",
                accessibility: .init(
                    label: option.label + (option.hint.map { ", " + $0 } ?? ""),
                    role: .option, checked: false))
            hit.accessibility.parentID = Self.id + ".list"
            hit.accessibility.positionInSet = index + 1
            hit.accessibility.setSize = snapshot.options.count
            panel.hits.append(hit)
        }
        panel.commands.append(.unclip)
        let firstHit = list.hits.count
        UIFeedbackDrawing.append(
            drawingList(panel), dy: popupPose.y, scale: popupPose.scale,
            anchor: .init(popup.x + popup.width / 2, popup.y), opacity: popupPose.opacity,
            interactive: popupShown, clip: viewport, into: &list)
        // Transform-time viewport clipping may remove a row at the panel edge.
        // Such rows have neither pointer targets nor hidden/zero-size AX hits.
        if firstHit < list.hits.count {
            let valid = list.hits[firstHit...].filter {
                $0.rect.width > 0 && $0.rect.height > 0 && $0.accessibility.hidden != true
            }
            list.hits.replaceSubrange(firstHit..., with: valid)
        }
    }
    private static func textWidth(_ text: String, size: Double) -> Double {
        ceil(
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(
                    TextTypography.attributed([.init(text, .text)], size: size, mono: false)), nil,
                nil, nil))
    }
}
