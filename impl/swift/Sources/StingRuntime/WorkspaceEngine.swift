import Foundation
import StingProtocol
import StingProviders

public actor WorkspaceEngine: WorkspaceClient {
    var state: WorkspaceSnapshot
    private let file: URL?
    private let persistence: WorkspacePersistence?
    private let fileIO: FileIO
    private let mutationGate = MutationGate()
    private var persistenceRevision = -1
    private let provider: any CommandProvider
    private let sshDiscovery: SSHDiscovery
    private let remoteFiles: SSHFilesProvider
    private let shellConfiguration: ShellConfiguration
    private let projectsHome: URL
    private let browsing: LocalBrowsingConfiguration
    private let fileAccess = FileAccessGrants()
    private var listeners: [UUID: AsyncStream<WorkspaceSnapshot>.Continuation] = [:]
    var operations: [String: Task<Void, Never>] = [:]
    var messageQueueTasks: [String: Task<Void, Never>] = [:]
    var messageQueueGenerations: [String: UUID] = [:]
    var messageQueueWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    var messageUpdates: [String: [String]] = [:]
    private var outputData: [String: Data] = [:]
    private var started: [String: Date] = [:]
    private var shells: [String: BashSession] = [:]
    private var cleanupTasks: [UUID: Task<Void, Never>] = [:]
    private var remoteReads:
        [UUID: (machineID: String, cancel: @Sendable () -> Void, wait: @Sendable () async -> Void)] =
            [:]
    private struct ColumnWatchKey: Hashable {
        let resourceID: String
        let columnID: String
    }
    private var columnWatches: [ColumnWatchKey: Task<Void, Never>] = [:]
    private var columnWatchGenerations: [ColumnWatchKey: UUID] = [:]
    private static let maximumColumnWatches = 32
    private static let pausedCollectorMessage =
        "Collector paused after restart. Reapply this column to resume."
    private var models: [String: any ModelProvider] = [:]
    func modelsAvailable(_ id: String) -> Bool { models[id] != nil }
    func defaultDecisionModel() -> (any ModelProvider)? { models[ConnectionRole.decision.routingID] }
    var riskClassifiers: [String: any ActionRiskClassifying] = [:]
    private struct PendingHost {
        let request: HostRequest
        let continuation: CheckedContinuation<Bool, Never>
        let timeout: Task<Void, Never>
    }
    private var hostRequests: [String: PendingHost] = [:]
    private var monitoring: Task<Void, Never>?
    var directoryWatches: [String: DirectoryWatch] = [:]
    public private(set) var persistenceError: String?
    private var undoHistory: [WorkspaceUndo] = []
    private var restoringUndo = false
    private var shuttingDown = false
    private static let outputLimit = 256 * 1024

    public init(
        file: URL? = nil, provider: any CommandProvider = LocalProcessProvider(),
        sshDiscovery: SSHDiscovery = SSHDiscovery(),
        projectsHome: URL = FileManager.default.homeDirectoryForCurrentUser,
        shellConfiguration: ShellConfiguration = .cleanBash,
        remoteFiles: SSHFilesProvider = SSHFilesProvider(),
        browsing: LocalBrowsingConfiguration? = nil,
        fileIO: FileIO = FileIO(label: "sting.workspace.files")
    ) throws {
        self.file = file
        self.provider = provider
        self.fileIO = fileIO
        self.persistence = file.map { WorkspacePersistence(file: $0, io: fileIO) }
        self.sshDiscovery = sshDiscovery
        self.projectsHome = projectsHome
        self.shellConfiguration = shellConfiguration
        self.remoteFiles = remoteFiles
        if let file {
            try PrivateStorage.prepareDirectory(file.deletingLastPathComponent())
            for suffix in ["before-example-cleanup.json", "before-group-cleanup.json"] {
                try PrivateStorage.protectIfPresent(file.appendingPathExtension(suffix))
            }
        }
        let loadedBrowsing =
            try browsing
            ?? LocalBrowsingConfiguration.load(
                from: file?.deletingLastPathComponent().appendingPathComponent(
                    LocalBrowsingConfiguration.filename))
        let migrateAutomaticShortcuts = loadedBrowsing.usesLegacyAutomaticDiscovery
        let browsing = migrateAutomaticShortcuts ? LocalBrowsingConfiguration() : loadedBrowsing
        self.browsing = browsing
        if let file, let saved = try PrivateStorage.readIfPresent(file) {
            state = try WireCodec.decoder().decode(WorkspaceSnapshot.self, from: saved)
            try state.validate()
            for i in state.messageQueue?.indices ?? 0..<0 {
                if state.messageQueue?[i].status.isTerminal == false {
                    state.messageQueue?[i].status = .cancelled
                    state.messageQueue?[i].detail = "Stopped when Sting restarted; submit again to resume."
                }
            }
            if state.primaryWorkspace == nil,
                let local = state.nodes.firstIndex(where: {
                    $0.content.isLocalMachine && $0.parentID == nil
                })
            {
                let workspace = ResourceNode(title: "My workspace", content: .workspace)
                state.nodes[local].parentID = workspace.id
                state.nodes.insert(workspace, at: 0)
            }
            let examples = Set(
                state.nodes.filter {
                    $0.isDemo
                        || ($0.id == "welcome"
                            && $0.content.text.contains(
                                "The example workspace is static sample data"))
                }.map(\.id))
            if !examples.isEmpty {
                let original = state
                for i in state.nodes.indices where !examples.contains(state.nodes[i].id) {
                    if let parent = state.nodes[i].parentID, examples.contains(parent) {
                        state.nodes[i].parentID =
                            original.ancestors(of: state.nodes[i].id).last(where: {
                                !examples.contains($0.id)
                            })?.id ?? original.primaryWorkspace?.id
                    }
                    state.nodes[i].contextIDs = state.nodes[i].contextIDs?.filter {
                        !examples.contains($0)
                    }
                }
                state.nodes.removeAll { examples.contains($0.id) }
                let backup = file.appendingPathExtension("before-example-cleanup.json")
                if try PrivateStorage.readIfPresent(backup) == nil {
                    try PrivateStorage.write(saved, to: backup)
                }
                try PrivateStorage.write(WireCodec.encoder().encode(state), to: file)
            }
            if LegacyWorkspaceMigration.removeDefaultGroups(from: &state) {
                try state.validate()
                let backup = file.appendingPathExtension("before-group-cleanup.json")
                if try PrivateStorage.readIfPresent(backup) == nil {
                    try PrivateStorage.write(
                        PrivateStorage.readIfPresent(file) ?? saved, to: backup)
                }
                try PrivateStorage.write(WireCodec.encoder().encode(state), to: file)
            }
            for i in state.nodes.indices where state.nodes[i].status == .running {
                state.nodes[i].status = .cancelled
                state.nodes[i].metrics.bytesPerSecond = nil
                state.nodes[i].metrics.tokensPerSecond = nil
                state.nodes[i].output += "\n[Interrupted when the previous session ended]"
            }
        } else {
            let workspace = ResourceNode(title: "My workspace", content: .workspace)
            let machine = LocalMachineDiscovery().machine(parentID: workspace.id)
            state = WorkspaceSnapshot(nodes: [workspace, machine])
            if let file {
                try PrivateStorage.write(WireCodec.encoder().encode(state), to: file)
            }
        }
        for node in state.nodes where node.status == .cancelled {
            Self.sealInterruptedActions(id: node.id, state: &state)
        }
        ResourceRole.migrateLegacy(in: &state)
        ChatAttachmentOwnership.repair(&state)
        if migrateAutomaticShortcuts {
            LegacyWorkspaceMigration.relocateAutomaticShortcuts(
                in: &state, home: projectsHome, configuration: loadedBrowsing)
            try state.validate()
            if let file {
                let migratedData = try WireCodec.encoder().encode(state)
                let backup = file.appendingPathExtension("before-shortcut-migration.json")
                if try PrivateStorage.readIfPresent(backup) == nil {
                    let previousData = try PrivateStorage.readIfPresent(file)
                    try PrivateStorage.write(previousData ?? migratedData, to: backup)
                }
                try PrivateStorage.write(migratedData, to: file)
                try PrivateStorage.write(
                    WireCodec.encoder().encode(browsing),
                    to: file.deletingLastPathComponent().appendingPathComponent(LocalBrowsingConfiguration.filename))
            }
        }
        StartupTrace.mark("daemon-state-decoded")
        Self.restoreFilesystemRoots(in: &state, home: projectsHome, configuration: browsing)
        for index in state.nodes.indices {
            guard let columns = state.nodes[index].computedColumns else { continue }
            state.nodes[index].computedColumns = columns.map { column in
                var copy = column
                if case .collector = copy.source { copy.error = Self.pausedCollectorMessage }
                return copy
            }
        }
        if let file {
            StartupTrace.mark("daemon-exports-start")
            do {
                try ConversationFolders(
                    directory: file.deletingLastPathComponent().appendingPathComponent(
                        "conversations")
                ).write(state)
            } catch { persistenceError = error.localizedDescription }
            StartupTrace.mark("daemon-exports-ready")
        }
    }

    /// A machine lists its filesystem; saved workspace items are siblings of the machine.
    private static func restoreFilesystemRoots(
        in snapshot: inout WorkspaceSnapshot, home: URL, configuration: LocalBrowsingConfiguration
    ) {
        guard let machine = snapshot.localMachine else { return }
        guard let workspaceID = machine.parentID ?? snapshot.primaryWorkspace?.id else { return }
        for index in snapshot.nodes.indices where snapshot.nodes[index].parentID == machine.id {
            let node = snapshot.nodes[index]
            let path: String?
            switch node.content {
            case .directory(let value), .project(let value), .artifact(let value), .textFile(let value, _): path = value
            default: path = nil
            }
            let actualRootEntry = path.map {
                URL(fileURLWithPath: $0).deletingLastPathComponent().path == "/"
                    && node.id == DiscoveryIdentity.localChild(parentID: machine.id, path: $0)
            } ?? false
            if !actualRootEntry { snapshot.nodes[index].parentID = workspaceID }
        }
        for root in LocalFilesProvider.roots(
            home: home, parentID: workspaceID, configuration: configuration)
        {
            guard let index = snapshot.nodes.firstIndex(where: { $0.id == root.id }) else {
                snapshot.nodes.append(root)
                continue
            }
            snapshot.nodes[index].parentID = workspaceID
            snapshot.nodes[index].content = root.content
            snapshot.nodes[index].remoteFileSource = nil
            if root.content == .directory(path: FilesystemConvention.root) {
                snapshot.nodes[index].title = root.title
            }
        }
    }

    private func requireMovableRoot(_ node: ResourceNode) throws {
        guard let machine = state.localMachine else { return }
        let roots = LocalFilesProvider.roots(
            home: projectsHome, parentID: machine.id, configuration: browsing)
        guard !roots.contains(where: { $0.id == node.id }) else {
            throw WorkspaceError.invalid(
                "Filesystem roots belong to their machine and cannot be moved. Add a directory shortcut instead."
            )
        }
    }

    public func grantFileAccess(_ bookmark: Data) async throws {
        try await fileAccess.grant(bookmark)
    }
    public func snapshot() -> WorkspaceSnapshot {
        var copy = state
        copy.hostRequests = hostRequests.values.map(\.request).sorted { $0.id < $1.id }
        return copy
    }
    /// Read-only lifecycle diagnostic: terminal runs must release their transient state.
    func hasRetainedOperationState(_ id: String) -> Bool {
        operations[id] != nil || started[id] != nil || outputData[id] != nil
    }
    public func answerHostRequest(id: String, approved: Bool) throws {
        guard let pending = hostRequests.removeValue(forKey: id) else { return }
        pending.timeout.cancel()
        pending.continuation.resume(returning: approved)
        publishTransient()
    }
    private func requestHost(_ request: HostRequest) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, state.node(request.operationID)?.status == .running else {
                    continuation.resume(returning: false)
                    return
                }
                let timeout = Task { [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(120))
                        try await self?.answerHostRequest(id: request.id, approved: false)
                    } catch {}
                }
                hostRequests[request.id] = PendingHost(
                    request: request, continuation: continuation, timeout: timeout)
                publishTransient()
            }
        } onCancel: {
            Task { try? await self.answerHostRequest(id: request.id, approved: false) }
        }
    }
    private func cancelHostRequests(operationID: String) {
        for pending in Array(hostRequests.values) where pending.request.operationID == operationID {
            try? answerHostRequest(id: pending.request.id, approved: false)
        }
    }
    public func startMonitoring() {
        guard monitoring == nil else { return }
        restoreDirectoryWatches()
        let metrics = HostMetrics()
        monitoring = Task { [weak self] in
            while !Task.isCancelled {
                let sample = await metrics.sample()
                await self?.applyMachineMetrics(sample)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
    private func applyMachineMetrics(_ metrics: Metrics) {
        guard let i = state.nodes.firstIndex(where: { $0.content.isLocalMachine }) else { return }
        state.nodes[i].metrics = metrics
        state.nodes[i].updatedAt = Date()
        publishTransient()
    }
    public func completeShell(resourceID: String?, directory: String, text: String, cursor: Int)
        async throws -> ShellCompletions
    {
        guard let query = ShellCompletion(text: text, cursor: cursor) else {
            throw WorkspaceError.invalid("Invalid completion request.")
        }
        let location = try CommandLocation.validated(
            resourceID: resourceID, index: WorkspaceIndex(state), localFallback: directory)
        let owned = resourceID.map { SessionIdentity.shells(for: $0, snapshot: state) } ?? []
        let direct = state.node(resourceID).flatMap { node in
            node.execution?.isSession == true ? node.id : node.execution?.sessionID
        }
        let existing =
            direct.flatMap { shells[$0] }
            ?? owned.last(where: {
                $0.execution?.targetID == location.targetID && shells[$0.id] != nil
            }).flatMap { shells[$0.id] }
        if let existing { return try await existing.complete(query) }
        guard await validDirectory(location.directory, remote: location.isRemote) else {
            throw WorkspaceError.invalid("Choose an existing working directory.")
        }
        let session = BashSession(configuration: shellConfiguration)
        try await session.start(host: location.host, directory: location.directory)
        do {
            let result = try await session.complete(query)
            await session.close()
            return result
        } catch {
            await session.close()
            throw error
        }
    }
    public func configureModel(id: String, provider: any ModelProvider) { models[id] = provider }
    public func connectChatGPT(session: ChatGPTSession) throws {
        models[BuiltinProvider.chatGPTPlan.rawValue] = try ChatGPTSessionProvider(session: session)
        riskClassifiers[BuiltinProvider.chatGPTPlan.rawValue] = ModelActionRiskClassifier(
            model: try ChatGPTSessionProvider(
                session: ChatGPTSession(
                    accessToken: session.accessToken, model: "gpt-6-luna",
                    expiresAt: session.expiresAt)))
    }
    public func lastError() -> String? { persistenceError }
    func readResourceImage(_ node: ResourceNode) async throws -> ModelImage? {
        let path: String
        switch node.content {
        case .artifact(let value), .textFile(let value, _): path = value
        default: return nil
        }
        guard ImageRead.extensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased())
        else { return nil }
        guard node.remoteFileSource == nil else {
            throw WorkspaceError.invalid("Image inspection currently requires a local image file.")
        }
        let image = try await fileIO.run { try ImageRead.read(path: path) }
        try requireUnchanged(node)
        return image
    }
    /// Reading a remote preview is independent of the local editor capability.
    /// Always fetch from its recorded host; a matching local path is unrelated.
    func readResourceText(_ node: ResourceNode) async throws -> (text: String, truncated: Bool) {
        if node.remoteFileSource != nil {
            switch node.content {
            case .artifact, .textFile:
                let files = remoteFiles
                let preview = try await remoteRead(on: node.remoteFileSource!.machineID) {
                    try await files.preview(node)
                }
                try requireUnchanged(node)
                guard let (text, _) = TextEncoding.decode(preview.data) else {
                    throw WorkspaceError.invalid(
                        "This remote file is binary. Open a shell on its machine to inspect it.")
                }
                return (text, preview.truncated)
            default: return (node.content.text, false)
            }
        }
        return (try await openDocument(node.id)?.originalText ?? node.content.text, false)
    }
    public func openDocument(_ id: String) async throws -> EditableDocument? {
        guard let node = state.node(id) else {
            throw WorkspaceError.invalid("Item no longer exists")
        }
        if case .note(let text) = node.content {
            return EditableDocument(resourceID: id, originalText: text, path: nil)
        }
        if case .message(_, let text) = node.content, node.actionCall == nil, node.status != .running {
            return EditableDocument(resourceID: id, originalText: text, path: nil)
        }
        guard let path = try editablePath(node) else { return nil }
        let document = try await fileIO.run { try FileDocuments.text(id: id, path: path) }
        try requireUnchanged(node)
        return document
    }
    public func openBinary(_ id: String) async throws -> BinaryDocument {
        let node = state.nodes[try requireNode(id)]
        guard let path = try editablePath(node) else {
            throw WorkspaceError.invalid("Select a file for hex view.")
        }
        let document = try await fileIO.run { try FileDocuments.binary(id: id, path: path) }
        try requireUnchanged(node)
        return document
    }
    public func saveBinary(_ document: BinaryDocument, data: Data) async throws -> BinaryDocument {
        try await mutate { try await self.saveBinaryLocked(document, data: data) }
    }
    private func saveBinaryLocked(_ document: BinaryDocument, data: Data) async throws
        -> BinaryDocument
    {
        let node = state.nodes[try requireNode(document.resourceID)]
        guard try editablePath(node) == document.path else {
            throw WorkspaceError.invalid("This resource is no longer the same file.")
        }
        let saved = try await fileIO.run { try FileDocuments.save(document, data: data) }
        try requireUnchanged(node)
        let index = try requireNode(document.resourceID)
        state.nodes[index].content = .artifact(path: document.path)
        if !restoringUndo { recordUndo(.binary(document, data)) }
        await publish(barrier: true)
        return saved
    }
    public func saveDocument(_ document: EditableDocument, text: String) async throws
        -> EditableDocument
    {
        try await mutate { try await self.saveDocumentLocked(document, text: text) }
    }
    private func saveDocumentLocked(_ document: EditableDocument, text: String) async throws
        -> EditableDocument
    {
        let node = state.nodes[try requireNode(document.resourceID)]
        if let path = document.path {
            guard try editablePath(node) == path else {
                throw WorkspaceError.invalid("This resource is no longer the same file.")
            }
            _ = try await fileIO.run { try FileDocuments.save(document, text: text, path: path) }
            try requireUnchanged(node)
        } else {
            guard node.content.text == document.originalText,
                node.content.kind == .note || (node.content.kind == .message && node.actionCall == nil && node.status != .running)
            else {
                throw WorkspaceError.invalid("The content changed while you were editing")
            }
        }
        let index = try requireNode(document.resourceID)
        if case .message(let role, _) = node.content, document.path == nil {
            state.nodes[index].content = .message(role: role, body: text)
            if role == .user { state.nodes[index].title = String(text.prefix(65)) }
            // Raw provider continuations may embed the old text. Keep tool records,
            // but use the edited text for subsequent conversation history.
            if let turns = node.modelTurns {
                let last = turns.lastIndex { $0.role == role }
                state.nodes[index].modelTurns = turns.enumerated().map { i, turn in
                    ModelTurn(role: turn.role,
                        content: turn.role == role ? (i == last ? text : "") : turn.content,
                        toolCalls: turn.toolCalls, toolResults: turn.toolResults)
                }
            }
            if !restoringUndo { recordUndo(.messageEdited(node, text)) }
        } else {
            state.nodes[index].content =
                document.path.map { .textFile(path: $0, body: text) } ?? .note(body: text)
            if !restoringUndo { recordUndo(.document(document, text)) }
        }
        state.nodes[index].textPreviewTruncated = nil
        state.nodes[index].updatedAt = Date()
        await publish(barrier: true)
        return EditableDocument(
            resourceID: document.resourceID, originalText: text, path: document.path,
            encoding: document.encoding)
    }
    private func editablePath(_ node: ResourceNode) throws -> String? {
        switch node.content {
        case .textFile(let path, _), .artifact(let path):
            guard node.remoteFileSource == nil else {
                throw WorkspaceError.invalid(
                    "Remote file editing and hex view are not implemented yet.")
            }
            return path
        default: return nil
        }
    }
    private func requireUnchanged(_ original: ResourceNode) throws {
        guard let current = state.node(original.id), current.content == original.content,
            current.remoteFileSource == original.remoteFileSource
        else {
            throw WorkspaceError.invalid("The resource changed while loading. Please reopen it.")
        }
    }
    public func discover(_ id: String) async throws {
        guard !shuttingDown else { throw CancellationError() }
        guard let resource = state.node(id) else {
            throw WorkspaceError.invalid("Resource not found")
        }
        if let collection = resource.collection, collection.source == .ssh {
            try await discover(collection.ownerID)
            return
        }
        watchDirectory(resource)
        var found: [ResourceNode] = []
        let filePath: String?
        switch resource.content {
        case .artifact(let path), .textFile(let path, _): filePath = path
        default: filePath = nil
        }
        // A path on an SSH host must never fall through to local FileManager calls.
        if let filePath, resource.remoteFileSource != nil {
            let files = remoteFiles
            let preview = try await remoteRead(on: resource.remoteFileSource!.machineID) {
                try await files.preview(resource)
            }
            try await mutate {
                guard let i = state.nodes.firstIndex(where: { $0.id == id }),
                    state.nodes[i].content == resource.content,
                    state.nodes[i].remoteFileSource == resource.remoteFileSource
                else { return }
                if let (body, _) = TextEncoding.decode(preview.data) {
                    state.nodes[i].content = .textFile(path: filePath, body: body)
                    state.nodes[i].textPreviewTruncated = preview.truncated ? true : nil
                    state.nodes[i].output =
                        preview.truncated ? "Remote file preview truncated." : ""
                } else {
                    state.nodes[i].content = .artifact(path: filePath)
                    state.nodes[i].textPreviewTruncated = nil
                    state.nodes[i].output =
                        "Remote binary file. Open a shell on this machine to inspect it."
                }
                await publish()
            }
            return
        }
        if let filePath {
            let preview = try await fileIO.run { try FileDocuments.preview(filePath) }
            try await mutate {
                guard state.node(id)?.content == resource.content,
                    let i = state.nodes.firstIndex(where: { $0.id == id })
                else { return }
                state.nodes[i].content =
                    preview.text.map { .textFile(path: filePath, body: $0) }
                    ?? .artifact(path: filePath)
                state.nodes[i].textPreviewTruncated =
                    preview.text != nil && preview.truncated ? true : nil
                await publish()
            }
            return
        }
        if resource.remoteFileSource != nil
            || (resource.content.kind == .machine && !resource.content.isLocalMachine)
        {
            let files = remoteFiles
            found = try await remoteRead(on: resource.remoteFileSource?.machineID ?? resource.id) {
                try await files.children(of: resource)
            }
        } else if resource.content.isLocalMachine {
            var root = resource
            root.content = .directory(path: "/")
            found = try await LocalFilesProvider().children(of: root)
            let hidden = Set(state.hiddenSSHHosts ?? [])
            let hosts = try await sshDiscovery.children(of: resource).filter {
                guard case .machine(let host) = $0.content else { return true }
                return !hidden.contains(host.rawValue)
            }
            guard state.node(id) != nil else { return }
            let existingHosts = state.children(of: id).filter {
                DiscoveryIdentity.isSSH($0.id) && $0.content.kind == .machine
            }
            if !hosts.isEmpty || !existingHosts.isEmpty {
                let role = ResourceCollection(source: .ssh, ownerID: id)
                var group =
                    state.nodes.first(where: { $0.collection == role })
                    ?? ResourceNode(parentID: resource.parentID, title: "SSH", content: .folder)
                group.collection = role
                group.parentID = resource.parentID
                found.append(group)
                for var host in hosts {
                    host.parentID = group.id
                    found.append(host)
                }
            }
        } else {
            found = try await LocalFilesProvider().children(of: resource)
        }
        let discovered = found
        try await mutate {
            // Validate after I/O, immediately before applying the prepared listing.
            guard state.node(id)?.content == resource.content else { return }
            let previousNodes = state.nodes
            if resource.content.isLocalMachine {
                Self.restoreFilesystemRoots(in: &state, home: projectsHome, configuration: browsing)
                if let group = discovered.first(where: { $0.collection?.source == .ssh }) {
                    // Upgrade old direct hosts without changing their identities/history.
                    for index in state.nodes.indices
                    where (state.nodes[index].parentID == id || state.nodes[index].parentID == resource.parentID)
                        && DiscoveryIdentity.isSSH(state.nodes[index].id)
                        && state.nodes[index].content.kind == .machine
                    {
                        state.nodes[index].parentID = group.id
                    }
                }
            }
            switch resource.content {
            case .directory, .project: reconcileDirectory(resource, found: discovered)
            case .machine where resource.content.isLocalMachine:
                reconcileDirectory(resource, found: discovered)
            default: break
            }
            for node in discovered
            where state.node(node.id) == nil
                && (node.parentID == nil || state.node(node.parentID) != nil)
            {
                if case .machine(let host) = node.content,
                    (state.hiddenSSHHosts ?? []).contains(host.rawValue)
                {
                    continue
                }
                state.nodes.append(node)
            }
            // Unchanged listings need no snapshot or disk write. In particular,
            // watching the state-file directory must not feed its own saves back
            // into another save indefinitely.
            if state.nodes != previousNodes { await publish() }
        }
    }
    /// Refresh the provider's entries while retaining user-created conversations under them.
    func reconcileDirectory(_ resource: ResourceNode, found: [ResourceNode]) {
        func isFileEntry(_ node: ResourceNode) -> Bool {
            if resource.remoteFileSource != nil { return node.remoteFileSource != nil }
            return DiscoveryIdentity.isFilesystem(node.id) || DiscoveryIdentity.isFile(node.id)
        }
        let incoming = Set(found.map(\.id))
        let entries = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let index = WorkspaceIndex(state)
        var pending = index.children(of: resource.id).filter {
            isFileEntry($0) && !incoming.contains($0.id)
        }
        func isDirectory(_ node: ResourceNode) -> Bool {
            switch node.content {
            case .directory, .project: true
            default: false
            }
        }
        for position in state.nodes.indices {
            let previous = state.nodes[position]
            guard previous.parentID == resource.id, isFileEntry(previous),
                let entry = entries[previous.id]
            else { continue }
            if isDirectory(previous) != isDirectory(entry) {
                state.nodes[position].content = entry.content
                state.nodes[position].output = ""
                state.nodes[position].updatedAt = Date()
                if isDirectory(previous) {
                    pending.append(contentsOf: index.children(of: entry.id).filter(isFileEntry))
                }
            }
            state.nodes[position].isHidden = entry.isHidden
            state.nodes[position].remoteFileSource = entry.remoteFileSource
        }
        var removed = Set<String>(), visited = Set<String>()
        while let node = pending.popLast() {
            guard visited.insert(node.id).inserted else { continue }
            if isFileEntry(node) { removed.insert(node.id) }
            pending.append(contentsOf: index.children(of: node.id))
        }
        guard !removed.isEmpty else { return }
        for index in state.nodes.indices where !removed.contains(state.nodes[index].id) {
            if let parent = state.nodes[index].parentID, removed.contains(parent) {
                state.nodes[index].parentID = resource.id
            }
            state.nodes[index].contextIDs = state.nodes[index].contextIDs?.filter {
                !removed.contains($0)
            }
        }
        cancelColumnWatches(for: removed)
        state.nodes.removeAll { removed.contains($0.id) }
    }
    public func configureConnectionPool(id: String, credentials: [ModelConnectionCredential])
        async throws
    {
        // A deliberately selected typed decision service never falls through to
        // a slow chat-generation endpoint when its request fails.
        let credentials = id == ConnectionRole.decision.routingID
            && credentials.first?.model == GeminiDecisionClient.modelID
            ? credentials.filter { $0.model == GeminiDecisionClient.modelID } : credentials
        let providers: [any ModelProvider] = try credentials.map { credential in
            let endpoint = ProxyEndpoint(
                baseURL: credential.baseURL, model: credential.model, style: credential.style,
                apiKey: credential.key, authentication: credential.authentication)
            _ = try endpoint.url("models")
            if id == ConnectionRole.decision.routingID,
                credential.model == GeminiDecisionClient.modelID
            {
                return try GeminiQueueDecisionModel(endpoint: endpoint)
            }
            return ProxyModelProvider(endpoint: endpoint)
        }
        if let credential = credentials.first {
            configureDecisionService(
                id: id,
                endpoint: ProxyEndpoint(
                    baseURL: credential.baseURL, model: credential.model, style: credential.style,
                    apiKey: credential.key, authentication: credential.authentication))
        } else {
            riskClassifiers[id] = nil
        }
        if let pool = models[id] as? RoundRobinModelProvider {
            await pool.update(providers, accountIDs: credentials.map(\.accountID), routing: credentials.first?.routing ?? .roundRobin)
        } else {
            models[id] = RoundRobinModelProvider(
                providers, accountIDs: credentials.map(\.accountID), routing: credentials.first?.routing ?? .roundRobin)
        }
    }
    public func configureProxy(
        id: String, baseURL: String, model: String, style: ProviderFormat, key: String,
        authentication: ModelAuthentication? = nil
    ) throws {
        let endpoint = ProxyEndpoint(
            baseURL: baseURL, model: model, style: style, apiKey: key,
            authentication: authentication ?? .apiKey)
        _ = try endpoint.url("models")
        configureModel(id: id, provider: ProxyModelProvider(endpoint: endpoint))
        configureDecisionService(id: id, endpoint: endpoint)
    }
    public func snapshots() -> AsyncStream<WorkspaceSnapshot> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            listeners[id] = continuation
            continuation.yield(snapshot())
            continuation.onTermination = { @Sendable _ in Task { await self.unsubscribe(id) } }
        }
    }
    private func unsubscribe(_ id: UUID) { listeners.removeValue(forKey: id) }

    @discardableResult
    public func send(_ command: WorkspaceCommand) async throws -> String? {
        guard case .send(let parent, let text, let provider?, let context, let approval, let options, let conversation) = command else {
            return try await mutate { try await self.apply(command) }
        }
        let request = QueuedMessage(parentID: parent, text: text, providerID: provider,
            contextIDs: context ?? [], approvalMode: approval, options: options,
            conversationParentID: conversation, action: .wait)
        _ = try await mutate { try await self.enqueueMessage(request) }
        return try await withTaskCancellationHandler {
            try await self.awaitQueuedMessageResult(request.id)
        } onCancel: {
            Task { try? await self.send(.cancelQueuedMessage(id: request.id)) }
        }
    }
    func createConversation(
        parentID: String?, title: String, location: CommandLocation, workspaceID: String
    ) async throws -> String? {
        try await mutate {
            if let parentID { _ = try self.scopedResource(parentID, workspace: workspaceID) }
            if let target = location.targetID {
                _ = try self.scopedResource(target, workspace: workspaceID)
            }
            return try await self.apply(
                .create(parentID: parentID, title: title, content: .conversation),
                conversationLocation: location)
        }
    }
    func mutate<Value: Sendable>(_ operation: () async throws -> Value) async throws -> Value {
        await mutationGate.acquire()
        do {
            try Task.checkCancellation()
            guard !shuttingDown else { throw CancellationError() }
            let value = try await operation()
            await mutationGate.release()
            return value
        } catch {
            await mutationGate.release()
            throw error
        }
    }
    func apply(
        _ command: WorkspaceCommand, trafficSender: AgentEndpoint? = nil,
        trafficOrigin: String? = nil, trafficRoot: String? = nil,
        conversationLocation: CommandLocation? = nil
    ) async throws -> String? {
        var result: String?
        var inverse: WorkspaceUndo?
        switch command {
        case .queueMessage(let message): return try await enqueueMessage(message)
        case .routeQueuedMessage(let id, let action):
            try await routeQueuedMessage(id: id, action: action)
            return nil
        case .cancelQueuedMessage(let id):
            try await cancelQueuedMessage(id: id)
            return nil
        case .startTask(let parent, let objective, let provider, let contextIDs, let approval):
            _ = try requireNode(parent)
            try requireTitle(objective)
            guard objective.utf8.count <= 32_768, models[provider] != nil else {
                throw WorkspaceError.invalid(
                    "Connect a model and enter a task of at most 32768 bytes.")
            }
            guard models[provider]?.supportsTools == true else {
                throw WorkspaceError.invalid(
                    "Choose a model connection with tool calling to run a task team.")
            }
            for id in contextIDs { _ = try requireNode(id) }
            let taskParent =
                AgentTask.owner(of: parent, index: WorkspaceIndex(state)) == nil
                ? parent : AgentTraffic.workspace(for: parent, index: WorkspaceIndex(state))
            var root = ResourceNode(
                parentID: taskParent,
                title: String(objective.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)),
                content: .conversation, status: .running)
            let team = AgentTask.Role.allCases.map { role in
                ResourceNode(
                    parentID: root.id, title: role.title, content: .agent(provider: provider))
            }
            root.task = AgentTask(
                objective: objective,
                agents: Dictionary(
                    uniqueKeysWithValues: zip(team, AgentTask.Role.allCases).map { ($0.0.id, $0.1) }
                ), contextIDs: contextIDs)
            let added = Set([root.id] + team.map(\.id))
            state.nodes.append(root)
            state.nodes.append(contentsOf: team)
            do {
                _ = try await apply(
                    .send(
                        parentID: team[0].id, text: objective, providerID: provider,
                        contextIDs: contextIDs, approvalMode: approval))
            } catch {
                state.nodes.removeAll { added.contains($0.id) }
                throw error
            }
            result = root.id
        case .spawnAgent(let request):
            let parent = state.nodes[try requireNode(request.parentID)]
            guard AgentSpawn.acceptsParent(parent),
                AgentTask.owner(of: parent.id, index: WorkspaceIndex(state)) == nil
            else {
                throw WorkspaceError.invalid("Choose a project, folder, or workspace for this agent.")
            }
            let name = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let objective = request.objective?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            try requireTitle(name)
            guard name.count <= AgentSpawn.nameLimit,
                objective.utf8.count <= AgentSpawn.objectiveByteLimit,
                !request.providerID.isEmpty, request.providerID != BuiltinProvider.unconfigured.rawValue
            else { throw WorkspaceError.invalid("Check the agent name, objective, and model connection.") }
            let id = request.id.uuidString
            let content = NodeContent.agent(provider: request.providerID)
            if let existing = state.node(id) {
                guard existing.parentID == parent.id, existing.title == name, existing.content == content
                else { throw WorkspaceError.invalid("This agent request is already in use.") }
                return id
            }
            state.nodes.append(ResourceNode(id: id, parentID: parent.id, title: name, content: content))
            if !objective.isEmpty {
                do {
                    _ = try await enqueueMessage(
                        QueuedMessage(
                            id: id + "-first-run", parentID: id, text: objective,
                            providerID: request.providerID, contextIDs: [parent.id],
                            approvalMode: request.approvalMode, options: request.options, action: .wait))
                } catch {
                    state.nodes.removeAll { $0.id == id }
                    throw error
                }
            }
            result = id
            inverse = .created(id)
        case .ensureResource(let parent, let role):
            let owner = state.nodes[try requireNode(parent)]
            switch role {
            case .workspaceAssistant:
                guard owner.content == .workspace else {
                    throw WorkspaceError.invalid(
                        "The workspace assistant must belong to a workspace.")
                }
            case .chatMedia:
                guard SessionIdentity.root(for: parent, snapshot: state) == parent else {
                    throw WorkspaceError.invalid("Chat media must belong to a chat.")
                }
            }
            if let existing = role.resource(in: state, parentID: parent) {
                result = existing.id
            } else {
                var node = ResourceNode(
                    parentID: parent, title: role.initialTitle, content: role.content)
                node.role = role
                state.nodes.append(node)
                result = node.id
                inverse = .created(node.id)
            }
        case .linkFolder(let sourceID, let workspaceID):
            let reference = try WorkspaceFolderReference(
                sourceID: sourceID, workspaceID: workspaceID, snapshot: state)
            if let existing = reference.existingID {
                result = existing
            } else {
                let node = ResourceNode(id: DiscoveryIdentity.folderReference(),
                    parentID: workspaceID, title: reference.title,
                    content: .project(path: reference.path))
                state.nodes.append(node)
                result = node.id
                inverse = .created(node.id)
            }
        case .create(let parent, let title, let content):
            try requireParent(parent)
            try requireTitle(title)
            var node = ResourceNode(
                parentID: parent, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                content: content)
            if WorkspaceFolderReference.path(of: node) != nil {
                node.id = DiscoveryIdentity.folderReference()
            }
            if content == .conversation, let parent {
                let location =
                    try conversationLocation
                    ?? CommandLocation.validated(
                        resourceID: parent, index: WorkspaceIndex(state),
                        localFallback: FileManager.default.homeDirectoryForCurrentUser.path)
                if let target = location.targetID {
                    let current = try CommandLocation.validated(
                        resourceID: target, index: WorkspaceIndex(state),
                        localFallback: FileManager.default.homeDirectoryForCurrentUser.path)
                    guard current.targetID == target, current.host == location.host else {
                        throw WorkspaceError.invalid(
                            "The conversation's execution machine changed. Select it again.")
                    }
                    node.execution = ProcessExecution(
                        targetID: location.targetID, directory: location.directory)
                }
            }
            state.nodes.append(node)
            result = node.id
            inverse = .created(node.id)
        case .syncMeeting(var root, let children):
            try requireTitle(root.title)
            guard root.content == .conversation, let source = root.meetingSource,
                root.id == "meeting:" + source.id, children.count <= 20_001,
                children.allSatisfy({ $0.content.text.utf8.count <= 262_144 }),
                children.allSatisfy({ child in
                    child.meetingSource == source && child.id.hasPrefix(root.id + ":")
                        && (child.content.kind == .message || child.content.kind == .artifact
                            || child.id == root.id + ":status" && child.content.kind == .note)
                        && (child.parentID == root.id
                            || children.contains { $0.id == child.parentID })
                }), Set(children.map(\.id)).count == children.count
            else {
                throw WorkspaceError.invalid("Invalid meeting conversation.")
            }
            if let existing = state.node(root.id) {
                guard existing.meetingSource?.id == source.id else {
                    throw WorkspaceError.invalid(
                        "Meeting resource conflicts with an existing item.")
                }
                root.parentID = existing.parentID
                root.createdAt = existing.createdAt
            } else {
                try requireParent(root.parentID)
            }
            let replaced = Set([root.id] + children.map(\.id))
            guard
                state.nodes.allSatisfy({
                    !replaced.contains($0.id) || $0.meetingSource?.id == source.id
                })
            else {
                throw WorkspaceError.invalid("Meeting update conflicts with a chat message.")
            }
            var next = state
            let replacementIDs = Set([root.id] + children.map(\.id))
            let anchored = Set(
                next.nodes.compactMap { node -> String? in
                    guard node.meetingSource == nil else { return nil }
                    return node.parentID
                })
            next.nodes.removeAll {
                $0.meetingSource?.id == source.id
                    && (replacementIDs.contains($0.id)
                        || (!anchored.contains($0.id) && $0.chatPin?.isPinned != true))
            }
            next.nodes.append(root)
            next.nodes.append(contentsOf: children)
            // User-added replies remain attached to the meeting. Generated
            // turns have stable IDs, so rename/reanalysis preserves their pins.
            let old = Dictionary(uniqueKeysWithValues: state.nodes.map { ($0.id, $0) })
            for index in next.nodes.indices where next.nodes[index].meetingSource?.id == source.id {
                if let previous = old[next.nodes[index].id] {
                    next.nodes[index].chatPin = previous.chatPin
                }
            }
            // Reject removal of a generated node that now owns user content.
            try next.validate()
            state = next
            result = root.id
        case .rename(let id, let title):
            try requireTitle(title)
            let index = try requireNode(id)
            inverse = .renamed(id, state.nodes[index].title)
            state.nodes[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            state.nodes[index].updatedAt = Date()
        case .setChatPin(let id, let pinned, let automatic):
            let index = try requireNode(id)
            guard ChatPin.supports(state.nodes[index]) else {
                throw WorkspaceError.invalid("Pin a chat message, note, or command output.")
            }
            let old = state.nodes[index].chatPin
            if automatic, old?.source == .user || old?.source == .dismissed {
                throw WorkspaceError.invalid("This output's pin is controlled by the user.")
            }
            if automatic, pinned {
                let conversation = ChatPin.conversation(for: id, in: state)
                let previous = state.nodes.indices.filter {
                    state.nodes[$0].chatPin?.source == .assistant
                        && ChatPin.conversation(for: state.nodes[$0].id, in: state) == conversation
                }
                for item in previous { state.nodes[item].chatPin = nil }
            }
            state.nodes[index].chatPin =
                pinned
                ? ChatPin(automatic ? .assistant : .user) : (automatic ? nil : ChatPin(.dismissed))
            state.nodes[index].updatedAt = Date()
            result = id
        case .move(let id, let parent):
            let index = try requireNode(id)
            try requireParent(parent)
            try requireMovableRoot(state.nodes[index])
            guard parent != id, !state.descendants(of: id).contains(parent ?? "") else {
                throw WorkspaceError.invalid("An item cannot be moved inside itself")
            }
            inverse = .moved(id, state.nodes[index].parentID)
            state.nodes[index].parentID = parent
            state.nodes[index].updatedAt = Date()
        case .moveMany(let ids, let parent):
            try requireParent(parent)
            let selection = Set(ids)
            let index = WorkspaceIndex(state)
            for id in selection { _ = try requireNode(id) }
            let roots = state.nodes.filter {
                selection.contains($0.id)
                    && !index.ancestors(of: $0.id).contains(where: { selection.contains($0.id) })
            }
            guard !roots.isEmpty else { throw WorkspaceError.invalid("Select items to move.") }
            for root in roots {
                try requireMovableRoot(root)
                guard parent != root.id,
                    !index.ancestors(of: parent ?? "").contains(where: { $0.id == root.id })
                else { throw WorkspaceError.invalid("An item cannot be moved inside itself") }
            }
            inverse = .movedMany(roots.map { ($0.id, $0.parentID) })
            for root in roots { state.nodes[try requireNode(root.id)].parentID = parent }
        case .remove(let id):
            return try await apply(.removeMany(ids: [id]))
        case .deleteMessage(let id):
            let position = try requireNode(id), node = state.nodes[position]
            let descendants = state.descendants(of: id)
            guard node.content.kind == .message, node.actionCall == nil,
                node.status != .running,
                !state.nodes.contains(where: { descendants.contains($0.id) && $0.status == .running })
            else { throw WorkspaceError.invalid("Stop the active reply before deleting this message.") }
            let children = state.children(of: id).map(\.id)
            for i in state.nodes.indices where state.nodes[i].parentID == id {
                state.nodes[i].parentID = node.parentID
            }
            state.nodes.remove(at: position)
            inverse = .messageDeleted(node, position, children)
            result = node.parentID
        case .removeMany(let selection):
            let requested = try RemovalSelection(ids: selection, snapshot: state)
            let files = try await fileIO.run {
                try LocalTrash.moveAll(requested.filePaths.map { URL(fileURLWithPath: $0) })
            }
            // Streamed output may advance during I/O. Capture the latest nodes
            // for undo, including any completed action children, before removal.
            let plan = try RemovalSelection(ids: selection, snapshot: state)
            let ids = plan.removedIDs
            let machines = plan.nodes.filter {
                $0.content.kind == .machine && !$0.content.isLocalMachine
            }
            stopRemoteWork(on: Set(machines.map(\.id)))
            let aliases = Set(
                machines.compactMap { node -> String? in
                    if case .machine(let host) = node.content { return host.rawValue }
                    return nil
                })
            let hiddenBefore = Set(state.hiddenSSHHosts ?? [])
            if !aliases.isEmpty {
                state.hiddenSSHHosts = Array(hiddenBefore.union(aliases)).sorted()
            }
            cancelColumnWatches(for: ids)
            let removed = plan.nodes.map { item in
                var copy = state.node(item.id) ?? item
                if copy.status == .running {
                    copy.status = .cancelled
                    copy.metrics.bytesPerSecond = nil
                    copy.metrics.tokensPerSecond = nil
                }
                return copy
            }
            let affectedShells = Set(
                plan.nodes.filter { $0.status == .running }.compactMap { $0.execution?.sessionID })
            for id in affectedShells.union(ids.filter { shells[$0] != nil }) { stopShell(id) }
            for id in ids {
                cancelOperation(id)
                cancelHostRequests(operationID: id)
                outputData[id] = nil
                started[id] = nil
            }
            let positions = Dictionary(
                uniqueKeysWithValues: state.nodes.enumerated().compactMap {
                    ids.contains($0.element.id) ? ($0.element.id, $0.offset) : nil
                })
            state.nodes.removeAll { ids.contains($0.id) }
            inverse = .removed(
                removed, files, positions: positions,
                hiddenSSHHosts: aliases.subtracting(hiddenBefore))
        case .undo:
            guard let last = undoHistory.last else {
                throw WorkspaceError.invalid("Nothing to undo.")
            }
            switch last {
            case .created(let id):
                let ids = state.descendants(of: id).union([id])
                cancelColumnWatches(for: ids)
                for id in ids where shells[id] != nil { stopShell(id) }
                for id in ids {
                    cancelOperation(id)
                    cancelHostRequests(operationID: id)
                    outputData[id] = nil
                    started[id] = nil
                }
                state.nodes.removeAll { ids.contains($0.id) }
            case .renamed(let id, let title):
                state.nodes[try requireNode(id)].title = title
                result = id
            case .moved(let id, let parent):
                try requireParent(parent)
                state.nodes[try requireNode(id)].parentID = parent
                result = id
            case .movedMany(let parents):
                for (id, parent) in parents {
                    _ = try requireNode(id)
                    try requireParent(parent)
                }
                for (id, parent) in parents { state.nodes[try requireNode(id)].parentID = parent }
                result = parents.first?.0
            case .removed(let nodes, let files, let positions, let hiddenHosts):
                guard !nodes.contains(where: { state.node($0.id) != nil }) else {
                    throw WorkspaceError.invalid(
                        "Cannot undo: a resource with this ID already exists.")
                }
                let ids = Set(nodes.map(\.id))
                for parent in nodes.compactMap(\.parentID) where !ids.contains(parent) {
                    try requireParent(parent)
                }
                try await fileIO.run { try LocalTrash.restore(files) }
                for node in nodes.sorted(by: {
                    (positions[$0.id] ?? Int.max) < (positions[$1.id] ?? Int.max)
                }) {
                    state.nodes.insert(
                        node, at: min(state.nodes.count, positions[node.id] ?? state.nodes.count))
                }
                let hidden = Set(state.hiddenSSHHosts ?? []).subtracting(hiddenHosts)
                state.hiddenSSHHosts = hidden.isEmpty ? nil : Array(hidden).sorted()
                result = nodes.first?.id
            case .binary(let document, let savedData):
                let current = try await openBinary(document.resourceID)
                guard current.bytes == savedData else {
                    throw WorkspaceError.invalid("The binary file changed outside Sting.")
                }
                restoringUndo = true
                defer { restoringUndo = false }
                _ = try await saveBinaryLocked(current, data: document.bytes)
                result = document.resourceID
            case .document(let document, let savedText):
                restoringUndo = true
                defer { restoringUndo = false }
                _ = try await saveDocumentLocked(
                    EditableDocument(
                        resourceID: document.resourceID, originalText: savedText,
                        path: document.path, encoding: document.encoding),
                    text: document.originalText)
                result = document.resourceID
            case .messageEdited(let original, let savedText):
                let i = try requireNode(original.id)
                guard state.nodes[i].content.text == savedText, state.nodes[i].status != .running
                else { throw WorkspaceError.invalid("The message changed after that edit.") }
                state.nodes[i].content = original.content
                state.nodes[i].title = original.title
                state.nodes[i].modelTurns = original.modelTurns
                state.nodes[i].updatedAt = Date()
                result = original.id
            case .messageDeleted(let node, let position, let children):
                guard state.node(node.id) == nil, node.parentID == nil || state.node(node.parentID) != nil
                else { throw WorkspaceError.invalid("The conversation changed after that deletion.") }
                state.nodes.insert(node, at: min(position, state.nodes.count))
                for i in state.nodes.indices where children.contains(state.nodes[i].id)
                    && state.nodes[i].parentID == node.parentID {
                    state.nodes[i].parentID = node.id
                }
                result = node.id
            }
            undoHistory.removeLast()
        case .connect(let id):
            guard case .machine(let host) = state.nodes[try requireNode(id)].content, !host.isLocal
            else { throw WorkspaceError.invalid("Select an SSH machine first.") }
            return try await apply(
                .run(
                    parentID: id, command: "printf 'Connected to '; hostname; uname -s",
                    directory: "."))
        case .restoreSSH:
            state.hiddenSSHHosts = nil
        case .run(let parent, let command, let directory, let targetID):
            try requireParent(parent)
            try requireTitle(command)
            let remote = try executionMachine(parent: parent, targetID: targetID)
            let isRemote = remote.map { !$0.content.isLocalMachine } ?? false
            guard await validDirectory(directory, remote: isRemote) else {
                throw WorkspaceError.invalid("Choose an existing working directory")
            }
            var node = ResourceNode(
                parentID: parent, title: String(command.prefix(80)),
                content: .process(command: command), status: .running)
            node.execution = ProcessExecution(targetID: remote?.id, directory: directory)
            state.nodes.append(node)
            result = node.id
            started[node.id] = Date()
            let machine = remote
            let provider: any CommandProvider
            if let machine, case .machine(let alias) = machine.content, !alias.isLocal {
                provider = SSHCommandProvider(alias: alias.rawValue)
            } else {
                provider = self.provider
            }
            let operationID = node.id
            operations[operationID] = Task { [weak self] in
                do {
                    for try await event in provider.execute(command: command, directory: directory)
                    {
                        try Task.checkCancellation()
                        await self?.receive(event, id: operationID)
                    }
                    await provider.waitForCancellation()
                } catch {
                    await provider.waitForCancellation()
                    await self?.finish(id: operationID, error: error)
                }
            }
        case .terminal(let parent, let directory, let targetID):
            return try await runInShell(
                parent: parent, command: nil, directory: directory, targetID: targetID,
                forceNew: true)
        case .shell(let parent, let command, let directory, let targetID):
            return try await runInShell(
                parent: parent, command: command, directory: directory, targetID: targetID)
        case .cancel(let id):
            if state.node(id)?.task != nil {
                let affected = state.descendants(of: id)
                for child in affected {
                    cancelOperation(child)
                    cancelHostRequests(operationID: child)
                    Self.sealInterruptedActions(id: child, state: &state)
                    if shells[child] != nil { stopShell(child) }
                }
                for i in state.nodes.indices
                where affected.contains(state.nodes[i].id) && state.nodes[i].status == .running {
                    state.nodes[i].status = .cancelled
                    state.nodes[i].updatedAt = Date()
                    state.nodes[i].metrics.bytesPerSecond = nil
                    state.nodes[i].metrics.tokensPerSecond = nil
                }
                if let i = state.nodes.firstIndex(where: { $0.id == id }) {
                    state.nodes[i].status = .cancelled
                }
                await publish()
                return id
            }
            if let node = state.node(id), node.content.kind == .machine,
                !node.content.isLocalMachine
            {
                stopRemoteWork(on: [id])
                await publish(barrier: true)
                return id
            }
            if let sessionID = state.node(id)?.execution?.sessionID, shells[sessionID] != nil {
                stopShell(sessionID)
                await publish()
                return id
            }
            if shells[id] != nil {
                stopShell(id)
                await publish()
                return id
            }
            let index = try requireNode(id)
            cancelOperation(id)
            cancelHostRequests(operationID: id)
            Self.sealInterruptedActions(id: id, state: &state)
            for i in state.nodes.indices
            where state.nodes[i].parentID == id && state.nodes[i].actionCall != nil
                && state.nodes[i].status == .running
            { state.nodes[i].status = .cancelled }
            if state.nodes[index].status == .running {
                state.nodes[index].status = .cancelled
                state.nodes[index].metrics.bytesPerSecond = nil
                state.nodes[index].metrics.tokensPerSecond = nil
                state.nodes[index].updatedAt = Date()
            }
            outputData[id] = nil
            started[id] = nil
        case .send(
            let parent, let text, let providerID, let contextIDs, let approvalMode, let options,
            let conversationParentID):
            _ = try requireNode(parent)
            try requireTitle(text)
            if let conversationParentID {
                let workspace =
                    (state.ancestors(of: parent) + [state.node(parent)].compactMap { $0 }).last(
                        where: { $0.content == .workspace })?.id ?? parent
                _ = try scopedResource(conversationParentID, workspace: workspace)
            }
            if let task = state.node(parent)?.task, let coordinator = task.coordinatorID,
                let node = state.node(coordinator), case .agent(let provider) = node.content
            {
                return try await apply(
                    .send(
                        parentID: coordinator, text: text, providerID: provider,
                        contextIDs: contextIDs ?? task.contextIDs, approvalMode: approvalMode,
                        options: options, conversationParentID: conversationParentID))
            }
            if let agent = (state.ancestors(of: parent) + [state.node(parent)].compactMap { $0 })
                .last(where: { $0.content.kind == .agent }),
                state.nodes.contains(where: {
                    $0.status == .running
                        && $0.communications?.contains(where: {
                            $0.kind == .reply && $0.source.resourceID == agent.id
                        }) == true
                })
            {
                throw WorkspaceError.invalid(
                    "This agent is still working. Wait for its reply or stop its current run.")
            }
            if let providerID, models[providerID] == nil {
                throw WorkspaceError.invalid("Connect this proxy before sending a message")
            }
            for id in contextIDs ?? [] { _ = try requireNode(id) }
            let executionLocation = try CommandLocation.validated(
                resourceID: parent, index: WorkspaceIndex(state),
                localFallback: FileManager.default.homeDirectoryForCurrentUser.path)
            let replyParent = ConversationContinuation.parent(for: parent, snapshot: state)
            var message = ResourceNode(
                parentID: replyParent, title: String(text.prefix(65)),
                content: .message(role: .user, body: text))
            // The session supplies its execution context even for daemon clients
            // that do not know about the desktop composer's current selection.
            let shellIDs = SessionIdentity.shells(for: parent, snapshot: state).map(\.id)
            message.contextIDs = Array(Set((contextIDs ?? []) + shellIDs)).sorted()
            state.nodes.append(message)
            if let providerID, let model = models[providerID] {
                var reply = ResourceNode(
                    parentID: message.id, title: providerID.hasPrefix("sting.default.") ? "Assistant" : providerID,
                    content: .message(role: .assistant, body: ""), status: .running)
                reply.modelProviderID = providerID
                reply.modelID = model.modelID
                let trafficIndex = WorkspaceIndex(state)
                let trafficWorkspace = AgentTraffic.workspace(for: parent, index: trafficIndex)
                let recipient = AgentTraffic.agent(
                    for: parent, providerID: providerID, snapshot: state, index: trafficIndex)
                let sender = trafficSender ?? AgentTraffic.person(workspaceID: trafficWorkspace)
                let root = trafficRoot ?? reply.id
                state.nodes[state.nodes.count - 1].communications = [
                    AgentCommunication(
                        id: message.id + ":prompt", source: sender, destination: recipient,
                        kind: trafficSender == nil ? .prompt : .handoff,
                        createdAt: message.createdAt, rootOperationID: root,
                        originOperationID: trafficOrigin)
                ]
                reply.communications = [
                    AgentCommunication(
                        id: reply.id + ":reply", source: recipient, destination: sender,
                        kind: .reply,
                        createdAt: reply.createdAt, rootOperationID: root,
                        originOperationID: trafficOrigin)
                ]
                state.nodes.append(reply)
                started[reply.id] = Date()
                if trafficSender == nil,
                    let task = AgentTask.owner(of: parent, index: WorkspaceIndex(state)),
                    task.task?.coordinatorID == recipient.resourceID,
                    let position = state.nodes.firstIndex(where: { $0.id == task.id })
                {
                    state.nodes[position].task?.activeOperationID = reply.id
                    state.nodes[position].status = .running
                }
                let ancestry = state.ancestors(of: message.id)
                let workspaceID =
                    ancestry.last(where: { $0.content.kind == .workspace })?.id ?? ancestry.first?
                    .id ?? parent
                let contextualIDs = Set(
                    ancestry.map(\.id) + [executionLocation.targetID].compactMap { $0 })
                let resources = state.nodes.filter {
                    $0.id == workspaceID
                        || state.ancestors(of: $0.id).contains(where: { $0.id == workspaceID })
                }
                let prioritized =
                    resources.filter { contextualIDs.contains($0.id) }
                    + resources.filter { !contextualIDs.contains($0.id) }
                let catalog = prioritized.prefix(200).map {
                    "\($0.id) | \($0.content.kind.rawValue) | \($0.title) | pin: \($0.chatPin?.source.rawValue ?? "none")"
                }.joined(separator: "\n")
                var history = [
                    ModelTurn(
                        role: .system,
                        content: AgentPrompt.system(location: executionLocation, catalog: catalog))
                ]
                if let meeting = ancestry.last(where: { $0.content == .conversation && $0.meetingSource != nil }),
                    let transcript = MeetingAIContext.transcript(for: meeting.id, in: state) {
                    history.append(ModelTurn(role: .user, content: transcript))
                }
                // An explicitly owned agent has its own transcript, even when its
                // resource lives below another conversation in the ownership tree.
                let historyPath = Array(
                    (ancestry + [message]).dropFirst(
                        ancestry.lastIndex(where: { $0.content.kind == .agent }) ?? 0))
                let conversationIDs = Set(
                    historyPath.filter { $0.content.kind == .message }.map(\.id))
                for node in historyPath {
                    if node.meetingSource != nil { continue }
                    guard case .message(let role, let body) = node.content, node.actionCall == nil
                    else { continue }
                    if let turns = node.modelTurns, !turns.isEmpty {
                        history += turns
                        continue
                    }
                    guard !body.isEmpty else { continue }
                    let references = (node.contextIDs ?? []).filter {
                        !conversationIDs.contains($0)
                    }.compactMap { state.node($0) }.map {
                        "Resource: \($0.title) [\($0.id)]\n\(String($0.content.text.prefix(8000)))\n\(String($0.output.prefix(8000)))"
                    }.joined(separator: "\n\n")
                    history.append(
                        ModelTurn(
                            role: role,
                            content: body
                                + (references.isEmpty ? "" : "\n\nReferenced data:\n" + references))
                    )
                }
                if let taskRoot = AgentTask.owner(of: parent, index: WorkspaceIndex(state)),
                    let task = taskRoot.task,
                    let role = task.agents[recipient.resourceID]
                {
                    let roster = task.agents.sorted { $0.value.rawValue < $1.value.rawValue }.map {
                        "\($0.value.title): \($0.key)"
                    }.joined(separator: "\n")
                    var instructions =
                        "\n\nYou are the \(role.title) for this task. \(role.purpose)\nTask ID: \(taskRoot.id)\nSource resource: \(taskRoot.parentID ?? workspaceID)\nCreate lasting data, files and reports under the appropriate source project or workspace, keeping the task team and messages as execution history. Include actual output resource IDs in your report.\nTeam resource IDs:\n\(roster)\n"
                    if role == .coordinator {
                        instructions +=
                            "Use agent_send to delegate the concrete task to Builder, then ask Reviewer to independently check the returned evidence. Include the actual findings in each handoff. Resolve reported issues within this task and return an honest final report. Do not delegate back into an active call chain.\n"
                    }
                    history[0] = ModelTurn(
                        role: .system, content: history[0].content + instructions)
                }
                let visionModel = self.models[ConnectionRole.vision.routingID]
                let initialHistory = history, policy = approvalMode ?? .ask, replyID = reply.id,
                    taskTeam = AgentTask.owner(of: parent, index: WorkspaceIndex(state)) != nil
                operations[replyID] = Task { [weak self] in
                    guard let self else { return }
                    do {
                        let registry = try await self.actionRegistry {
                            [weak self] spec, call, context in
                            guard let self else { return false }
                            if policy == .yolo { return true }
                            if spec.effect == .read || spec.effect == .ui
                                || Self.isPassiveColumnCall(call)
                            {
                                await self.recordRisk(
                                    ActionRiskDecision(
                                        level: .l1, confidence: 1,
                                        reason: "Read-only or presentation action",
                                        classifier: "registered effect"), call: call, owner: replyID
                                )
                                return true
                            }
                            if spec.name == BuiltinAction.agentSend.rawValue && taskTeam
                                && policy == .ask
                            {
                                return true
                            }
                            if policy == .automatic {
                                let decision = await self.assessAction(
                                    spec: spec, call: call, context: context,
                                    providerID: providerID,
                                    model: model, userRequest: text)
                                await self.recordRisk(decision, call: call, owner: replyID)
                                if decision.allowsAutomaticApproval { return true }
                            }
                            return await self.requestHost(
                                HostRequest(
                                    operationID: replyID,
                                    kind: .approval(
                                        spec: spec, call: call, workspaceID: context.workspaceID)))
                        }
                        try await registry.register(
                            ActionSpec(
                                name: BuiltinAction.uiOpen.rawValue,
                                description:
                                    "Open a resource in a workspace pane. View is automatic, text, markdown, image, hex, or chart.",
                                effect: .ui,
                                fields: [
                                    ActionField.resourceID.rawValue: .string,
                                    ActionField.view.rawValue: .string,
                                ]),
                            validate: { args, context in
                                _ = try await self.scopedResource(
                                    args[ActionField.resourceID.rawValue]!.string!,
                                    workspace: context.workspaceID)
                                guard
                                    ResourceViewKind(
                                        rawValue: args[ActionField.view.rawValue]!.string!) != nil
                                else { throw WorkspaceError.invalid("Unknown view kind") }
                            }
                        ) { [weak self] args, _ in
                            guard let self,
                                let view = ResourceViewKind(
                                    rawValue: args[ActionField.view.rawValue]!.string!)
                            else { throw CancellationError() }
                            let acknowledged = await self.requestHost(
                                HostRequest(
                                    operationID: replyID,
                                    kind: .present(
                                        resourceID: args[ActionField.resourceID.rawValue]!.string!,
                                        view: view)))
                            guard acknowledged else {
                                throw WorkspaceError.invalid(
                                    "The desktop did not open the requested view")
                            }
                            return .object([
                                ActionField.opened.rawValue: .string(
                                    args[ActionField.resourceID.rawValue]!.string!),
                                ActionField.view.rawValue: .string(view.rawValue),
                            ])
                        }
                        try await registry.register(
                            PaneArrangement.spec,
                            validate: { args, _ in
                                _ = try PaneArrangement.parse(
                                    args[ActionField.changesJSON.rawValue]!.string!)
                            }
                        ) { [weak self] args, _ in
                            guard let self else { throw CancellationError() }
                            let arrangement = try PaneArrangement.parse(
                                args[ActionField.changesJSON.rawValue]!.string!)
                            let acknowledged = await self.requestHost(
                                HostRequest(operationID: replyID, kind: .arrange(arrangement)))
                            guard acknowledged else {
                                throw WorkspaceError.invalid(
                                    "The desktop could not apply the arrangement. A requested pane may be unavailable; no layout changes were applied."
                                )
                            }
                            return .object([
                                ActionField.status.rawValue: .string("layout applied"),
                                ActionField.count.rawValue: .number(
                                    Double(arrangement.changes.count)),
                            ])
                        }
                        do {
                            try await AgentRunner.run(
                                messages: initialHistory, model: model, visionModel: visionModel, registry: registry,
                                context: ActionContext(
                                    workspaceID: workspaceID, origin: .model, ownerID: replyID,
                                    executionTargetID: executionLocation.targetID,
                                    approvalMode: policy, conversationParentID: conversationParentID
                                ), options: options ?? InferenceOptions(),
                                takeUpdates: { [weak self] in await self?.takeMessageUpdates(for: replyID) ?? [] }
                            ) { [weak self] event in
                                await self?.receiveAgent(event, id: replyID)
                            }
                        } catch {
                            await registry.shutdown()
                            throw error
                        }
                        await registry.shutdown()
                        await self.finishModel(id: replyID)
                    } catch { await self.finish(id: replyID, error: error) }
                }
                result = reply.id
            } else {
                result = message.id
            }
        }
        await reconcileMessageQueue()
        let archived = await publish(barrier: true)
        if case .removed(let nodes, let files, let positions, let hosts) = inverse {
            inverse = .removed(nodes, files + archived, positions: positions, hiddenSSHHosts: hosts)
        }
        if let inverse { recordUndo(inverse) }
        return result
    }

    private func recordUndo(_ change: WorkspaceUndo) {
        undoHistory.append(change)
        while undoHistory.count > 1
            && (undoHistory.count > 100
                || undoHistory.reduce(0, { $0 + $1.retainedBytes }) > 32 * 1024 * 1024)
        { undoHistory.removeFirst() }
    }

    func updateActionRisk(_ decision: ActionRiskDecision, callID: String, owner: String) async {
        guard
            let i = state.nodes.firstIndex(where: {
                $0.parentID == owner && $0.actionCall?.id == callID
            })
        else { return }
        state.nodes[i].actionRisk = decision
        await publish()
    }

    private func receive(_ event: ProcessEvent, id: String) async {
        guard let index = state.nodes.firstIndex(where: { $0.id == id }),
            state.nodes[index].status == .running
        else { return }
        switch event {
        case .started:
            break
        case .output(let data):
            var retained = outputData[id, default: Data()]
            retained.append(data)
            let truncated =
                retained.count > Self.outputLimit
                || state.nodes[index].output.hasPrefix("[Earlier output trimmed to 256 KiB]\n")
            if retained.count > Self.outputLimit {
                retained = Data(retained.suffix(Self.outputLimit))
                while let first = retained.first, first & 0xC0 == 0x80 { retained.removeFirst() }
            }
            outputData[id] = retained
            state.nodes[index].output =
                (truncated ? "[Earlier output trimmed to 256 KiB]\n" : "")
                + String(decoding: retained, as: UTF8.self)
            let total = (state.nodes[index].metrics.bytes ?? 0) + Int64(data.count)
            state.nodes[index].metrics.bytes = total
            state.nodes[index].metrics.bytesPerSecond =
                Double(total) / max(0.01, Date().timeIntervalSince(started[id] ?? Date()))
        case .exited(let status):
            state.nodes[index].status = status == 0 ? .complete : .failed
            state.nodes[index].metrics.bytesPerSecond = nil
            operations[id] = nil
            outputData[id] = nil
            started[id] = nil
        }
        state.nodes[index].updatedAt = Date()
        if case .output = event { publishTransient() } else { await publish() }
    }
    private func finish(id: String, error: Error) async {
        guard let index = state.nodes.firstIndex(where: { $0.id == id }),
            state.nodes[index].status == .running
        else { return }
        cancelHostRequests(operationID: id)
        Self.sealInterruptedActions(id: id, state: &state)
        for i in state.nodes.indices
        where state.nodes[i].parentID == id && state.nodes[i].actionCall != nil
            && state.nodes[i].status == .running
        { state.nodes[i].status = .cancelled }
        state.nodes[index].status = error is CancellationError ? .cancelled : .failed
        state.nodes[index].updatedAt = Date()
        state.nodes[index].modelFailure = error as? ModelRequestFailure
        state.nodes[index].output += "\n\(error.localizedDescription)"
        state.nodes[index].metrics.bytesPerSecond = nil
        state.nodes[index].metrics.tokensPerSecond = nil
        operations[id] = nil
        outputData[id] = nil
        started[id] = nil
        await reconcileMessageQueue()
        await publish()
    }
    private static func sealInterruptedActions(id: String, state: inout WorkspaceSnapshot) {
        guard let index = state.nodes.firstIndex(where: { $0.id == id }),
            let last = state.nodes[index].modelTurns?.last, !last.toolCalls.isEmpty
        else { return }
        let results = last.toolCalls.map { call in
            state.nodes.first(where: { $0.parentID == id && $0.actionCall?.id == call.id })?
                .actionResult
                ?? ActionResult(
                    callID: call.id,
                    content: .string("Operation interrupted; action was not completed."),
                    isError: true, failure: .cancelled)
        }
        state.nodes[index].modelTurns?.append(ModelTurn(role: .tool, toolResults: results))
    }
    private func receiveAgent(_ event: AgentEvent, id: String) async {
        guard let i = state.nodes.firstIndex(where: { $0.id == id }),
            state.nodes[i].status == .running
        else { return }
        switch event {
        case .model(let event): await receiveModel(event, id: id)
        case .turn(let turn):
            state.nodes[i].modelTurns = (state.nodes[i].modelTurns ?? []) + [turn]
            await publish()
        case .actionStarted(let call):
            try? await mutate {
                guard state.node(id)?.status == .running else { return }
                var node = ResourceNode(
                    parentID: id, title: call.name, content: .message(role: .tool, body: call.name),
                    status: .running)
                node.actionCall = call
                if let reply = state.node(id)?.communications?.first(where: { $0.kind == .reply }) {
                    let endpoint = AgentTraffic.tool(
                        node,
                        workspaceID: AgentTraffic.workspace(for: id, index: WorkspaceIndex(state)))
                    node.communications = [
                        AgentCommunication(
                            id: node.id + ":call", source: reply.source, destination: endpoint,
                            kind: .toolCall,
                            createdAt: node.createdAt, rootOperationID: reply.rootOperationID,
                            originOperationID: id)
                    ]
                }
                node.output = String(
                    decoding: (try? WireCodec.encoder().encode(call.arguments)) ?? Data(),
                    as: UTF8.self)
                state.nodes.append(node)
                await publish()
            }
        case .actionFinished(let result):
            guard
                let index = state.nodes.firstIndex(where: {
                    $0.parentID == id && $0.actionCall?.id == result.callID
                })
            else { return }
            state.nodes[index].actionResult = result
            if let call = state.nodes[index].communications?.first(where: { $0.kind == .toolCall })
            {
                let communication = AgentCommunication(
                    id: state.nodes[index].id + ":result", source: call.destination,
                    destination: call.source,
                    kind: .toolResult, rootOperationID: call.rootOperationID, originOperationID: id)
                state.nodes[index].communications?.append(communication)
            }
            state.nodes[index].status =
                result.failure == .cancelled ? .cancelled : (result.isError ? .failed : .complete)
            state.nodes[index].output = String(
                decoding: (try? WireCodec.encoder().encode(result)) ?? Data(), as: UTF8.self)
            state.nodes[index].updatedAt = Date()
            await publish()
        }
    }
    func validateAgentHandoff(to targetID: String, context: ActionContext) throws -> (
        AgentCommunication, String
    ) {
        guard case .model = context.origin, let owner = context.ownerID,
            let source = state.node(owner), source.status == .running,
            let reply = source.communications?.first(where: { $0.kind == .reply })
        else {
            throw WorkspaceError.invalid("An agent handoff needs an active model run.")
        }
        let index = WorkspaceIndex(state)
        if let task = AgentTask.owner(of: owner, index: index),
            AgentTask.owner(of: targetID, index: index)?.id != task.id
        {
            throw WorkspaceError.invalid("Choose an agent belonging to this task.")
        }
        guard AgentTraffic.workspace(for: owner, index: index) == context.workspaceID,
            AgentTraffic.workspace(for: targetID, index: index) == context.workspaceID,
            let target = index.node(targetID), case .agent(let provider) = target.content,
            models[provider] != nil
        else { throw WorkspaceError.invalid("Choose a connected agent in this workspace.") }
        var cursor: String? = owner, seen = Set<String>(), depth = 0
        while let id = cursor, seen.insert(id).inserted,
            let run = index.node(id)?.communications?.first(where: { $0.kind == .reply })
        {
            guard run.source.resourceID != targetID else {
                throw WorkspaceError.invalid(
                    "An agent cannot delegate back into its active handoff chain.")
            }
            depth += 1
            cursor = run.originOperationID
        }
        guard depth < 8 else {
            throw WorkspaceError.invalid("Stopped after 8 nested agent handoffs.")
        }
        let count = state.nodes.reduce(0) { sum, node in
            sum
                + (node.communications ?? []).filter {
                    $0.kind == .handoff && $0.rootOperationID == reply.rootOperationID
                }.count
        }
        guard count < 32 else {
            throw WorkspaceError.invalid("Stopped after 32 agent handoffs for this request.")
        }
        return (reply, provider)
    }

    /// The caller receives the real recipient result, not merely a claim that it was delivered.
    func sendToAgent(_ targetID: String, text: String, context: ActionContext) async throws
        -> ActionValue
    {
        let responseID = try await mutate { () async throws -> String in
            let (source, provider) = try validateAgentHandoff(to: targetID, context: context)
            let contextIDs =
                (AgentTask.owner(of: targetID, index: WorkspaceIndex(state))?.task?.contextIDs ?? [])
                .filter { state.node($0) != nil }
            guard
                let id = try await apply(
                    .send(
                        parentID: targetID, text: text, providerID: provider,
                        contextIDs: contextIDs, approvalMode: .ask),
                    trafficSender: source.source, trafficOrigin: context.ownerID,
                    trafficRoot: source.rootOperationID)
            else {
                throw WorkspaceError.invalid("The recipient did not start a response.")
            }
            return id
        }
        let response = operations[responseID]
        await withTaskCancellationHandler(
            operation: { await response?.value }, onCancel: { response?.cancel() })
        try Task.checkCancellation()
        guard let node = state.node(responseID) else {
            throw WorkspaceError.invalid("The recipient response was removed.")
        }
        guard node.status == .complete else {
            throw WorkspaceError.invalid(
                "Agent \(node.status.rawValue): \(String((node.output.isEmpty ? node.content.text:node.output).prefix(4000)))"
            )
        }
        return .object([
            "responseID": .string(responseID), "resourceID": .string(targetID),
            "content": .string(String(node.content.text.prefix(32_768))),
            "truncated": .bool(node.content.text.count > 32_768),
            "status": .string(node.status.rawValue),
        ])
    }

    private func receiveModel(_ event: ModelEvent, id: String) async {
        guard let i = state.nodes.firstIndex(where: { $0.id == id }),
            state.nodes[i].status == .running
        else { return }
        switch event {
        case .text(let delta):
            if case .message(let role, let body) = state.nodes[i].content {
                guard body.utf8.count + delta.utf8.count <= Self.outputLimit else {
                    cancelOperation(id)
                    await finish(
                        id: id,
                        error: WorkspaceError.invalid(
                            "Response exceeded the 256 KiB display limit."))
                    return
                }
                state.nodes[i].content = .message(role: role, body: body + delta)
            }
        case .connectionUsage(let usage):
            var records = state.nodes[i].connectionUsage ?? []
            if let index = records.firstIndex(where: { $0.requestID == usage.requestID }) {
                records[index] = usage
            } else {
                records.append(usage)
            }
            state.nodes[i].connectionUsage = records
        case .toolCall, .providerItems: break
        case .usage(let input, let output):
            state.nodes[i].metrics.tokens = max(state.nodes[i].metrics.tokens ?? 0, input + output)
            state.nodes[i].metrics.tokensPerSecond =
                Double(output) / max(0.01, Date().timeIntervalSince(started[id] ?? Date()))
        }
        state.nodes[i].updatedAt = Date()
        publishTransient()
    }
    private func finishModel(id: String) async {
        guard let i = state.nodes.firstIndex(where: { $0.id == id }),
            state.nodes[i].status == .running
        else { return }
        state.nodes[i].status = .complete
        state.nodes[i].metrics.tokensPerSecond = nil
        state.nodes[i].updatedAt = Date()
        operations[id] = nil
        started[id] = nil
        await reconcileMessageQueue()
        await publish()
    }
    public func shutdown() async {
        guard !shuttingDown else { return }
        shuttingDown = true
        let directoryTasks = directoryWatches.values.map(\.task)
        for task in directoryTasks { task.cancel() }
        directoryWatches.removeAll()
        for task in messageQueueTasks.values { task.cancel() }
        messageQueueTasks.removeAll()
        messageQueueGenerations.removeAll()
        messageUpdates.removeAll()
        for i in state.messageQueue?.indices ?? 0..<0 {
            if state.messageQueue?[i].status.isTerminal == false { state.messageQueue?[i].status = .cancelled }
        }
        wakeMessageQueue()
        await mutationGate.acquire()
        let reads = Array(remoteReads.values)
        for read in reads { read.cancel() }
        remoteReads.removeAll()
        let watches = Array(columnWatches.values)
        for watch in watches { watch.cancel() }
        columnWatches.removeAll()
        columnWatchGenerations.removeAll()
        for pending in Array(hostRequests.values) {
            try? answerHostRequest(id: pending.request.id, approved: false)
        }
        await fileAccess.close()
        monitoring?.cancel()
        monitoring = nil
        let closingShells = Array(shells.values)
        shells.removeAll()
        await withTaskGroup(of: Void.self) { group in
            for shell in closingShells { group.addTask { await shell.close() } }
            await group.waitForAll()
        }
        let finishing = Array(operations.values)
        for task in finishing { task.cancel() }
        operations.removeAll()
        for i in state.nodes.indices where state.nodes[i].status == .running {
            state.nodes[i].status = .cancelled
            state.nodes[i].metrics.bytesPerSecond = nil
            state.nodes[i].metrics.tokensPerSecond = nil
        }
        await publish()
        await mutationGate.release()
        // Cancelled operations may need the mutation gate to finish their
        // cleanup. Join them after releasing it, before the process exits.
        for task in finishing { await task.value }
        for task in directoryTasks { await task.value }
        for task in watches { await task.value }
        for read in reads { await read.wait() }
        for task in Array(cleanupTasks.values) { await task.value }
        cleanupTasks = [:]
        outputData.removeAll()
        started.removeAll()
        await publish()
    }
    private func requireNode(_ id: String) throws -> Int {
        guard let index = state.nodes.firstIndex(where: { $0.id == id }) else {
            throw WorkspaceError.invalid("Item no longer exists")
        }
        return index
    }
    private func requireParent(_ id: String?) throws { if let id { _ = try requireNode(id) } }
    private func requireTitle(_ title: String) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkspaceError.invalid("Enter some text first")
        }
    }
    private func publishTransient() {
        state.revision += 1
        let current = snapshot()
        for listener in listeners.values { listener.yield(current) }
    }
    @discardableResult func publish(barrier: Bool = false) async -> [TrashedItem] {
        pruneDirectoryWatches()
        for i in state.nodes.indices where state.nodes[i].task != nil {
            if let run = state.nodes[i].task?.activeOperationID,
                let status = state.node(run)?.status, state.nodes[i].status != status
            {
                state.nodes[i].status = status
                state.nodes[i].updatedAt = Date()
            }
        }
        publishTransient()
        guard let persistence else { return [] }
        let saved = state
        let receipt = await persistence.commit(saved, barrier: barrier)
        if saved.revision >= persistenceRevision {
            persistenceRevision = saved.revision
            persistenceError = receipt.error
        }
        return receipt.archived
    }
}

