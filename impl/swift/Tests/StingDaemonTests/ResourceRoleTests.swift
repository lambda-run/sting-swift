import Foundation
import Testing
import StingProtocol
import StingRuntime

struct ResourceRoleTests {
    @Test func managedResourcesSurviveRenameAndConcurrentEnsure() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let chat = try #require(
            await engine.send(.ensureResource(parentID: workspace, role: .workspaceAssistant)))
        _ = try await engine.send(.rename(id: chat, title: "My assistant"))
        let sameChat = try await engine.send(
            .ensureResource(parentID: workspace, role: .workspaceAssistant))
        #expect(sameChat == chat)
        let media = try #require(
            await engine.send(.ensureResource(parentID: chat, role: .chatMedia)))
        _ = try await engine.send(.rename(id: media, title: "Attachments"))
        async let first = engine.send(.ensureResource(parentID: chat, role: .chatMedia))
        async let second = engine.send(.ensureResource(parentID: chat, role: .chatMedia))
        let ids = try await [first, second]
        #expect(ids == [media, media])
        #expect(await engine.snapshot().children(of: chat).count == 1)
        await engine.shutdown()
    }
}
