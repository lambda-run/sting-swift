import Foundation
import StingProtocol

/// All wire capabilities enter through the same actor engine used in-process.
public struct DaemonSession: Sendable {
    public let engine: WorkspaceEngine
    public init(engine: WorkspaceEngine) { self.engine = engine }
    public func handle(_ request: WireRequest) async -> WireReply {
        do {
            guard request.version == 1 else {
                throw WorkspaceError.unsupportedProtocolVersion
            }
            guard request.command == nil || request.operation == nil else {
                throw WorkspaceError.multipleRequestOperations
            }
            var id: String?, document: EditableDocument?, binary: BinaryDocument?
            var completions: ShellCompletions?
            if let command = request.command { id = try await engine.send(command) }
            if let operation = request.operation {
                switch operation {
                case .shellInput(let id, let text):
                    try await engine.writeShellInput(resourceID: id, text: text)
                case .resizeShell(let id, let columns, let rows):
                    try await engine.resizeShell(resourceID: id, columns: columns, rows: rows)
                case .completeShell(let resourceID, let directory, let text, let cursor):
                    completions = try await engine.completeShell(
                        resourceID: resourceID, directory: directory, text: text, cursor: cursor)
                case .answerHostRequest(let id, let approved):
                    try await engine.answerHostRequest(id: id, approved: approved)
                case .grantFileAccess(let bookmark): try await engine.grantFileAccess(bookmark)
                case .discover(let id): try await engine.discover(id)
                case .openBinary(let id): binary = try await engine.openBinary(id)
                case .saveBinary(let doc, let data):
                    binary = try await engine.saveBinary(doc, data: data)
                case .openDocument(let id): document = try await engine.openDocument(id)
                case .saveDocument(let value, let text):
                    document = try await engine.saveDocument(value, text: text)
                case .configureProxy(
                    let id, let url, let model, let style, let key, let authentication):
                    try await engine.configureProxy(
                        id: id, baseURL: url, model: model, style: style, key: key,
                        authentication: authentication)
                case .configureTaskVM(let provider, let key):
                    try await engine.configureTaskVM(provider: provider, key: key)
                case .configureConnectionPool(let id, let credentials):
                    try await engine.configureConnectionPool(id: id, credentials: credentials)
                case .connectChatGPT(let session): try await engine.connectChatGPT(session: session)
                }
            }
            let snapshot = await engine.snapshot()
            let unchangedPoll =
                request.command == nil && request.operation == nil
                && request.knownRevision == snapshot.revision
            var reply = WireReply(
                id: request.id, snapshot: unchangedPoll ? nil : snapshot, resourceID: id,
                document: document, binary: binary)
            reply.completions = completions
            return reply
        } catch {
            return WireReply(
                id: request.id, error: error.localizedDescription,
                errorCode: WorkspaceError.isFileAccessDenied(error) ? .fileAccessDenied : nil)
        }
    }
}