public extension WorkspaceEngine {
    func configureColumn(_ definition: ComputedColumn, resourceID: String) async throws {
        try await mutate { try await configureColumnLocked(definition, resourceID: resourceID) }
    }
    private func configureColumnLocked(_ definition: ComputedColumn, resourceID: String)
        async throws
    {
        try definition.validate()
        let index = try requireNode(resourceID)
        let key = ColumnWatchKey(resourceID: resourceID, columnID: definition.id)
        var columns = state.nodes[index].computedColumns ?? []
        guard
            columns.contains(where: { $0.id == definition.id })
                || columns.count < ComputedColumn.maximumPerResource
        else {
            throw WorkspaceError.invalid("This resource has reached its computed-column limit.")
        }
        var provider: (any CommandProvider)?
        var directory: String?
        if case .collector(let machineID, _, _) = definition.source {
            let machine = state.nodes[try requireNode(machineID)]
            guard case .machine(let host) = machine.content else {
                throw WorkspaceError.invalid("A collector must run on a machine.")
            }
            guard columnWatches[key] != nil || columnWatches.count < Self.maximumColumnWatches
            else {
                throw WorkspaceError.invalid("Too many active collectors.")
            }
            provider = host.isLocal ? self.provider : SSHCommandProvider(alias: host.rawValue)
            directory =
                CommandLocation.resolve(
                    resourceID: machineID, index: WorkspaceIndex(state),
                    localFallback: FileManager.default.homeDirectoryForCurrentUser.path
                ).directory
        }
        cancelWatch(key)
        columnWatchGenerations.removeValue(forKey: key)
        var column = definition
        column.samples = []
        column.textSample = nil
        column.error = nil
        if let existing = columns.firstIndex(where: { $0.id == column.id }) {
            columns[existing] = column
        } else {
            columns.append(column)
        }
        state.nodes[index].computedColumns = columns
        guard let provider, let directory,
            case .collector(_, let script, let interval) = definition.source
        else {
            await publish()
            return
        }
        let collector = NumericCollector(provider: provider)
        let generation = UUID()
        columnWatchGenerations[key] = generation
        columnWatches[key] = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    if definition.display == .text {
                        let text = try await collector.sampleText(
                            script: script, directory: directory)
                        try Task.checkCancellation()
                        guard
                            await self?.recordColumn(
                                key, generation: generation, value: nil, text: text, error: nil)
                                == true
                        else { return }
                    } else {
                        let value = try await collector.sample(script: script, directory: directory)
                        try Task.checkCancellation()
                        guard
                            await self?.recordColumn(
                                key, generation: generation, value: value, error: nil) == true
                        else { return }
                    }
                } catch is CancellationError { return } catch {
                    guard !Task.isCancelled,
                        await self?.recordColumn(
                            key, generation: generation, value: nil,
                            error: error.localizedDescription) == true
                    else { return }
                }
                do { try await Task.sleep(for: .seconds(interval)) } catch { return }
            }
        }
        await publish()
    }
    func removeColumn(_ columnID: String, resourceID: String) async throws {
        try await mutate { try await removeColumnLocked(columnID, resourceID: resourceID) }
    }
    private func removeColumnLocked(_ columnID: String, resourceID: String) async throws {
        let index = try requireNode(resourceID)
        let key = ColumnWatchKey(resourceID: resourceID, columnID: columnID)
        cancelWatch(key)
        columnWatchGenerations.removeValue(forKey: key)
        state.nodes[index].computedColumns?.removeAll { $0.id == columnID }
        await publish()
    }
}

