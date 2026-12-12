import StingRender
import Foundation
@testable import OneShotUI

public struct UILibraryAssistantChatState: Sendable {
    public static let cardIndex = 174, id = "ai.chat", title = "Chat",
        caption =
            "Answers compose the library’s own components: charts, tables, code blocks, sources, checklists and approval cards. Type / for commands."
    public struct CopyRequest: Sendable, Equatable { public let generation: UInt64, text: String }
    public enum Effect: Sendable, Equatable {
        case focus(String)
        case clipboardWrite(CopyRequest)
        case cancelCopy(UInt64)
        case announcement(String)
        case action(title: String, description: String)
        case openDataGrid
    }
    public struct ScrollResult: Sendable { public let handled: Bool, outerV: Double }
    public struct TurnLayout: Sendable {
        public let turn: Int, bounds, user, answer, tool, rich, actions, versions: Rect
        public let userMessage, assistantMessage: UIAIMessage
        public let userLayout, assistantLayout: UIChatMessage.Layout
    }
    public struct Layout: Sendable {
        public let bounds, conversation, input, editor, send: Rect, turns: [TurnLayout],
            suggestions: [Rect], suggestionTexts: [String], contentHeight: Double
    }
    public private(set) var metricRevision: UInt64 = 0
    public private(set) var model = UIAssistantChat(), richContent = UIAssistantChatRichContent(),
        height = 560.0, lastTime = 0.0, generation: UInt64 = 1, layout: Layout?, focusedID: String?
    public var available: Bool { !disposed && enabled && visible }
    public var isAnimating: Bool { available && (model.isAnimating || richContent.isAnimating) }
    public var nextDeadline: Double? {
        disposed ? nil : [model.nextDeadline, richContent.nextDeadline].compactMap { $0 }.min()
    }
    public var overlayPanel: Rect? { available && model.popup ? popupRect : nil }
    public var overlayPanels: [Rect] { overlayPanel.map { [$0] } ?? [] }
    public var nativeInputIDs: Set<String> { Set(fields.map(\.id)) }
    public var fields: [UILibraryAIField] {
        guard available, let layout else { return [] }
        var result = [
            UILibraryAIField(
                id: Self.id + ".message", rect: layout.editor, text: draft, label: "Message",
                placeholder: model.placeholder, generation: generation,
                selection: clamp(selection, text: draft), enabled: true)
        ]
        for item in layout.turns {
            guard let approval = richContent.approvals[item.turn], approval.phase == "edit",
                item.rich.height > 0
            else { continue }
            let id = Self.id + ".turn.\(item.turn).draft",
                presentation = model.presentation(item.turn),
                base = richContent.draftRect(in: item.rich)
            let rect = Rect(
                base.x, base.y + presentation.y + presentation.partY, base.width, base.height)
            let visible = rect.clipped(to: layout.conversation).clipped(to: viewport)
            guard visible.width > 0, visible.height > 0 else { continue }
            // Native clipping retains the document's full origin and dimensions;
            // scrolling through the log must not reanchor its first text line.
            result.append(
                .init(
                    id: id, rect: rect, text: approval.body, label: "Edit message",
                    generation: generation,
                    selection: clamp(draftSelections[item.turn], text: approval.body),
                    opacity: presentation.opacity * presentation.partOpacity, multiline: true,
                    clip: layout.conversation))
        }
        return result.filter {
            let visible = $0.rect.clipped(to: viewport)
            return visible.width > 0 && visible.height > 0
        }
    }
    private struct PreparationKey: Sendable, Equatable {
        let model, rich: UInt64, body, viewport: Rect, scroll, popupOffset: Double, pinned, coarse,
            popup, available: Bool, command: Int
    }
    private struct CachedMessage: Sendable {
        let message: UIAIMessage, width: Double, layout: UIChatMessage.Layout
    }
    private var preparationKey: PreparationKey?, messageCache: [String: CachedMessage] = [:]
    private var layoutRevision: UInt64 = 0
    private var effects: [Effect] = [], body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0),
        captionLines: [String] = [], contentY = 76.0, scroll = 0.0, pinned = true, width = 0.0,
        draft = "", selection: NSRange?, draftSelections: [Int: NSRange] = [:], composing = false,
        popupRect: Rect?, popupOffset = 0.0
    private var disposed = false, enabled = true, visible = false, reduced = false, coarse = false,
        copySequence: UInt64 = 0,
        pendingCopies: [UInt64: (model: UInt64?, code: (turn: Int, generation: UInt64)?)] = [:]
    public init() {}
    public init(model: UIAssistantChat) {
        self.model = model
        draft = model.text
    }
    private func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    private func clamp(_ value: NSRange?, text: String) -> NSRange {
        let n = text.utf16.count, location = min(n, max(0, value?.location ?? n))
        return NSRange(location: location, length: min(max(0, value?.length ?? 0), n - location))
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at now: Double? = nil, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, width <= 16384, viewportWidth.isFinite, viewportWidth >= 0
        else { return height }
        if self.width != width || captionLines.isEmpty {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        self.width = width
        self.coarse = coarse
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
        height = contentY + 420 + (coarse ? 52 : 44) + 10 + 20
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.width <= 16384, body.height >= 0,
            viewport.width >= 0, viewport.height >= 0
        else { return }
        lastTime = now
        self.body = body
        self.viewport = viewport
        enabled = available
        reduced = reducedMotion
        self.coarse = coarse
        let overlap = body.clipped(to: viewport)
        visible = overlap.width > 0 && overlap.height > 0
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        model.advance(at: now, visible: self.available, reducedMotion: reducedMotion)
        richContent.prepare(
            turns: model.turns, width: min(560, body.width * 0.92), at: now,
            visible: self.available, reducedMotion: reducedMotion)
        if !self.available {
            model.setPopup(false)
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
        }
        collect()
        refreshLayout()
    }
    private func currentPreparationKey() -> PreparationKey {
        .init(
            model: model.revision, rich: richContent.revision, body: body, viewport: viewport,
            scroll: scroll, popupOffset: popupOffset, pinned: pinned, coarse: coarse,
            popup: model.popup, available: available, command: model.activeCommand)
    }
    private mutating func messageLayout(_ message: UIAIMessage, in rect: Rect)
        -> UIChatMessage.Layout
    {
        let local: UIChatMessage.Layout
        if let cached = messageCache[message.id], cached.message == message,
            cached.width == rect.width
        {
            local = cached.layout
        } else {
            metricRevision &+= 1
            local = UIChatMessage.layout(message, in: Rect(0, 0, rect.width, 0))
            messageCache[message.id] = .init(message: message, width: rect.width, layout: local)
        }
        func offset(_ r: Rect) -> Rect { Rect(r.x + rect.x, r.y + rect.y, r.width, r.height) }
        return .init(
            bounds: offset(local.bounds),
            blocks: local.blocks.map {
                .init(kind: $0.kind, rect: offset($0.rect), partIndex: $0.partIndex, key: $0.key)
            }, height: local.height)
    }
    private mutating func refreshLayout() {
        let key = currentPreparationKey()
        guard key != preparationKey else { return }
        layoutRevision &+= 1
        let conversation = Rect(body.x, body.y + contentY, body.width, 420),
            input = Rect(body.x, conversation.y + 430, body.width, coarse ? 52 : 44),
            editor = Rect(input.x + 16, input.y + 8, max(0, input.width - 68), input.height - 16),
            send = Rect(
                input.x + max(0, input.width - (coarse ? 44 : 36)) - 4, input.y + 4,
                coarse ? 44 : 36, input.height - 8), contentWidth = body.width
        var y = conversation.y, items: [TurnLayout] = []
        for turn in model.turns {
            let
                user = UIAIMessage(
                    id: "u\(turn.id)", role: .user, parts: [.text(.init(text: turn.question))]),
                assistant = UIAIMessage(
                    id: "a\(turn.id)", role: .assistant,
                    parts: turn.phase == .dots
                        ? [] : [.text(.init(text: turn.phase == .tool ? "" : turn.text))],
                    status: turn.phase == .dots || turn.phase == .tool || turn.phase == .stream
                        ? .streaming : .done, stopped: turn.stopped),
                u = messageLayout(user, in: Rect(body.x, y, contentWidth, 0))
            y += u.height + 10
            let
                toolShown =
                    turn.script.tool.count == 3 && turn.phase != .dots
                    && (turn.phase != .done || !turn.stopped || !turn.shown.isEmpty),
                toolHeight = toolShown ? (turn.toolOpen ? 77.0 : 34.0) : 0
            var a = messageLayout(assistant, in: Rect(body.x, y, contentWidth, 0)),
                blocks: [UIChatMessage.Block] = []
            // Message primitives draw the common name/text/actions. Tool and
            // rich content are placed between the name and text/action rows.
            for block in a.blocks {
                if case .actions = block.kind { continue }
                if case .typing = block.kind, turn.phase != .dots { continue }
                blocks.append(block)
            }
            let nameHeight = 25.0,
                toolRect = Rect(body.x, y + nameHeight, min(560, contentWidth * 0.92), toolHeight),
                shift = toolShown ? toolHeight + 6 : 0
            blocks = blocks.map { block in
                if case .name = block.kind { return block }
                return .init(
                    kind: block.kind,
                    rect: Rect(
                        block.rect.x, block.rect.y + shift, block.rect.width, block.rect.height),
                    partIndex: block.partIndex, key: block.key)
            }
            let baseHeight = max(nameHeight, a.height - (turn.phase == .done ? 36 : 0)) + shift
            a = .init(
                bounds: Rect(body.x, y, contentWidth, baseHeight), blocks: blocks,
                height: baseHeight)
            let answerRect = Rect(body.x, y, contentWidth, baseHeight)
            y += baseHeight
            let
                partHeight =
                    turn.phase == .done && !turn.stopped
                    ? turn.script.part.map {
                        richContent.measureHeight(
                            $0, width: min(560, contentWidth * 0.92), turn: turn.id)
                    } ?? 0 : 0,
                rich = Rect(body.x, y + 10, min(560, contentWidth * 0.92), partHeight)
            if partHeight > 0 { y += partHeight + 10 }
            let
                actionHeight =
                    turn.phase == .done
                    ? (turn.script.versions.count > 1 && contentWidth < (turn.stopped ? 354 : 298)
                        ? 60.0 : 28.0) : 0,
                actions = Rect(body.x, y + 6, min(contentWidth, 300), actionHeight),
                versions = Rect(body.x, y + 6 + (actionHeight > 28 ? 32 : 0), 100, 28)
            if turn.phase == .done { y += actionHeight + 12 }
            items.append(
                .init(
                    turn: turn.id, bounds: Rect(body.x, u.bounds.y, contentWidth, y - u.bounds.y),
                    user: u.bounds, answer: answerRect, tool: toolRect, rich: rich,
                    actions: actions, versions: versions, userMessage: user,
                    assistantMessage: assistant, userLayout: u, assistantLayout: a))
            y += 14
        }
        let texts = model.turns.isEmpty ? model.starters : model.latestFollowUps
        var suggestions: [Rect] = [], sx = body.x, sy = y
        for text in texts {
            let w = min(max(70, Double(text.count) * 6 + 26), max(1, body.width))
            if sx + w > body.x + body.width, sx > body.x {
                sx = body.x
                sy += 38
            }
            suggestions.append(Rect(sx, sy, w, 30))
            sx += w + 8
        }
        if !texts.isEmpty { y = sy + 38 }
        let content = max(0, y - conversation.y), maximum = max(0, content - conversation.height)
        if pinned { scroll = maximum } else { scroll = min(maximum, max(0, scroll)) }
        func shiftRect(_ r: Rect) -> Rect { Rect(r.x, r.y - scroll, r.width, r.height) }
        func shiftLayout(_ g: UIChatMessage.Layout) -> UIChatMessage.Layout {
            .init(
                bounds: shiftRect(g.bounds),
                blocks: g.blocks.map {
                    .init(
                        kind: $0.kind, rect: shiftRect($0.rect), partIndex: $0.partIndex,
                        key: $0.key)
                }, height: g.height)
        }
        items = items.map {
            .init(
                turn: $0.turn, bounds: shiftRect($0.bounds), user: shiftRect($0.user),
                answer: shiftRect($0.answer), tool: shiftRect($0.tool), rich: shiftRect($0.rich),
                actions: shiftRect($0.actions), versions: shiftRect($0.versions),
                userMessage: $0.userMessage, assistantMessage: $0.assistantMessage,
                userLayout: shiftLayout($0.userLayout),
                assistantLayout: shiftLayout($0.assistantLayout))
        }
        layout = .init(
            bounds: body, conversation: conversation, input: input, editor: editor, send: send,
            turns: items, suggestions: suggestions.map(shiftRect), suggestionTexts: texts,
            contentHeight: content)
        if available, model.popup {
            let h = min(300, min(viewport.height * 0.45, 40 + Double(model.commands.count) * 36)),
                w = min(280, max(0, viewport.width - 32)),
                x = min(
                    max(viewport.x + 16, input.x),
                    max(viewport.x + 16, viewport.x + viewport.width - 16 - w))
            popupRect = Rect(x, max(viewport.y + 8, input.y - h - 4), w, h)
            let maxOffset = max(0, 40 + Double(model.matches.count) * 36 - h)
            popupOffset = min(maxOffset, max(0, popupOffset))
            let top = Double(model.activeCommand) * 36, bottom = top + 36
            if top < popupOffset {
                popupOffset = top
            } else if bottom > popupOffset + h - 40 {
                popupOffset = bottom - (h - 40)
            }
        } else {
            popupRect = nil
            popupOffset = 0
        }
        preparationKey = currentPreparationKey()
        if messageCache.count > 400 {
            let ids = Set(model.turns.flatMap { ["u\($0.id)", "a\($0.id)"] })
            messageCache = messageCache.filter { ids.contains($0.key) }
        }
    }
    private mutating func collect() {
        for effect in model.takeEffects() {
            switch effect {
            case .announcement(let text): effects.append(.announcement(text))
            case .clipboardWrite(let request):
                copySequence &+= 1
                pendingCopies[copySequence] = (request.generation, nil)
                effects.append(.clipboardWrite(.init(generation: copySequence, text: request.text)))
            case .cancelCopy(let internalGeneration):
                for (key, value) in pendingCopies where value.model == internalGeneration {
                    effects.append(.cancelCopy(key))
                    pendingCopies[key] = nil
                }
            case .approval(_, let approved):
                effects.append(
                    .action(
                        title: approved ? "Send to Sam" : "Don’t send",
                        description: "Demo only. No email was sent."))
            case .openDataGrid: effects.append(.openDataGrid)
            }
        }
    }
    private mutating func cancelCodeCopies(turn: Int) {
        for (id, pending) in pendingCopies where pending.code?.turn == turn {
            effects.append(.cancelCopy(id))
            pendingCopies[id] = nil
        }
    }
    public mutating func takeEffects() -> [Effect] {
        collect()
        defer { effects = [] }
        return effects
    }
    @discardableResult public mutating func completeCopy(
        generation: UInt64, success: Bool, at now: Double
    ) -> Bool {
        guard accepts(now), let value = pendingCopies.removeValue(forKey: generation) else {
            return false
        }
        lastTime = now
        if let modelGeneration = value.model {
            _ = model.completeCopy(generation: modelGeneration, success: success, at: now)
        }
        if let code = value.code {
            richContent.acknowledgeCodeCopy(
                code.generation, turn: code.turn, success: success, at: now)
            effects.append(.announcement(success ? "Copied" : "Couldn’t copy"))
        }
        collect()
        return true
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available else { return false }
        lastTime = now
        richContent.prepare(
            turns: model.turns, width: min(560, body.width * 0.92), at: now, visible: available,
            reducedMotion: reduced)
        var accepted = false
        if value == Self.id + ".outside" {
            model.setPopup(false)
            accepted = true
        } else if value == Self.id + ".message" {
            effects.append(.focus(value))
            accepted = true
        } else if value == Self.id + ".send" {
            if model.busy {
                accepted = model.stop(at: now)
            } else {
                accepted = model.submit(model.text, at: now)
                if accepted {
                    draft = model.text
                    selection = nil
                    generation &+= 1
                    composing = false
                }
            }
        } else if value == Self.id + ".jump" {
            pinned = true
            accepted = true
        } else if value.hasPrefix(Self.id + ".command."), model.popup,
            let i = Int(value.dropFirst((Self.id + ".command.").count))
        {
            accepted = model.chooseCommand(i, at: now)
            if accepted {
                draft = model.text
                selection = nil
                generation &+= 1
            }
        } else if value.hasPrefix(Self.id + ".suggestion."),
            let i = Int(value.dropFirst((Self.id + ".suggestion.").count)), let layout,
            layout.suggestionTexts.indices.contains(i)
        {
            accepted = model.submit(layout.suggestionTexts[i], clearingInput: false, at: now)
        } else if value.hasPrefix(Self.id + ".turn.") {
            let parts = String(value.dropFirst((Self.id + ".turn.").count)).split(separator: ".")
                .map(String.init)
            if parts.count >= 2, let id = Int(parts[0]),
                let turn = model.turns.first(where: { $0.id == id })
            {
                switch parts[1] {
                case "tool": accepted = model.toggleTool(id)
                case "copy": accepted = model.copy(id, at: now)
                case "up": accepted = model.rate(id, rating: 1)
                case "down": accepted = model.rate(id, rating: -1)
                case "retry": accepted = model.restream(id, at: now)
                case "previous":
                    if let turn = model.turns.first(where: { $0.id == id }) {
                        accepted = model.restream(id, version: turn.version - 1, at: now)
                    }
                case "next":
                    if let turn = model.turns.first(where: { $0.id == id }) {
                        accepted = model.restream(id, version: turn.version + 1, at: now)
                    }
                case "data":
                    if turn.script.part == .table, turn.phase == .done, !turn.stopped {
                        model.openDataGrid()
                        accepted = true
                    }
                case "chart":
                    if turn.script.part == .chart, turn.phase == .done, !turn.stopped,
                        parts.count > 2, let i = Int(parts[2])
                    {
                        accepted = richContent.selectChart(i, turn: id)
                    }
                case "check":
                    if turn.script.part == .checklist, turn.phase == .done, !turn.stopped,
                        parts.count > 2, let i = Int(parts[2])
                    {
                        accepted = richContent.toggle(i, turn: id)
                    }
                case "approval":
                    if turn.script.part == .approval, turn.phase == .done, !turn.stopped,
                        parts.count > 2
                    {
                        accepted = richContent.approval(parts[2], turn: id)
                        if accepted, parts[2] == "edit", richContent.approvals[id]?.phase == "edit"
                        {
                            effects.append(.focus(Self.id + ".turn.\(id).draft"))
                        }
                        if accepted, parts[2] == "send" {
                            effects.append(
                                .action(
                                    title: "Demo email",
                                    description:
                                        "Pretending to send to Sam. No email leaves this gallery."))
                        }
                    }
                case "draft":
                    if richContent.approvals[id]?.phase == "edit", turn.phase == .done {
                        effects.append(.focus(value))
                        accepted = true
                    }
                case "code":
                    if turn.script.part == .code, turn.phase == .done, !turn.stopped,
                        parts.last == "copy",
                        let request = richContent.requestCodeCopy(turn: id, at: now)
                    {
                        cancelCodeCopies(turn: id)
                        copySequence &+= 1
                        pendingCopies[copySequence] = (nil, (id, request.generation))
                        effects.append(
                            .clipboardWrite(.init(generation: copySequence, text: request.text)))
                        accepted = true
                    }
                default: break
                }
            }
        }
        collect()
        if accepted {
            if value.hasSuffix(".retry") || value.hasSuffix(".previous")
                || value.hasSuffix(".next"),
                let id = Int(
                    value.dropFirst((Self.id + ".turn.").count).split(separator: ".").first ?? "")
            {
                cancelCodeCopies(turn: id)
                draftSelections[id] = nil
                generation &+= 1
            }
            refreshLayout()
        }
        return accepted
    }
    public mutating func focus(_ actualID: String?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        focusedID = actualID
        model.setPopup(actualID == Self.id + ".message")
        refreshLayout()
    }
    @discardableResult public mutating func updateField(
        id: String, text: String, selection: NSRange? = nil, isComposing: Bool = false,
        generation: UInt64? = nil, at now: Double
    ) -> Bool {
        guard accepts(now), generation == nil || generation == self.generation else { return false }
        lastTime = now
        if id == Self.id + ".message" {
            self.selection = clamp(selection, text: text)
            draft = String(text.prefix(65536))
            composing = isComposing
            if !isComposing { model.updateText(draft, open: available && focusedID == id) }
            refreshLayout()
            return true
        }
        let parts = id.split(separator: ".").map(String.init)
        if parts.count == 5, parts[0] == "ai", parts[1] == "chat", parts[2] == "turn",
            let turn = Int(parts[3]), parts[4] == "draft",
            richContent.approvals[turn]?.phase == "edit"
        {
            draftSelections[turn] = clamp(selection, text: text)
            richContent.updateDraft(text, turn: turn)
            refreshLayout()
            return true
        }
        return false
    }
    @discardableResult public mutating func commitField(_ id: String, at now: Double) -> Bool {
        guard accepts(now) else { return false }
        if id == Self.id + ".message" {
            lastTime = now
            if !composing { model.updateText(draft, open: available && focusedID == id) }
            return true
        }
        return fields.contains { $0.id == id }
    }
    public mutating func blurField(_ id: String, at now: Double) {
        _ = commitField(id, at: now)
        if id == Self.id + ".message" {
            model.setPopup(false)
            refreshLayout()
        }
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, at now: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), available, !isComposing, !composing, !modifiers.reservesNavigation
        else { return false }
        lastTime = now
        if focused == Self.id + ".message" {
            if model.popup {
                switch key {
                case "Escape":
                    model.setPopup(false)
                    refreshLayout()
                    return true
                case "ArrowDown":
                    _ = model.moveCommand(1)
                    refreshLayout()
                    return true
                case "ArrowUp":
                    _ = model.moveCommand(-1)
                    refreshLayout()
                    return true
                case "Enter": return activate(Self.id + ".command.\(model.activeCommand)", at: now)
                case "Tab":
                    if modifiers.contains(.shift) {
                        model.setPopup(false)
                        refreshLayout()
                        return false
                    }
                    return activate(Self.id + ".command.\(model.activeCommand)", at: now)
                default: return false
                }
            }
            if key == "Enter" {
                if model.busy { return true }
                return activate(Self.id + ".send", at: now)
            }
            return false
        }
        if !isEditing, ["Enter", " "].contains(key), let focused {
            return activate(focused, at: now)
        }
        return false
    }
    public mutating func scrollResult(
        x: Double, y: Double, deltaX: Double, deltaY: Double, at now: Double
    ) -> ScrollResult {
        guard accepts(now), available, deltaX.isFinite, deltaY.isFinite else {
            return .init(handled: false, outerV: deltaY)
        }
        lastTime = now
        if let panel = overlayPanel, panel.contains(x, y) {
            let t = UIScrollTransfer(
                delta: deltaY, offset: popupOffset,
                maximum: max(0, 40 + Double(model.matches.count) * 36 - panel.height))
            popupOffset = t.offset
            return .init(handled: true, outerV: t.remainder)
        }
        guard let layout, layout.conversation.contains(x, y) else {
            return .init(handled: false, outerV: deltaY)
        }
        var remainingY = deltaY
        if let item = layout.turns.first(where: { $0.rich.contains(x, y) }),
            model.turns.first(where: { $0.id == item.turn })?.script.part == .code
        {
            let code = richContent.scrollCode(
                turn: item.turn, dx: deltaX, dy: deltaY, in: item.rich)
            remainingY = code.remainderY
        }
        let transfer = UIScrollTransfer(
            delta: remainingY, offset: scroll,
            maximum: max(0, layout.contentHeight - layout.conversation.height))
        scroll = transfer.offset
        pinned = max(0, layout.contentHeight - layout.conversation.height) - scroll <= 32
        refreshLayout()
        return .init(handled: true, outerV: transfer.remainder)
    }
    public mutating func dismissPopup(at now: Double, restoringFocus: Bool = false) {
        guard accepts(now) else { return }
        lastTime = now
        model.setPopup(false)
        if restoringFocus, available { effects.append(.focus(Self.id + ".message")) }
        refreshLayout()
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hits.filter { !$0.value.hasSuffix(".outside") }
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.unmount(at: now)
        collect()
        for id in pendingCopies.keys { effects.append(.cancelCopy(id)) }
        pendingCopies = [:]
        effects.removeAll {
            if case .focus = $0 { return true }
            return false
        }
        disposed = true
        visible = false
        generation &+= 1
        popupRect = nil
    }
    public func draw(
        in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard !disposed, body == self.body, let layout else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init(Self.title, .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        var buffer = DrawingList<HitAction>(width: body.width, height: height)
        let start = buffer.hits.count
        buffer.commands.append(.clip(layout.conversation))
        for item in layout.turns {
            guard item.bounds.y + item.bounds.height > layout.conversation.y,
                item.bounds.y < layout.conversation.y + layout.conversation.height,
                let turn = model.turns.first(where: { $0.id == item.turn })
            else { continue }
            let prefix = Self.id + ".turn.\(turn.id)", presentation = model.presentation(turn.id)
            var turnBuffer = DrawingList<HitAction>(width: body.width, height: item.bounds.height)
            UIChatMessageDrawing.draw(
                item.userMessage, layout: item.userLayout, id: prefix, allowRetry: false,
                available: available, into: &turnBuffer)
            UIChatMessageDrawing.draw(
                item.assistantMessage, layout: item.assistantLayout, id: prefix, busy: model.busy,
                allowRetry: false, available: available, typingTime: model.typingTime,
                reducedMotion: reduced, into: &turnBuffer)

            if item.tool.height > 0 {
                let label = turn.script.tool[turn.phase == .tool ? 0 : 1]
                UIControls.button(
                    (turn.toolOpen ? "⌄  " : "›  ") + label,
                    in: Rect(item.tool.x, item.tool.y, item.tool.width, 34), variant: .ghost,
                    action: available ? .choose : nil, value: prefix + ".tool", into: &turnBuffer)
                if let i = turnBuffer.hits.indices.last {
                    turnBuffer.hits[i].accessibility.expanded = turn.toolOpen
                    turnBuffer.hits[i].accessibility.busy = turn.phase == .tool
                }
                turnBuffer.commands.append(.roundedStroke(item.tool, 7, 1, .line))
                if turn.toolOpen {
                    UIChatMessageDrawing.drawLines(
                        turn.script.tool[2],
                        in: Rect(
                            item.tool.x + 12, item.tool.y + 41, max(0, item.tool.width - 24), 32),
                        ink: .muted, mono: true, into: &turnBuffer)
                }
            }
            if item.rich.height > 0, let part = turn.script.part {
                var partBuffer = DrawingList<HitAction>(
                    width: item.rich.width, height: item.rich.height)
                richContent.draw(
                    part, turn: turn.id, in: item.rich, id: prefix, focused: focused,
                    hovered: hovered, nativeInputs: nativeInputs, into: &partBuffer)
                UIAssistantChatDrawing.append(
                    partBuffer, id: prefix + ".part", revision: layoutRevision, bounds: item.rich,
                    viewport: layout.conversation, opacity: presentation.partOpacity,
                    y: presentation.partY, into: &turnBuffer)
            }
            if turn.phase == .done {
                var x = item.actions.x
                func button(_ title: String, _ width: Double, _ suffix: String) {
                    let value = prefix + suffix
                    UIControls.button(
                        title, in: Rect(x, item.actions.y, width, 28), variant: .ghost,
                        state: model.busy
                            ? .disabled
                            : (focused == value
                                ? .focused : (hovered == value ? .hovered : .normal)),
                        action: available ? .choose : nil, value: value, into: &turnBuffer)
                    x += width + 3
                }
                if turn.stopped {
                    turnBuffer.text("Stopped", x, item.actions.y + 7, 50, size: 11, ink: .muted)
                    x += 56
                }
                if !turn.text.isEmpty {
                    let copied = model.copyFeedback[turn.id]
                    button(
                        copied == true ? "Copied" : (copied == false ? "Failed" : "Copy"), 50,
                        ".copy")
                }
                button(turn.rating == 1 ? "● ↑" : "↑", 28, ".up")
                button(turn.rating == -1 ? "● ↓" : "↓", 28, ".down")
                button(turn.stopped ? "Retry" : "Regenerate", 88, ".retry")
                if turn.script.versions.count > 1 {
                    let y = item.versions.y
                    if item.actions.height > 28 { x = item.actions.x }
                    UIControls.button(
                        "‹", in: Rect(x, y, 24, 28), variant: .ghost,
                        state: model.busy ? .disabled : .normal, action: available ? .choose : nil,
                        value: prefix + ".previous", accessibilityLabel: "Previous version",
                        into: &turnBuffer)
                    turnBuffer.commands.append(
                        .centerText(
                            Rect(x + 24, y, 44, 28),
                            "\(turn.version+1) / \(turn.script.versions.count)", 11, .muted, false))
                    UIControls.button(
                        "›", in: Rect(x + 68, y, 24, 28), variant: .ghost,
                        state: model.busy ? .disabled : .normal, action: available ? .choose : nil,
                        value: prefix + ".next", accessibilityLabel: "Next version",
                        into: &turnBuffer)
                }
            }
            UIAssistantChatDrawing.append(
                turnBuffer, id: prefix + ".entry", revision: layoutRevision, bounds: item.bounds,
                viewport: layout.conversation, opacity: presentation.opacity, y: presentation.y,
                into: &buffer)
        }
        var suggestions = DrawingList<HitAction>(width: body.width, height: 420)
        for (i, r) in layout.suggestions.enumerated() {
            UIControls.button(
                layout.suggestionTexts[i], in: r, variant: .secondary,
                state: model.busy ? .disabled : .normal, action: available ? .choose : nil,
                value: Self.id + ".suggestion.\(i)", into: &suggestions)
        }
        UIAssistantChatDrawing.append(
            suggestions, id: Self.id + ".suggestions", revision: layoutRevision,
            bounds: layout.conversation, viewport: layout.conversation,
            opacity: model.turns.last.map { model.presentation($0.id).followUpOpacity } ?? 1,
            into: &buffer)
        buffer.commands.append(.unclip)
        for i in buffer.hits.indices.reversed() where i >= start {
            buffer.hits[i].rect = buffer.hits[i].rect.clipped(to: layout.conversation).clipped(
                to: viewport)
            if buffer.hits[i].rect.width <= 0 || buffer.hits[i].rect.height <= 0 {
                buffer.hits.remove(at: i)
            }
        }
        if !pinned {
            UIControls.button(
                "Jump to latest ↓",
                in: Rect(
                    layout.conversation.x + max(0, layout.conversation.width / 2 - 65),
                    layout.conversation.y + layout.conversation.height - 38,
                    min(130, layout.conversation.width), 30), variant: .secondary,
                action: available ? .choose : nil, value: Self.id + ".jump", into: &buffer)
        }
        buffer.commands.append(.rounded(layout.input, layout.input.height / 2, .panel))
        buffer.commands.append(
            .roundedStroke(
                layout.input, layout.input.height / 2, 1,
                focused == Self.id + ".message" ? .muted : .line))
        if !nativeInputs.contains(Self.id + ".message") {
            buffer.text(
                draft.isEmpty ? model.placeholder : draft, layout.editor.x,
                layout.editor.y + max(0, (layout.editor.height - 20) / 2), layout.editor.width,
                size: 13, ink: draft.isEmpty ? .muted : .text)
        }
        var field = ControlRegion<HitAction>(
            layout.editor, .choose, Self.id + ".message",
            accessibility: .init(
                label: "Message",
                role: .combobox))
        field.accessibility.hidden = nativeInputs.contains(Self.id + ".message")
        field.accessibility.expanded = model.popup
        field.accessibility.controlsID = Self.id + ".commands"
        field.accessibility.activeDescendantID =
            model.popup ? Self.id + ".command.\(model.activeCommand)" : nil
        buffer.hits.append(field)
        UIControls.button(
            "", in: layout.send, variant: .primary,
            state: !model.busy && model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? .disabled : .normal, icon: model.busy ? .stop : .send,
            action: available ? .choose : nil, value: Self.id + ".send",
            accessibilityLabel: model.busy ? "Stop" : "Send", into: &buffer)
        list.commands += buffer.commands
        list.hits += buffer.hits
    }
    public func drawOverlays(
        viewport: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard available, let r = overlayPanel else { return }
        var outside = HitRegion(
            viewport, .choose, Self.id + ".outside",
            accessibility: .init(label: "Dismiss commands"))
        outside.accessibility.hidden = true
        list.hits.append(outside)
        list.commands.append(.rounded(r, 10, .panel))
        list.commands.append(.roundedStroke(r, 10, 1, .line))
        list.text("COMMANDS", r.x + 12, r.y + 12, r.width - 24, size: 10, ink: .muted)
        list.commands.append(.clip(Rect(r.x, r.y + 34, r.width, max(0, r.height - 38))))
        var group = HitRegion(
            r, .choose, Self.id + ".commands",
            accessibility: .init(
                label: "Commands",
                role: .listbox))
        group.accessibility.only = true
        group.accessibility.activeDescendantID = Self.id + ".command.\(model.activeCommand)"
        list.hits.append(group)
        for (i, command) in model.matches.enumerated() {
            let row = Rect(r.x + 4, r.y + 36 + Double(i) * 36 - popupOffset, r.width - 8, 36),
                clip = row.clipped(to: Rect(r.x, r.y + 34, r.width, max(0, r.height - 38)))
            guard clip.height > 0 else { continue }
            if i == model.activeCommand { list.commands.append(.rounded(row, 6, .raised)) }
            list.text(command.cmd, row.x + 10, row.y + 3, max(0, row.width - 20), size: 12)
            list.text(
                command.hint, row.x + 10, row.y + 19, max(0, row.width - 20), size: 10, ink: .muted)
            var hit = HitRegion(
                clip, .choose, Self.id + ".command.\(i)",
                accessibility: .init(
                    label: command.cmd + ", " + command.hint, role: .option,
                    checked: i == model.activeCommand))
            hit.accessibility.parentID = Self.id + ".commands"
            hit.accessibility.positionInSet = i + 1
            hit.accessibility.setSize = model.matches.count
            list.hits.append(hit)
        }
        list.commands.append(.unclip)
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
