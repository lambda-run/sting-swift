import Foundation
import StingProtocol
import StingProviders

/// The actor owns process/RPC state; descriptor adapters perform nonblocking I/O.
private actor StdioTransport {
    private static let responseLimit = 16 * 1024 * 1024
    private static let requestTimeout: Duration = .seconds(15)
    private static let newline: UInt8 = 10
    private var process: Process?
    private var input: AsyncPipeWriter?
    private var output: AsyncPipeReader?
    private var reader: Task<Void, Never>?
    private var pending: [String: CheckedContinuation<WireReply, Error>] = [:]
    private var generation = 0
    func start(executable: URL, arguments: [String]) throws {
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        defer {
            try? stdin.fileHandleForReading.close()
            try? stdin.fileHandleForWriting.close()
            try? stdout.fileHandleForReading.close()
            try? stdout.fileHandleForWriting.close()
        }
        let input = try AsyncPipeWriter(stdin.fileHandleForWriting)
        let output = try AsyncPipeReader(stdout.fileHandleForReading)
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.standardError
        do { try process.run() } catch {
            input.cancel()
            output.cancel()
            throw error
        }
        generation += 1
        let generation = generation
        self.process = process
        self.input = input
        self.output = output
        reader = Task { [weak self] in
            var buffer = Data()
            var scanned = 0
            let delimiter = Data([Self.newline])
            do {
                while let chunk = try await output.read() {
                    buffer.append(chunk)
                    guard buffer.count <= Self.responseLimit else {
                        throw WorkspaceError.daemonResponseTooLarge
                    }
                    // Large snapshots arrive in many pipe chunks. Search only
                    // new bytes, rather than rescanning the accumulated JSON
                    // from its beginning on every read (quadratic work).
                    while let range = buffer.range(
                        of: delimiter,
                        in: buffer.index(buffer.startIndex, offsetBy: scanned)..<buffer.endIndex)
                    {
                        let line = Data(buffer.prefix(upTo: range.lowerBound))
                        buffer.removeSubrange(..<range.upperBound)
                        scanned = 0
                        await self?.received(line, generation: generation)
                    }
                    scanned = buffer.count
                }
                await self?.failed("The daemon connection closed.", generation: generation)
            } catch { await self?.failed(error.localizedDescription, generation: generation) }
        }
    }
    func request(_ request: WireRequest) async throws -> WireReply {
        guard let input, process?.isRunning == true else {
            throw WorkspaceError.daemonNotRunning
        }
        let data = try WireCodec.encoder().encode(request) + Data([Self.newline])
        // A send can wait for an active reply to finish. Connection failure still
        // rejects every pending request; ordinary operations keep their timeout.
        let timeout: Task<Void, Never>?
        if case .send = request.command {
            timeout = nil
        } else {
            timeout = Task {
                try? await Task.sleep(for: Self.requestTimeout)
                if !Task.isCancelled { self.expire(request.id) }
            }
        }
        defer { timeout?.cancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                pending[request.id] = continuation
                // Complete a started frame even if its caller stops waiting. A
                // cancellation must never splice another request into its bytes.
                Task {
                    do { try await input.write(data) } catch {
                        self.reject(request.id, error: error)
                    }
                }
            }
        } onCancel: {
            Task { await self.reject(request.id, error: CancellationError()) }
        }
    }
    private func expire(_ id: String) {
        pending.removeValue(forKey: id)?.resume(
            throwing: WorkspaceError.daemonTimedOut)
    }
    private func reject(_ id: String, error: Error) {
        pending.removeValue(forKey: id)?.resume(throwing: error)
    }
    private func received(_ line: Data, generation: Int) {
        guard generation == self.generation else { return }
        do {
            let reply = try WireCodec.decoder().decode(WireReply.self, from: line)
            pending.removeValue(forKey: reply.id)?.resume(returning: reply)
        } catch { failed("The daemon sent an invalid response.") }
    }
    private func failed(_ message: String, generation: Int) {
        guard generation == self.generation else { return }
        failed(message)
    }
    private func failed(_ message: String) {
        generation += 1
        input?.cancel()
        input = nil
        output?.cancel()
        output = nil
        reader?.cancel()
        reader = nil
        let waiters = pending
        pending.removeAll()
        for continuation in waiters.values {
            continuation.resume(throwing: WorkspaceError.invalid(message))
        }
    }
    func stop() async {
        let child = process
        failed("The daemon was stopped.")
        // Closing stdin lets the headless engine deny pending approvals and
        // join process cleanup. Do not kill it before that work can run.
        await Task.detached {
            for _ in 0..<150 {
                guard child?.isRunning == true else { return }
                try? await Task.sleep(for: .milliseconds(20))
            }
            child?.terminate()
        }.value
        process = nil
    }
}

