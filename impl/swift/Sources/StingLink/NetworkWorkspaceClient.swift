import Foundation
import StingProtocol

public struct LinkUpdate: Sendable {
    public let snapshot: WorkspaceSnapshot?
    public let host: LinkHostInfo?
    public let error: String?
    public let requiresLocalNetworkAccess: Bool
}

public actor NetworkWorkspaceClient: WorkspaceClient {
    private var pairing: LinkPairing
    private let savePairing: (@Sendable (LinkPairing) async throws -> Void)?
    private var latest: WorkspaceSnapshot?
    private var host: LinkHostInfo?
    private var failure: String?
    private var permissionDenied = false
    private var polling: Task<Void, Never>?
    private var streams: [UUID: AsyncStream<LinkUpdate>.Continuation] = [:]
    private var closed = false
    public init(
        pairing: LinkPairing, savePairing: (@Sendable (LinkPairing) async throws -> Void)? = nil
    ) {
        self.pairing = pairing
        self.savePairing = savePairing
    }
    private func call(command: WorkspaceCommand? = nil, operation: RuntimeOperation? = nil)
        async throws -> WireReply
    {
        guard !closed else { throw CancellationError() }
        let request = WireRequest(id: UUID().uuidString, command: command, operation: operation)
        let data = try WireCodec.encoder().encode(request)
        let raw = try await LinkExchange(pairing: pairing).request(data)
        let result = try WireCodec.decoder().decode(LinkReply.self, from: raw)
        guard !closed else { throw CancellationError() }
        guard result.reply.id == request.id, result.reply.version == 1 else {
            throw WorkspaceError.invalid("The Mac returned an incompatible response.")
        }
        if let endpoints = result.endpoints, !endpoints.isEmpty, endpoints != pairing.endpoints {
            let updated = try pairing.withEndpoints(endpoints)
            if let savePairing { try await savePairing(updated) }
            guard !closed else { throw CancellationError() }
            pairing = updated
        }
        if let snapshot = result.reply.snapshot {
            try snapshot.validate()
            if latest == nil || snapshot.revision >= latest!.revision { latest = snapshot }
        }
        host = result.host
        failure = nil
        permissionDenied = false
        publish()
        if let error = result.reply.error { throw WorkspaceError.invalid(error) }
        return result.reply
    }
    public func updates() -> AsyncStream<LinkUpdate> {
        guard !closed else { return AsyncStream { $0.finish() } }
        let id = UUID()
        let stream = AsyncStream<LinkUpdate>(bufferingPolicy: .bufferingNewest(1)) { continuation in
            streams[id] = continuation
            continuation.yield(
                LinkUpdate(
                    snapshot: latest, host: host, error: failure,
                    requiresLocalNetworkAccess: permissionDenied))
            continuation.onTermination = { @Sendable [weak self] _ in
                Task { await self?.remove(id) }
            }
        }
        if polling == nil {
            polling = Task { [weak self] in
                while !Task.isCancelled {
                    do { _ = try await self?.call() } catch is CancellationError { return } catch {
                        await self?.record(error)
                    }
                    do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                }
            }
        }
        return stream
    }
    public func snapshots() async -> AsyncStream<WorkspaceSnapshot> {
        let updates = updates()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                for await update in updates {
                    if let snapshot = update.snapshot { continuation.yield(snapshot) }
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }
    private func remove(_ id: UUID) { streams.removeValue(forKey: id) }
    private func record(_ error: Error) {
        failure = error.localizedDescription
        permissionDenied = (error as? LinkConnectionFailure)?.kind == .permission
        publish()
    }
    private func publish() {
        for stream in streams.values {
            stream.yield(
                LinkUpdate(
                    snapshot: latest, host: host, error: failure,
                    requiresLocalNetworkAccess: permissionDenied))
        }
    }
    public func lastError() -> String? { failure }
    public func shutdown() {
        closed = true
        polling?.cancel()
        polling = nil
        for stream in streams.values { stream.finish() }
        streams.removeAll()
    }
    public func send(_ command: WorkspaceCommand) async throws -> String? {
        try await call(command: command).resourceID
    }
    public func discover(_ id: String) async throws {
        _ = try await call(operation: .discover(id: id))
    }
    public func answerHostRequest(id: String, approved: Bool) async throws {
        _ = try await call(operation: .answerHostRequest(id: id, approved: approved))
    }
    public func openDocument(_ id: String) async throws -> EditableDocument? {
        try await call(operation: .openDocument(id: id)).document
    }
    public func saveDocument(_ document: EditableDocument, text: String) async throws
        -> EditableDocument
    {
        guard
            let document = try await call(operation: .saveDocument(document: document, text: text))
                .document
        else { throw WorkspaceError.invalid("The Mac did not return the saved document.") }
        return document
    }
    public func completeShell(resourceID: String?, directory: String, text: String, cursor: Int)
        async throws -> ShellCompletions
    {
        throw WorkspaceError.invalid("Shell completion is not available on the phone yet.")
    }
    public func configureProxy(
        id: String, baseURL: String, model: String, style: ProviderFormat, key: String,
        authentication: ModelAuthentication? = nil
    ) async throws { throw hostOnly() }
    public func connectChatGPT(session: ChatGPTSession) async throws { throw hostOnly() }
    public func grantFileAccess(_ bookmark: Data) async throws { throw hostOnly() }
    public func openBinary(_ id: String) async throws -> BinaryDocument { throw hostOnly() }
    public func saveBinary(_ document: BinaryDocument, data: Data) async throws -> BinaryDocument {
        throw hostOnly()
    }
    private func hostOnly() -> WorkspaceError {
        .invalid("Manage connections and file access on your Mac.")
    }
}

/// A narrow first release: browsing, conversations, notes, cancellation and approvals.
/// Model configuration, credentials and direct shell execution remain host-only.
public enum WorkspaceLinkAccess {
    public static func handle(
        _ request: WireRequest, client: any WorkspaceClient, host: LinkHostInfo,
        provider: @Sendable (String) -> String?
    ) async -> LinkReply {
        var reply = WireReply(id: request.id)
        do {
            guard request.version == 1, request.command == nil || request.operation == nil else {
                throw WorkspaceError.invalid("Unsupported phone request.")
            }
            if let command = request.command {
                switch command {
                case .create(let parent, let title, let content):
                    switch content {
                    case .conversation, .note, .folder: break
                    default: throw WorkspaceError.invalid("Create this resource on your Mac.")
                    }
                    reply.resourceID = try await client.send(
                        .create(parentID: parent, title: title, content: content))
                case .send(
                    let parent, let text, _, let context, _, let options, let conversationParentID):
                    guard let provider = provider(parent), host.canSend else {
                        throw WorkspaceError.invalid(
                            "Connect a model in Sting on your Mac before sending.")
                    }
                    reply.resourceID = try await client.send(
                        .send(
                            parentID: parent, text: text, providerID: provider, contextIDs: context,
                            approvalMode: .ask, options: options,
                            conversationParentID: conversationParentID))
                case .cancel, .rename:
                    reply.resourceID = try await client.send(command)
                default:
                    throw WorkspaceError.invalid(
                        "This operation is not available from the phone yet.")
                }
            }
            if let operation = request.operation {
                switch operation {
                case .discover(let id): try await client.discover(id)
                case .openDocument(let id): reply.document = try await client.openDocument(id)
                case .saveDocument(let document, let text):
                    reply.document = try await client.saveDocument(document, text: text)
                case .answerHostRequest(let id, let approved):
                    try await client.answerHostRequest(id: id, approved: approved)
                default: throw WorkspaceError.invalid("Manage this operation on your Mac.")
                }
            }
            for await snapshot in await client.snapshots() {
                reply.snapshot = snapshot
                break
            }
        } catch { reply.error = error.localizedDescription }
        return LinkReply(reply: reply, host: host)
    }
}
