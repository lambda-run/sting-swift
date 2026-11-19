import Testing
import StingProtocol
import StingRender

struct TabFileLocationTests {
    @Test func revealsTheFileOrNearestContainingSource() throws {
        let index = WorkspaceIndex(.init(nodes: [
            .init(id: "folder", title: "Project", content: .directory(path: "/tmp/project")),
            .init(id: "file", parentID: "folder", title: "Code", content: .textFile(path: "/tmp/project/code.swift", body: "")),
            .init(id: "chat", parentID: "file", title: "Review", content: .conversation),
        ]))
        let file = try #require(TabFileLocation.resolve("file", in: index))
        let chat = try #require(TabFileLocation.resolve("chat", in: index))
        #expect(file.resourceID == "file")
        #expect(file.url.path == "/tmp/project/code.swift")
        #expect(chat == file)
        #expect(TabFileLocation.resolve("folder", in: index)?.url.path == "/tmp/project")
    }

    @Test func doesNotInventFinderLocationsForChatsOrRemoteFiles() {
        let index = WorkspaceIndex(.init(nodes: [
            .init(id: "chat", title: "Chat", content: .conversation),
            .init(id: "host", title: "Server", content: .machine(host: "server")),
            .init(id: "file", parentID: "host", title: "Code", content: .textFile(path: "/tmp/code.swift", body: "")),
            .init(id: "review", parentID: "file", title: "Review", content: .conversation),
            .init(id: "relative", title: "Relative", content: .directory(path: "project")),
        ]))
        for id in ["chat", "file", "review", "relative", "missing"] {
            #expect(TabFileLocation.resolve(id, in: index) == nil)
        }
    }

    @Test func removedExecutionHostDoesNotBecomeALocalSource() {
        var file = ResourceNode(id: "file", title: "Remote output",
            content: .artifact(path: "/tmp/output.png"))
        file.execution = ProcessExecution(targetID: "removed-host", directory: "/tmp")
        #expect(TabFileLocation.resolve("file", in: WorkspaceIndex(.init(nodes: [file]))) == nil)
    }
}
