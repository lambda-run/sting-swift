import Foundation
import Testing
import StingProviders

private enum PipeTestFailure: Error { case timeout }

private func pipeDeadline<Value: Sendable>(
    _ operation: @escaping @Sendable () async throws -> Value
) async throws -> Value {
    try await withThrowingTaskGroup(of: Value.self) { group in
        group.addTask(operation: operation)
        group.addTask {
            try await Task.sleep(for: .seconds(5))
            throw PipeTestFailure.timeout
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

private func pipeChannels(chunk: Int? = nil, writeLimit: Int? = nil) throws -> (
    AsyncPipeReader, AsyncPipeWriter
) {
    let pipe = Pipe()
    defer {
        try? pipe.fileHandleForReading.close()
        try? pipe.fileHandleForWriting.close()
    }
    return try (
        AsyncPipeReader(pipe.fileHandleForReading, maximumChunkBytes: chunk),
        AsyncPipeWriter(pipe.fileHandleForWriting, maximumQueuedBytes: writeLimit)
    )
}

struct AsyncPipeTests {
    @Test func lineFramingPreservesSplitUnicodeAndFinalUnterminatedLine() async throws {
        let (reader, writer) = try pipeChannels(chunk: 1)
        defer {
            reader.cancel()
            writer.cancel()
        }
        let sender = Task {
            try await writer.write(Data("first\n🗡️\nlast".utf8))
            writer.cancel()
        }
        let lines = try await pipeDeadline {
            var result: [String] = []
            for try await line in AsyncPipeLines(reader) { result.append(line) }
            return result
        }
        try await sender.value
        #expect(lines == ["first", "🗡️", "last"])
    }

    @Test func oversizedLineFailsWithoutWaitingForEOF() async throws {
        let (reader, writer) = try pipeChannels(chunk: 2)
        defer {
            reader.cancel()
            writer.cancel()
        }
        try await writer.write(Data("12345".utf8))
        await #expect(throws: AsyncPipeError.frameTooLarge) {
            try await pipeDeadline {
                var lines = AsyncPipeLines(reader, maximumLineBytes: 4).makeAsyncIterator()
                return try await lines.next()
            }
        }
    }

    @Test func shortReadIsImmediateAndSlowConsumerKeepsEveryByteThroughEOF() async throws {
        let (reader, writer) = try pipeChannels(chunk: 4096)
        defer {
            reader.cancel()
            writer.cancel()
        }
        try await writer.write(Data("first".utf8))
        // The writer is still open: read must return available bytes, not wait
        // for a full chunk or EOF as a length-based file API might do.
        let first = try await pipeDeadline { try await reader.read() }
        #expect(first == Data("first".utf8))

        let payload = Data((0..<(1024 * 1024)).map { UInt8(truncatingIfNeeded: $0) })
        let sender = Task {
            try await writer.write(payload)
            try await writer.write(Data("tail".utf8))
            writer.cancel()
        }
        defer { sender.cancel() }
        let received = try await pipeDeadline {
            var received = Data(), chunks = 0
            while let chunk = try await reader.read() {
                #expect(chunk.count <= 4096)
                received.append(chunk)
                chunks += 1
                if chunks.isMultiple(of: 8) { try await Task.sleep(for: .milliseconds(1)) }
            }
            return received
        }
        try await sender.value
        #expect(received == payload + Data("tail".utf8))
        #expect(try await reader.read() == nil)
    }

    @Test func cancellationReleasesIdleReadersAndBlockedWriters() async throws {
        let (reader, writer) = try pipeChannels()
        defer {
            reader.cancel()
            writer.cancel()
        }
        let waitingRead = Task { try await reader.read() }
        waitingRead.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await pipeDeadline { try await waitingRead.value }
        }

        let (idleReader, blockedWriter) = try pipeChannels()
        defer {
            idleReader.cancel()
            blockedWriter.cancel()
        }
        // No consumer drains this pipe. A large write must suspend, and its
        // cancellation must finish without occupying an executor thread.
        let waitingWrite = Task {
            try await blockedWriter.write(Data(repeating: 1, count: 1024 * 1024))
        }
        try await Task.sleep(for: .milliseconds(20))
        waitingWrite.cancel()
        await #expect(throws: CancellationError.self) {
            try await pipeDeadline { try await waitingWrite.value }
        }
    }

    @Test func writeBoundsAndBrokenPipeAreErrorsRatherThanCrashes() async throws {
        let (reader, writer) = try pipeChannels(writeLimit: 128)
        defer {
            reader.cancel()
            writer.cancel()
        }
        await #expect(throws: AsyncPipeError.writeQueueFull) {
            try await writer.write(Data(repeating: 1, count: 129))
        }

        let pipe = Pipe()
        let disconnected = try AsyncPipeWriter(pipe.fileHandleForWriting)
        defer { disconnected.cancel() }
        try pipe.fileHandleForReading.close()
        try pipe.fileHandleForWriting.close()
        await #expect(throws: POSIXError.self) {
            try await pipeDeadline { try await disconnected.write(Data("closed".utf8)) }
        }
    }

    @Test func processOutputIsDrainedBeforeItsExitEvent() async throws {
        let result = try await pipeDeadline {
            var output = Data(), status: Int32?, outputAfterExit = false
            for try await event in LocalProcessProvider().execute(
                command: "printf before-exit; exit 7", directory: "/tmp")
            {
                switch event {
                case .output(let bytes):
                    outputAfterExit = outputAfterExit || status != nil
                    output.append(bytes)
                case .exited(let value): status = value
                case .started: break
                }
            }
            return (output, status, outputAfterExit)
        }
        #expect(result.0 == Data("before-exit".utf8))
        #expect(result.1 == 7 && !result.2)
    }

    @Test func shellEOFCanPrecedeProcessTerminationWithoutBlocking() async throws {
        let session = BashSession()
        defer { Task { await session.close() } }
        try await session.start(host: nil, directory: "/tmp")
        try await session.enqueue(
            id: "close-output", command: "printf tail; exec 1>&- 2>&-; sleep 0.05; exit 9")
        let result = try await pipeDeadline {
            var output = Data(), status: Int32?
            for await event in session.events {
                if case .output(_, let data) = event { output.append(data) }
                if case .exited(let value, _) = event { status = value }
            }
            return (output, status)
        }
        #expect(result.0 == Data("tail".utf8))
        #expect(result.1 == 9)
    }
}
