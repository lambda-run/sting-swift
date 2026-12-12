import Foundation
import Testing
import OneShotUI
@testable import StingRender
@testable import OneShotUICatalogSupport

@Suite("Live chat native presentation") struct LiveChatPresentationTests {
    @discardableResult private func prepare(
        _ state: inout UILibraryLiveChatState, at time: Double, width: Double = 600,
        hidden: Bool = false, reduced: Bool = false
    ) -> Rect {
        let height = state.measure(width: width, viewportWidth: width + 40, at: time)
        let body = Rect(20, hidden ? 2200 : 20, width, height)
        state.prepare(
            in: body, viewport: Rect(0, 0, width + 40, 1500), at: time, reducedMotion: reduced)
        return body
    }
    @Test func configuredHeaderAndAvatarShareConversationGeometryAndDrawing() throws {
        var state = UILibraryLiveChatState()
        let body = prepare(&state, at: 0, reduced: true)
        let message = try #require(state.chat.messages.first { $0.role == .assistant })
        let before = state.conversation.contentHeight
        let avatar = UIDrawingLayer(
            id: "test.avatar", revision: 1, width: 28, height: 28, in: Rect(0, 0, 28, 28),
            commands: [
                .rounded(Rect(0, 0, 28, 28), 7, .accent),
                .centerText(Rect(0, 0, 28, 28), "S", 12, .onPrimary, false),
            ])
        let accepted = state.setMessageHeader(
            .init(name: "Sting", avatarWidth: 28, avatarHeight: 28), for: message.id,
            avatar: avatar, at: 0.1)
        #expect(accepted && state.conversation.contentHeight == before + 11)
        let item = try #require(state.layout?.conversation.items.first { $0.index == 1 })
        #expect(item.message.header.name == "Sting" && item.message.blocks.first?.rect.height == 28)
        var list = DisplayList(width: 640, height: 1500)
        state.draw(in: body, into: &list)
        #expect(
            list.commands.contains {
                if case .text(_, "Sting", 12, _, _) = $0 { return true }
                return false
            })
        #expect(
            list.commands.contains {
                if case .layer(let layer) = $0 {
                    return layer.id == "test.avatar" && layer.destination.width == 28
                }
                return false
            })
        #expect(UIDrawingLayer.inspect(list.commands) != nil)
    }
    @Test func removingAfterIdleStartsExitAtTheActionTimeAndHoverCoversWholeTile() throws {
        var state = UILibraryLiveChatState()
        _ = prepare(&state, at: 0)
        let added = state.addFiles(
            [.init(id: "photo", name: "Photo.png", mediaType: "image/png", size: 1200)], at: 0.1)
        #expect(added)
        let body = prepare(&state, at: 0.5), tile = try #require(state.layout?.prompt.files.first)
        let hover = state.hoverAttachment(x: tile.x + 5, y: tile.y + 30, at: 0.6)
        #expect(hover)
        var list = DisplayList(width: 640, height: 1500)
        state.draw(in: body, into: &list)
        #expect(
            list.commands.contains {
                if case .centerText(_, "×", _, _, _) = $0 { return true }
                return false
            })
        let removed = state.activate("ai.live-chat.remove.photo", at: 10)
        #expect(removed)
        #expect(state.prompt.files.isEmpty && state.prompt.presentationFiles.count == 1)
        #expect(
            state.prompt.attachmentPose(id: "photo")
                == .init(opacity: 1, scale: 1, interactive: false))
        #expect(state.nextDeadline != nil)
        _ = prepare(&state, at: 10.075)
        #expect(abs(state.prompt.attachmentPose(id: "photo").opacity - 0.5) < 0.001)
        _ = prepare(&state, at: 10.151)
        #expect(state.prompt.presentationFiles.isEmpty && !state.isAnimating)
    }
    @Test func typingClockPausesOffscreenResumesAndStopsWithTheStream() throws {
        var state = UILibraryLiveChatState()
        _ = prepare(&state, at: 0)
        _ = state.updateField(id: "ai.live-chat.message", text: "Hello", at: 1)
        let sent = state.activate("ai.live-chat.send", at: 1.1)
        #expect(sent)
        let request = try #require(
            state.takeEffects().compactMap { effect -> UIAIChatState.Request? in
                if case .chat(.send(let request)) = effect { return request }
                return nil
            }.first)
        state.providerEvent(
            .chunk(generation: request.generation, .start(messageID: "typing")), at: 1.2)
        _ = prepare(&state, at: 1.4)
        #expect(abs(state.typingTime - 0.2) < 0.0001 && state.isAnimating)
        _ = prepare(&state, at: 2, hidden: true)
        let paused = state.typingTime, markup = state.markdownPreparationCount
        #expect(state.nextDeadline == nil && !state.isAnimating)
        _ = prepare(&state, at: 5)
        #expect(state.typingTime == paused && state.markdownPreparationCount == markup)
        _ = prepare(&state, at: 5.1)
        #expect(abs(state.typingTime - paused - 0.1) < 0.0001)
        state.providerEvent(.chunk(generation: request.generation, .textDelta("Done")), at: 5.2)
        state.providerEvent(.end(generation: request.generation, error: nil), at: 5.3)
        #expect(!state.isAnimating && state.nextDeadline == nil)
    }
}
