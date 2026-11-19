import Foundation

public enum NodeKind: String, Codable, CaseIterable, Sendable {
    case workspace, project, folder, machine, process, agent, conversation, message, artifact, note
}

public enum NodeStatus: String, Codable, Sendable {
    case idle, running, complete, failed, cancelled, offline
}

/// Content chooses the renderer. Every content kind can also have children.
public enum NodeContent: Codable, Equatable, Sendable {
    case workspace
    case project(path: String)
    case directory(path: String)
    case folder
    case machine(host: MachineAddress)
    case process(command: String)
    case agent(provider: String)
    case conversation
    case message(role: MessageRole, body: String)
    case artifact(path: String)
    case textFile(path: String, body: String)
    case note(body: String)

    public var kind: NodeKind {
        switch self {
        case .workspace: .workspace
        case .project: .project
        case .directory: .folder
        case .folder: .folder
        case .machine: .machine
        case .process: .process
        case .agent: .agent
        case .conversation: .conversation
        case .message: .message
        case .artifact, .textFile: .artifact
        case .note: .note
        }
    }
    public var text: String {
        switch self {
        case .machine(let host): host.rawValue
        case .process(let command): command
        case .agent(let provider): provider
        case .message(_, let body), .note(let body), .textFile(_, let body): body
        case .artifact(let path), .project(let path), .directory(let path): path
        case .workspace, .folder, .conversation: ""
        }
    }

    public var isLocalMachine: Bool {
        if case .machine(let host) = self { return host.isLocal }
        return false
    }
    public var canDiscoverChildren: Bool {
        switch self {
        case .machine, .project, .directory: true
        default: false
        }
    }
}

/// Remote file paths are interpreted by this machine, never by the desktop filesystem.
public struct RemoteFileSource: Codable, Equatable, Sendable {
    public let machineID: String
    public let host: MachineAddress
    public init(machineID: String, host: MachineAddress) {
        self.machineID = machineID
        self.host = host
    }
}

public struct Metrics: Codable, Equatable, Sendable {
    public var tokens: Int?
    public var tokensPerSecond: Double?
    public var bytes: Int64?
    public var bytesPerSecond: Double?
    public var cpuPercent: Double?
    public var memoryBytes: Int64?
    public var networkBytesPerSecond: Double?
    public var processCount: Int?
    public var portCount: Int?
    public var receiveBytesPerSecond: Double?
    public var sendBytesPerSecond: Double?
    public var cpuUserPercent: Double?
    public var cpuSystemPercent: Double?
    public var cpuFrequencyHz: Double?
    public init(
        tokens: Int? = nil, tokensPerSecond: Double? = nil, bytes: Int64? = nil,
        bytesPerSecond: Double? = nil, cpuPercent: Double? = nil, memoryBytes: Int64? = nil,
        networkBytesPerSecond: Double? = nil, processCount: Int? = nil, portCount: Int? = nil,
        receiveBytesPerSecond: Double? = nil, sendBytesPerSecond: Double? = nil,
        cpuUserPercent: Double? = nil, cpuSystemPercent: Double? = nil,
        cpuFrequencyHz: Double? = nil
    ) {
        self.tokens = tokens
        self.tokensPerSecond = tokensPerSecond
        self.bytes = bytes
        self.bytesPerSecond = bytesPerSecond
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.networkBytesPerSecond = networkBytesPerSecond
        self.processCount = processCount
        self.portCount = portCount
        self.receiveBytesPerSecond = receiveBytesPerSecond
        self.sendBytesPerSecond = sendBytesPerSecond
        self.cpuUserPercent = cpuUserPercent
        self.cpuSystemPercent = cpuSystemPercent
        self.cpuFrequencyHz = cpuFrequencyHz
    }
}

public struct ResourceCollection: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable { case ssh }
    public let source: Source
    public let ownerID: String
    public init(source: Source, ownerID: String) {
        self.source = source
        self.ownerID = ownerID
    }
}

/// Ownership stays in parentID; execution location survives moves and history reopening.
public struct ProcessExecution: Codable, Equatable, Sendable {
    public var targetID: String?
    public var directory: String
    public var sessionID: String?
    public var isSession: Bool
    public var originID: String?
    public init(
        targetID: String?, directory: String, sessionID: String? = nil, isSession: Bool = false,
        originID: String? = nil
    ) {
        self.targetID = targetID
        self.directory = directory
        self.sessionID = sessionID
        self.isSession = isSession
        self.originID = originID
    }
}

