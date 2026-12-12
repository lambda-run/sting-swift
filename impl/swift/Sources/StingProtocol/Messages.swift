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

    public var filePath: String? {
        switch self {
        case .artifact(let path), .textFile(let path, _): path
        default: nil
        }
    }

    public var diskPath: String? {
        switch self {
        case .directory(let path), .project(let path): path
        default: filePath
        }
    }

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
    public var exitCode: Int32?
    public init(
        targetID: String?, directory: String, sessionID: String? = nil, isSession: Bool = false,
        originID: String? = nil, exitCode: Int32? = nil
    ) {
        self.targetID = targetID
        self.directory = directory
        self.sessionID = sessionID
        self.isSession = isSession
        self.originID = originID
        self.exitCode = exitCode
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
    /// Rebuild inference history through this branch point using compacted excerpts.
    public var isCompactionReceipt: Bool?
    public var modelTurns: [ModelTurn]?
    public var modelFailure: ModelRequestFailure?
    public var localModelPrompts: [LocalModelPrompt]?
    public var agentRoundPrompts: [AgentRoundPrompt]?
    /// Thinking indexed by the position of its assistant turn in modelTurns.
    public var modelRoundThinking: [Int: ModelThinkingSummary]?
    public var thinkingSummary: ModelThinkingSummary?
    public var modelProviderID: String?
    public var modelID: String?
    /// Elapsed time from queue acceptance (or direct start) to reply completion.
    public var modelReplySeconds: Double?
    public var firstOutputAt: Date?
    public var agentJoin: AgentJoinInterval?
    public var connectionUsage: [ConnectionUsage]?
    public var execution: ProcessExecution?
    public var operationDuration: Double?
    public var remoteFileSource: RemoteFileSource?
    /// True when file discovery examined the bytes and could not decode text.
    public var binaryPreviewConfirmed: Bool?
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
    public var changeHistory: [WorkspaceChange]?
    public var recoveryNotice: String?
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
        guard nodes.contains(where: { $0.parentID == id }) else { return item.metrics }
        return WorkspaceIndex(self).aggregate(id)
    }
    public func validate() throws {
        guard version == 1 else {
            throw WorkspaceError.unsupportedWorkspaceVersion(version)
        }
        var positions: [String: Int] = [:]
        for (index, node) in nodes.enumerated() {
            guard positions.updateValue(index, forKey: node.id) == nil else {
                throw WorkspaceError.duplicateResourceID
            }
        }
        for node in nodes {
            if let participant = node.participant {
                guard node.isChatMessage, (0..<8).contains(participant.id),
                      !participant.name.isEmpty, participant.name.count <= 80,
                      participant.start.isFinite, participant.end.isFinite,
                      participant.start >= 0, participant.end > participant.start else {
                    throw WorkspaceError.invalidMessageParticipant
                }
            }
            if let parent = node.parentID, positions[parent] == nil {
                throw WorkspaceError.missingParentResource(parent)
            }
        }
        var colors = Array(repeating: UInt8(0), count: nodes.count)
        for start in nodes.indices where colors[start] == 0 {
            var path: [Int] = [], current: Int? = start
            while let index = current {
                if colors[index] == 2 { break }
                guard colors[index] != 1 else {
                    throw WorkspaceError.resourceContainsItself
                }
                colors[index] = 1
                path.append(index)
                current = nodes[index].parentID.flatMap { positions[$0] }
            }
            for index in path { colors[index] = 2 }
        }
    }
}

/// The same enum crosses the native client, headless runtime, and future Go boundary.
public enum WorkspaceCommand: Codable, Sendable {
    case linkFolder(sourceID: String, workspaceID: String)
    case startTask(
        parentID: String, objective: String, providerID: String, contextIDs: [String] = [],
        approvalMode: ApprovalMode = .ask, isolation: TaskVMProvider? = nil)
    case taskChat(QueuedMessage)
    case spawnAgent(AgentSpawn)
    case create(parentID: String?, title: String, content: NodeContent)
    case ensureResource(parentID: String, role: ResourceRole)
    case syncMeeting(root: ResourceNode, children: [ResourceNode])
    case rename(id: String, title: String)
    case setChatPin(id: String, pinned: Bool, automatic: Bool = false)
    case move(id: String, parentID: String?)
    case moveMany(ids: [String], parentID: String?)
    case transferFiles(LocalFileDrop)
    case remove(id: String)
    case deleteMessage(id: String)
    case removeMany(ids: [String])
    case undo
    case undoResource(id: String)
    case undoChange(id: UUID)
    case redo
    case redoChange(id: UUID)
    case redoResource(id: String)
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
    case configureTaskVM(provider: TaskVMProvider, key: String?)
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
    func configureTaskVM(provider: TaskVMProvider, key: String?) async throws
    func configureConnectionPool(id: String, credentials: [ModelConnectionCredential]) async throws
    func connectChatGPT(session: ChatGPTSession) async throws
    func answerHostRequest(id: String, approved: Bool) async throws
}

public extension WorkspaceClient {
    func configureTaskVM(provider: TaskVMProvider, key: String?) async throws {
        throw WorkspaceError.unsupportedVMCredentials
    }

    func writeShellInput(resourceID: String, text: String) async throws {
        throw WorkspaceError.unsupportedTerminalInput
    }
    func configureConnectionPool(id: String, credentials: [ModelConnectionCredential]) async throws
    {
        throw WorkspaceError.unsupportedAccountPools
    }
    func resizeShell(resourceID: String, columns: Int, rows: Int) async throws {
        throw WorkspaceError.unsupportedTerminalResize
    }
    func configureProxy(
        id: String, baseURL: String, model: String, style: ProviderFormat, key: String
    ) async throws {
        try await configureProxy(
            id: id, baseURL: baseURL, model: model, style: style, key: key, authentication: nil)
    }
}
