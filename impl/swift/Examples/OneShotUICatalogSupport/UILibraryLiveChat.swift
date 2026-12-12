import StingRender
import Foundation
@testable import OneShotUI

/// AISection's pinned Live chat specimen. Streams are executed by the host;
/// synthetic poses below are explicitly offline fixtures, never provider work.
public struct UILibraryLiveChatState: Sendable {
    public static let cardIndex = 173, id = "ai.live-chat", title = "Live chat (real stream)"
    public static let caption =
        "useAiChat over a local fake model that streams the same chunks a real one sends: reasoning, Markdown with citations and sources, a tool call that waits for your approval, and errors with Retry. Stop cancels the request; scroll up while it streams and it stops following. Load 200 older prepends history: past 60 messages the log renders only what is in view."
    public static let suggestions = [
        "Plan our launch week", "Book a design review with Sam", "Explain the retry policy",
        "Simulate an error",
    ]
    public typealias Field = UILibraryAIField
    public struct CopyRequest: Sendable, Equatable {
        public let sequence: UInt64, generation: UInt64, messageID: String, text: String
    }
    public private(set) var pendingCopy: CopyRequest?
    public private(set) var attachmentPreviewKeys: [String: String] = [:]
    public private(set) var messageMotion = UIChatMessageMotion()
    public private(set) var messageHeaders: [String: UIChatMessage.Header] = [:]
    private var messageAvatars: [String: UIDrawingLayer] = [:],
        sentAttachments = UIAttachmentPresence()
    private static func sentAttachmentID(message: String, file: String) -> String {
        "\(message.utf8.count):" + message + file
    }
    private var messageDrawingRevision: UInt64 = 0
    public private(set) var typingTime = 0.0
    private var typingTick: Double?, typingIDs = Set<String>(), hasTyping = false,
        hoveredAttachment: String?
    private var copySequence: UInt64 = 0, copyReset: Double?, copiedMessage: String?
    public enum Effect: Sendable, Equatable {
        case focus(String)
        case copy(String)
        case openURL(String)
        case pickFiles(generation: UInt64, accept: String)
        case chat(UIAIChatState.Effect)
    }
    public struct ScrollResult: Sendable { public let handled: Bool, outerV: Double }
    public struct Layout: Sendable {
        public let bounds, log, older: Rect, suggestions: [Rect], prompt: UIPromptInput.Layout,
            conversation: UIConversation.Layout
    }
    public private(set) var chat: UIAIChatState, prompt: UIPromptInput,
        conversation = UIConversation(), layout: Layout?, height = 0.0, lastTime = 0.0,
        generation: UInt64 = 1, focusedID: String?
    public var model: UIAIChatState { chat }
    private var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), width = -1.0,
        suggestionOffset = 0.0, suggestionContentWidth = 0.0, contentY = 120.0,
        captionLines: [String] = [], enabled = true, visible = false, mounted = true,
        coarse = false, reduced = false, composing = false, olderBatch = 0
    private var approvals: [String: UIChatApproval] = [:],
        reasonings: [String: UIChatReasoning] = [:], hasThinking = false
    private var effects: [Effect] = [], expanded: Set<String> = [], collapsed: Set<String> = [],
        actions: [String: UIChatMessageActions] = [:], modelOpen = false, menuIndex = 0
    private struct PreparedPresentation: Sendable {
        let messages: [UIAIMessage], prompt: UIPromptInput, busy: Bool,
            previewKeys: [String: String], avatars: [String: UIDrawingLayer],
            attachmentPoses: [String: UIAttachmentChip.Pose], typingTime: Double
    }
    private var preparedPresentation: PreparedPresentation?
    private var markdownCache: [String: MarkdownRenderer.Prepared] = [:], cachedWidth = 0.0
    /// Cumulative native preparation work, excluding cache hits and hidden updates.
    public private(set) var markdownPreparationCount: UInt64 = 0,
        conversationPreparationCount: UInt64 = 0
    public init() {
        chat = .init(messages: Self.initialMessages)
        prompt = .init(
            models: [.init("fast", "Fast model"), .init("deep", "Deep model")], model: "fast",
            maxFiles: 4, accept: "image/*,.pdf,.txt,.md")
        prompt.placeholder = "Message the demo model…"
    }
    public var available: Bool { mounted && enabled && visible }
    public var isAnimating: Bool {
        available
            && (messageMotion.isAnimating || hasTyping || sentAttachments.isAnimating
                || prompt.attachmentDeadline != nil)
    }
    public var nextDeadline: Double? {
        available
            ? ([
                prompt.noteDeadline, prompt.attachmentDeadline, copyReset,
                messageMotion.nextDeadline, sentAttachments.nextDeadline,
                hasTyping ? lastTime + 1.0 / 60 : nil, hasThinking ? lastTime + 0.25 : nil,
            ] + approvals.values.filter { !$0.armed(at: lastTime) }.map { Optional($0.deadline) })
            .compactMap { $0 }.min() : nil
    }
    public var fields: [Field] {
        guard available, let layout else { return [] }
        return [
            .init(
                id: Self.id + ".message", rect: layout.prompt.input, text: prompt.text,
                label: "Message", placeholder: prompt.placeholder, generation: generation,
                selection: prompt.selection, multiline: true, fontSize: 14)
        ]
    }
    public var nativeInputIDs: Set<String> { Set(fields.map(\.id)) }
    /// Only visible sent file tiles enter the host's bounded local preview loader.
    public var visibleAttachmentFiles: [UIAIFilePart] {
        guard available, let layout else { return [] }
        var seen = Set<String>(), files: [UIAIFilePart] = []
        for item in layout.conversation.items {
            let message = chat.messages[item.index],
                dy = messageMotion.pose(id: message.id, at: lastTime).offsetY
            for block in item.message.blocks where block.kind == .file {
                guard let index = block.partIndex, message.parts.indices.contains(index),
                    case .file(let file) = message.parts[index], file.mediaType.hasPrefix("image/")
                else { continue }
                let rect = Rect(
                    block.rect.x, block.rect.y + dy, block.rect.width, block.rect.height
                ).clipped(to: layout.log)
                if rect.width > 0, rect.height > 0, seen.insert(file.id).inserted {
                    files.append(file)
                    if files.count == 24 { return files }
                }
            }
        }
        return files
    }
    public var attachmentBounds: Rect? { available ? layout?.prompt.bounds : nil }
    public var dropBounds: Rect? { attachmentBounds }
    public var overlayPanel: Rect? {
        guard available, modelOpen, let rect = layout?.prompt.model else { return nil }
        let h = Double(prompt.models.count) * (coarse ? 40 : 32) + 8
        return Rect(
            rect.x, max(viewport.y, min(rect.y - h - 4, viewport.y + viewport.height - h)),
            max(160, rect.width), h)
    }
    public var overlayPanels: [Rect] { overlayPanel.map { [$0] } ?? [] }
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
        self.width = width
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 12
        let ph = prompt.layout(in: Rect(0, 0, width, 0), coarse: coarse).bounds.height
        height = contentY + 400 + 10 + 36 + 10 + ph + 20
        return height
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, height - contentY - 20))
    }
    private func markdown(_ text: String, sources: [UIAISourcePart]) -> String {
        var out = text
        for (n, source) in sources.enumerated().reversed() {
            if Self.safeURL(source.url) {
                out = out.replacingOccurrences(of: "[\(n+1)]", with: "[\(n+1)](\(source.url))")
            }
        }
        return out
    }
    private static func safeURL(_ value: String) -> Bool {
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased() else {
            return false
        }
        return ["https", "http", "mailto"].contains(scheme)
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
        self.coarse = coarse
        reduced = reducedMotion
        let overlap = body.clipped(to: viewport)
        visible = overlap.width > 0 && overlap.height > 0
        let previousTypingTick = typingTick
        typingTick = nil
        hasTyping = false
        prompt.advance(at: now, visible: self.available, reducedMotion: reducedMotion)
        let logicalFiles: [UIAIFilePart] = chat.messages.flatMap { message in
            message.parts.compactMap { part -> UIAIFilePart? in
                guard case .file(let file) = part else { return nil }
                return .init(
                    id: Self.sentAttachmentID(message: message.id, file: file.id), name: file.name,
                    mediaType: file.mediaType, url: file.url, size: file.size)
            }
        }
        sentAttachments.synchronize(
            files: logicalFiles, at: now, visible: self.available, reducedMotion: reducedMotion)
        let messageIDs = Set(chat.messages.map(\.id))
        messageHeaders = messageHeaders.filter { messageIDs.contains($0.key) }
        messageAvatars = messageAvatars.filter { messageIDs.contains($0.key) }
        messageMotion.synchronize(
            ids: chat.messages.map(\.id), at: now, visible: self.available,
            reducedMotion: reducedMotion)
        let imageIDs = Set(
            (prompt.presentationFiles
                + chat.messages.flatMap { message in
                    message.parts.compactMap { part in
                        if case .file(let file) = part { return file }
                        return nil
                    }
                }).filter { $0.mediaType.hasPrefix("image/") }.map(\.id))
        attachmentPreviewKeys = attachmentPreviewKeys.filter { imageIDs.contains($0.key) }
        if let reset = copyReset, now >= reset {
            if let copiedMessage { actions[copiedMessage, default: .init()].copied = false }
            copyReset = nil
            copiedMessage = nil
        }
        let waiting = chat.messages.flatMap(\.parts).compactMap { part -> String? in
            if case .tool(let t) = part, t.state == .awaitingApproval { return t.id }
            return nil
        }
        approvals = approvals.filter { waiting.contains($0.key) }
        for id in waiting where approvals[id] == nil { approvals[id] = .init(at: now) }
        hasThinking = false
        for message in chat.messages.suffix(2) {
            for (index, part) in message.parts.enumerated() {
                if case .reasoning(let p) = part {
                    let key = message.id + ".part.\(index)"
                    reasonings[key, default: .init()].synchronize(
                        streaming: p.state == .streaming, at: now)
                    hasThinking = hasThinking || p.state == .streaming
                }
            }
        }
        // Provider/approval state and final native edits keep advancing while hidden.
        // Keep the last measured conversation and Markdown cache intact so restoring
        // the owner measures only its latest state and preserves its scroll anchor.
        guard self.available else {
            modelOpen = false
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
            return
        }
        messageDrawingRevision &+= 1
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        let bounds = contentBounds(in: body), log = Rect(bounds.x, bounds.y, bounds.width, 400),
            older = Rect(body.x + max(0, body.width - 130), body.y + 10, min(130, body.width), 28)
        // Only virtual-window messages enter the expensive native Markdown cache.
        if cachedWidth != body.width {
            markdownCache = [:]
            cachedWidth = body.width
        }
        var cache = markdownCache, prepared: UInt64 = 0
        let measure: (String, Double) -> Double = { text, width in
            let key = "\(width):" + text
            if let p = cache[key] { return p.height }
            guard let p = MarkdownRenderer.prepare(markdown: text, width: width, style: .transcript)
            else { return 0 }
            cache[key] = p
            prepared &+= 1
            return p.height
        }
        conversationPreparationCount &+= 1
        conversation.synchronize(
            messages: chat.messages, in: log, expanded: expanded, collapsed: collapsed,
            headers: messageHeaders, measureText: measure)
        let logLayout = conversation.layout(messages: chat.messages, in: log, measureText: measure)
        let visibleTyping = Set(
            logLayout.items.compactMap { item -> String? in
                item.message.blocks.contains(where: {
                    $0.kind == .typing && $0.rect.clipped(to: log).height > 0
                }) ? chat.messages[item.index].id : nil
            })
        if !visibleTyping.isEmpty {
            if visibleTyping != typingIDs {
                typingTime = 0
            } else if let previousTypingTick, !reducedMotion {
                typingTime += max(0, now - previousTypingTick)
            }
            typingIDs = visibleTyping
            if !reducedMotion {
                typingTick = now
                hasTyping = true
            }
        } else if !chat.messages.contains(where: { $0.status == .streaming && $0.parts.isEmpty }) {
            typingIDs = []
            typingTime = 0
        }
        hasThinking = logLayout.items.contains { item in
            item.message.blocks.contains { block in
                guard block.kind == .reasoning, block.rect.clipped(to: log).height > 0,
                    let index = block.partIndex,
                    case .reasoning(let part) = chat.messages[item.index].parts[index]
                else { return false }
                return part.state == .streaming
            }
        }
        for item in logLayout.items {
            let message = chat.messages[item.index]
            for block in item.message.blocks {
                if block.kind == .text, let index = block.partIndex,
                    case .text(let p) = message.parts[index], message.role == .assistant
                {
                    let source = markdown(p.text, sources: message.sources),
                        key = "\(block.rect.width):" + source
                    if cache[key] == nil {
                        cache[key] = MarkdownRenderer.prepare(
                            markdown: source, width: block.rect.width, style: .transcript)
                        prepared &+= 1
                    }
                }
            }
        }
        markdownPreparationCount &+= prepared
        markdownCache = cache
        if markdownCache.count > 120 {
            var active = Set<String>()
            for item in logLayout.items {
                let message = chat.messages[item.index]
                for block in item.message.blocks
                where block.kind == .text && message.role == .assistant {
                    guard let index = block.partIndex, case .text(let part) = message.parts[index]
                    else { continue }
                    active.insert("\(block.rect.width):" + part.text)
                    active.insert(
                        "\(block.rect.width):" + markdown(part.text, sources: message.sources))
                }
            }
            markdownCache = markdownCache.filter { active.contains($0.key) }
        }
        var sx = bounds.x - suggestionOffset
        let suggestionRects = Self.suggestions.map { q -> Rect in
            let w = min(bounds.width, max(100, Double(q.count) * 6.4 + 24))
            defer { sx += w + 6 }
            return Rect(sx, log.y + log.height + 10, w, 32)
        }
        suggestionContentWidth = max(0, sx - (bounds.x - suggestionOffset) - 6)
        let promptLayout = prompt.layout(
            in: Rect(bounds.x, log.y + log.height + 56, bounds.width, 0), coarse: coarse)
        layout = .init(
            bounds: bounds, log: log, older: older, suggestions: suggestionRects,
            prompt: promptLayout, conversation: logLayout)
        var poses: [String: UIAttachmentChip.Pose] = [:]
        for item in logLayout.items {
            let message = chat.messages[item.index]
            for part in message.parts {
                if case .file(let file) = part {
                    let key = Self.sentAttachmentID(message: message.id, file: file.id)
                    poses[key] = sentAttachments.pose(id: key)
                }
            }
        }
        preparedPresentation = .init(
            messages: chat.messages, prompt: prompt, busy: chat.busy,
            previewKeys: attachmentPreviewKeys, avatars: messageAvatars, attachmentPoses: poses,
            typingTime: typingTime)
    }
    private mutating func refresh() {
        prepare(
            in: body, viewport: viewport, at: lastTime, available: enabled, reducedMotion: reduced,
            coarse: coarse)
    }
    private mutating func collect() { effects += chat.takeEffects().map(Effect.chat) }
    public mutating func takeEffects() -> [Effect] {
        collect()
        defer { effects = [] }
        return effects
    }
    /// Provider callbacks preserve request generation even if hidden or moved.
    public mutating func providerEvent(_ event: UIAIChatExecution.Event, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        switch event {
        case .chunk(let generation, let chunk): _ = chat.receive(chunk, generation: generation)
        case .end(let generation, let error):
            _ = chat.finish(generation: generation, failure: error)
        case .approval(let request, let result, let error):
            _ = chat.completeApproval(request, result: result, error: error)
        }
        collect()
        refresh()
    }
    @discardableResult private mutating func submit(_ text: String, files: [UIAIFilePart] = [])
        -> Bool
    {
        guard !composing else { return false }
        prompt.advance(at: lastTime, visible: available, reducedMotion: reduced)
        let accepted = chat.submit(
            text, files: files, metadata: ["model": .string(prompt.model ?? "fast")])
        if accepted {
            prompt.update("")
            prompt.files = []
            generation &+= 1
            conversation.jump()
            collect()
            refresh()
        }
        return accepted
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available else { return false }
        lastTime = now
        prompt.advance(at: now, visible: available, reducedMotion: reduced)
        if value == Self.id + ".outside" {
            modelOpen = false
            return true
        }
        if value == Self.id + ".message" {
            effects.append(.focus(value))
            return true
        }
        if value == Self.id + ".older" {
            olderBatch += 1
            chat.setMessages(Self.history(olderBatch) + chat.messages)
            refresh()
            return true
        }
        if value == Self.id + ".jump" {
            conversation.jump()
            refresh()
            return true
        }
        if value == Self.id + ".send" { return submit(prompt.text, files: prompt.files) }
        if value == Self.id + ".stop" {
            chat.stop()
            collect()
            refresh()
            return true
        }
        if value == Self.id + ".retry" {
            chat.regenerate()
            collect()
            refresh()
            return true
        }
        if value == Self.id + ".add" {
            effects.append(.pickFiles(generation: generation, accept: prompt.accept))
            return true
        }
        if value == Self.id + ".model" {
            modelOpen.toggle()
            menuIndex = prompt.models.firstIndex { $0.value == prompt.model } ?? 0
            return true
        }
        if value.hasPrefix(Self.id + ".model."),
            let i = Int(value.dropFirst((Self.id + ".model.").count)),
            prompt.models.indices.contains(i)
        {
            _ = prompt.setModel(prompt.models[i].value)
            modelOpen = false
            effects.append(.focus(Self.id + ".message"))
            refresh()
            return true
        }
        if value.hasPrefix(Self.id + ".suggestion."),
            let i = Int(value.dropFirst((Self.id + ".suggestion.").count)),
            Self.suggestions.indices.contains(i)
        {
            return submit(Self.suggestions[i])
        }
        if value.hasPrefix(Self.id + ".remove.") {
            prompt.removeFile(String(value.dropFirst((Self.id + ".remove.").count)))
            refresh()
            return true
        }
        if value.hasPrefix(Self.id + ".source.") {
            let suffix = String(value.dropFirst((Self.id + ".source.").count))
            if let split = suffix.lastIndex(of: "."),
                let index = Int(suffix[suffix.index(after: split)...]),
                let message = chat.messages.first(where: { $0.id == String(suffix[..<split]) }),
                message.sources.indices.contains(index), Self.safeURL(message.sources[index].url)
            {
                effects.append(.openURL(message.sources[index].url))
                return true
            }
        }
        if value.hasPrefix(Self.id + ".copy."),
            let message = chat.messages.first(where: {
                $0.id == String(value.dropFirst((Self.id + ".copy.").count))
            })
        {
            copySequence &+= 1
            pendingCopy = .init(
                sequence: copySequence, generation: generation, messageID: message.id,
                text: message.text)
            effects.append(.copy(message.text))
            return true
        }
        if value.hasPrefix(Self.id + ".rate.") {
            let suffix = String(value.dropFirst((Self.id + ".rate.").count))
            if let split = suffix.lastIndex(of: "."),
                let rate = Int(suffix[suffix.index(after: split)...])
            {
                let id = String(suffix[..<split])
                actions[id, default: .init()].rate(rate)
                refresh()
                return true
            }
        }
        if value.hasPrefix(Self.id + ".tool."), let split = value.lastIndex(of: ".") {
            let
                id = String(
                    value[
                        value.index(value.startIndex, offsetBy: (Self.id + ".tool.").count)..<split]
                ), approved = value[value.index(after: split)...] == "approve"
            if approved, approvals[id]?.armed(at: now) != true { return false }
            let accepted = chat.decideTool(id, approved: approved)
            collect()
            refresh()
            return accepted
        }
        if value.hasSuffix(".toggle"), value.hasPrefix(Self.id + ".") {
            let key = String(value.dropFirst((Self.id + ".").count).dropLast(".toggle".count))
            let currentlyOpen =
                layout?.conversation.items.flatMap(\.message.blocks).first { $0.key == key }.map {
                    $0.rect.height > 34
                } ?? expanded.contains(key)
            if currentlyOpen {
                expanded.remove(key)
                collapsed.insert(key)
            } else {
                collapsed.remove(key)
                expanded.insert(key)
            }
            refresh()
            return true
        }
        return false
    }
    @discardableResult public mutating func completeCopy(
        _ request: CopyRequest, success: Bool, at now: Double
    ) -> Bool {
        guard accepts(now), pendingCopy == request, request.generation == generation,
            chat.messages.contains(where: { $0.id == request.messageID })
        else { return false }
        lastTime = now
        pendingCopy = nil
        if success {
            if let copiedMessage { actions[copiedMessage, default: .init()].copied = false }
            actions[request.messageID, default: .init()].copied = true
            copiedMessage = request.messageID
            copyReset = now + 2
        }
        refresh()
        return true
    }
    @discardableResult public mutating func completeCopy(success: Bool, at now: Double) -> Bool {
        guard let request = pendingCopy else { return false }
        return completeCopy(request, success: success, at: now)
    }
    public mutating func focus(_ id: String?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        focusedID = id
    }
    @discardableResult public mutating func updateField(
        id: String, text: String, selection: NSRange? = nil, isComposing: Bool = false,
        generation: UInt64? = nil, at now: Double
    ) -> Bool {
        guard accepts(now), id == Self.id + ".message",
            generation == nil || generation == self.generation
        else { return false }
        lastTime = now
        composing = isComposing
        prompt.update(text, selection: selection)
        refresh()
        return true
    }
    @discardableResult public mutating func commitField(_ id: String, at now: Double) -> Bool {
        guard accepts(now), id == Self.id + ".message", !composing else { return false }
        lastTime = now
        return true
    }
    public mutating func blurField(_ id: String, at now: Double) { _ = commitField(id, at: now) }
    @discardableResult public mutating func addFiles(
        _ files: [UIAIFilePart], generation: UInt64? = nil, at now: Double
    ) -> Bool {
        guard accepts(now), generation == nil || generation == self.generation else { return false }
        lastTime = now
        let count = prompt.files.count
        _ = prompt.addFiles(files, at: now)
        prompt.endDrag()
        refresh()
        return prompt.files.count > count
    }
    public mutating func setAttachmentPreview(
        id: String, key: String?, generation: UInt64, at now: Double
    ) {
        guard accepts(now), generation == self.generation else { return }
        let files =
            prompt.files
            + chat.messages.flatMap { message in
                message.parts.compactMap { part in
                    if case .file(let file) = part { return file }
                    return nil
                }
            }
        guard files.contains(where: { $0.id == id && $0.mediaType.hasPrefix("image/") }) else {
            return
        }
        lastTime = now
        attachmentPreviewKeys[id] = key
        prompt.setAttachmentPreview(id: id, key: key)
        if available, let presentation = preparedPresentation {
            preparedPresentation = .init(
                messages: presentation.messages, prompt: prompt, busy: presentation.busy,
                previewKeys: attachmentPreviewKeys, avatars: presentation.avatars,
                attachmentPoses: presentation.attachmentPoses, typingTime: presentation.typingTime)
        }
    }
    @discardableResult public mutating func setMessageHeader(
        _ header: UIChatMessage.Header, for messageID: String, avatar: UIDrawingLayer? = nil,
        at now: Double
    ) -> Bool {
        guard accepts(now), chat.messages.contains(where: { $0.id == messageID }) else {
            return false
        }
        if let avatar, UIDrawingLayer.inspect([.layer(avatar)]) == nil { return false }
        lastTime = now
        messageHeaders[messageID] = header
        messageAvatars[messageID] = avatar
        refresh()
        return true
    }
    @discardableResult public mutating func hoverAttachment(x: Double?, y: Double?, at now: Double)
        -> Bool
    {
        guard accepts(now) else { return false }
        var next: String?
        if available, let x, let y, x.isFinite, y.isFinite, let layout {
            for (index, file) in prompt.presentationFiles.enumerated()
            where index < layout.prompt.files.count {
                let pose = prompt.attachmentPose(id: file.id)
                if pose.interactive,
                    UIAttachmentChipDrawing.transformed(layout.prompt.files[index], pose: pose)
                        .contains(x, y)
                {
                    next = Self.id + ".attachment." + file.id
                    break
                }
            }
        }
        guard next != hoveredAttachment else { return false }
        lastTime = now
        hoveredAttachment = next
        return true
    }
    public mutating func setDropActive(_ active: Bool, at now: Double) {
        guard accepts(now), available else { return }
        lastTime = now
        if active { if !prompt.isDropping { prompt.drag(enter: true) } } else { prompt.endDrag() }
        refresh()
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, at now: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), available, !isComposing, !composing, !modifiers.reservesNavigation
        else { return false }
        lastTime = now
        if modelOpen {
            switch key {
            case "Escape":
                modelOpen = false
                return true
            case "ArrowDown":
                menuIndex = (menuIndex + 1) % max(1, prompt.models.count)
                return true
            case "ArrowUp":
                menuIndex =
                    (menuIndex + max(1, prompt.models.count) - 1) % max(1, prompt.models.count)
                return true
            case "Enter", " ": return activate(Self.id + ".model.\(menuIndex)", at: now)
            case "Tab":
                modelOpen = false
                return false
            default: return false
            }
        }
        if focused == Self.id + ".message", key == "Enter", !modifiers.contains(.shift) {
            return submit(prompt.text, files: prompt.files)
        }
        if focused == Self.id + ".log", conversation.key(key) {
            refresh()
            return true
        }
        if let focused, ["Enter", " "].contains(key), !isEditing {
            return activate(focused, at: now)
        }
        return false
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hits.filter { !$0.value.hasPrefix(Self.id + ".model.") && $0.value != Self.id + ".outside" }
    }
    public mutating func dismissPopup(at now: Double, restoringFocus: Bool = false) {
        guard accepts(now) else { return }
        lastTime = now
        modelOpen = false
        if restoringFocus, available { effects.append(.focus(Self.id + ".model")) }
    }
    public mutating func scrollResult(
        x: Double, y: Double, deltaX: Double, deltaY: Double, at now: Double
    ) -> ScrollResult {
        guard accepts(now), available, deltaX.isFinite, deltaY.isFinite, let layout else {
            return .init(handled: false, outerV: deltaY)
        }
        lastTime = now
        let suggestions = Rect(
            layout.log.x, layout.log.y + layout.log.height + 10, layout.log.width, 32)
        if suggestions.contains(x, y) {
            let horizontal = abs(deltaX) > 0
            let transfer = UIScrollTransfer(
                delta: horizontal ? deltaX : deltaY, offset: suggestionOffset,
                maximum: max(0, suggestionContentWidth - suggestions.width))
            suggestionOffset = transfer.offset
            refresh()
            return .init(handled: true, outerV: horizontal ? deltaY : transfer.remainder)
        }
        guard layout.log.contains(x, y) else { return .init(handled: false, outerV: deltaY) }
        let transfer = conversation.scroll(delta: deltaY)
        refresh()
        return .init(handled: true, outerV: transfer.remainder)
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        chat.unmount()
        collect()
        messageMotion.synchronize(
            ids: chat.messages.map(\.id), at: now, visible: false, reducedMotion: true)
        sentAttachments.advance(at: now, visible: false, reducedMotion: true)
        attachmentPreviewKeys = [:]
        messageHeaders = [:]
        messageAvatars = [:]
        mounted = false
        visible = false
        modelOpen = false
        pendingCopy = nil
        copyReset = nil
        generation &+= 1
        effects.removeAll {
            if case .focus = $0 { return true }
            return false
        }
    }
    public func draw(
        in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard mounted, visible, body == self.body else { return }
        let interactionStart = list.hits.count, documentStart = list.textDocuments.count
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, max(1, body.width - 140), 23),
                [.init(Self.title, .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        guard let layout, let presentation = preparedPresentation else { return }
        UIControls.button(
            "Load 200 older", in: layout.older, variant: .ghost, action: available ? .choose : nil,
            value: Self.id + ".older", into: &list)
        list.commands.append(.clip(layout.log))
        let firstHit = list.hits.count,
            lastAssistant = presentation.messages.lastIndex { $0.role == .assistant }
        var logHit = HitRegion(
            layout.log, .choose, Self.id + ".log",
            accessibility: .init(
                label: "Conversation",
                role: .group))
        logHit.accessibility.busy = presentation.busy
        list.hits.append(logHit)
        for item in layout.conversation.items {
            let message = presentation.messages[item.index], sources = message.sources,
                pose = messageMotion.pose(id: message.id, at: lastTime)
            func moved(_ rect: Rect) -> Rect {
                Rect(rect.x, rect.y + pose.offsetY, rect.width, rect.height)
            }
            let messageLayout = UIChatMessage.Layout(
                bounds: moved(item.message.bounds),
                blocks: item.message.blocks.map {
                    .init(kind: $0.kind, rect: moved($0.rect), partIndex: $0.partIndex, key: $0.key)
                }, height: item.message.height, header: item.message.header)
            var row = DisplayList(width: list.width, height: list.height)
            var filePoses: [String: UIAttachmentChip.Pose] = [:]
            for part in message.parts {
                if case .file(let file) = part {
                    filePoses[file.id] =
                        presentation.attachmentPoses[
                            Self.sentAttachmentID(message: message.id, file: file.id)]
                }
            }
            let avatarRenderer: ((Rect, inout DisplayList) -> Void)? = presentation.avatars[
                message.id
            ].map { avatar in
                { rect, buffer in
                    buffer.commands.append(
                        .layer(
                            .init(
                                id: avatar.id, revision: avatar.revision, width: avatar.width,
                                height: avatar.height, in: rect, rotation: avatar.rotation,
                                opacity: avatar.opacity, commands: avatar.commands)))
                }
            }
            UIChatMessageDrawing.draw(
                message, layout: messageLayout, id: Self.id, expanded: expanded,
                actions: actions[message.id] ?? .init(), busy: presentation.busy,
                allowRetry: item.index == lastAssistant, available: available,
                armedTools: Set(approvals.filter { $0.value.armed(at: lastTime) }.keys),
                reasoningLabels: reasonings.mapValues { reasoning in
                    reasoning.label(streaming: reasoning.startedAt != nil, at: lastTime)
                }, previewKeys: presentation.previewKeys, attachmentPoses: filePoses,
                avatarRenderer: avatarRenderer, typingTime: presentation.typingTime,
                reducedMotion: reduced,
                textRenderer: { text, rect, _, buffer in
                    let source = markdown(text, sources: sources), key = "\(rect.width):" + source
                    if let prepared = markdownCache[key] {
                        MarkdownRenderer().draw(
                            prepared: prepared, in: rect, scroll: 0,
                            namespace: Self.id + "." + message.id, into: &buffer)
                    }
                }, into: &row)
            if pose.opacity < 1 {
                var drawing = DrawingList<HitAction>(width: list.width, height: list.height)
                drawing.commands = row.commands
                drawing.hits = row.hits
                UIAssistantChatDrawing.append(
                    drawing, id: Self.id + ".message." + message.id,
                    revision: messageDrawingRevision, bounds: moved(item.rect),
                    viewport: layout.log, opacity: pose.opacity, into: &list)
            } else {
                list.commands += row.commands
                list.hits += row.hits
            }
            // Layout is translated before drawing, so selection, links and media
            // use the very same moving rectangles as the painted message.
            for var document in row.textDocuments {
                document.viewport = document.viewport.clipped(to: layout.log)
                list.textDocuments.append(document)
            }
            if let media = row.inlineMedia { list.inlineMedia = (list.inlineMedia ?? []) + media }
            if let statuses = row.responseStatuses {
                list.responseStatuses = (list.responseStatuses ?? []) + statuses
            }
            if let charts = row.chartRegions {
                list.chartRegions = (list.chartRegions ?? []) + charts
            }
            if let documents = row.documentPreparations {
                list.documentPreparations = (list.documentPreparations ?? []) + documents
            }
        }
        for i in firstHit..<list.hits.count {
            list.hits[i].rect = list.hits[i].rect.clipped(to: layout.log)
        }
        list.commands.append(.unclip)
        if !conversation.pinned {
            UIControls.button(
                "↓ Jump to latest", in: layout.conversation.jump, action: available ? .choose : nil,
                value: Self.id + ".jump", into: &list)
        }
        let
            suggestionBounds = Rect(
                layout.log.x, layout.log.y + layout.log.height + 10, layout.log.width, 32),
            suggestionHit = list.hits.count
        list.commands.append(.clip(suggestionBounds))
        for (i, r) in layout.suggestions.enumerated()
        where r.clipped(to: suggestionBounds).width > 0 {
            UIControls.button(
                Self.suggestions[i], in: r, variant: .secondary,
                state: presentation.busy ? .disabled : .normal, action: available ? .choose : nil,
                value: Self.id + ".suggestion.\(i)", into: &list)
        }
        for i in suggestionHit..<list.hits.count {
            list.hits[i].rect = list.hits[i].rect.clipped(to: suggestionBounds)
        }
        list.commands.append(.unclip)
        UIPromptInputDrawing.draw(
            presentation.prompt, layout: layout.prompt, id: Self.id, busy: presentation.busy,
            nativeInputs: available ? nativeInputs : [], focused: available ? focused : nil,
            available: available, hovered: available ? (hovered ?? hoveredAttachment) : nil,
            coarse: coarse, into: &list)
        if !available {
            list.hits.removeSubrange(interactionStart..<list.hits.count)
            list.textDocuments.removeSubrange(documentStart..<list.textDocuments.count)
        }
    }
    public func drawOverlays(
        viewport: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard let panel = overlayPanel else { return }
        var outside = HitRegion(
            viewport, .choose, Self.id + ".outside",
            accessibility: .init(label: "Dismiss model picker"))
        outside.accessibility.hidden = true
        list.hits.append(outside)
        list.commands.append(.backdrop(panel, 8, 1))
        list.commands.append(.rounded(panel, 8, .panel))
        list.commands.append(.roundedStroke(panel, 8, 1, .line))
        for (i, model) in prompt.models.enumerated() {
            UIControls.button(
                (model.value == prompt.model ? "✓ " : "") + model.label,
                in: Rect(
                    panel.x + 4, panel.y + 4 + Double(i) * (coarse ? 40 : 32), panel.width - 8,
                    coarse ? 40 : 32), variant: .ghost, state: i == menuIndex ? .focused : .normal,
                action: .choose, value: Self.id + ".model.\(i)", into: &list)
        }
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

public extension UILibraryLiveChatState {
    static let initialMessages: [UIAIMessage] = [
        .init(
            id: "live-u1", role: .user, parts: [.text(.init(text: "What changed in 0.3?"))],
            status: .done),
        .init(
            id: "live-a1", role: .assistant,
            parts: [
                .source(
                    .init(url: "https://github.com/lantos1618/oneshot-ui", title: "Release notes")),
                .text(
                    .init(
                        text:
                            "Real streams: every AI component now takes **live model output** as message parts (text, reasoning, tools, sources, files) [1]. Pick a suggestion below to watch one stream."
                    )),
            ], status: .done),
    ]
    static let launchPlan = """
        ## Launch week plan

        Here’s a plan that keeps the **Thursday** date and leaves a buffer for legal [1]:

        1. **Mon:** freeze scope, cut the release branch `release/0.3`
        2. **Tue:** final QA on Safari payments (the open bug) [2]
        3. **Wed:** legal sign-off, then schedule the announcement
        4. **Thu:** ship at 10:00, watch error rates for two hours

        | Owner | Deliverable | Status |
        | --- | --- | --- |
        | Priya | Notes | Draft |
        | Sam | Images | Wed |

        See the [launch checklist](https://notes.example.com/launch) for the full list.
        """
    static let retryPolicy = """
        Retries use **exponential backoff with jitter**: wait `base × 2^attempt`, randomised by ±50%, and give up after three tries.

        ```js
        const wait = base * 2 ** attempt * (0.5 + Math.random())
        ```

        Errors below 500 are never retried, because a 4xx won’t succeed on a second attempt [1].
        """
    static func history(_ batch: Int) -> [UIAIMessage] {
        (0..<200).map { i in
            let k = 200 - i
            return .init(
                id: "old-\(batch)-\(i)", role: i % 2 == 0 ? .user : .assistant,
                parts: [
                    .text(
                        .init(
                            text: i % 2 == 0
                                ? "Earlier question #\(batch).\(k/2): how did week \((k%12)+1) go?"
                                : (i % 6 == 1
                                    ? "Week \((k%12)+1): **\((k*7)%40+10) tickets** closed, two incidents, and the migration moved to staging.\n\n- Payments: stable\n- Search: p95 down 18%"
                                    : "All on track. Nothing needs your attention this week.")))
                ], status: .done)
        }
    }
    /// Real async producer with cooperative cancellation; no model/network/provider calls.
    static func send(_ messages: [UIAIMessage]) async throws -> AsyncThrowingStream<
        UIAIChunk, any Error
    > {
        makeDemoStream(messages: messages, delayScale: 1)
    }
    /// Delay scale is for headless AsyncSequence verification; it never changes the emitted protocol.
    static func makeDemoStream(messages: [UIAIMessage], delayScale: Double = 1)
        -> AsyncThrowingStream<UIAIChunk, any Error>
    {
        AsyncThrowingStream { continuation in
            let producer = Task {
                func wait(_ milliseconds: Double) async throws {
                    try Task.checkCancellation()
                    if delayScale > 0 {
                        try await Task.sleep(for: .milliseconds(milliseconds * delayScale))
                    }
                    try Task.checkCancellation()
                }
                func emit(_ chunk: UIAIChunk) throws {
                    try Task.checkCancellation()
                    continuation.yield(chunk)
                }
                func type(_ text: String, reasoning: Bool = false) async throws {
                    let characters = Array(text)
                    var index = 0, n = 0
                    while index < characters.count {
                        let size = 2 + (n * 3) % 8, end = min(characters.count, index + size)
                        try await wait(reasoning ? 18 : 28)
                        try emit(
                            reasoning
                                ? .reasoningDelta(String(characters[index..<end]))
                                : .textDelta(String(characters[index..<end])))
                        index = end
                        n += 1
                    }
                }
                do {
                    try await wait(350)
                    let last = messages.last
                    if last?.role == .assistant {
                        let tool = last?.parts.compactMap {
                            if case .tool(let p) = $0 { return p }
                            return nil
                        }.first
                        let approved = tool?.approval?.approved == true,
                            id = tool?.result?["id"]?.string ?? "evt"
                        try await type(
                            approved
                                ? "Done: **Design review** is booked for Thursday 14:00–14:30 and the invite went to Sam. Event id `\(id)`."
                                : "Okay, I didn’t book anything. Want me to suggest a different time instead?"
                        )
                        try emit(.finish)
                        continuation.finish()
                        return
                    }
                    let q = last?.text.lowercased() ?? ""
                    try emit(.start())
                    if q.contains("error") || q.contains("fail") {
                        try await type("Looking that up")
                        try await wait(500)
                        throw UIAIChatError.provider(
                            "The model provider returned 429 (rate limited). Nothing was lost; try again."
                        )
                    }
                    let book = ["book", "review", "meet", "calendar"].contains(where: q.contains),
                        retry = q.contains("retry") || q.contains("backoff")
                    try await type(
                        book
                            ? "The person wants a 30-minute review with Sam this week. Thursday afternoon is free on both calendars. Creating an event changes their calendar, so ask first."
                            : retry
                                ? "They want the retry rules in plain words. Summarise the backoff, show the formula, and say which errors are not retried."
                                : "Launch is Thursday. Legal review is the critical path and the Safari bug is still open, so put QA before sign-off and keep a day of buffer.",
                        reasoning: true)
                    try emit(.reasoningEnd())
                    if book {
                        try await type(
                            "Thursday 14:00 works for both of you. I’ll create the event once you approve:"
                        )
                        try emit(.toolStart(id: "call_cal_1", name: "calendar.createEvent"))
                        let
                            args =
                                "{\"title\":\"Design review\",\"with\":[\"sam@quill.example\"],\"start\":\"2026-11-12T14:00\",\"minutes\":30}",
                            characters = Array(args)
                        for i in stride(from: 0, to: characters.count, by: 12) {
                            try await wait(30)
                            try emit(
                                .toolArgsDelta(
                                    id: "call_cal_1",
                                    delta: String(characters[i..<min(i + 12, characters.count)])))
                        }
                        try emit(
                            .toolApproval(
                                id: "call_cal_1",
                                summary:
                                    "Create “Design review” on Thu 12 Nov, 14:00–14:30, and invite sam@quill.example"
                            ))
                        try emit(.finish)
                        continuation.finish()
                        return
                    }
                    if retry {
                        try emit(
                            .source(
                                .init(
                                    url: "https://docs.example.com/retries", title: "Retry policy",
                                    snippet: "Backoff with jitter; 4xx responses are final.")))
                    } else {
                        try emit(
                            .source(
                                .init(
                                    url: "https://notes.example.com/legal",
                                    title: "Legal review status",
                                    snippet: "Terms review due Wednesday EOD.")))
                        try emit(
                            .source(
                                .init(
                                    url: "https://issues.example.com/ENG-812",
                                    title: "ENG-812 · Safari payment bug",
                                    snippet: "Checkout times out on retry in Safari 17.")))
                    }
                    try await type(retry ? retryPolicy : launchPlan)
                    try emit(.finish)
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in producer.cancel() }
        }
    }
    /// Pretend host callback from the pinned source. It never creates a calendar event.
    static func approve(_ tool: UIAIToolPart, _ approved: Bool) async throws -> UIAIValue? {
        guard approved else { return nil }
        try await Task.sleep(for: .milliseconds(600))
        try Task.checkCancellation()
        return .object([
            "id": .string("evt_7f3a"), "calendar": .string("Work"), "created": .bool(true),
            "tool": .string(tool.name),
        ])
    }
    enum SyntheticPose: Sendable {
        case reasoning, markdown, approval, stopped, error, truncated, history
    }
    /// Offscreen gallery pose: synchronous values, explicitly not a network replay.
    mutating func showSyntheticPose(_ pose: SyntheticPose, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        chat.stop()
        _ = chat.takeEffects()
        chat = .init(messages: Self.initialMessages)
        _ = chat.submit("Synthetic gallery pose")
        let g = chat.generation
        _ = chat.takeEffects()
        switch pose {
        case .reasoning:
            _ = chat.receive(
                .reasoningDelta("Launch is Thursday. Legal review is the critical path."),
                generation: g)
        case .markdown:
            _ = chat.receive(
                .source(
                    .init(url: "https://notes.example.com/legal", title: "Legal review status")),
                generation: g)
            _ = chat.receive(.textDelta(Self.launchPlan), generation: g)
            _ = chat.receive(.finish, generation: g)
            _ = chat.finish(generation: g)
        case .approval:
            _ = chat.receive(
                .toolStart(
                    id: "call_cal_1", name: "calendar.createEvent",
                    args: .object(["title": .string("Design review")]),
                    approval: .init(summary: "Create “Design review” and invite Sam")),
                generation: g)
            _ = chat.receive(.finish, generation: g)
            _ = chat.finish(generation: g)
        case .stopped:
            _ = chat.receive(.textDelta("Here’s the beginning of the launch plan"), generation: g)
            chat.stop()
        case .error:
            _ = chat.finish(
                generation: g,
                failure: .provider(
                    "The model provider returned 429 (rate limited). Nothing was lost; try again."))
        case .truncated:
            _ = chat.receive(.textDelta("A partial reply is kept"), generation: g)
            _ = chat.finish(generation: g, failure: .truncated)
        case .history:
            chat.stop()
            chat.setMessages(Self.history(1) + Self.initialMessages)
        }
        _ = chat.takeEffects()
        effects = []
        refresh()
    }
}