public struct ResourceNode: Identifiable, Codable, Equatable, Sendable {
    /// Message rows describe their contents. The saved title may identify a provider.
    public var displayTitle: String {
        guard actionCall == nil, case .message(let role, let body) = content,
            role == .user || role == .assistant
        else { return title }
        let text =
            body.contains(where: { !$0.isWhitespace })
            ? body
            : (modelTurns?.last(where: {
                $0.role == role && $0.content.contains(where: { !$0.isWhitespace })
            })?.content ?? "")
        let prefix = String(text.prefix(2049))
        let preview = prefix.prefix(2048).split(whereSeparator: { $0.isWhitespace }).joined(
            separator: " ")
        if !preview.isEmpty { return preview + (prefix.count > 2048 ? "…" : "") }
        if status == .running { return "Writing reply…" }
        if status == .failed { return "Reply failed" }
        if status == .cancelled { return "Reply stopped" }
        return role == .user ? "Empty message" : "Empty reply"
    }
    public var isChatMessage: Bool {
        guard actionCall == nil, case .message(let role, _) = content else { return false }
        return role == .user || role == .assistant
    }
    public var id: String
    public var parentID: String?
    public var title: String
    public var content: NodeContent
    public var status: NodeStatus
    public var metrics: Metrics
    public var output: String
    public var createdAt: Date
    public var updatedAt: Date
    public var isDemo: Bool
    public var contextIDs: [String]?
    public var collection: ResourceCollection?
    public var role: ResourceRole?
    public var isHidden: Bool?
    public var modelTurns: [ModelTurn]?
    public var modelFailure: ModelRequestFailure?
    public var modelProviderID: String?
    public var modelID: String?
    public var connectionUsage: [ConnectionUsage]?
    public var execution: ProcessExecution?
    public var remoteFileSource: RemoteFileSource?
    public var textPreviewTruncated: Bool?
    public var computedColumns: [ComputedColumn]?
    public var actionCall: ActionCall?
    public var actionResult: ActionResult?
    public var actionRisk: ActionRiskDecision?
    public var communications: [AgentCommunication]?
    public var task: AgentTask?
    public var chatPin: ChatPin?
    public var participant: MessageParticipant?
    public var meetingSource: MeetingSource?
    public var terminalSize: TerminalSize?
    public init(
        id: String = UUID().uuidString, parentID: String? = nil, title: String,
        content: NodeContent, status: NodeStatus = .idle, metrics: Metrics = Metrics(),
        output: String = "", isDemo: Bool = false
    ) {
        self.id = id
        self.parentID = parentID
        self.title = title
        self.content = content
        self.status = status
        self.metrics = metrics
        self.output = output
        self.isDemo = isDemo
        self.createdAt = Date()
        self.updatedAt = Date()
        self.contextIDs = nil
        self.collection = nil
    }
}

