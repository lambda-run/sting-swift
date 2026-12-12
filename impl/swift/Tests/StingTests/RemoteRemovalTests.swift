import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime

private struct DropFixtureTransport: CommandProvider {
    let started: AsyncStream<Void>.Continuation
    func execute(command: String, directory: String) -> AsyncThrowingStream<ProcessEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if command.hasPrefix("head -c") {
                        started.yield(())
                        try await Task.sleep(for: .seconds(2))
                        continuation.yield(.output(Data("late result".utf8)))
                    } else {
                        continuation.yield(
                            .output(
                                Data(
                                    "STING_DIRECTORY_V1\0/remote\0f\0/remote/file.txt\0done\0".utf8)
                            ))
                    }
                    continuation.yield(.exited(0))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private struct DropReadModel: ModelProvider {
    let resourceID: String
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            if request.messages.last?.role == .tool {
                continuation.yield(.text("Finished"))
            } else {
                continuation.yield(
                    .toolCall(
                        ActionCall(
                            id: "remote-read", name: "resource_read",
                            arguments: ["resourceID": .string(resourceID)])))
            }
            continuation.finish()
        }
    }
}

struct RemoteRemovalTests {
    @Test func removalKeepsRemoteFilesSupportsUndoAndStaysRemovedAfterRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = directory.appendingPathComponent("ssh-config"),
            file = directory.appendingPathComponent("workspace.json")
        try Data("Host fixture-host\n HostName example.invalid\n".utf8).write(to: config)
        let engine = try WorkspaceEngine(
            file: file, sshDiscovery: SSHDiscovery(config: config), projectsHome: directory)
        let local = try #require(await engine.snapshot().localMachine?.id)
        try await engine.discover(local)
        let host = try #require(
            await engine.snapshot().nodes.first { $0.content == .machine(host: "fixture-host") })
        let remoteFile = directory.appendingPathComponent("untouched.txt")
        try Data("keep".utf8).write(to: remoteFile)
        let child = try #require(
            await engine.send(
                .create(
                    parentID: host.id, title: "Remote file",
                    content: .artifact(path: remoteFile.path))))
        let plan = try RemovalSelection(ids: [host.id], snapshot: await engine.snapshot())
        #expect(plan.filePaths.isEmpty)
        let prompt = RemovalPrompt(selection: plan, snapshot: await engine.snapshot())
        #expect(prompt.action == "Remove from Sting")
        #expect(prompt.consequence.contains("Remote files and SSH configuration are kept"))
        _ = try await engine.send(.remove(id: host.id))
        try await engine.discover(local)
        #expect(await engine.snapshot().node(host.id) == nil)
        #expect(try String(contentsOf: remoteFile, encoding: .utf8) == "keep")
        _ = try await engine.send(.undo)
        #expect(await engine.snapshot().node(child) != nil)
        #expect(await engine.snapshot().hiddenSSHHosts?.contains("fixture-host") != true)
        _ = try await engine.send(.remove(id: host.id))
        await engine.shutdown()
        let restored = try WorkspaceEngine(
            file: file, sshDiscovery: SSHDiscovery(config: config), projectsHome: directory)
        try await restored.discover(local)
        #expect(await restored.snapshot().node(host.id) == nil)
        _ = try await restored.send(.restoreSSH)
        try await restored.discover(local)
        #expect(await restored.snapshot().node(host.id) != nil)
        #expect(try String(contentsOf: remoteFile, encoding: .utf8) == "keep")
        await restored.shutdown()
    }

    @Test(arguments: [false, true])
    func droppingHostCancelsReadAndModelOwnedByAnotherChat(remove: Bool) async throws {
        let started = AsyncStream<Void>.makeStream()
        let engine = try WorkspaceEngine(
            remoteFiles: SSHFilesProvider(transport: { _ in
                DropFixtureTransport(started: started.continuation)
            }))
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let host = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Remote", content: .machine(host: "fixture-host"))))
        try await engine.discover(host)
        let remoteFile = try #require(
            await engine.snapshot().nodes.first {
                $0.remoteFileSource != nil && $0.content.kind == .artifact
            })
        let chat = try #require(
            await engine.send(
                .create(parentID: workspace, title: "Local chat", content: .conversation)))
        _ = try await engine.send(.move(id: remoteFile.id, parentID: chat))
        await engine.configureModel(
            id: "read-fixture", provider: DropReadModel(resourceID: remoteFile.id))
        let reply = try #require(
            await engine.send(
                .send(parentID: chat, text: "Read the remote file", providerID: "read-fixture")))
        var iterator = started.stream.makeAsyncIterator()
        #expect(await iterator.next() != nil)
        _ = try await engine.send(remove ? .remove(id: host) : .cancel(id: host))
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(reply)?.status == .cancelled)
        #expect(snapshot.children(of: reply).allSatisfy { $0.status != .running })
        #expect(snapshot.node(remoteFile.id) != nil)
        #expect((snapshot.node(host) == nil) == remove)
        try await Task.sleep(for: .milliseconds(30))
        #expect(await engine.snapshot().node(reply)?.status == .cancelled)
        if remove {
            await #expect(throws: WorkspaceError.self) { try await engine.discover(remoteFile.id) }
        }
        await engine.shutdown()
    }

    @Test func oldSnapshotsDecodeWithoutHiddenHosts() throws {
        let snapshot = try WireCodec.decoder().decode(
            WorkspaceSnapshot.self, from: Data(#"{"version":1,"revision":0,"nodes":[]}"#.utf8))
        #expect(snapshot.hiddenSSHHosts == nil)
    }
}
