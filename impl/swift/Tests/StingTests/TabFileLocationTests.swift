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

extension TabFileLocationTests {
    @Test func copiedPathsUseTheClickedTreeRootAndPreserveRemotePaths() throws {
        let project = ResourceNode(id: "project", title: "Project", content: .project(path: "/tmp/project"))
        let folder = ResourceNode(id: "src", parentID: "project", title: "src", content: .directory(path: "/tmp/project/src"))
        let file = ResourceNode(id: "file", parentID: "src", title: "code.swift", content: .artifact(path: "/tmp/project/src/code.swift"))
        let remote = ResourceNode(id: "host", title: "Server", content: .machine(host: "server"))
        let remoteFolder = ResourceNode(id: "dir", parentID: "host", title: "app", content: .directory(path: #"C:\App"#))
        let remoteFile = ResourceNode(id: "remote", parentID: "dir", title: "file.txt", content: .artifact(path: #"c:\app\docs\file.txt"#))
        let index = WorkspaceIndex(.init(nodes: [project, folder, file, remote, remoteFolder, remoteFile]))
        let location = try #require(WorktreeFileLocation(node: file, treeRoot: nil, index: index))
        #expect(location.path == "/tmp/project/src/code.swift")
        #expect(location.finderURL?.path == location.path)
        #expect(location.relativePath == "src/code.swift")
        #expect(WorktreeFileLocation(node: file, treeRoot: folder.id, index: index)?.relativePath == "code.swift")
        #expect(WorktreeFileLocation(node: folder, treeRoot: folder.id, index: index)?.relativePath == ".")
        let ssh = try #require(WorktreeFileLocation(node: remoteFile, treeRoot: nil, index: index))
        #expect(ssh.path == #"c:\app\docs\file.txt"#)
        #expect(ssh.relativePath == #"docs\file.txt"#)
        #expect(ssh.finderURL == nil)
    }
}