private extension WorkspaceEngine {
    private func cancelColumnWatches(for ids: Set<String>) {
        for key in Array(columnWatches.keys) {
            let column = state.nodes.first(where: { $0.id == key.resourceID })?.computedColumns?
                .first(where: { $0.id == key.columnID })
            let sourceRemoved: Bool
            if case .collector(let machineID, _, _) = column?.source {
                sourceRemoved = ids.contains(machineID)
            } else {
                sourceRemoved = false
            }
            guard ids.contains(key.resourceID) || sourceRemoved else { continue }
            cancelWatch(key)
            columnWatchGenerations.removeValue(forKey: key)
        }
    }
    private func cancelWatch(_ key: ColumnWatchKey) {
        guard let task = columnWatches.removeValue(forKey: key) else { return }
        task.cancel()
        trackCleanup(task)
    }
    private func recordColumn(
        _ key: ColumnWatchKey, generation: UUID, value: Double?, text: String? = nil, error: String?
    ) -> Bool {
        guard columnWatchGenerations[key] == generation else { return false }
        guard let node = state.nodes.firstIndex(where: { $0.id == key.resourceID }),
            var columns = state.nodes[node].computedColumns,
            let column = columns.firstIndex(where: { $0.id == key.columnID })
        else {
            cancelWatch(key)
            columnWatchGenerations.removeValue(forKey: key)
            return false
        }
        if let value {
            columns[column].samples = Array(
                (columns[column].samples + [value]).suffix(ComputedColumn.historyLimit))
        }
        if let text { columns[column].textSample = text }
        columns[column].error = error
        state.nodes[node].computedColumns = columns
        publishTransient()
        return true
    }
}

