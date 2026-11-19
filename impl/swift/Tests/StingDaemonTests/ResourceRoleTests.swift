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

    @Test func legacyMigrationIsIdempotentAndNamesAreOnlyMigrationInputs() {
        let workspace = ResourceNode(id: "workspace", title: "Root", content: .workspace)
        let chat = ResourceNode(
            id: "chat", parentID: workspace.id, title: "Workspace orchestrator",
            content: .conversation)
        let media = ResourceNode(id: "media", parentID: chat.id, title: "img", content: .folder)
        var snapshot = WorkspaceSnapshot(nodes: [workspace, chat, media])
        ResourceRole.migrateLegacy(in: &snapshot)
        #expect(snapshot.node(chat.id)?.role == .workspaceAssistant)
        #expect(snapshot.node(media.id)?.role == .chatMedia)
        snapshot.nodes[1].title = "Renamed"
        snapshot.nodes[2].title = "Photos"
        ResourceRole.migrateLegacy(in: &snapshot)
        #expect(
            ResourceRole.workspaceAssistant.resource(in: snapshot, parentID: workspace.id)?.id
                == chat.id)
        #expect(ResourceRole.chatMedia.resource(in: snapshot, parentID: chat.id)?.id == media.id)
    }
}