public actor StdioWorkspaceClient: WorkspaceClient {
    private static let pollingInterval: Duration = .milliseconds(300)
    private static let pollingRetryInterval: Duration = .seconds(1)
    private let transport = StdioTransport()
    private var polling: Task<Void, Never>?
    private var listeners: [UUID: AsyncStream<WorkspaceSnapshot>.Continuation] = [:]
    private var latest: WorkspaceSnapshot?
    private var failure: String?
    public init() {}
    public func start(executable: URL, arguments: [String]) async throws {
        try await transport.start(executable: executable, arguments: arguments)
    }
    private func call(command: WorkspaceCommand? = nil, operation: RuntimeOperation? = nil)
        async throws -> WireReply
    {
        let reply = try await transport.request(
            WireRequest(
                id: UUID().uuidString, command: command, operation: operation,
                knownRevision: command == nil && operation == nil ? latest?.revision : nil))
        if let error = reply.error {
            if reply.errorCode == .fileAccessDenied { throw WorkspaceError.fileAccessDenied(error) }
            throw WorkspaceError.invalid(error)
        }
        failure = nil
        if let snapshot = reply.snapshot {
            // Every visible engine mutation advances the revision, including
            // metrics and pending host requests. An unchanged poll must not
            // rebuild the desktop index or redraw an otherwise idle window.
            if let latest, snapshot.revision <= latest.revision { return reply }
            latest = snapshot
            for listener in listeners.values { listener.yield(snapshot) }
        }
        return reply
    }
    public func send(_ command: WorkspaceCommand) async throws -> String? {
        try await call(command: command).resourceID
    }
    public func writeShellInput(resourceID: String, text: String) async throws {
        _ = try await call(operation: .shellInput(resourceID: resourceID, text: text))
    }
    public func resizeShell(resourceID: String, columns: Int, rows: Int) async throws {
        _ = try await call(
            operation: .resizeShell(resourceID: resourceID, columns: columns, rows: rows))
    }
    public func completeShell(resourceID: String?, directory: String, text: String, cursor: Int)
        async throws -> ShellCompletions
    {
        guard
            let result = try await call(
                operation: .completeShell(
                    resourceID: resourceID, directory: directory, text: text, cursor: cursor)
            ).completions
        else {
            throw WorkspaceError.daemonCompletionsMissing
        }
        return result
    }
    public func answerHostRequest(id: String, approved: Bool) async throws {
        _ = try await call(operation: .answerHostRequest(id: id, approved: approved))
    }
    public func grantFileAccess(_ bookmark: Data) async throws {
        _ = try await call(operation: .grantFileAccess(bookmark: bookmark))
    }
    public func discover(_ id: String) async throws {
        _ = try await call(operation: .discover(id: id))
    }
    public func openBinary(_ id: String) async throws -> BinaryDocument {
        guard let value = try await call(operation: .openBinary(id: id)).binary else {
            throw WorkspaceError.daemonBinaryDocumentMissing
        }
        return value
    }
    public func saveBinary(_ document: BinaryDocument, data: Data) async throws -> BinaryDocument {
        guard
            let value = try await call(operation: .saveBinary(document: document, data: data))
                .binary
        else { throw WorkspaceError.daemonBinaryDocumentMissing }
        return value
    }
    public func openDocument(_ id: String) async throws -> EditableDocument? {
        try await call(operation: .openDocument(id: id)).document
    }
    public func saveDocument(_ document: EditableDocument, text: String) async throws
        -> EditableDocument
    {
        guard
            let result = try await call(operation: .saveDocument(document: document, text: text))
                .document
        else { throw WorkspaceError.daemonSavedDocumentMissing }
        return result
    }
    public func configureProxy(
        id: String, baseURL: String, model: String, style: ProviderFormat, key: String,
        authentication: ModelAuthentication? = nil
    ) async throws {
        _ = try await call(
            operation: .configureProxy(
                id: id, baseURL: baseURL, model: model, style: style, key: key,
                authentication: authentication))
    }
    public func configureTaskVM(provider: TaskVMProvider, key: String?) async throws {
        _ = try await call(operation: .configureTaskVM(provider: provider, key: key))
    }
    public func configureConnectionPool(id: String, credentials: [ModelConnectionCredential])
        async throws
    { _ = try await call(operation: .configureConnectionPool(id: id, credentials: credentials)) }
    public func connectChatGPT(session: ChatGPTSession) async throws {
        _ = try await call(operation: .connectChatGPT(session: session))
    }
    public func lastError() -> String? { failure }
    public func snapshots() -> AsyncStream<WorkspaceSnapshot> {
        let id = UUID()
        let stream = AsyncStream<WorkspaceSnapshot>(bufferingPolicy: .bufferingNewest(1)) {
            continuation in
            listeners[id] = continuation
            if let latest { continuation.yield(latest) }
            continuation.onTermination = { @Sendable [weak self] _ in
                Task { await self?.remove(id) }
            }
        }
        if polling == nil {
            polling = Task { [weak self] in
                while !Task.isCancelled {
                    do {
                        _ = try await self?.call()
                        try await Task.sleep(for: Self.pollingInterval)
                    } catch is CancellationError { return } catch {
                        await self?.record(error.localizedDescription)
                        do { try await Task.sleep(for: Self.pollingRetryInterval) } catch { return }
                    }
                }
            }
        }
        return stream
    }
    private func record(_ error: String) { failure = error }
    private func remove(_ id: UUID) { listeners.removeValue(forKey: id) }
    public func shutdown() async {
        polling?.cancel()
        polling = nil
        for listener in listeners.values { listener.finish() }
        listeners.removeAll()
        await transport.stop()
    }
}