private extension WorkspaceEngine {
    func remoteRead<Value: Sendable>(
        on machineID: String,
        _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        guard let machine = state.node(machineID), case .machine(let host) = machine.content,
            !host.isLocal
        else {
            throw WorkspaceError.invalid("The remote connection is no longer available.")
        }
        let id = UUID(), task = Task { try await operation() }
        remoteReads[id] = (machineID, { task.cancel() }, { _ = try? await task.value })
        defer { remoteReads[id] = nil }
        return try await withTaskCancellationHandler {
            let value = try await task.value
            guard !task.isCancelled else { throw CancellationError() }
            try Task.checkCancellation()
            return value
        } onCancel: {
            task.cancel()
        }
    }

    /// Target ownership is separate from the tree: AI-created SSH work can
    /// belong to a local chat and still needs to stop when its host is dropped.
    func stopRemoteWork(on machineIDs: Set<String>) {
        guard !machineIDs.isEmpty else { return }
        for read in remoteReads.values where machineIDs.contains(read.machineID) { read.cancel() }
        let index = WorkspaceIndex(state)
        var affected = Set<String>()
        for node in state.nodes where node.status == .running {
            let target = CommandLocation.resolve(
                resourceID: node.id, index: index, localFallback: ""
            ).targetID
            let actionTarget = node.actionCall?.arguments[ActionField.resourceID.rawValue]?.string
                .flatMap {
                    CommandLocation.resolve(resourceID: $0, index: index, localFallback: "")
                        .targetID
                }
            guard
                target.map(machineIDs.contains) == true
                    || actionTarget.map(machineIDs.contains) == true
            else { continue }
            affected.insert(node.id)
            if let origin = node.execution?.originID { affected.insert(origin) }
        }
        for id in Array(affected) {
            for parent in index.ancestors(of: id)
            where parent.status == .running && operations[parent.id] != nil {
                affected.insert(parent.id)
            }
        }
        for id in Array(shells.keys) where affected.contains(id) { stopShell(id) }
        for id in affected {
            cancelOperation(id)
            cancelHostRequests(operationID: id)
            Self.sealInterruptedActions(id: id, state: &state)
            outputData[id] = nil
            started[id] = nil
        }
        for position in state.nodes.indices
        where affected.contains(state.nodes[position].id)
            && state.nodes[position].status == .running
        {
            state.nodes[position].status = .cancelled
            state.nodes[position].metrics.bytesPerSecond = nil
            state.nodes[position].metrics.tokensPerSecond = nil
            state.nodes[position].output += "\n[Remote connection disconnected]"
        }
        cancelColumnWatches(for: machineIDs)
        for position in state.nodes.indices {
            guard var columns = state.nodes[position].computedColumns else { continue }
            for column in columns.indices {
                if case .collector(let machineID, _, _) = columns[column].source,
                    machineIDs.contains(machineID)
                {
                    columns[column].error =
                        "Remote connection disconnected. Reapply this column to resume."
                }
            }
            state.nodes[position].computedColumns = columns
        }
    }