public struct WorkspaceSnapshot: Codable, Sendable {
    public var version: Int = 1
    public var revision: Int = 0
    public var nodes: [ResourceNode]
    public var hostRequests: [HostRequest]?
    public var messageQueue: [QueuedMessage]?
    /// Explicitly removed SSH aliases stay hidden during automatic discovery.
    public var hiddenSSHHosts: [String]?
    public init(nodes: [ResourceNode] = []) { self.nodes = nodes }
    public func node(_ id: String?) -> ResourceNode? { nodes.first { $0.id == id } }
    public var localMachine: ResourceNode? { nodes.first { $0.content.isLocalMachine } }
    public var primaryWorkspace: ResourceNode? {
        if let localMachine,
            let workspace = ancestors(of: localMachine.id).last(where: { $0.content == .workspace })
        {
            return workspace
        }
        return nodes.first { $0.content == .workspace }
    }
    public func children(of id: String?) -> [ResourceNode] { nodes.filter { $0.parentID == id } }
    public func descendants(of id: String) -> Set<String> {
        var result = Set<String>()
        var pending = [id]
        while let next = pending.popLast() {
            for child in children(of: next) where result.insert(child.id).inserted {
                pending.append(child.id)
            }
        }
        return result
    }
    public func ancestors(of id: String) -> [ResourceNode] {
        var result: [ResourceNode] = []
        var current = node(id)
        var seen = Set<String>()
        while let parent = node(current?.parentID), seen.insert(parent.id).inserted {
            result.insert(parent, at: 0)
            current = parent
        }
        return result
    }
    public func aggregate(_ id: String) -> Metrics {
        guard let item = node(id) else { return Metrics() }
        let children = children(of: id).map { aggregate($0.id) }
        func sum<T: AdditiveArithmetic>(_ values: [T?]) -> T? {
            let present = values.compactMap { $0 }
            return present.isEmpty ? nil : present.reduce(.zero, +)
        }
        return Metrics(
            tokens: sum([item.metrics.tokens] + children.map(\.tokens)),
            tokensPerSecond: sum([item.metrics.tokensPerSecond] + children.map(\.tokensPerSecond)),
            bytes: sum([item.metrics.bytes] + children.map(\.bytes)),
            bytesPerSecond: sum([item.metrics.bytesPerSecond] + children.map(\.bytesPerSecond)),
            cpuPercent: item.metrics.cpuPercent ?? sum(children.map(\.cpuPercent)),
            memoryBytes: item.metrics.memoryBytes ?? sum(children.map(\.memoryBytes)),
            networkBytesPerSecond: item.metrics.networkBytesPerSecond
                ?? sum(children.map(\.networkBytesPerSecond)),
            processCount: item.metrics.processCount ?? sum(children.map(\.processCount)),
            portCount: item.metrics.portCount ?? sum(children.map(\.portCount)),
            receiveBytesPerSecond: item.metrics.receiveBytesPerSecond
                ?? sum(children.map(\.receiveBytesPerSecond)),
            sendBytesPerSecond: item.metrics.sendBytesPerSecond
                ?? sum(children.map(\.sendBytesPerSecond)),
            cpuUserPercent: item.metrics.cpuUserPercent ?? sum(children.map(\.cpuUserPercent)),
            cpuSystemPercent: item.metrics.cpuSystemPercent
                ?? sum(children.map(\.cpuSystemPercent)),
            cpuFrequencyHz: item.metrics.cpuFrequencyHz)
    }
    public func validate() throws {
        guard version == 1 else {
            throw WorkspaceError.invalid("Unsupported workspace version \(version)")
        }
        var positions: [String: Int] = [:]
        for (index, node) in nodes.enumerated() {
            guard positions.updateValue(index, forKey: node.id) == nil else {
                throw WorkspaceError.invalid("Duplicate resource ID")
            }
        }
        for node in nodes {
            if let participant = node.participant {
                guard node.isChatMessage, (0..<8).contains(participant.id),
                      !participant.name.isEmpty, participant.name.count <= 80,
                      participant.start.isFinite, participant.end.isFinite,
                      participant.start >= 0, participant.end > participant.start else {
                    throw WorkspaceError.invalid("Invalid message participant")
                }
            }
            if let parent = node.parentID, positions[parent] == nil {
                throw WorkspaceError.invalid("Missing parent: \(parent)")
            }
        }
        var colors = Array(repeating: UInt8(0), count: nodes.count)
        for start in nodes.indices where colors[start] == 0 {
            var path: [Int] = [], current: Int? = start
            while let index = current {
                if colors[index] == 2 { break }
                guard colors[index] != 1 else {
                    throw WorkspaceError.invalid("A resource cannot contain itself")
                }
                colors[index] = 1
                path.append(index)
                current = nodes[index].parentID.flatMap { positions[$0] }
            }
            for index in path { colors[index] = 2 }
        }
    }
}

