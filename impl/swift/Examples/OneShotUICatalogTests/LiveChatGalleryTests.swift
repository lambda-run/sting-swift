import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Live chat headless gallery contract") struct LiveChatGalleryTests {
    @discardableResult private func prepare(
        _ state: inout UILibraryLiveChatState, width: Double = 900, at time: Double = 0
    ) -> Rect {
        _ = state.measure(width: width, viewportWidth: 1000, at: time)
        let body = Rect(20, 0, width, state.height)
        state.prepare(in: body, viewport: Rect(0, 0, 1000, 1200), at: time, reducedMotion: true)
        return body
    }
    @Test func fieldUsesUTF16IMEAndIndependentProviderGeneration() {
        var state = UILibraryLiveChatState()
        _ = prepare(&state)
        let generation = state.generation
        let update = state.updateField(
            id: "ai.live-chat.message", text: "Launch 🪼",
            selection: NSRange(location: 7, length: 2), isComposing: true, generation: generation,
            at: 0.1)
        let ime = state.key(
            "Enter", focused: "ai.live-chat.message", at: 0.2, isEditing: true, isComposing: true)
        #expect(
            update && !ime && state.fields[0].selection == NSRange(location: 7, length: 2)
                && state.fields[0].multiline)
        _ = state.updateField(
            id: "ai.live-chat.message", text: "Launch 🪼",
            selection: NSRange(location: 9, length: 0), generation: generation, at: 0.3)
        let sent = state.key("Enter", focused: "ai.live-chat.message", at: 0.4, isEditing: true)
        let request = state.takeEffects().compactMap {
            if case .chat(.send(let r)) = $0 { return r }
            return nil
        }.first!
        #expect(
            sent && state.generation == generation + 1
                && state.chat.messages.last?.text == "Launch 🪼")
        let fieldGeneration = state.generation
        state.providerEvent(.chunk(generation: request.generation, .textDelta("Hello")), at: 0.5)
        #expect(state.generation == fieldGeneration && state.chat.messages.last?.text == "Hello")
        let stale = state.updateField(
            id: "ai.live-chat.message", text: "stale final", generation: generation, at: 0.6)
        #expect(!stale)
    }
    @Test func historyVirtualizesAndPreservesScrolledAnchor() {
        var state = UILibraryLiveChatState()
        _ = prepare(&state)
        let older = state.activate("ai.live-chat.older", at: 0.1)
        #expect(
            older && state.chat.messages.count == 202
                && state.layout?.conversation.virtualized == true
                && state.conversation.measuredCount < 40)
        let log = state.layout!.log,
            up = state.scrollResult(x: log.x + 30, y: log.y + 30, deltaX: 0, deltaY: -600, at: 0.2)
        #expect(up.handled && up.outerV == 0 && !state.conversation.pinned)
        let before = state.layout!.conversation.items.first!,
            id = state.chat.messages[before.index].id, y = before.rect.y
        _ = state.activate("ai.live-chat.older", at: 0.3)
        let held = state.layout!.conversation.items.first { state.chat.messages[$0.index].id == id }
        #expect(state.chat.messages.count == 402 && abs((held?.rect.y ?? 10000) - y) < 0.001)
        let edge = state.scrollResult(
            x: log.x + 30, y: log.y + 30, deltaX: 0, deltaY: -100000, at: 0.4)
        #expect(edge.outerV < 0 && state.conversation.offset == 0)
    }
    @Test func syntheticPosesAreOfflineAndMarkdownContainsRealCodeTableLinks() throws {
        var state = UILibraryLiveChatState()
        let body = prepare(&state)
        state.showSyntheticPose(.markdown, at: 0.1)
        let effects = state.takeEffects()
        #expect(effects.isEmpty)
        var list = DisplayList(width: 1000, height: 1200)
        state.draw(in: body, into: &list)
        #expect(!list.textDocuments.isEmpty && list.hits.contains { $0.action == .openLink })
        let data = try JSONEncoder().encode(list), text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("Owner") && text.contains("Launch week plan"))
        state.showSyntheticPose(.truncated, at: 0.2)
        #expect(state.chat.messages.last?.truncated == true && state.chat.status == .error)
        state.showSyntheticPose(.approval, at: 0.3)
        let early = state.activate("ai.live-chat.tool.call_cal_1.approve", at: 0.4)
        #expect(!early)
        let approved = state.activate("ai.live-chat.tool.call_cal_1.approve", at: 0.8)
        #expect(approved)
        let callbacks = state.takeEffects().compactMap {
            if case .chat(.approval(let r)) = $0 { return r }
            return nil
        }
        #expect(callbacks.count == 1 && callbacks[0].approved)
    }
    @Test func attachmentLimitsModelPickerAndHiddenCommit() {
        var state = UILibraryLiveChatState()
        _ = prepare(&state, width: 330)
        let files = (0..<5).map {
            UIAIFilePart(
                id: "f\($0)", name: "file\($0).pdf", mediaType: "application/pdf", size: 10)
        }
        let attached = state.addFiles(files, generation: state.generation, at: 0.1)
        #expect(attached && state.prompt.files.count == 4 && !state.prompt.note.isEmpty)
        _ = state.activate("ai.live-chat.model", at: 0.2)
        #expect(state.overlayPanel != nil)
        _ = state.key("ArrowDown", at: 0.3)
        _ = state.key("Enter", at: 0.4)
        #expect(state.prompt.model == "deep" && state.overlayPanel == nil)
        state.prepare(
            in: Rect(0, 0, 330, state.height), viewport: Rect(0, 3000, 1000, 800), at: 0.5)
        let commit = state.updateField(
            id: "ai.live-chat.message", text: "Final native commit", generation: state.generation,
            at: 0.6)
        #expect(
            commit && state.fields.isEmpty && state.prompt.text == "Final native commit"
                && state.overlayPanel == nil)
        state.unmount(at: 1)
        let dead = state.addFiles(files, at: 2)
        #expect(!dead && state.fields.isEmpty && state.nextDeadline == nil)
    }
    @Test func copyRequiresHostAcknowledgmentAndRejectsStaleCompletion() throws {
        var state = UILibraryLiveChatState()
        let body = prepare(&state)
        _ = state.activate("ai.live-chat.copy.live-a1", at: 0.1)
        let first = state.pendingCopy!
        var pending = DisplayList(width: 1000, height: 1200)
        state.draw(in: body, into: &pending)
        let before = String(decoding: try JSONEncoder().encode(pending), as: UTF8.self)
        #expect(!before.contains("Copied"))
        let failed = state.completeCopy(first, success: false, at: 0.2)
        #expect(failed && state.pendingCopy == nil)
        _ = state.activate("ai.live-chat.copy.live-a1", at: 0.3)
        let second = state.pendingCopy!
        let stale = state.completeCopy(first, success: true, at: 0.4),
            succeeded = state.completeCopy(second, success: true, at: 0.5)
        #expect(!stale && succeeded && state.nextDeadline == 2.5)
        var copied = DisplayList(width: 1000, height: 1200)
        state.draw(in: body, into: &copied)
        let after = String(decoding: try JSONEncoder().encode(copied), as: UTF8.self)
        #expect(after.contains("Copied"))
    }
    @Test func realOfflineModelStreamsChunksAndPretendApprovalContinuation() async throws {
        var messages = [
            UIAIMessage(
                role: .user, parts: [.text(.init(text: "Book a design review"))], status: .done)
        ]
        for try await chunk in UILibraryLiveChatState.makeDemoStream(
            messages: messages, delayScale: 0)
        { messages = UIAIStream.apply(chunk, to: messages) }
        let tools = messages.last!.parts.compactMap {
            if case .tool(let t) = $0 { return t }
            return nil
        }
        #expect(
            tools.count == 1 && tools[0].state == .awaitingApproval
                && tools[0].args?["minutes"] == .number(30))
        var tool = tools[0]
        tool.approval?.approved = false
        tool.state = .denied
        messages[messages.count - 1].parts = [.tool(tool)]
        var output = ""
        for try await chunk in UILibraryLiveChatState.makeDemoStream(
            messages: messages, delayScale: 0)
        { if case .textDelta(let text, _) = chunk { output += text } }
        #expect(output.contains("I didn’t book anything"))
    }
    @Test func sentImageRetainsPreparedKeyAndRejectsStaleOrRemovedWrites() throws {
        var state = UILibraryLiveChatState()
        let body = prepare(&state, width: 600)
        let image = UIAIFilePart(
            id: "gallery-image", name: "launch.png", mediaType: "image/png",
            url: "file:///headless/launch.png", size: 256)
        let attached = state.addFiles([image], generation: state.generation, at: 0.1),
            draftGeneration = state.generation
        #expect(attached)
        state.setAttachmentPreview(
            id: image.id, key: "gallery-image-key", generation: draftGeneration, at: 0.2)
        _ = state.updateField(id: "ai.live-chat.message", text: "Review this image", at: 0.3)
        let sent = state.activate("ai.live-chat.send", at: 0.4)
        #expect(
            sent && state.prompt.files.isEmpty
                && state.attachmentPreviewKeys[image.id] == "gallery-image-key")
        #expect(state.visibleAttachmentFiles.contains(image))
        state.setAttachmentPreview(
            id: image.id, key: "stale-key", generation: draftGeneration, at: 0.5)
        #expect(state.attachmentPreviewKeys[image.id] == "gallery-image-key")
        // A host may adopt the same local image job through current sent membership.
        state.setAttachmentPreview(
            id: image.id, key: "sent-image-key", generation: state.generation, at: 0.6)
        var list = DisplayList(width: 1000, height: 1200)
        state.draw(in: body, into: &list)
        let rendered = list.commands.contains {
            if case .preparedImage(_, let key, _) = $0 { return key == "sent-image-key" }
            return false
        }
        #expect(rendered)
        state.setAttachmentPreview(
            id: "missing-file", key: "unexpected", generation: state.generation, at: 0.7)
        #expect(state.attachmentPreviewKeys["missing-file"] == nil)
        let removed = state.addFiles(
            [UIAIFilePart(id: "removed", name: "removed.png", mediaType: "image/png")], at: 0.8)
        #expect(removed)
        _ = state.activate("ai.live-chat.remove.removed", at: 0.9)
        state.setAttachmentPreview(id: "removed", key: "late", generation: state.generation, at: 1)
        #expect(state.attachmentPreviewKeys["removed"] == nil)
        state.unmount(at: 1.1)
        state.setAttachmentPreview(
            id: image.id, key: "late-unmount", generation: state.generation, at: 1.2)
        #expect(state.attachmentPreviewKeys.isEmpty)
    }
    @Test func enteringMessageMovesPaintLinksAndSelectableGeometryTogether() throws {
        var moving = UILibraryLiveChatState()
        _ = moving.measure(width: 700, viewportWidth: 1000)
        let body = Rect(20, 0, 700, moving.height), viewport = Rect(0, 0, 1000, 1200)
        moving.prepare(in: body, viewport: viewport, at: 0, reducedMotion: false)
        moving.prepare(in: body, viewport: viewport, at: 0.02, reducedMotion: false)
        let pose = moving.messageMotion.pose(id: "live-a1", at: 0.02)
        #expect(moving.isAnimating && pose.opacity > 0 && pose.opacity < 1 && pose.offsetY > 0)
        var settled = moving
        settled.prepare(in: body, viewport: viewport, at: 0.02, reducedMotion: true)
        var entering = DisplayList(width: 1000, height: 1200),
            still = DisplayList(width: 1000, height: 1200)
        moving.draw(in: body, into: &entering)
        settled.draw(in: body, into: &still)
        let movingLink = try #require(entering.hits.first { $0.action == .openLink }),
            stillLink = try #require(still.hits.first { $0.action == .openLink })
        let movingText = try #require(entering.textDocuments.first),
            stillText = try #require(still.textDocuments.first)
        #expect(abs(movingLink.rect.y - stillLink.rect.y - pose.offsetY) < 0.00001)
        #expect(abs(movingText.viewport.y - stillText.viewport.y - pose.offsetY) < 0.00001)
        let movingLine = try #require(movingText.lines.first),
            stillLine = try #require(stillText.lines.first)
        #expect(
            abs(movingLine.rect.y - stillLine.rect.y - pose.offsetY) < 0.00001
                && movingLine.start == stillLine.start)
        let grouped = entering.commands.contains {
            if case .layer(let layer) = $0 {
                return layer.id.hasPrefix("ai.live-chat.message.") && layer.opacity > 0
                    && layer.opacity < 1
            }
            return false
        }
        #expect(grouped && !settled.isAnimating)
    }
    @Test func streamUpdatesAndHiddenRemountDoNotRestartEntrance() throws {
        var state = UILibraryLiveChatState()
        _ = prepare(&state)
        _ = state.updateField(id: "ai.live-chat.message", text: "Hello", at: 1)
        _ = state.activate("ai.live-chat.send", at: 1.1)
        let effects = state.takeEffects(),
            request = try #require(
                effects.compactMap {
                    if case .chat(.send(let request)) = $0 { return request }
                    return nil
                }.first)
        // Refresh retains the reduced-motion setting used by the latest prepare.
        #expect(!state.isAnimating)
        let body = Rect(20, 0, 900, state.height), viewport = Rect(0, 0, 1000, 1200)
        state.prepare(in: body, viewport: viewport, at: 1.15, reducedMotion: false)
        state.providerEvent(.chunk(generation: request.generation, .textDelta("Hello")), at: 1.2)
        let message = try #require(state.chat.messages.last)
        state.prepare(in: body, viewport: viewport, at: 1.3, reducedMotion: false)
        let before = state.messageMotion.pose(id: message.id, at: 1.3),
            deadline = state.messageMotion.nextDeadline
        state.providerEvent(.chunk(generation: request.generation, .textDelta(" again")), at: 1.3)
        let after = state.messageMotion.pose(id: message.id, at: 1.3)
        #expect(
            before.opacity == after.opacity && before.offsetY == after.offsetY
                && state.messageMotion.nextDeadline == deadline)
        state.prepare(in: body, viewport: Rect(0, 3000, 1000, 1200), at: 1.35, reducedMotion: false)
        #expect(!state.isAnimating && state.messageMotion.nextDeadline == nil)
        state.prepare(in: body, viewport: viewport, at: 1.4, reducedMotion: false)
        #expect(
            !state.isAnimating && state.messageMotion.pose(id: message.id, at: 1.4).offsetY == 0)
        state.unmount(at: 1.5)
        #expect(state.nextDeadline == nil)
    }
    @Test(arguments: [false, true]) func hiddenTokensKeepLatestStateWithoutNativePreparation(
        disabled: Bool
    ) throws {
        var state = UILibraryLiveChatState()
        let body = prepare(&state)
        _ = state.updateField(id: "ai.live-chat.message", text: "Explain the retry policy", at: 0.1)
        _ = state.activate("ai.live-chat.send", at: 0.2)
        let request = try #require(
            state.takeEffects().compactMap {
                if case .chat(.send(let request)) = $0 { return request }
                return nil
            }.first)
        let viewport = Rect(0, 0, 1000, 1200),
            hiddenViewport = disabled ? viewport : Rect(0, 3000, 1000, 1200)
        state.prepare(
            in: body, viewport: hiddenViewport, at: 0.3, available: !disabled, reducedMotion: false)
        let markdown = state.markdownPreparationCount,
            conversation = state.conversationPreparationCount
        state.providerEvent(
            .chunk(generation: request.generation, .reasoningDelta("Checking the retry rules")),
            at: 0.4)
        #expect(state.nextDeadline == nil && !state.isAnimating)
        state.providerEvent(.chunk(generation: request.generation, .reasoningEnd()), at: 0.5)
        for index in 0..<80 {
            state.providerEvent(
                .chunk(
                    generation: request.generation, .textDelta("**Token \(index)** `retry`\n\n")),
                at: 0.6 + Double(index) / 100)
        }
        state.providerEvent(
            .chunk(generation: request.generation, .textDelta("Latest hidden reply")), at: 1.5)
        state.providerEvent(
            .end(generation: request.generation, error: .provider("Hidden provider error")), at: 1.6
        )
        let committed = state.updateField(
            id: "ai.live-chat.message", text: "Final native draft 🪼", generation: state.generation,
            at: 1.7)
        let effects = state.takeEffects()
        #expect(
            effects.contains {
                if case .chat(.error("Hidden provider error")) = $0 { return true }
                return false
            })
        #expect(
            effects.contains {
                if case .chat(.finished(let message)) = $0 {
                    return message.text.hasSuffix("Latest hidden reply")
                }
                return false
            })
        #expect(
            committed && state.prompt.text == "Final native draft 🪼" && state.chat.status == .error)
        #expect(
            state.markdownPreparationCount == markdown
                && state.conversationPreparationCount == conversation)
        #expect(state.fields.isEmpty && state.nextDeadline == nil)
        var hidden = DisplayList(width: 1000, height: 1200)
        state.draw(in: body, into: &hidden)
        #expect(hidden.commands.isEmpty == !disabled)
        #expect(hidden.hits.isEmpty && hidden.textDocuments.isEmpty)
        state.prepare(in: body, viewport: viewport, at: 2, reducedMotion: false)
        #expect(
            state.available && !state.isAnimating
                && state.fields.first?.text == "Final native draft 🪼")
        #expect(
            state.markdownPreparationCount > markdown
                && state.conversationPreparationCount == conversation + 1)
        #expect(
            state.conversation.pinned
                && abs(state.conversation.offset - max(0, state.conversation.contentHeight - 400))
                    < 0.001
        )
        var restored = DisplayList(width: 1000, height: 1200)
        state.draw(in: body, into: &restored)
        let rendered = String(decoding: try JSONEncoder().encode(restored), as: UTF8.self)
        #expect(
            rendered.contains("Latest hidden reply") && rendered.contains("Hidden provider error"))
        let restoredMarkdown = state.markdownPreparationCount
        state.prepare(in: body, viewport: viewport, at: 2.1, reducedMotion: false)
        #expect(
            state.markdownPreparationCount == restoredMarkdown
                && state.conversation.measuredCount == 0)
    }
    @Test func initiallyHiddenOwnerDefersPreparationAndReusesWarmLayout() {
        var state = UILibraryLiveChatState()
        _ = state.measure(width: 900, viewportWidth: 1000)
        let body = Rect(20, 0, 900, state.height), viewport = Rect(0, 0, 1000, 1200)
        state.prepare(in: body, viewport: Rect(0, 3000, 1000, 1200), at: 0)
        #expect(
            state.layout == nil && state.markdownPreparationCount == 0
                && state.conversationPreparationCount == 0)
        state.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        let markdown = state.markdownPreparationCount, offset = state.conversation.offset
        #expect(markdown > 0 && state.conversationPreparationCount == 1)
        state.prepare(in: body, viewport: viewport, at: 2, available: false)
        state.prepare(in: body, viewport: viewport, at: 3, reducedMotion: true)
        #expect(
            state.markdownPreparationCount == markdown && state.conversation.measuredCount == 0
                && state.conversation.offset == offset)
    }
    @Test func hiddenStreamRestorationPreservesUnpinnedHistoryAnchor() throws {
        var state = UILibraryLiveChatState()
        let body = prepare(&state)
        _ = state.activate("ai.live-chat.older", at: 0.1)
        _ = state.updateField(id: "ai.live-chat.message", text: "Keep my reading position", at: 0.2)
        _ = state.activate("ai.live-chat.send", at: 0.3)
        let request = try #require(
            state.takeEffects().compactMap {
                if case .chat(.send(let request)) = $0 { return request }
                return nil
            }.first)
        let log = try #require(state.layout?.log)
        _ = state.scrollResult(x: log.x + 20, y: log.y + 20, deltaX: 0, deltaY: -1000, at: 0.4)
        let first = try #require(state.layout?.conversation.items.first),
            id = state.chat.messages[first.index].id, y = first.rect.y
        #expect(!state.conversation.pinned)
        state.prepare(in: body, viewport: Rect(0, 3000, 1000, 1200), at: 0.5)
        let markdown = state.markdownPreparationCount,
            conversation = state.conversationPreparationCount
        for index in 0..<40 {
            state.providerEvent(
                .chunk(generation: request.generation, .textDelta("A new paragraph \(index).\n\n")),
                at: 0.6 + Double(index) / 100)
        }
        state.providerEvent(.end(generation: request.generation, error: nil), at: 1.1)
        #expect(
            state.markdownPreparationCount == markdown
                && state.conversationPreparationCount == conversation && !state.conversation.pinned)
        state.prepare(in: body, viewport: Rect(0, 0, 1000, 1200), at: 1.2, reducedMotion: true)
        let held = try #require(
            state.layout?.conversation.items.first { state.chat.messages[$0.index].id == id })
        #expect(
            !state.conversation.pinned && abs(held.rect.y - y) < 0.001
                && state.conversation.measuredCount < 10)
        _ = state.activate("ai.live-chat.jump", at: 1.3)
        #expect(
            state.conversation.pinned
                && state.layout?.conversation.items.last?.index == state.chat.messages.count - 1)
    }
    @Test func hiddenApprovalKeepsArmingAndResumesProviderWithoutPreparing() throws {
        var state = UILibraryLiveChatState()
        let body = prepare(&state), viewport = Rect(0, 0, 1000, 1200)
        _ = state.updateField(id: "ai.live-chat.message", text: "Book a review", at: 0.1)
        _ = state.activate("ai.live-chat.send", at: 0.2)
        let send = try #require(
            state.takeEffects().compactMap {
                if case .chat(.send(let request)) = $0 { return request }
                return nil
            }.first)
        state.prepare(in: body, viewport: viewport, at: 0.3, available: false)
        let before = state.markdownPreparationCount
        state.providerEvent(
            .chunk(
                generation: send.generation,
                .toolStart(
                    id: "hidden-tool", name: "calendar.createEvent",
                    approval: .init(summary: "Book the review"))), at: 0.4)
        state.providerEvent(.end(generation: send.generation, error: nil), at: 0.5)
        #expect(state.nextDeadline == nil && state.markdownPreparationCount == before)
        state.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        let approved = state.activate("ai.live-chat.tool.hidden-tool.approve", at: 1.1)
        let approval = try #require(
            state.takeEffects().compactMap {
                if case .chat(.approval(let request)) = $0 { return request }
                return nil
            }.first)
        #expect(approved && approval.approved)
        state.prepare(in: body, viewport: viewport, at: 1.2, available: false)
        let markdown = state.markdownPreparationCount,
            conversation = state.conversationPreparationCount
        state.providerEvent(
            .approval(approval, result: .object(["id": .string("event-hidden")]), error: nil),
            at: 1.3)
        let resumed = try #require(
            state.takeEffects().compactMap {
                if case .chat(.send(let request)) = $0 { return request }
                return nil
            }.first)
        #expect(resumed.resume && resumed.generation > send.generation && state.chat.busy)
        state.providerEvent(
            .chunk(generation: resumed.generation, .textDelta("Booked while hidden")), at: 1.4)
        state.providerEvent(.end(generation: resumed.generation, error: nil), at: 1.5)
        #expect(
            state.chat.messages.last?.text == "Booked while hidden" && state.chat.status == .ready)
        #expect(
            state.markdownPreparationCount == markdown
                && state.conversationPreparationCount == conversation && state.nextDeadline == nil)
        state.prepare(in: body, viewport: viewport, at: 2, reducedMotion: true)
        #expect(state.available && state.chat.messages.last?.text == "Booked while hidden")
    }

    @Test func visibleDisabledBackgroundPaintsCachedSnapshotAndRestoresLatestStream() throws {
        var state = UILibraryLiveChatState()
        let body = prepare(&state), viewport = Rect(0, 0, 1000, 1200)
        _ = state.updateField(id: "ai.live-chat.message", text: "Start a reply", at: 0.1)
        _ = state.activate("ai.live-chat.send", at: 0.2)
        let request = try #require(
            state.takeEffects().compactMap {
                if case .chat(.send(let request)) = $0 { return request }
                return nil
            }.first)
        state.providerEvent(
            .chunk(
                generation: request.generation,
                .textDelta("Cached **before overlay** [details](https://example.com/details)")),
            at: 0.3)
        state.prepare(in: body, viewport: viewport, at: 0.4, available: false)
        let markdown = state.markdownPreparationCount,
            conversation = state.conversationPreparationCount
        state.providerEvent(
            .chunk(generation: request.generation, .textDelta("\n\nLatest after overlay")), at: 0.5)
        state.providerEvent(
            .chunk(
                generation: request.generation, .reasoningDelta("A new part arrived while blocked")),
            at: 0.6)
        state.providerEvent(.end(generation: request.generation, error: nil), at: 0.7)
        _ = state.updateField(
            id: "ai.live-chat.message", text: "Final blocked draft", generation: state.generation,
            at: 0.8)
        var background = DisplayList(width: 1000, height: 1200)
        state.draw(in: body, nativeInputs: ["ai.live-chat.message"], into: &background)
        let cached = String(decoding: try JSONEncoder().encode(background), as: UTF8.self)
        #expect(
            cached.contains("before overlay") && !cached.contains("Latest after overlay")
                && !cached.contains("Final blocked draft"))
        #expect(
            !background.commands.isEmpty && background.hits.isEmpty
                && background.textDocuments.isEmpty)
        #expect(
            state.markdownPreparationCount == markdown
                && state.conversationPreparationCount == conversation && state.nextDeadline == nil)
        state.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        var restored = DisplayList(width: 1000, height: 1200)
        state.draw(in: body, into: &restored)
        let current = String(decoding: try JSONEncoder().encode(restored), as: UTF8.self)
        #expect(current.contains("Latest after overlay") && current.contains("Final blocked draft"))
        #expect(
            restored.hits.contains { $0.action == .openLink } && !restored.textDocuments.isEmpty)
    }
    @Test func disabledSnapshotSurvivesMessageReplacementAndInitiallyDisabledIsSafe() throws {
        var initial = UILibraryLiveChatState()
        _ = initial.measure(width: 900, viewportWidth: 1000)
        let body = Rect(20, 0, 900, initial.height), viewport = Rect(0, 0, 1000, 1200)
        initial.prepare(in: body, viewport: viewport, at: 0, available: false)
        var shell = DisplayList(width: 1000, height: 1200)
        initial.draw(in: body, into: &shell)
        #expect(!shell.commands.isEmpty && shell.hits.isEmpty && initial.layout == nil)
        #expect(initial.markdownPreparationCount == 0 && initial.conversationPreparationCount == 0)
        initial.prepare(in: body, viewport: viewport, at: 0.1, reducedMotion: true)
        initial.showSyntheticPose(.history, at: 0.2)
        var before = DisplayList(width: 1000, height: 1200)
        initial.draw(in: body, into: &before)
        let beforeCommands = try canonicalTestJSON(before.commands)
        initial.prepare(in: body, viewport: viewport, at: 0.3, available: false)
        let markdown = initial.markdownPreparationCount,
            conversation = initial.conversationPreparationCount
        // The retained virtual window has high indices that no longer exist in
        // the new logical conversation. Painting must use its matching snapshot.
        initial.showSyntheticPose(.stopped, at: 0.4)
        #expect(initial.chat.messages.count == 4)
        var blocked = DisplayList(width: 1000, height: 1200)
        initial.draw(in: body, into: &blocked)
        #expect(try canonicalTestJSON(blocked.commands) == beforeCommands)
        #expect(blocked.hits.isEmpty && blocked.textDocuments.isEmpty)
        #expect(
            initial.markdownPreparationCount == markdown
                && initial.conversationPreparationCount == conversation)
        initial.prepare(in: body, viewport: viewport, at: 0.5, reducedMotion: true)
        var restored = DisplayList(width: 1000, height: 1200)
        initial.draw(in: body, into: &restored)
        let current = String(decoding: try JSONEncoder().encode(restored), as: UTF8.self)
        #expect(
            current.contains("Here’s the beginning of the launch plan") && !initial.fields.isEmpty)
    }

}
