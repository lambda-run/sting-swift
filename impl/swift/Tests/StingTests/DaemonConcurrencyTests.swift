import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime

private struct SuspendedDirectoryRead: CommandProvider {
    let started: AsyncStream<Void>.Continuation
    let release: AsyncStream<Void>
    func execute(command: String, directory: String) -> AsyncThrowingStream<ProcessEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                started.yield(())
                for await _ in release { break }
                guard !Task.isCancelled else {
                    continuation.finish()
                    return
                }
                continuation.yield(.output(Data("STING_DIRECTORY_V1\0/home/server\0done\0".utf8)))
                continuation.yield(.exited(0))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

struct DaemonConcurrencyTests {
    @Test func pendingSSHReadDoesNotHoldUpSnapshotRequests() async throws {
        actor Replies {
            var ids: [String] = []
            func add(_ reply: WireReply) { ids.append(reply.id) }
        }
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let provider = SuspendedDirectoryRead(
            started: started.continuation, release: release.stream)
        let engine = try WorkspaceEngine(
            remoteFiles: SSHFilesProvider(transport: { _ in provider }))
        let host = try #require(
            await engine.send(
                .create(parentID: nil, title: "Server", content: .machine(host: "server"))))
        let input = AsyncStream<String>.makeStream()
        let replies = Replies()
        let loop = Task {
            try await DaemonRequestLoop(session: DaemonSession(engine: engine)).run(
                lines: input.stream
            ) { reply in
                await replies.add(reply)
                if reply.id == "snapshot" { release.continuation.yield(()) }
            }
        }
        // A broken serial loop still terminates so this regression reports a failure instead of hanging.
        let deadline = Task {
            try await Task.sleep(for: .seconds(1))
            release.continuation.yield(())
        }
        defer {
            deadline.cancel()
            release.continuation.finish()
            input.continuation.finish()
        }
        input.continuation.yield(
            String(
                decoding: try WireCodec.encoder().encode(
                    WireRequest(id: "ssh", operation: .discover(id: host))), as: UTF8.self))
        var iterator = started.stream.makeAsyncIterator()
        await iterator.next()
        input.continuation.yield(
            String(
                decoding: try WireCodec.encoder().encode(WireRequest(id: "snapshot")), as: UTF8.self
            ))
        input.continuation.finish()
        try await loop.value
        #expect(await replies.ids == ["snapshot", "ssh"])
        await engine.shutdown()
    }
}
