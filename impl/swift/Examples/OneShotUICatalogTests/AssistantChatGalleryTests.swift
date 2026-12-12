import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct AssistantChatGalleryTests {
    @Test(arguments: [330.0, 900.0]) func pendingReplyDrawsOneSharedTypingStatusUntilToolStarts(
        width: Double
    ) throws {
        var state = UILibraryAssistantChatState()
        _ = prepare(&state, width: width)
        _ = state.updateField(id: "ai.chat.message", text: "Chart MRR this year", at: 0.1)
        let sent = state.activate("ai.chat.send", at: 0.2)
        #expect(sent)
        let body = prepare(&state, width: width, at: 0.4)
        let item = try #require(state.layout?.turns.last)
        #expect(state.model.turns.last?.phase == .dots)
        #expect(
            item.assistantLayout.blocks.filter {
                if case .typing = $0.kind { return true }
                return false
            }.count == 1)
        var pending = DisplayList(width: 1000, height: 1000)
        state.draw(in: body, into: &pending)
        let statuses = pending.hits.filter { $0.accessibility.label == "Assistant is typing" }
        #expect(statuses.count == 1)
        #expect(
            statuses.first?.accessibility.only == true && statuses.first?.accessibility.busy == true)
        #expect((statuses.first?.rect.height ?? 0) > 0)
        _ = prepare(&state, width: width, at: 0.9)
        #expect(state.model.turns.last?.phase == .tool)
        var working = DisplayList(width: 1000, height: 1000)
        state.draw(in: body, into: &working)
        #expect(!working.hits.contains { $0.accessibility.label == "Assistant is typing" })
    }
    @discardableResult private func prepare(
        _ state: inout UILibraryAssistantChatState, width: Double = 900, at now: Double = 0,
        reduced: Bool = false
    ) -> Rect {
        _ = state.measure(width: width, viewportWidth: 1000)
        let body = Rect(20, 0, width, state.height)
        state.prepare(in: body, viewport: Rect(0, 0, 1000, 1000), at: now, reducedMotion: reduced)
        return body
    }
    @Test func exactDefaultRichChartNativeSelectionAndCommands() throws {
        var state = UILibraryAssistantChatState()
        let body = prepare(&state)
        #expect(state.model.turns[0].script.part == .chart)
        #expect(
            state.fields.first?.id == "ai.chat.message" && state.fields.first?.multiline == false)
        state.focus("ai.chat.message", at: 0.1)
        let focusEffects = state.takeEffects()
        #expect(focusEffects.isEmpty)
        let updated = state.updateField(
            id: "ai.chat.message", text: "/CH Q4", selection: NSRange(location: 3, length: 2),
            at: 0.2)
        #expect(updated && state.fields[0].selection == NSRange(location: 3, length: 2))
        #expect(state.overlayPanel != nil && state.model.matches.count == 1)
        var overlay = DisplayList(width: 1000, height: 1000)
        state.drawOverlays(into: &overlay)
        #expect(
            overlay.hits.contains {
                $0.value == "ai.chat.command.0" && $0.accessibility.role == .option
            })
        let chosen = state.key("Enter", focused: "ai.chat.message", at: 0.3, isEditing: true)
        #expect(
            chosen && state.model.turns.last?.question == "Chart MRR this year Q4"
                && state.fields[0].text.isEmpty)
        var list = DisplayList(width: 1000, height: 1000)
        state.draw(in: body, nativeInputs: state.nativeInputIDs, into: &list)
        #expect(
            list.hits.contains { $0.value == "ai.chat.message" && $0.accessibility.hidden == true })
        let data = try JSONEncoder().encode(list)
        #expect(!data.isEmpty)
    }
    @Test func compositionStaleGenerationAndNoFakeFocus() {
        var state = UILibraryAssistantChatState()
        _ = prepare(&state, width: 330)
        state.focus("ai.chat.message", at: 0.1)
        let generation = state.generation
        _ = state.updateField(
            id: "ai.chat.message", text: "draft", selection: NSRange(location: 5, length: 0),
            isComposing: true, generation: generation, at: 0.2)
        let composingEnter = state.key(
            "Enter", focused: "ai.chat.message", at: 0.3, isEditing: true, isComposing: true)
        #expect(!composingEnter && state.model.turns.count == 1)
        _ = state.updateField(
            id: "ai.chat.message", text: "Draft a reply to Sam", generation: generation, at: 0.4)
        let sent = state.key("Enter", focused: "ai.chat.message", at: 0.5, isEditing: true)
        #expect(sent && state.model.turns.count == 2)
        let stale = state.updateField(
            id: "ai.chat.message", text: "stale", generation: generation, at: 0.6)
        #expect(!stale && state.fields[0].text.isEmpty)
        let noFocus = state.takeEffects(),
            hasFocus = noFocus.contains { effect in
                if case .focus = effect { return true }
                return false
            }
        #expect(!hasFocus)
    }
    @Test func generatedCodeTableAndApprovalStayNative() {
        var state = UILibraryAssistantChatState()
        _ = prepare(&state, width: 600)
        state.focus("ai.chat.message", at: 0.1)
        _ = state.updateField(id: "ai.chat.message", text: "Write a retry snippet", at: 0.2)
        _ = state.activate("ai.chat.send", at: 0.3)
        _ = prepare(&state, width: 600, at: 10, reduced: true)
        #expect(state.model.turns.last?.script.part == .code)
        let copy = state.activate("ai.chat.turn.1.code.copy", at: 10.1)
        #expect(copy)
        let effect = state.takeEffects().compactMap {
            if case .clipboardWrite(let r) = $0 { return r }
            return nil
        }.first!
        #expect(effect.text.contains("async function withRetry"))
        let ack = state.completeCopy(generation: effect.generation, success: true, at: 10.2)
        #expect(ack)
        _ = state.updateField(id: "ai.chat.message", text: "Draft a reply to Sam", at: 10.3)
        _ = state.activate("ai.chat.send", at: 10.4)
        _ = prepare(&state, width: 600, at: 20, reduced: true)
        let edit = state.activate("ai.chat.turn.2.approval.edit", at: 20.1)
        #expect(edit && state.fields.contains { $0.id == "ai.chat.turn.2.draft" && $0.multiline })
        let requestedFocus = state.takeEffects()
        #expect(requestedFocus.contains(.focus("ai.chat.turn.2.draft")))
        _ = state.updateField(
            id: "ai.chat.turn.2.draft", text: "Updated locally",
            selection: NSRange(location: 7, length: 0), at: 20.2)
        let send = state.activate("ai.chat.turn.2.approval.send", at: 20.3)
        #expect(send)
        _ = prepare(&state, width: 600, at: 21.3, reduced: true)
        #expect(
            state.richContent.approvals[2]?.phase == "sent"
                && state.richContent.approvals[2]?.body == "Updated locally")
    }
    @Test func scrollPinningAndUnmount() {
        var state = UILibraryAssistantChatState()
        _ = prepare(&state, width: 330)
        let view = state.layout!.conversation
        let scrolled = state.scrollResult(
            x: view.x + 10, y: view.y + 20, deltaX: 0, deltaY: -1000, at: 0.1)
        #expect(scrolled.handled)
        state.unmount(at: 0.2)
        let activate = state.activate("ai.chat.send", at: 1)
        #expect(
            !activate && state.fields.isEmpty && state.nextDeadline == nil
                && state.overlayPanel == nil)
    }
    @Test func mixedCodeWheelFeedsConversationAndReusesTextMetrics() {
        var state = UILibraryAssistantChatState()
        _ = prepare(&state, width: 330)
        state.focus("ai.chat.message", at: 0.1)
        _ = state.updateField(id: "ai.chat.message", text: "Write a retry snippet", at: 0.2)
        _ = state.activate("ai.chat.send", at: 0.3)
        _ = prepare(&state, width: 330, at: 10, reduced: true)
        let metrics = state.metricRevision, item = state.layout!.turns.last!, before = item.rich.y
        let transfer = state.scrollResult(
            x: item.rich.x + 20, y: item.rich.y + 50, deltaX: 40, deltaY: -40, at: 10.1)
        #expect(
            transfer.handled && transfer.outerV == 0 && state.layout!.turns.last!.rich.y > before)
        #expect(state.metricRevision == metrics)
        _ = prepare(&state, width: 330, at: 11, reduced: true)
        #expect(state.metricRevision == metrics)
    }
    @Test func nativeApprovalRetainsFullGlyphRectWhileConversationClips() throws {
        var state = UILibraryAssistantChatState(
            model: UIAssistantChat(defaultTurns: ["Draft a reply to Sam"]))
        _ = prepare(&state, width: 330, reduced: true)
        let edited = state.activate("ai.chat.turn.-1.approval.edit", at: 0.1)
        #expect(edited)
        let text = String(repeating: "Review the launch copy with Sam.\n", count: 40)
        let changed = state.updateField(
            id: "ai.chat.turn.-1.draft", text: text, selection: NSRange(location: 9, length: 4),
            at: 0.2)
        #expect(changed)
        let layout = try #require(state.layout), item = try #require(layout.turns.first),
            field = try #require(state.fields.first { $0.id == "ai.chat.turn.-1.draft" })
        let full = state.richContent.draftRect(in: item.rich),
            visible = full.clipped(to: layout.conversation)
        #expect(
            full.y < layout.conversation.y && visible.height > 0 && visible.height < full.height)
        #expect(field.rect == full && field.clip == layout.conversation)
        #expect(
            field.text == text && field.selection == NSRange(location: 9, length: 4)
                && field.multiline && field.editable)
    }
}