public enum WorkspaceError: Error, LocalizedError, Sendable {
    case invalid(String)
    case fileAccessDenied(String)
    public var errorDescription: String? {
        switch self {
        case .invalid(let message), .fileAccessDenied(let message): message
        }
    }
    public static func isFileAccessDenied(_ error: any Error) -> Bool {
        func denied(_ error: any Error, depth: Int) -> Bool {
            guard depth < 8 else { return false }
            if case .fileAccessDenied = error as? WorkspaceError { return true }
            let value = error as NSError
            if value.domain == NSCocoaErrorDomain
                && [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(value.code)
            {
                return true
            }
            if value.domain == NSPOSIXErrorDomain
                && [Int(POSIXErrorCode.EACCES.rawValue), Int(POSIXErrorCode.EPERM.rawValue)]
                    .contains(value.code)
            {
                return true
            }
            if let underlying = value.userInfo[NSUnderlyingErrorKey] as? any Error {
                return denied(underlying, depth: depth + 1)
            }
            return false
        }
        return denied(error, depth: 0)
    }
}

/// The same enum crosses the native client, headless runtime, and future Go boundary.
public enum WorkspaceCommand: Codable, Sendable {
    case linkFolder(sourceID: String, workspaceID: String)
    case startTask(
        parentID: String, objective: String, providerID: String, contextIDs: [String] = [],
        approvalMode: ApprovalMode = .ask)
    case spawnAgent(AgentSpawn)
    case create(parentID: String?, title: String, content: NodeContent)
    case ensureResource(parentID: String, role: ResourceRole)
    case syncMeeting(root: ResourceNode, children: [ResourceNode])
    case rename(id: String, title: String)
    case setChatPin(id: String, pinned: Bool, automatic: Bool = false)
    case move(id: String, parentID: String?)
    case moveMany(ids: [String], parentID: String?)
    case remove(id: String)
    case deleteMessage(id: String)
    case removeMany(ids: [String])
    case undo
    case connect(id: String)
    case restoreSSH
    case run(
        parentID: String?, command: String, directory: String, executionTargetID: String? = nil)
    case terminal(parentID: String?, directory: String, executionTargetID: String? = nil)
    case shell(
        parentID: String?, command: String?, directory: String, executionTargetID: String? = nil)
    case cancel(id: String)
    case queueMessage(QueuedMessage)
    case routeQueuedMessage(id: String, action: MessageQueueAction)
    case cancelQueuedMessage(id: String)
    case send(
        parentID: String, text: String, providerID: String? = nil, contextIDs: [String]? = nil,
        approvalMode: ApprovalMode? = nil, options: InferenceOptions? = nil,
        conversationParentID: String? = nil)
}

public struct WireRequest: Codable, Sendable {
    public var knownRevision: Int?
    public var version: Int
    public var id: String
    public var command: WorkspaceCommand?
    public var operation: RuntimeOperation?
    public init(
        version: Int = 1, id: String, command: WorkspaceCommand? = nil,
        operation: RuntimeOperation? = nil, knownRevision: Int? = nil
    ) {
        self.knownRevision = knownRevision
        self.version = version
        self.id = id
        self.command = command
        self.operation = operation
    }
}
public struct WireReply: Codable, Sendable {
    public var version: Int = 1
    public var id: String
    public var snapshot: WorkspaceSnapshot?
    public var error: String?
    public var errorCode: WireErrorCode?
    public var resourceID: String?
    public var document: EditableDocument?
    public var binary: BinaryDocument?
    public var completions: ShellCompletions?
    public init(
        id: String, snapshot: WorkspaceSnapshot? = nil, error: String? = nil,
        errorCode: WireErrorCode? = nil, resourceID: String? = nil,
        document: EditableDocument? = nil, binary: BinaryDocument? = nil
    ) {
        self.id = id
        self.snapshot = snapshot
        self.error = error
        self.errorCode = errorCode
        self.resourceID = resourceID
        self.document = document
        self.binary = binary
    }
}

public enum RuntimeOperation: Codable, Sendable {
    case shellInput(resourceID: String, text: String)
    case resizeShell(resourceID: String, columns: Int, rows: Int)
    case completeShell(resourceID: String?, directory: String, text: String, cursor: Int)
    case grantFileAccess(bookmark: Data)
    case discover(id: String)
    case openBinary(id: String)
    case saveBinary(document: BinaryDocument, data: Data)
    case openDocument(id: String)
    case saveDocument(document: EditableDocument, text: String)
    case configureProxy(
        id: String, baseURL: String, model: String, style: ProviderFormat, key: String,
        authentication: ModelAuthentication? = nil)
    case configureConnectionPool(id: String, credentials: [ModelConnectionCredential])
    case connectChatGPT(session: ChatGPTSession)
    case answerHostRequest(id: String, approved: Bool)
}

public enum WireCodec {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Frontends depend on this capability, never on the implementation language.
public protocol WorkspaceClient: Sendable {
    func writeShellInput(resourceID: String, text: String) async throws
    func resizeShell(resourceID: String, columns: Int, rows: Int) async throws
    func completeShell(resourceID: String?, directory: String, text: String, cursor: Int)
        async throws -> ShellCompletions
    func send(_ command: WorkspaceCommand) async throws -> String?
    func snapshots() async -> AsyncStream<WorkspaceSnapshot>
    func shutdown() async
    func lastError() async -> String?
    func configureProxy(
        id: String, baseURL: String, model: String, style: ProviderFormat, key: String,
        authentication: ModelAuthentication?) async throws
    func discover(_ id: String) async throws
    func grantFileAccess(_ bookmark: Data) async throws
    func openBinary(_ id: String) async throws -> BinaryDocument
    func saveBinary(_ document: BinaryDocument, data: Data) async throws -> BinaryDocument
    func openDocument(_ id: String) async throws -> EditableDocument?
    func saveDocument(_ document: EditableDocument, text: String) async throws -> EditableDocument
    func configureConnectionPool(id: String, credentials: [ModelConnectionCredential]) async throws
    func connectChatGPT(session: ChatGPTSession) async throws
    func answerHostRequest(id: String, approved: Bool) async throws
}

public extension WorkspaceClient {
    func writeShellInput(resourceID: String, text: String) async throws {
        throw WorkspaceError.invalid("This client does not support terminal input.")
    }
    func configureConnectionPool(id: String, credentials: [ModelConnectionCredential]) async throws
    {
        throw WorkspaceError.invalid("This client does not support account pools.")
    }
    func resizeShell(resourceID: String, columns: Int, rows: Int) async throws {
        throw WorkspaceError.invalid("This client does not support terminal resizing.")
    }
    func configureProxy(
        id: String, baseURL: String, model: String, style: ProviderFormat, key: String
    ) async throws {
        try await configureProxy(
            id: id, baseURL: baseURL, model: model, style: style, key: key, authentication: nil)
    }
}