    func validDirectory(_ path: String, remote: Bool) async -> Bool {
        if remote {
            return !path.contains("\0")
                && (path.hasPrefix("/") || path == "." || path == "~" || path.hasPrefix("~/"))
        }
        return
            (try? await fileIO.run {
                var directory: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
                    && directory.boolValue
            }) ?? false
    }
    func executionMachine(parent: String?, targetID: String?) throws -> ResourceNode? {
        if let targetID {
            let node = state.nodes[try requireNode(targetID)]
            guard case .machine = node.content else {
                throw WorkspaceError.invalid("Execution target must be a machine.")
            }
            return node
        }
        let index = WorkspaceIndex(state)
        let location = try CommandLocation.validated(
            resourceID: parent, index: index,
            localFallback: FileManager.default.homeDirectoryForCurrentUser.path)
        if let targetID = location.targetID { return state.node(targetID) }
        return (state.ancestors(of: parent ?? "") + [state.node(parent)].compactMap { $0 }).last {
            $0.content.kind == .machine
        } ?? state.localMachine
    }
    func runInShell(
        parent: String?, command: String?, directory: String, targetID: String?,
        forceNew: Bool = false
    ) async throws -> String {
        try requireParent(parent)
        if let command {
            try requireTitle(command)
            guard command.utf8.count <= 65_536, !command.contains("\0") else {
                throw WorkspaceError.invalid("Command exceeds 64 KiB or contains NUL.")
            }
        }
        let target = try executionMachine(parent: parent, targetID: targetID)
        let chain = state.ancestors(of: parent ?? "") + [state.node(parent)].compactMap { $0 }
        // A command's session identity survives moving its history in the tree.
        let previous =
            state.node(parent)?.execution?.sessionID
            ?? chain.last(where: { $0.execution?.isSession == true })?.id
        let owner: String?
        if state.node(parent)?.content.kind == .message {
            owner =
                chain.last(where: { $0.content.kind == .conversation })?.id ?? chain.first(where: {
                    $0.content.kind == .message
                })?.id ?? parent
        } else if let previous, let old = state.node(previous) {
            owner = old.parentID
        } else {
            owner = parent
        }
        // Reopening any cell in a chat finds its backend, including shells first
        // created by an AI tool on a different branch of a message-first notebook.
        let notebook = parent.flatMap { SessionIdentity.root(for: $0, snapshot: state) }
        let owned = parent.map { SessionIdentity.shells(for: $0, snapshot: state) } ?? []
        let direct =
            owned.last { $0.execution?.targetID == target?.id && shells[$0.id] != nil }
            ?? state.children(of: owner).last {
                $0.execution?.isSession == true && $0.execution?.targetID == target?.id
                    && shells[$0.id] != nil
            }
        let existing =
            forceNew
            ? nil
            : (previous.flatMap {
                shells[$0] != nil && state.node($0)?.execution?.targetID == target?.id ? $0 : nil
            } ?? direct?.id)
        let sessionID: String, session: BashSession, isNew: Bool
        if let existing, let running = shells[existing] {
            sessionID = existing
            session = running
            isNew = false
        } else {
            let remote = target.map { !$0.content.isLocalMachine } ?? false
            guard await validDirectory(directory, remote: remote) else {
                throw WorkspaceError.invalid("Choose an existing working directory")
            }
            var node = ResourceNode(
                parentID: notebook ?? owner, title: "Terminal",
                content: .process(command: "Terminal"),
                status: .running)
            node.execution = ProcessExecution(
                targetID: target?.id, directory: directory, isSession: true)
            node.terminalSize = .initial
            state.nodes.append(node)
            sessionID = node.id
            session = BashSession(configuration: shellConfiguration)
            shells[sessionID] = session
            isNew = true
        }
        var child: ResourceNode?
        if let command {
            var node = ResourceNode(
                parentID: sessionID, title: String(command.prefix(80)),
                content: .process(command: command), status: .running)
            node.execution = ProcessExecution(
                targetID: target?.id,
                directory: state.node(sessionID)?.execution?.directory ?? directory,
                sessionID: sessionID, originID: parent)
            node.terminalSize = state.node(sessionID)?.terminalSize
            state.nodes.append(node)
            started[node.id] = Date()
            child = node
        }
        let host = target.flatMap { node -> String? in
            if case .machine(let host) = node.content, !host.isLocal { return host.rawValue }
            return nil
        }
        if isNew {
            operations[sessionID] = Task { [weak self] in
                do {
                    try await session.start(host: host, directory: directory)
                    for await event in session.events {
                        await self?.receiveShell(event, id: sessionID)
                    }
                } catch {
                    await session.close()
                    await self?.failShell(sessionID, error: error)
                }
            }
        }
        if let child, let command {
            Task { [weak self] in
                do { try await session.enqueue(id: child.id, command: command) } catch {
                    await self?.finish(id: child.id, error: error)
                }
            }
        }
        await publish()
        return child?.id ?? sessionID
    }
    internal func startIndependentShell(parent: String?, directory: String, targetID: String?)
        async throws -> String
    {
        try await mutate {
            try await self.runInShell(
                parent: parent, command: nil, directory: directory, targetID: targetID,
                forceNew: true)
        }
    }
    public func resizeShell(resourceID: String, columns: Int, rows: Int) async throws {
        let id = state.node(resourceID)?.execution?.sessionID ?? resourceID
        guard let session = shells[id] else { return }
        let size = TerminalSize(columns: columns, rows: rows)
        try await session.resize(columns: size.columns, rows: size.rows)
        guard shells[id] != nil else { return }
        for index in state.nodes.indices
        where state.nodes[index].id == id
            || (state.nodes[index].execution?.sessionID == id
                && state.nodes[index].status == .running)
        {
            state.nodes[index].terminalSize = size
        }
        publishTransient()
    }
    public func writeShellInput(resourceID: String, text: String) async throws {
        let id = state.node(resourceID)?.execution?.sessionID ?? resourceID
        guard let session = shells[id] else {
            throw WorkspaceError.invalid("This terminal is no longer running.")
        }
        try await session.sendInput(text, commandID: id == resourceID ? nil : resourceID)
    }
    private func trackCleanup(_ task: Task<Void, Never>) {
        let token = UUID()
        cleanupTasks[token] = task
        Task {
            await task.value
            cleanupTasks.removeValue(forKey: token)
        }
    }
    private func cancelOperation(_ id: String) {
        guard let task = operations.removeValue(forKey: id) else { return }
        task.cancel()
        trackCleanup(task)
    }
    func stopShell(_ id: String) {
        if let shell = shells.removeValue(forKey: id) { trackCleanup(Task { await shell.close() }) }
        cancelOperation(id)
        for i in state.nodes.indices
        where (state.nodes[i].id == id || state.nodes[i].execution?.sessionID == id)
            && state.nodes[i].status == .running
        {
            state.nodes[i].status = .cancelled
            state.nodes[i].output += "\n[Shell stopped]"
            state.nodes[i].metrics.bytesPerSecond = nil
            outputData[state.nodes[i].id] = nil
            started[state.nodes[i].id] = nil
        }
    }
    func failShell(_ id: String, error: Error) async {
        stopShell(id)
        if let index = state.nodes.firstIndex(where: { $0.id == id }) {
            state.nodes[index].status = .failed
            state.nodes[index].output += "\n" + error.localizedDescription
        }
        await publish()
    }
    func appendShellOutput(_ text: String, index: Int) {
        appendShellOutput(Data(text.utf8), index: index)
    }
    func appendShellOutput(_ chunk: Data, index: Int) {
        let id = state.nodes[index].id
        let notice = "[Earlier output trimmed to 256 KiB]\n"
        var data = outputData[id, default: Data()]
        data.append(chunk)
        let truncated = data.count > Self.outputLimit || state.nodes[index].output.hasPrefix(notice)
        if data.count > Self.outputLimit {
            data = Data(data.suffix(Self.outputLimit))
            // A retained suffix may start inside a UTF-8 scalar.
            while let first = data.first, first & 0xC0 == 0x80 { data.removeFirst() }
        }
        outputData[id] = data
        state.nodes[index].output =
            (truncated ? notice : "") + String(decoding: data, as: UTF8.self)
    }
    func receiveShell(_ event: ShellEvent, id: String) async {
        guard shells[id] != nil, let i = state.nodes.firstIndex(where: { $0.id == id }) else {
            return
        }
        switch event {
        case .ready(let directory): state.nodes[i].execution?.directory = directory
        case .started(let commandID, let directory):
            if let command = state.nodes.firstIndex(where: { $0.id == commandID }) {
                state.nodes[command].execution?.directory = directory
                appendShellOutput("$ " + state.nodes[command].content.text + "\n", index: i)
            }
        case .output(let commandID, let data):
            appendShellOutput(data, index: i)
            if let commandID {
                await receive(.output(data), id: commandID)
                return
            }
        case .completed(let commandID, let status, let directory):
            state.nodes[i].execution?.directory = directory
            await receive(.exited(status), id: commandID)
            return
        case .exited(let status, let activeID):
            if let activeID { await receive(.exited(status), id: activeID) }
            guard let i = state.nodes.firstIndex(where: { $0.id == id }) else { return }
            shells[id] = nil
            outputData[id] = nil
            operations[id] = nil
            state.nodes[i].status = status == 0 ? .complete : .failed
            state.nodes[i].output += "\n[Shell exited \(status)]"
            for j in state.nodes.indices
            where state.nodes[j].execution?.sessionID == id && state.nodes[j].status == .running {
                state.nodes[j].status = .cancelled
                state.nodes[j].output += "\n[Shell ended before command completed]"
                outputData[state.nodes[j].id] = nil
                started[state.nodes[j].id] = nil
            }
        }
        await publish()
    }
}
