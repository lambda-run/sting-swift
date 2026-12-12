import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

private struct MappedRemoteHome: CommandProvider {
    let home: String
    func execute(command: String, directory: String) -> AsyncThrowingStream<ProcessEvent, Error> {
        LocalProcessProvider().execute(
            command: command, directory: directory == "." ? home : directory)
    }
}

private struct ListingResponse: CommandProvider {
    let bytes: Data
    let status: Int32
    func execute(command: String, directory: String) -> AsyncThrowingStream<ProcessEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.output(bytes))
            continuation.yield(.exited(status))
            continuation.finish()
        }
    }
}

struct SSHFilesTests {
    @Test func resourceReadUsesFreshRemoteContentsAndReportsTruncation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("read.txt")
        try Data("old text".utf8).write(to: path)
        let engine = try WorkspaceEngine(
            remoteFiles: SSHFilesProvider(transport: { _ in MappedRemoteHome(home: root.path) }))
        let host = try #require(
            await engine.send(
                .create(parentID: nil, title: "Server", content: .machine(host: "server"))))
        try await engine.discover(host)
        let home = try #require(
            await engine.snapshot().children(of: host).first { $0.title == "Home" })
        let file = try #require(await engine.snapshot().children(of: home.id).first)
        try await engine.discover(file.id)
        try Data("fresh remote text".utf8).write(to: path)
        let registry = try await engine.actionRegistry()
        let context = ActionContext(workspaceID: host, origin: .model)
        let read = await registry.invoke(
            ActionCall(
                id: "read", name: "resource_read", arguments: ["resourceID": .string(file.id)]),
            context: context)
        #expect(!read.isError)
        guard case .object(let fields) = read.content else {
            Issue.record("Expected remote file contents: \(read.content)")
            return
        }
        #expect(fields["content"] == .string("fresh remote text"))
        #expect(fields["truncated"] == .bool(false))
        // A multibyte preview can hit its byte limit before the action's character limit.
        try Data(String(repeating: "é", count: 40_000).utf8).write(to: path)
        let long = await registry.invoke(
            ActionCall(
                id: "long", name: "resource_read", arguments: ["resourceID": .string(file.id)]),
            context: context)
        guard case .object(let longFields) = long.content else {
            Issue.record("Expected truncated contents: \(long.content)")
            return
        }
        #expect(longFields["truncated"] == .bool(true))
        try await engine.discover(file.id)
        #expect(await engine.snapshot().node(file.id)?.textPreviewTruncated == true)
        await #expect(throws: WorkspaceError.self) { try await engine.openDocument(file.id) }
        try Data([0, 1, 2, 3, 0, 255]).write(to: path)
        try await engine.discover(file.id)
        #expect(await engine.snapshot().node(file.id)?.content == file.content)
        #expect(await engine.snapshot().node(file.id)?.textPreviewTruncated != true)
        let binary = await registry.invoke(
            ActionCall(
                id: "binary", name: "resource_read", arguments: ["resourceID": .string(file.id)]),
            context: context)
        #expect(binary.isError)
        await engine.shutdown()
    }

    @Test func actualListingScriptBrowsesNestedRemoteFilesWithoutLocalFallback() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("work space")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let oddName = "file 'with quote\nand newline.txt"
        try Data("hello from the host".utf8).write(to: nested.appendingPathComponent(oddName))
        try Data("hidden".utf8).write(to: root.appendingPathComponent(".hidden"))
        let remoteFiles = SSHFilesProvider(transport: { _ in MappedRemoteHome(home: root.path) })
        let engine = try WorkspaceEngine(remoteFiles: remoteFiles)
        let host = try #require(
            await engine.send(
                .create(parentID: nil, title: "Server", content: .machine(host: "server"))))
        let before = await engine.snapshot()
        let display = WorkspaceLayout().draw(
            snapshot: before, state: CanvasState(), width: 1100, height: 700, frames: [:])
        #expect(display.hits.contains { $0.action == .expand && $0.value == host })
        try await engine.discover(host)
        let first = await engine.snapshot()
        let home = try #require(first.children(of: host).first { $0.title == "Home" })
        let folder = try #require(first.children(of: home.id).first { $0.title == "work space" })
        #expect(folder.remoteFileSource?.machineID == host)
        // Non-file resources fall through to chat, even when they belong to SSH.
        #expect(try await engine.openDocument(home.id) == nil)
        #expect(try await engine.openDocument(folder.id) == nil)
        #expect(first.children(of: home.id).first { $0.title == ".hidden" }?.isHidden == true)
        try await engine.discover(folder.id)
        let child = try #require(
            await engine.snapshot().children(of: folder.id).first { $0.title == oddName })
        let registry = try await engine.actionRegistry()
        let context = ActionContext(workspaceID: host, origin: .model)
        let listing = await registry.invoke(
            .init(
                id: "walk-folder", name: "resource_discover",
                arguments: ["resourceID": .string(folder.id)]), context: context)
        guard case .object(let fields) = listing.content,
            case .object(let resource) = fields["resource"],
            case .array(let children) = fields["children"], case .object(let entry) = children.first
        else {
            Issue.record("Expected a navigable remote listing")
            return
        }
        #expect(resource["parentID"] == .string(home.id))
        #expect(resource["path"] == .string(folder.content.text))
        #expect(entry["parentID"] == .string(folder.id))
        #expect(entry["path"] == .string(child.content.text))
        #expect(entry["machineID"] == .string(host))
        #expect(entry["host"] == .string("server"))
        let up = await registry.invoke(
            .init(
                id: "walk-up", name: "resource_discover",
                arguments: ["resourceID": .string(home.id)]), context: context)
        #expect(!up.isError)
        try await engine.discover(child.id)
        let preview = try #require(await engine.snapshot().node(child.id))
        #expect(preview.content.text == "hello from the host")
        #expect(preview.remoteFileSource?.host == "server")
        // The test path exists locally too. Editing/trashing must still respect its origin.
        await #expect(throws: WorkspaceError.self) { try await engine.openDocument(child.id) }
        await #expect(throws: WorkspaceError.self) { try await engine.openBinary(child.id) }
        await #expect(throws: WorkspaceError.self) {
            try await engine.send(.removeMany(ids: [folder.id]))
        }
        #expect(
            try String(contentsOf: nested.appendingPathComponent(oddName), encoding: .utf8)
                == "hello from the host")
        let location = CommandLocation.resolve(
            resourceID: child.id, index: WorkspaceIndex(await engine.snapshot()), localFallback: "/"
        )
        #expect(location.host == "server")
        #expect(location.targetID == host)
        // The remote shell's path spelling is authoritative, not local URL aliases.
        #expect(location.directory == folder.content.text)
        try await engine.discover(host)
        try await engine.discover(folder.id)
        #expect(await engine.snapshot().nodes.count == first.nodes.count + 1)
        let wire = try WireCodec.encoder().encode(await engine.snapshot())
        #expect(
            try WireCodec.decoder().decode(WorkspaceSnapshot.self, from: wire).node(child.id)?
                .remoteFileSource == child.remoteFileSource)
        let other = ResourceNode(id: "other-host", title: "Other", content: .machine(host: "other"))
        let otherChildren = try await remoteFiles.children(of: other)
        #expect(otherChildren.first { $0.title == "Home" }?.id != home.id)
        var otherProjection = folder
        otherProjection.id = "another-view-of-this-directory"
        let projectedChildren = try await remoteFiles.children(of: otherProjection)
        #expect(projectedChildren.first?.id != child.id)
        #expect(projectedChildren.first?.content == child.content)
        await engine.shutdown()
    }

    @Test func failedOrMalformedSSHReadsDoNotBecomeEmptySuccessfulDirectories() async throws {
        let host = ResourceNode(id: "host", title: "Host", content: .machine(host: "server"))
        let denied = SSHFilesProvider(transport: { _ in
            ListingResponse(bytes: Data("Permission denied".utf8), status: 255)
        })
        do {
            _ = try await denied.children(of: host)
            Issue.record("A failed SSH read should throw")
        } catch {
            #expect(error.localizedDescription.contains("Permission denied"))
        }
        let malformed = SSHFilesProvider(transport: { _ in
            ListingResponse(bytes: Data("unframed output".utf8), status: 0)
        })
        await #expect(throws: WorkspaceError.self) { try await malformed.children(of: host) }
        let empty = SSHFilesProvider(transport: { _ in
            ListingResponse(bytes: Data("STING_DIRECTORY_V1\0/home/server\0done\0".utf8), status: 0)
        })
        let roots = try await empty.children(of: host)
        #expect(roots.count == 2 && roots.contains { $0.title == "Home" })
    }
}
