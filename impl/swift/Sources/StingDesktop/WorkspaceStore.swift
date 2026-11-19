import StingAppKit
import AppKit
import StingProtocol
import StingRuntime
import StingProviders
import StingRender
import StingSpeech

@MainActor
final class WorkspaceStore {
    var snapshot = WorkspaceSnapshot() {
        didSet {
            modelUsageCache.removeAll()
            notify()
        }
    }
    private struct ModelUsageKey: Hashable {
        let provider: String
        let model: String?
        let rootID: String?
    }
    private var modelUsageCache: [ModelUsageKey: ModelUsageSummary] = [:]
    var repeatCommand = CommandRepeatState()
    func modelUsage(for provider: String, resourceID: String? = nil) -> ModelUsageSummary? {
        guard provider != BuiltinProvider.unconfigured.rawValue else { return nil }
        let model: String?
        if let role = ConnectionRole.allCases.first(where: { $0.routingID == provider }) {
            model = connectionDefaults[role.rawValue]?.model
                ?? connectionDefaults[ConnectionRole.general.rawValue]?.model ?? connectedModel
        } else if provider == selectedProvider {
            model = connectedModel
        } else if provider == BuiltinProvider.chatGPTPlan.rawValue {
            model = savedChatGPTModel
        } else {
            model = connections.entries.first(where: { $0.name == provider })?.model
        }
        let root = resourceID.flatMap { SessionIdentity.root(for: $0, snapshot: snapshot, index: index) }
        let key = ModelUsageKey(provider: provider, model: model, rootID: root)
        if let cached = modelUsageCache[key] { return cached }
        let summary = ModelUsageSummary(provider: provider, snapshot: snapshot, model: model,
            resourceID: root, index: index)
        modelUsageCache[key] = summary
        return summary
    }
    private(set) var index = WorkspaceIndex(WorkspaceSnapshot())
    private(set) var structureRevision = 0
    private(set) var tubeGraphs: [String: AgentTubeGraph] = [:]
    var activeTaskID: String?
    var onTaskSelected: (() -> Void)?
    private var taskStartWindow: TaskStartWindow?
    private var agentStartWindow: AgentStartWindow?
    private var pendingAgentSelection: String?
    var workspaceFolderChooser: ChoicePopover?
    private let indexBuilder = WorkspaceIndexBuilder()
    private let importIO = FileIO(label: "sting.files.import")
    private(set) var treeSelection = TreeSelection()
    var selectedIDs: Set<String> { treeSelection.ids }
    var selectedID: String? {
        get { treeSelection.focus }
        set {
            var next = treeSelection
            next.replace(newValue)
            applySelection(next)
        }
    }
    func provider(for resourceID: String?) -> String {
        guard let resourceID else { return defaultRequestProvider }
        if let coordinator = index.node(resourceID)?.task?.coordinatorID,
            let node = index.node(coordinator), case .agent(let provider) = node.content
        {
            return provider
        }
        let chain = index.ancestors(of: resourceID) + [index.node(resourceID)].compactMap { $0 }
        for node in chain.reversed() {
            if case .agent(let provider) = node.content { return provider }
        }
        return defaultRequestProvider
    }
    func selectTree(_ id: String, gesture: TreeSelection.Gesture, visible: [String]) {
        var next = treeSelection
        next.select(id, gesture: gesture, visible: visible)
        applySelection(next)
    }
    func toggleVisualRows() {
        var next = treeSelection
        next.toggleVisualRows()
        applySelection(next)
    }
    func selectAllTree(_ visible: [String]) {
        var next = treeSelection
        next.selectAll(visible)
        applySelection(next)
    }
    func restoreTreeSelection(_ selection: TreeSelection) {
        var restored = selection
        restored.retain(Set(snapshot.nodes.map(\.id)))
        applySelection(restored)
    }
    private func applySelection(_ next: TreeSelection) {
        guard next != treeSelection else { return }
        let previous = treeSelection.focus
        treeSelection = next
        defer { notify() }
        guard let selectedID, selectedID != previous else { return }
        if NSApp.isActive { updateInbox { $0.markResourceRead(selectedID) } }
        if selectedID == attentionNodeID {
            attentionNodeID = nil
            attentionReason = nil
        }
        if case .artifact = snapshot.node(selectedID)?.content {
            Task { await discover(selectedID, reportError: false) }
        }
    }
    var highlightedID: String? { didSet { if highlightedID != oldValue { notify() } } }
    var secondaryID: String?
    var query = ""
    var showInspector = true { didSet { notify() } }
    var showTreeGuides: Bool {
        get { settings.value.treeGuides }
        set { settings.update { $0.treeGuides = newValue } }
    }
    var showSidebar = true { didSet { notify() } }
    var showHiddenFiles: Bool {
        get { settings.value.showHiddenFiles }
        set { settings.update { $0.showHiddenFiles = newValue } }
    }
    var error: String? {
        didSet {
            if let error {
                recordNotice(
                    key: .error(error), kind: .error, title: "Needs attention", detail: error)
                attentionReason = error
                onError?(error)
            }
        }
    }
    var workingDirectory: String
    var composerFocus = 0
    var showProxies = false { didSet { if showProxies { onShowConnections?() } } }
    private(set) var selectedProvider = BuiltinProvider.unconfigured.rawValue {
        didSet { notify() }
    }
    var connectedProviders: [String] = []
    var connectedModel = "" { didSet { notify() } }
    var attentionReason: String? { didSet { notify() } }
    var attentionNodeID: String?
    var onAttention: (() -> Void)?
    var onShowNotifications: (() -> Void)?
    private let notificationDefaults: UserDefaults
    private(set) var inbox = NotificationInbox()
    var unreadCount: Int { inbox.unreadCount }
    var requestsAttention: Bool { unreadCount > 0 || approvalWindow != nil }
    private func updateInbox(_ update: (inout NotificationInbox) -> Void) {
        var next = inbox
        update(&next)
        guard next != inbox else { return }
        inbox = next
        notificationDefaults.set(try? JSONEncoder().encode(next), forKey: .notifications)
        notify()
    }
    func recordNotice(
        key: NoticeKey = .unique(), kind: WorkspaceNotice.Kind, title: String, detail: String = "",
        resourceID: String? = nil
    ) {
        updateInbox {
            $0.record(key: key, kind: kind, title: title, detail: detail, resourceID: resourceID)
        }
    }
    func markNoticeRead(_ id: String) { updateInbox { $0.markRead(id) } }
    var onShowNotificationResource: ((String) -> Void)?
    func reviewInNotifications(_ resourceID: String) {
        guard let node = snapshot.node(resourceID) else { return }
        recordNotice(
            key: NoticeKey(rawValue: "review:" + resourceID), kind: .review, title: node.title,
            detail: "Ready to review", resourceID: resourceID)
        onShowNotificationResource?(resourceID)
    }
    func markNoticesRead() { updateInbox { $0.markAllRead() } }
    func markNoticesRead(_ ids: Set<String>) { updateInbox { $0.markRead(ids) } }
    func dismissNotices(_ ids: Set<String>) { updateInbox { $0.dismiss(ids) } }
    func dismissNotice(_ id: String) { updateInbox { $0.dismiss(id) } }
    func openNotice(_ notice: WorkspaceNotice) {
        updateInbox { $0.markRead(notice.id) }
        if notice.key == activeApprovalKey, !notice.resolved, let approvalWindow {
            approvalWindow.showWindow(nil)
            return
        }
        guard let resourceID = notice.resourceID, snapshot.node(resourceID) != nil else {
            if notice.kind == .error { onError?(notice.detail) }
            return
        }
        selectedID = resourceID
        onViewKind?(.automatic)
    }
    func isActionable(_ notice: WorkspaceNotice) -> Bool {
        guard notice.kind == .approval, !notice.resolved else { return false }
        return notice.key == activeApprovalKey
            || (snapshot.hostRequests ?? []).contains { notice.key == .approval($0.id) }
    }
    func respondToNotices(_ ids: Set<String>, approved: Bool) {
        let selected = inbox.notices.filter { ids.contains($0.id) && isActionable($0) }
        guard !selected.isEmpty else { return }
        Task {
            for notice in selected {
                if notice.key == activeApprovalKey {
                    approvalResponse?(approved)
                    continue
                }
                guard
                    let request = (snapshot.hostRequests ?? []).first(where: {
                        notice.key == .approval($0.id)
                    })
                else { continue }
                do {
                    try await engine.answerHostRequest(id: request.id, approved: approved)
                    snapshot.hostRequests?.removeAll { $0.id == request.id }
                    updateInbox { $0.resolve(key: notice.key) }
                } catch { self.error = error.localizedDescription }
            }
        }
    }
    var toast: String? { didSet { notify() } }
    private var toastTask: Task<Void, Never>?
    private let vault = ConnectionVault()
    private var connections = ConnectionVault.State()
    // Hold this lease across persistence and pool configuration: MainActor can
    // accept another action while either operation is awaiting a reply.
    private var connectionEditActive = false
    private var connectionEditWaiters: [CheckedContinuation<Void, Never>] = []
    private func beginConnectionEdit() async {
        if connectionEditActive {
            await withCheckedContinuation { connectionEditWaiters.append($0) }
        } else {
            connectionEditActive = true
        }
    }
    private func endConnectionEdit() {
        if connectionEditWaiters.isEmpty {
            connectionEditActive = false
        } else {
            connectionEditWaiters.removeFirst().resume()
        }
    }
    var editingConnectionID: String?
    var editingConnectionLabel = ""
    var connectionEntries: [ConnectionVault.Entry] { connections.entries }
    var chatGPTAccounts: [ChatGPTAccount.Account] = []
    var connectionRouting: ConnectionRouting { connections.routing ?? ((connections.roundRobin ?? false) ? .roundRobin : .priority) }
    var roundRobinConnections: Bool { connectionRouting == .roundRobin }
    var connectionDefaults: [String: ConnectionSelection] { connections.defaults ?? [:] }
    var connectionOrder: [String] { connections.accountOrder ?? [] }
    var defaultRequestProvider: String {
        guard selectedProvider != BuiltinProvider.unconfigured.rawValue else { return selectedProvider }
        return connectionDefaults[ConnectionRole.general.rawValue] == nil && connectionRouting == .roundRobin
            ? selectedProvider : ConnectionRole.general.routingID
    }
    private func connectionRank(_ id: String) -> Int { connectionOrder.firstIndex(of: id) ?? Int.max }

    func setConnectionRouting(_ mode: ConnectionRouting) async throws {
        await restoring?.value
        await beginConnectionEdit()
        defer { endConnectionEdit() }
        var next = connections
        next.routing = mode
        next.roundRobin = mode == .roundRobin
        try await vault.save(next)
        connections = next
        try await configureSavedPools()
        notify()
    }
    func reorderConnections(_ ids: [String]) async throws {
        await restoring?.value
        await beginConnectionEdit()
        defer { endConnectionEdit() }
        var next = connections
        next.accountOrder = ids
        try await vault.save(next)
        connections = next
        try await configureSavedPools()
        notify()
    }
    func setConnectionDefault(_ role: ConnectionRole, selection: ConnectionSelection?) async throws {
        await restoring?.value
        await beginConnectionEdit()
        defer { endConnectionEdit() }
        if let selection {
            let exists = selection.accountID.hasPrefix("chat:")
                ? chatGPTAccounts.contains { "chat:" + $0.id == selection.accountID && $0.enabled }
                : connections.entries.contains { "api:" + $0.id == selection.accountID && ($0.enabled ?? true) }
            guard exists, !selection.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkspaceError.invalid("Choose an enabled account and model.")
            }
        }
        var next = connections
        if next.defaults == nil { next.defaults = [:] }
        next.defaults?[role.rawValue] = selection
        try await vault.save(next)
        connections = next
        if role == .general, let selection {
            if selection.accountID.hasPrefix("chat:") {
                selectedProvider = BuiltinProvider.chatGPTPlan.rawValue
            } else if let entry = connections.entries.first(where: { "api:" + $0.id == selection.accountID }) {
                selectedProvider = entry.name
            }
            connectedModel = selection.model
        }
        try await configureDefaultPools()
        notify()
    }
    private func configureDefaultPools() async throws {
        var credentials = connections.entries.filter { $0.enabled ?? true }.map {
            ModelConnectionCredential(baseURL: $0.baseURL, model: $0.model, style: $0.style,
                key: $0.key, authentication: $0.authentication ?? .apiKey,
                accountID: "api:" + $0.id, routing: connectionRouting)
        }
        if chatGPTAccounts.contains(where: { $0.enabled }), !savedChatGPTModel.isEmpty {
            credentials += try await chatGPT.poolCredentials(model: savedChatGPTModel, roundRobin: true)
        }
        credentials.sort { connectionRank($0.accountID ?? "") < connectionRank($1.accountID ?? "") }
        for role in ConnectionRole.allCases {
            let selection = connectionDefaults[role.rawValue] ?? connectionDefaults[ConnectionRole.general.rawValue]
            var pool = credentials
            if let selection, let index = pool.firstIndex(where: { $0.accountID == selection.accountID }) {
                var preferred = pool.remove(at: index)
                preferred.model = selection.model
                if connectionRouting == .priority { pool.insert(preferred, at: index) }
                else { pool.insert(preferred, at: 0) }
            } else if let index = pool.firstIndex(where: { candidate in
                selectedProvider == BuiltinProvider.chatGPTPlan.rawValue
                    ? candidate.accountID?.hasPrefix("chat:") == true
                    : connections.entries.contains { entry in entry.name == selectedProvider && "api:" + entry.id == candidate.accountID }
            }), connectionRouting != .priority {
                pool.insert(pool.remove(at: index), at: 0)
            }
            // Round robin stays within the selected provider. Priority and Auto can fall back across providers.
            if role == .decision, let selection, selection.model == GeminiDecisionClient.modelID {
                pool = pool.filter { $0.accountID == selection.accountID }
            }
            if connectionRouting == .roundRobin, let first = pool.first {
                pool = pool.filter { $0.baseURL == first.baseURL && $0.style == first.style }
            }
            pool = pool.map { credential in
                var value = credential
                value.routing = connectionRouting
                return value
            }
            try await engine.configureConnectionPool(id: role.routingID, credentials: pool)
        }
    }
    func refreshAccountRows() async {
        chatGPTAccounts = await chatGPT.accounts()
        chatGPTEmail = await chatGPT.connectedEmail()
        notify()
    }
    func setRoundRobinConnections(_ value: Bool) async throws {
        await restoring?.value
        await beginConnectionEdit()
        defer { endConnectionEdit() }
        try Task.checkCancellation()
        var next = connections
        next.roundRobin = value
        next.routing = value ? .roundRobin : .priority
        try await vault.save(next)
        connections = next
        try await configureSavedPools()
        notify()
    }
    func updateConnectionAccount(_ id: String, chat: Bool, remove: Bool = false) async throws {
        await restoring?.value
        await beginConnectionEdit()
        defer { endConnectionEdit() }
        try Task.checkCancellation()
        if chat {
            if remove {
                try await chatGPT.removeAccount(id)
                var next = connections
                next.defaults = next.defaults?.filter { $0.value.accountID != "chat:" + id }
                try await vault.save(next)
                connections = next
            } else if let account = chatGPTAccounts.first(where: { $0.id == id }) {
                try await chatGPT.setEnabled(id, enabled: !account.enabled)
            }
            await refreshAccountRows()
        } else {
            var next = connections
            if remove {
                next.entries.removeAll { $0.id == id }
                next.defaults = next.defaults?.filter { $0.value.accountID != "api:" + id }
            } else if let index = next.entries.firstIndex(where: { $0.id == id }) {
                next.entries[index].enabled = !(next.entries[index].enabled ?? true)
            }
            try await vault.save(next)
            connections = next
        }
        try await configureSavedPools()
        notify()
    }
    private func configureSavedPools() async throws {
        for name in Set(connectedProviders + connections.entries.map(\.name))
        where name != BuiltinProvider.chatGPTPlan.rawValue {
            let entries = connections.entries.filter { $0.name == name && ($0.enabled ?? true) }
            let primary =
                entries.first { $0.id == connections.preferredAccounts?[name] } ?? entries.first
            var chosen = entries
            if connectionRouting != .roundRobin, let primary, let index = chosen.firstIndex(where: { $0.id == primary.id }) {
                chosen.insert(chosen.remove(at: index), at: 0)
            }
            chosen.sort { connectionRank("api:" + $0.id) < connectionRank("api:" + $1.id) }
            try await engine.configureConnectionPool(
                id: name,
                credentials: chosen.map {
                    .init(
                        baseURL: $0.baseURL, model: $0.model, style: $0.style, key: $0.key,
                        authentication: $0.authentication ?? .apiKey, accountID: "api:" + $0.id, routing: connectionRouting)
                })
        }
        if !chatGPTAccounts.isEmpty
            || connectedProviders.contains(BuiltinProvider.chatGPTPlan.rawValue)
        {
            try await engine.configureConnectionPool(
                id: BuiltinProvider.chatGPTPlan.rawValue,
                credentials: chatGPT.poolCredentials(
                    model: savedChatGPTModel, roundRobin: true).map { credential in
                        var value = credential; value.routing = connectionRouting; return value
                    }.sorted { connectionRank($0.accountID ?? "") < connectionRank($1.accountID ?? "") })
        }
        connectedProviders = Array(
            Set(connections.entries.filter { $0.enabled ?? true }.map(\.name))
        ).sorted()
        if chatGPTAccounts.contains(where: { $0.enabled }) {
            connectedProviders.append(BuiltinProvider.chatGPTPlan.rawValue)
        }
        try await configureDefaultPools()
    }
    private var restoring: Task<Void, Never>?
    var approvalMode: ApprovalMode {
        get { settings.value.approval }
        set { settings.update { $0.approval = newValue } }
    }
    private var approvalWindow: NoticeWindow?
    private var activeApprovalKey: NoticeKey?
    private var approvalResponse: ((Bool) -> Void)?
    private var hostRequestTask: Task<Void, Never>?
    private var activeHostRequestID: String?
    var onPresentResource: ((String, ResourceViewKind) -> Bool)?
    let engine: any WorkspaceClient
    let chatGPT: ChatGPTAccount
    var chatGPTEmail: String?
    var savedChatGPTModel: String { connections.chatGPTModel ?? "" }
    private(set) var commandRegistry = try! CommandRegistry(definitions: CommandRegistry.catalog)
    let settings: DesktopSettings
    private let fileAccess: FileAccessController
    var onShowPalette: (() -> Void)?
    var onShowConnections: (() -> Void)?
    var onShowSSHHosts: (() -> Void)?
    var onShowPhonePairing: (() -> Void)?
    var onError: ((String) -> Void)?
    var onOpenWindow: ((String) -> Void)?
    var onDebugReport: (() -> String)?
    var onToggleFPS: (() -> Void)?
    var onPaneAction: ((CommandID) -> Void)?
    var onArrangePanes: ((PaneArrangement) -> Bool)?
    var onNavigationChanged: (() -> Void)?
    var onShowComposer: (() -> Void)?
    var onNewConversation: (() -> Void)?
    var onInsert: (() -> Void)?
    var activeWindowRouteID: UUID?
    var onSaveDocument: (() -> Void)?
    var onEditKeymap: (() -> Void)?
    var onKeymapChanged: (() -> Void)?
    var onViewKind: ((ResourceViewKind) -> Void)?
    var onViewIntent: ((ViewIntent) -> Void)?
    var onSlots: (() -> Void)?
    var onGlassOpacity: (() -> Void)?
    var onDictationText: ((String) -> Void)?
    var onEnableDictation: (() -> Void)?
    var onStartMeeting: (() -> Void)?
    var onStopVoice: (() -> Void)?
    var onRequestMicrophone: (() -> Void)?
    var onRequestTypingAccess: (() -> Void)?
    var metricSlots: MetricSlots { settings.value.metricSlots }
    func setSlots(_ columns: [MetricColumn]?) {
        guard let id = selectedID else { return }
        settings.update { $0.metricSlots.overrides[id] = columns }
    }
    private var subscription: Task<Void, Never>?
    private(set) var receivedFirstSnapshot = false
    private var promptWindow: TextPromptWindow?
    private final class Observer {
        weak var owner: AnyObject?
        let action: @MainActor () -> Void
        init(_ owner: AnyObject, _ action: @escaping @MainActor () -> Void) {
            self.owner = owner
            self.action = action
        }
    }
    private var observers: [Observer] = []
    func observe(_ owner: AnyObject, _ action: @escaping @MainActor () -> Void) {
        observers.append(Observer(owner, action))
    }
    private func notify() {
        observers.removeAll { $0.owner == nil }
        for observer in observers { observer.action() }
    }

    let composerHistoryURL: URL

    init(
        engine: any WorkspaceClient, workingDirectory: String, settings: DesktopSettings,
        dataDirectory: URL, chatGPT: ChatGPTAccount, notificationDefaults: UserDefaults = .standard
    ) {
        self.composerHistoryURL = dataDirectory.appendingPathComponent("composer-history.json")
        self.engine = engine
        self.workingDirectory = workingDirectory
        self.chatGPT = chatGPT
        self.settings = settings
        self.notificationDefaults = notificationDefaults
        if let data = notificationDefaults.data(forKey: .notifications),
            let inbox = try? JSONDecoder().decode(NotificationInbox.self, from: data)
        {
            self.inbox = inbox
        }
        self.fileAccess = FileAccessController(engine: engine, directory: dataDirectory)
        if ProcessInfo.processInfo.environment["STING_PROFILE_OFFLINE"] != "1" {
            Task { await self.fileAccess.restore() }
        }
        refreshSettings()
        settings.observe(self) { [weak self] in self?.refreshSettings() }
        if ProcessInfo.processInfo.environment["STING_PROFILE_OFFLINE"] != "1" {
            restoring = Task { [weak self] in await self?.restoreConnections() }
        }
        // Start reading immediately while the main actor creates the window.
        // Only publishing the prepared snapshot needs the UI actor.
        subscription = Task.detached(priority: .userInitiated) { [weak self, indexBuilder] in
            let updates = await engine.snapshots()
            for await snapshot in updates {
                guard let self else { return }
                StartupTrace.mark("snapshot-received")
                let prepared = await indexBuilder.prepare(snapshot)
                StartupTrace.mark("snapshot-indexed")
                let error = await engine.lastError()
                await self.receive(
                    snapshot, index: prepared.index, structureRevision: prepared.structureRevision,
                    tubeGraphs: prepared.tubeGraphs, error: error)
            }
        }
    }
    private func receive(
        _ snapshot: WorkspaceSnapshot, index: WorkspaceIndex, structureRevision: Int,
        tubeGraphs: [String: AgentTubeGraph], error: String?
    ) {
        if receivedFirstSnapshot,
            let failed = snapshot.nodes.first(where: {
                $0.status == .failed && $0.actionResult?.failure != .denied
                    && self.snapshot.node($0.id)?.status != .failed
            })
        {
            attentionNodeID = failed.id
            attentionReason = failed.title
        }
        if receivedFirstSnapshot {
            updateInbox {
                $0.recordTransitions(
                    from: self.snapshot, to: snapshot,
                    viewedResourceID: NSApp.isActive ? selectedID : nil)
            }
        }
        let isInitialSnapshot = !receivedFirstSnapshot
        receivedFirstSnapshot = true
        self.index = index
        self.structureRevision = structureRevision
        self.tubeGraphs = tubeGraphs
        self.snapshot = snapshot
        if isInitialSnapshot, selectedID == nil,
            let folder = snapshot.nodes.first(where: {
                $0.remoteFileSource == nil && [NodeKind.folder, .project].contains($0.content.kind)
                    && $0.filePath == workingDirectory
                    && index.ancestors(of: $0.id).contains(where: { $0.content.isLocalMachine })
            })
        {
            selectedID = folder.id
        }
        var selection = treeSelection
        selection.retain(Set(snapshot.nodes.map(\.id)))
        applySelection(selection)
        selectSpawnedAgent()
        if let id = activeHostRequestID,
            !(snapshot.hostRequests ?? []).contains(where: { $0.id == id })
        {
            approvalWindow?.close()
        }
        processHostRequests()
        if selectedID != nil && snapshot.node(selectedID) == nil {
            selectedID = snapshot.nodes.first?.id
        }
        if let error { self.error = "Could not save workspace: \(error)" }
    }
    var selected: ResourceNode? { index.node(selectedID) }
    private var defaultParentID: String? {
        selected?.id ?? snapshot.localMachine?.id ?? snapshot.primaryWorkspace?.id
    }
    var activeCount: Int { snapshot.nodes.filter { $0.status == .running }.count }

    var previewFailures: [String: String] = [:] {
        didSet { if previewFailures != oldValue { notify() } }
    }
    private(set) var previewLoading = Set<String>() {
        didSet { if previewLoading != oldValue { notify() } }
    }
    @discardableResult func discover(_ id: String, reportError: Bool = true) async -> Bool {
        guard previewLoading.insert(id).inserted else { return false }
        defer { previewLoading.remove(id) }
        let path: String?
        switch snapshot.node(id)?.content {
        case .directory(let value), .project(let value), .artifact(let value),
            .textFile(let value, _):
            path = value
        default: path = nil
        }
        let localPath = snapshot.node(id)?.remoteFileSource == nil ? path : nil
        do {
            try await withFileAccess(path: localPath) { try await self.engine.discover(id) }
            previewFailures.removeValue(forKey: id)
            return true
        } catch is CancellationError {
            if !reportError {
                previewFailures[id] = "File access was cancelled. Try again when you’re ready."
            }
            return false
        } catch {
            if !reportError {
                previewFailures[id] = error.localizedDescription
                return false
            }
            self.error =
                "Could not open \(snapshot.node(id)?.title ?? "folder"): \(error.localizedDescription)"
            return false
        }
    }
    func openDocument(_ id: String) async throws -> EditableDocument? {
        try await withFileAccess(path: snapshot.node(id)?.filePath) {
            try await self.engine.openDocument(id)
        }
    }
    func openBinary(_ id: String) async throws -> BinaryDocument {
        try await withFileAccess(path: snapshot.node(id)?.filePath) {
            try await self.engine.openBinary(id)
        }
    }
    func removeResources(_ plan: RemovalSelection) async throws {
        _ = try await withFileAccess(paths: plan.filePaths) {
            try await self.engine.send(.removeMany(ids: Array(plan.selectedIDs)))
        }
    }
    func saveDocument(_ document: EditableDocument, text: String) async throws -> EditableDocument {
        try await withFileAccess(path: document.path) {
            try await self.engine.saveDocument(document, text: text)
        }
    }
    func saveBinary(_ document: BinaryDocument, data: Data) async throws -> BinaryDocument {
        try await withFileAccess(path: document.path) {
            try await self.engine.saveBinary(document, data: data)
        }
    }
    private func withFileAccess<T: Sendable>(path: String?, operation: () async throws -> T)
        async throws -> T
    {
        try await withFileAccess(paths: path.map { [$0] } ?? [], operation: operation)
    }
    private func withFileAccess<T: Sendable>(paths: [String], operation: () async throws -> T)
        async throws -> T
    {
        var retried = Set<String>()
        while true {
            do { return try await operation() } catch {
                guard WorkspaceError.isFileAccessDenied(error), !paths.isEmpty else { throw error }
                let path =
                    paths.first(where: { error.localizedDescription.contains($0) }) ?? paths.first(
                        where: { !retried.contains($0) }) ?? paths[0]
                if retried.contains(path), !(await fileAccess.recoverAfterDeniedRetry(for: path)) {
                    throw CancellationError()
                }
                guard try await fileAccess.request(for: path) else { throw CancellationError() }
                retried.insert(path)
            }
        }
    }
    func send(_ command: WorkspaceCommand, select: Bool = false) {
        Task {
            do {
                let id = try await execute(command)
                if select, let id { selectedID = id }
            } catch { self.error = error.localizedDescription }
        }
    }
    func execute(_ command: WorkspaceCommand) async throws -> String? {
        let requestProvider: String?
        switch command {
        case .startTask(_, _, let provider, _, _): requestProvider = provider
        case .spawnAgent(let request): requestProvider = request.objective == nil ? nil : request.providerID
        case .send(_, _, let provider, _, _, _, _): requestProvider = provider
        case .queueMessage(let message): requestProvider = message.providerID
        default: requestProvider = nil
        }
        if requestProvider == ConnectionRole.general.routingID || requestProvider == ConnectionRole.vision.routingID {
            try await configureDefaultPools()
        }
        if requestProvider == BuiltinProvider.chatGPTPlan.rawValue {
            // Only short-lived access tokens cross the private daemon channel.
            try await engine.configureConnectionPool(
                id: BuiltinProvider.chatGPTPlan.rawValue,
                credentials: chatGPT.poolCredentials(
                    model: savedChatGPTModel, roundRobin: true).map { credential in
                        var value = credential; value.routing = connectionRouting; return value
                    }.sorted { connectionRank($0.accountID ?? "") < connectionRank($1.accountID ?? "") })
        }
        if case .queueMessage(var message) = command {
            // Configure the Decisions role alongside the main provider even when Auto is off.
            try await configureDefaultPools()
            message.approvalMode = approvalMode
            message.options = message.options ?? inferenceOptions
            return try await engine.send(.queueMessage(message))
        }
        if case .send(
            let parent, let text, let provider, let ids, _, let options, let conversationParentID) =
            command
        {
            return try await engine.send(
                .send(
                    parentID: parent, text: text, providerID: provider, contextIDs: ids,
                    approvalMode: approvalMode, options: options ?? inferenceOptions,
                    conversationParentID: conversationParentID))
        }
        return try await engine.send(command)
    }
    func perform(_ action: CommandID, in requestedWindow: NSWindow? = nil) {
        let window = requestedWindow ?? NSApp.keyWindow
        guard CommandFocusPolicy.allows(action, in: FocusManager.context(in: window)) else {
            return
        }
        if let workspace = window?.firstResponder as? MetalWorkspaceView, workspace.lineNumberCapture.isActive {
            workspace.resetNavigationKeys()
        }
        if action == .repeatLast {
            let candidates = [window, NSApp.mainWindow].compactMap { $0 } + NSApp.orderedWindows
            let workspace = candidates.lazy.compactMap { window in
                (window.contentView as? MetalWorkspaceView)
                    ?? ((window.contentView as? GlassHost)?.content as? MetalWorkspaceView)
            }.first
            workspace?.repeatLastChange()
            return
        }
        if ![CommandID.remove, .removeLine, .rename, .folder, .workspace].contains(action) {
            repeatCommand.record(action)
        }
        if [CommandID.textSizeIncrease, .textSizeIncreasePlus, .textSizeDecrease, .textSizeReset]
            .contains(action)
        {
            DesktopAppearance.shared.update {
                if action == .textSizeReset {
                    $0.textScale = 1
                } else {
                    $0.adjustTextScale(by: action == .textSizeDecrease ? -0.1 : 0.1)
                }
            }
            announce("Text size: \(Int((DesktopAppearance.shared.value.textScale*100).rounded()))%")
            return
        }
        if action == .resetLayout || action == .bufferCommand
            || PaneFocusCommand(rawValue: action.rawValue) != nil
            || TabCommand(rawValue: action.rawValue) != nil
            || PaneResizeCommand(rawValue: action.rawValue) != nil
            || PaneMoveCommand(rawValue: action.rawValue) != nil
        {
            // Shared stores must route to the focused workspace, rather than
            // the last window that registered a pane callback.
            let candidates = [window, NSApp.mainWindow].compactMap { $0 } + NSApp.orderedWindows
            let workspace = candidates.lazy.compactMap { window -> MetalWorkspaceView? in
                (window.contentView as? MetalWorkspaceView)
                    ?? ((window.contentView as? GlassHost)?.content as? MetalWorkspaceView)
            }.first
            if let workspace { workspace.performPaneAction(action) } else { onPaneAction?(action) }
            return
        }
        if action == .themeGlass {
            DesktopAppearance.shared.update { $0.glass = true }
            announce("Glass on")
            return
        }
        if action == .glassOpacity {
            DesktopAppearance.shared.update { $0.glass = true }
            onGlassOpacity?()
            return
        }
        if action == .glassBlur {
            DesktopAppearance.shared.update { $0.toggleGlassBlur() }
            announce(
                DesktopAppearance.shared.value.blursBackground
                    ? "Background blur on" : "Background blur off")
            return
        }
        if [CommandID.glassOpacityIncrease, .glassOpacityDecrease, .glassOpacityReset].contains(
            action)
        {
            DesktopAppearance.shared.update {
                $0.glass = true
                if action == .glassOpacityReset {
                    $0.glassOpacity = nil
                } else {
                    $0.adjustGlassOpacity(by: action == .glassOpacityIncrease ? 0.05 : -0.05)
                }
            }
            announce(
                "Glass opacity: \(Int((DesktopAppearance.shared.value.surfaceOpacity*100).rounded()))%"
            )
            return
        }
        if let theme = ColorTheme(commandID: action) {
            DesktopAppearance.shared.update { $0.selectTheme(theme) }
            announce("Theme: \(theme.title)")
            return
        }
        if action == .styleGlass {
            DesktopAppearance.shared.update { $0.toggleGlass() }
            announce(
                DesktopAppearance.shared.value.glass
                    ? (NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                        ? "Glass on · macOS Reduce Transparency is enabled" : "Glass on")
                    : "Glass off")
            return
        }
        if action == .styleRoundedPanes {
            DesktopAppearance.shared.update { $0.roundedPanes.toggle() }
            return
        }
        if action == .styleRounded {
            DesktopAppearance.shared.update { $0.rounded.toggle() }
            return
        }
        switch action {
        case .newTask:
            let provider = provider(for: selectedID)
            guard provider != BuiltinProvider.unconfigured.rawValue else {
                showProxies = true
                return
            }
            guard let selectedParent = selectedID ?? snapshot.primaryWorkspace?.id else { return }
            let previousTask = AgentTask.owner(of: selectedParent, index: index)
            let parent = previousTask?.parentID ?? selectedParent
            let context = (previousTask?.task?.contextIDs ?? [parent]).filter {
                index.node($0) != nil
            }
            do {
                taskStartWindow = try TaskStartWindow(
                    connection: provider, context: snapshot.node(parent)?.title ?? "Workspace",
                    failed: { [weak self] error in
                        self?.recordNotice(
                            kind: .error, title: "Task didn’t start",
                            detail: error.localizedDescription)
                    }
                ) { [weak self] objective in
                    guard let self else { return }
                    guard
                        let task = try await self.execute(
                            .startTask(
                                parentID: parent, objective: objective, providerID: provider,
                                contextIDs: context, approvalMode: self.approvalMode))
                    else { throw WorkspaceError.invalid("The task did not start.") }
                    self.activeTaskID = task
                    self.settings.update { $0.navigationPresentation = .tube }
                    self.selectedID = task
                    self.onNavigationChanged?()
                    self.onTaskSelected?()
                }
                taskStartWindow?.showWindow(nil)
            } catch { self.error = error.localizedDescription }
        case .navigationTree, .navigationTube, .navigationToggle:
            settings.update { value in
                value.navigationPresentation =
                    action == .navigationTree
                    ? .tree
                    : (action == .navigationTube
                        ? .tube : (value.navigationPresentation == .tree ? .tube : .tree))
            }
            onNavigationChanged?()
        case .newAgent:
            showAgentStart()
        case .debugFPS: onToggleFPS?()
        case .debugCopy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(
                onDebugReport?() ?? "Workspace is not open.", forType: .string)
            announce("Debug report copied")
        case .notifications: onShowNotifications?()
        case .palette: onShowPalette?()
        case .conversation:
            if let onNewConversation {
                onNewConversation()
            } else {
                createConversation(
                    parentID: ConversationPlacement.parent(
                        selectedID: selectedID, snapshot: snapshot))
            }
        case .workspace:
            prompt(title: "New workspace", initial: "Untitled workspace") { [weak self] title in
                self?.repeatCommand.record(.workspace)
                self?.send(.create(parentID: nil, title: title, content: .workspace), select: true)
            }
        case .addToWorkspace:
            chooseWorkspaceForSelectedFolder()
        case .folder:
            prompt(title: "New group", initial: "Untitled group") { [weak self] title in
                guard let self else { return }
                repeatCommand.record(.folder)
                self.send(
                    .create(parentID: self.selectedID, title: title, content: .folder), select: true
                )
            }
        case .rename:
            guard let selected else { return }
            prompt(title: "Rename item", initial: selected.title) { [weak self] title in
                guard let self else { return }
                repeatCommand.record(.rename)
                if let path = selected.meetingSource?.historyPath, selected.content == .conversation
                {
                    Task {
                        do {
                            let url = URL(fileURLWithPath: path)
                            let history = DictationHistory(
                                directory: url.deletingLastPathComponent())
                            _ = try await history.renameMeeting(title, for: url)
                            let entry = try await history.readEntry(url)
                            try await publishMeeting(entryURL: url, entry: entry)
                        } catch { self.error = error.localizedDescription }
                    }
                } else {
                    send(.rename(id: selected.id, title: title))
                }
            }
        case .split, .splitDown, .closePane, .tree, .bufferCommand:
            if let onPaneAction {
                onPaneAction(action)
            } else {
                secondaryID = secondaryID == nil ? selectedID : nil
            }
        case .window: if let selectedID { onOpenWindow?(selectedID) }
        case .inspector: showInspector.toggle()
        case .sidebar: showSidebar.toggle()
        case .sidebarSwap:
            DesktopAppearance.shared.update { $0.sidebarPlacement = $0.sidebarPlacement.opposite }
        case .filesHidden:
            showHiddenFiles.toggle()
            announce(showHiddenFiles ? "Hidden files shown" : "Hidden files hidden")
        case .guides: showTreeGuides.toggle()
        case .`import`: importFiles()
        case .directory: chooseDirectory()
        case .terminal:
            do {
                let location = try CommandLocation.validated(
                    resourceID: selectedID, index: index, localFallback: workingDirectory)
                let ancestors = selectedID.map { index.ancestors(of: $0) } ?? []
                let parent =
                    (ancestors + [selected].compactMap { $0 }).last {
                        [NodeKind.conversation, .project, .machine, .workspace, .folder]
                            .contains($0.content.kind)
                    }?.id ?? defaultParentID
                send(
                    .terminal(
                        parentID: parent, directory: location.directory,
                        executionTargetID: location.targetID), select: true)
            } catch { self.error = error.localizedDescription }
        case .connect: if let selectedID { send(.connect(id: selectedID), select: true) }
        case .disconnect:
            if let id = selectedRemoteMachine() { send(.cancel(id: id)) }
        case .removeRemote:
            if let id = selectedRemoteMachine() { requestRemoval([id]) }
        case .restoreSSH:
            Task {
                do {
                    _ = try await engine.send(.restoreSSH)
                    if let id = snapshot.localMachine?.id { try await engine.discover(id) }
                    announce("Removed SSH connections restored")
                } catch { self.error = error.localizedDescription }
            }
        case .cancel: if let selectedID { send(.cancel(id: selectedID)) }
        case .undo: send(.undo, select: true)
        case .remove, .removeLine:
            requestRemoval(Array(selectedIDs), repeatCount: max(1, selectedIDs.count))
        case .voiceEnable: onEnableDictation?()
        case .meetingStart: onStartMeeting?()
        case .voiceStop: onStopVoice?()
        case .voiceAccess: onRequestMicrophone?()
        case .voiceTypingAccess: onRequestTypingAccess?()
        case .fileAccess:
            let path = selected?.filePath ?? workingDirectory
            Task {
                do {
                    if try await fileAccess.request(for: path) { announce("Folder access granted") }
                } catch { self.error = error.localizedDescription }
            }
        case .focus: onInsert?()
        case .composer, .askAI:
            composerFocus += 1
            onShowComposer?()
        case .save: onSaveDocument?()
        case .minimizeWindow: NSApp.keyWindow?.miniaturize(nil)
        case .zoomWindow: NSApp.keyWindow?.zoom(nil)
        case .closeWindow: NSApp.keyWindow?.performClose(nil)
        case .keymap, .settings: onEditKeymap?()
        case .discover, .refresh:
            if let id = defaultParentID {
                Task {
                    if await discover(id) {
                        announce("Refreshed \(snapshot.node(id)?.title ?? "resources")")
                    }
                }
            }
        case .proxies: showProxies = true
        case .slots: onSlots?()
        case let action where ResourceViewKind(commandID: action) != nil:
            if let kind = ResourceViewKind(commandID: action) { onViewKind?(kind) }
        default: break
        }
    }
    func selectTask(_ id: String) {
        guard let task = snapshot.node(id)?.task else { return }
        activeTaskID = id
        selectedID = task.coordinatorID ?? id
        onTaskSelected?()
        notify()
    }
    private func selectedRemoteMachine() -> String? {
        guard
            let location = try? CommandLocation.validated(
                resourceID: selectedID, index: index, localFallback: workingDirectory),
            location.isRemote, let id = location.targetID
        else {
            error = "Select a remote machine or one of its items first."
            return nil
        }
        return id
    }
    func requestRemoval(_ ids: [String], repeatCount: Int = 1, onRemoved: (() -> Void)? = nil) {
        guard !ids.isEmpty else { return }
        Task {
            do {
                let plan = try RemovalSelection(ids: ids, snapshot: snapshot)
                let prompt = RemovalPrompt(selection: plan, snapshot: snapshot)
                guard
                    await approve(
                        title: prompt.title, message: prompt.message, confirmLabel: prompt.action,
                        destructive: true, removal: prompt)
                else { return }
                try await removeResources(plan)
                repeatCommand.record(.removeLine, count: repeatCount)
                if let current = selectedID, plan.removedIDs.contains(current) { selectedID = nil }
                onRemoved?()
                announce(
                    "Removed \(plan.nodes.count) \(plan.nodes.count==1 ? "item":"items") · ⌘Z to undo"
                )
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
    func commandState(_ id: CommandID) -> String? {
        let appearance = DesktopAppearance.shared.value
        switch id {
        case .navigationToggle: return settings.value.navigationPresentation.title
        case .navigationTree:
            return settings.value.navigationPresentation == .tree ? "Selected" : nil
        case .navigationTube:
            return settings.value.navigationPresentation == .tube ? "Selected" : nil
        case .styleGlass: return appearance.glass ? "On" : "Off"
        case .glassOpacity: return "\(Int((appearance.surfaceOpacity*100).rounded()))%"
        case .glassBlur: return appearance.blursBackground ? "On" : "Off"
        case .styleRoundedPanes: return appearance.roundedPanes ? "On" : "Off"
        case .styleRounded: return appearance.rounded ? "On" : "Off"
        case .filesHidden: return showHiddenFiles ? "Shown" : "Hidden"
        case .guides: return showTreeGuides ? "On" : "Off"
        case .sidebar: return showSidebar ? "Shown" : "Hidden"
        case .sidebarSwap: return DesktopAppearance.shared.value.sidebarPlacement.title
        case .inspector: return showInspector ? "Shown" : "Hidden"
        default:
            if id.rawValue == "theme." + appearance.theme.rawValue { return "Current" }
            return nil
        }
    }
    private func refreshSettings() {
        let keymap = settings.value.keyboard
        if commandRegistry.keymap.bindings != keymap.bindings {
            do {
                commandRegistry = try commandRegistry.applying(keymap)
                DesktopCommands.registry = commandRegistry
                onKeymapChanged?()
            } catch { self.error = error.localizedDescription }
        } else {
            DesktopCommands.registry = commandRegistry
        }
        notify()
    }
    func savedConnection(for preset: ConnectionPreset) -> ProxyEndpoint? {
        connections.entries.first(where: { $0.id == editingConnectionID && $0.name == preset.title }
        )?.endpoint
    }
    func connectProxy(name: String, endpoint: ProxyEndpoint) async throws {
        let accountID = editingConnectionID, label = editingConnectionLabel
        await restoring?.value
        await beginConnectionEdit()
        defer { endConnectionEdit() }
        try Task.checkCancellation()
        _ = try endpoint.url("models")
        guard !endpoint.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkspaceError.invalid("Enter a model ID")
        }
        try await engine.configureProxy(
            id: name, baseURL: endpoint.baseURL, model: endpoint.model, style: endpoint.style,
            key: endpoint.apiKey, authentication: endpoint.authentication)
        var saved = connections
        var entry = ConnectionVault.Entry(name: name, endpoint: endpoint)
        entry.accountID = accountID ?? UUID().uuidString
        entry.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if entry.label?.isEmpty != false {
            entry.label = "Account \(saved.entries.filter { $0.name==name }.count+1)"
        }
        if saved.preferredAccounts == nil { saved.preferredAccounts = [:] }
        saved.preferredAccounts?[name] = entry.id
        if let old = saved.entries.first(where: { $0.id == entry.id }) {
            entry.enabled = old.enabled
        }
        saved.upsert(entry)
        for role in [ConnectionRole.general] where saved.defaults?[role.rawValue]?.accountID == "api:" + entry.id {
            saved.defaults?[role.rawValue]?.model = endpoint.model
        }
        editingConnectionID = entry.id
        try await vault.save(saved)
        connections = saved
        if !connectedProviders.contains(name) { connectedProviders.append(name) }
        try await configureSavedPools()
        selectedProvider = name
        connectedModel = endpoint.model
        recordNotice(kind: .connection, title: "Connected to \(name)", detail: endpoint.model)
        announce("Connected to \(name) · \(endpoint.model)")
    }
    func signInChatGPT(progress: @escaping @Sendable (String) async -> Void = { _ in }) async throws
        -> [String]
    {
        chatGPTEmail = try await chatGPT.signIn(
            addAccount: true,
            openBrowser: { url in
                let opened = await MainActor.run { NSWorkspace.shared.open(url) }
                guard opened else {
                    throw WorkspaceError.invalid(
                        "macOS could not open the browser. Check your default browser setting and retry."
                    )
                }
            }, progress: progress)
        await refreshAccountRows()
        await progress("Signed in. Loading the models available to your account…")
        return try await chatGPT.models()
    }
    func useChatGPT(model: String) async throws {
        await restoring?.value
        await beginConnectionEdit()
        defer { endConnectionEdit() }
        try Task.checkCancellation()
        await chatGPT.selectModel(model)
        try await engine.connectChatGPT(session: chatGPT.inferenceSession(model: model))
        var saved = connections
        saved.selected = BuiltinProvider.chatGPTPlan.rawValue
        saved.chatGPTModel = model
        try await vault.save(saved)
        connections = saved
        if !connectedProviders.contains(BuiltinProvider.chatGPTPlan.rawValue) {
            connectedProviders.append(BuiltinProvider.chatGPTPlan.rawValue)
        }
        await refreshAccountRows()
        try await configureSavedPools()
        selectedProvider = BuiltinProvider.chatGPTPlan.rawValue
        connectedModel = model
        recordNotice(kind: .connection, title: "ChatGPT connected", detail: model)
        announce("ChatGPT connected · \(model)")
    }
    func testChatGPT(model: String) async throws -> String {
        let session = try await chatGPT.inferenceSession(model: model)
        let provider = try ChatGPTSessionProvider(session: session)
        let request = ModelRequest(messages: [
            .init(role: .user, content: "Reply exactly OK. Do not call tools.")
        ])
        var text = ""
        for try await event in provider.stream(request) {
            if case .text(let delta) = event { text += delta }
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkspaceError.invalid("The direct ChatGPT test returned no text.")
        }
        return
            "\(model) replied: \(String(text.prefix(120))). No conversation history, tools, thinking or speed overrides were sent."
    }
    private var modelCatalogs: [String: [ModelDescriptor]] = [:]
    private var modelPreferences: [String: InferenceOptions] { settings.value.inferenceOptions }
    private var modelPreferenceKey: String { selectedProvider + ":" + connectedModel }
    var currentModel: ModelDescriptor {
        if let known = modelCatalogs[selectedProvider]?.first(where: { $0.id == connectedModel }) {
            return known
        }
        let endpoint =
            selectedProvider == BuiltinProvider.chatGPTPlan.rawValue
            ? ProxyEndpoint(
                baseURL: "https://api.openai.com/v1", model: connectedModel, style: .responses)
            : connections.entries.first(where: { $0.name == selectedProvider })?.endpoint
        return endpoint.map { ModelDescriptor.documented(id: connectedModel, endpoint: $0) }
            ?? ModelDescriptor(id: connectedModel)
    }
    var inferenceOptions: InferenceOptions {
        currentModel.validated(modelPreferences[modelPreferenceKey] ?? InferenceOptions())
    }
    var availableModels: [ModelDescriptor] {
        if let catalog = modelCatalogs[selectedProvider] {
            return catalog.filter { $0.id != GeminiDecisionClient.modelID }
        }
        if let endpoint = connections.entries.first(where: { $0.name == selectedProvider })?
            .endpoint,
            !endpoint.suggestedModelIDs.isEmpty
        {
            var ids = endpoint.suggestedModelIDs
            if !connectedModel.isEmpty, !ids.contains(connectedModel) { ids.append(connectedModel) }
            return ids.filter { $0 != GeminiDecisionClient.modelID }
                .map { ModelDescriptor.documented(id: $0, endpoint: endpoint) }
        }
        return connectedModel.isEmpty || connectedModel == GeminiDecisionClient.modelID ? [] : [currentModel]
    }
    func setInferenceOptions(_ value: InferenceOptions) {
        let key = modelPreferenceKey
        let options = currentModel.validated(value)
        settings.update { $0.inferenceOptions[key] = options }
    }
    func loadModelCatalog() async throws {
        let provider = selectedProvider
        let models: [ModelDescriptor]
        if provider == BuiltinProvider.chatGPTPlan.rawValue {
            models = try await chatGPT.catalog()
        } else if let entry = connections.entries.first(where: { $0.name == provider }) {
            if !entry.endpoint.suggestedModelIDs.isEmpty {
                var ids = entry.endpoint.suggestedModelIDs
                if !entry.model.isEmpty, !ids.contains(entry.model) { ids.append(entry.model) }
                models = ids.map { ModelDescriptor.documented(id: $0, endpoint: entry.endpoint) }
            } else {
                models = try await ProxyModelProvider(endpoint: entry.endpoint).catalog()
            }
        } else {
            return
        }
        modelCatalogs[provider] = models
        notify()
    }
    func selectInferenceModel(_ model: String) {
        let provider = selectedProvider
        guard availableModels.contains(where: { $0.id == model }) else { return }
        Task {
            await restoring?.value
            await beginConnectionEdit()
            defer { endConnectionEdit() }
            do {
                try Task.checkCancellation()
                var saved = connections
                if provider == BuiltinProvider.chatGPTPlan.rawValue {
                    saved.chatGPTModel = model
                    await chatGPT.selectModel(model)
                } else if let index = saved.entries.firstIndex(where: { $0.name == provider }) {
                    for account in saved.entries.indices
                    where saved.entries[account].name == provider {
                        saved.entries[account].model = model
                    }
                    let entry = saved.entries[index]
                    try await engine.configureProxy(
                        id: entry.name, baseURL: entry.baseURL, model: model, style: entry.style,
                        key: entry.key, authentication: entry.authentication)
                }
                if let selected = saved.defaults?[ConnectionRole.general.rawValue] {
                    let matches = provider == BuiltinProvider.chatGPTPlan.rawValue
                        ? selected.accountID.hasPrefix("chat:")
                        : saved.entries.contains { "api:" + $0.id == selected.accountID && $0.name == provider }
                    if matches { saved.defaults?[ConnectionRole.general.rawValue]?.model = model }
                }
                try await vault.save(saved)
                connections = saved
                try await configureSavedPools()
                if provider == selectedProvider { connectedModel = model }
            } catch { self.error = error.localizedDescription }
        }
    }
    func selectProvider(_ name: String) {
        guard connectedProviders.contains(name) else { return }
        Task {
            await restoring?.value
            await beginConnectionEdit()
            defer { endConnectionEdit() }
            do {
                try Task.checkCancellation()
                guard connectedProviders.contains(name) else { return }
                var saved = connections
                saved.selected = name
                if saved.defaults != nil {
                    if name == BuiltinProvider.chatGPTPlan.rawValue, let account = chatGPTAccounts.first(where: { $0.enabled }) {
                        saved.defaults?[ConnectionRole.general.rawValue] = .init(accountID: "chat:" + account.id, model: savedChatGPTModel)
                    } else if let entry = saved.entries.first(where: { $0.name == name && ($0.enabled ?? true) }) {
                        saved.defaults?[ConnectionRole.general.rawValue] = .init(accountID: "api:" + entry.id, model: entry.model)
                    }
                }
                try await vault.save(saved)
                connections = saved
                selectedProvider = name
                connectedModel =
                    name == BuiltinProvider.chatGPTPlan.rawValue
                    ? (connections.chatGPTModel ?? "")
                    : (saved.entries.first { $0.name == name }?.model ?? "")
                try await configureDefaultPools()
            } catch { self.error = error.localizedDescription }
        }
    }
    private var meetingPublication: Task<Void, any Error>?
    /// Synchronize saved data only. Opening a meeting requires a separate user action.
    func publishMeeting(entryURL: URL, entry: DictationHistory.Entry)
        async throws
    {
        let previous = meetingPublication
        let task = Task { [self] in
            _ = try? await previous?.value
            try await writeMeetingResource(entryURL: entryURL, entry: entry)
        }
        meetingPublication = task
        try await task.value
    }
    private func writeMeetingResource(entryURL: URL, entry: DictationHistory.Entry)
        async throws
    {
        let history = DictationHistory(directory: entryURL.deletingLastPathComponent())
        let clips: [MeetingAudioClip]
        if let segments = entry.diarization?.segments, !segments.isEmpty,
            entry.meeting?.isRecording != true,
            let audio = try await history.audioURL(for: entryURL)
        {
            clips = try await importIO.run {
                try MeetingAudioClips.export(
                    audio: audio, segments: segments,
                    directory: entryURL.deletingPathExtension().appendingPathExtension("clips"))
            }
        } else {
            clips = []
        }
        let (root, children) = MeetingConversation.project(
            entry: entry, historyURL: entryURL,
            clips: clips, parentID: defaultParentID)
        _ = try await engine.send(.syncMeeting(root: root, children: children))
        for _ in 0..<40 where snapshot.node(root.id) == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    func renameMeetingSpeaker(messageID: String) {
        guard let node = snapshot.node(messageID), let participant = node.participant,
            let path = node.meetingSource?.historyPath
        else { return }
        prompt(title: "Rename speaker", initial: participant.name, allowsEmpty: true) {
            [weak self] name in
            Task { [weak self] in
                guard let self else { return }
                do {
                    let url = URL(fileURLWithPath: path)
                    let history = DictationHistory(directory: url.deletingLastPathComponent())
                    _ = try await history.renameSpeaker(participant.id, name: name, for: url)
                    let entry = try await history.readEntry(url)
                    try await publishMeeting(entryURL: url, entry: entry)
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    func guessSpeakerNames(_ transcriptJSON: String) async throws -> String {
        let provider: any ModelProvider
        if selectedProvider == BuiltinProvider.chatGPTPlan.rawValue {
            provider = try await ChatGPTSessionProvider(
                session: chatGPT.inferenceSession(model: connectedModel))
        } else if let entry = connections.entries.first(where: { $0.name == selectedProvider }) {
            provider = ProxyModelProvider(endpoint: entry.endpoint)
        } else {
            throw WorkspaceError.invalid("Connect and select a model in Settings to suggest names.")
        }
        return try await SpeakerNameInference.infer(transcriptJSON, using: provider)
    }

    func cleanupDictation(
        _ text: String, mode: VoiceCleanupMode,
        onPartial: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        guard mode.shouldClean(text) else { return text }
        let preferences = settings.value
        let model = mode == .ultrafast ? "gpt-6.1-sol" : "gpt-6-luna"
        let provider: any ModelProvider
        if let entry = connections.entries.first(where: {
            URL(string: $0.baseURL)?.host == "api.openai.com" && $0.style == .responses
        }) {
            var endpoint = entry.endpoint
            endpoint.model = model
            provider = ProxyModelProvider(endpoint: endpoint)
        } else if await chatGPT.connectedEmail() != nil {
            provider = try await ChatGPTSessionProvider(
                session: chatGPT.inferenceSession(model: model))
        } else {
            throw WorkspaceError.invalid(
                "Connect OpenAI or ChatGPT in Settings to use dictation cleanup.")
        }
        return try await DictationTextCleanup.clean(
            text, using: provider,
            options: DictationTextCleanup.options(for: mode == .ultrafast ? .ultrafast : .fast),
            prompt: preferences.dictationPrompt, customPrompt: preferences.dictationCustomPrompt,
            onPartial: onPartial)
    }

    func changeCredentialStorage(_ mode: CredentialStore.Mode? = nil) async throws {
        try await chatGPT.requireIdleCredentialStorage()
        if let mode {
            try CredentialStore.shared.select(mode)
        } else {
            try CredentialStore.shared.importKeychain()
        }
        try await chatGPT.reloadCredentials()
        connectedProviders = []
        await restoreConnections()
        notify()
    }

    private func restoreConnections() async {
        do {
            connections = try await vault.load()
            for entry in connections.entries {
                try await engine.configureProxy(
                    id: entry.name, baseURL: entry.baseURL, model: entry.model, style: entry.style,
                    key: entry.key, authentication: entry.authentication)
                connectedProviders.append(entry.name)
            }
            chatGPTEmail = await chatGPT.connectedEmail()
            var model = connections.chatGPTModel ?? ""
            if chatGPTEmail != nil {
                if model.isEmpty { model = try await chatGPT.models().first ?? "" }
                if !model.isEmpty {
                    connections.chatGPTModel = model
                    if connections.selected == BuiltinProvider.unconfigured.rawValue {
                        connections.selected = BuiltinProvider.chatGPTPlan.rawValue
                    }
                    try await vault.save(connections)
                    try await engine.connectChatGPT(session: chatGPT.inferenceSession(model: model))
                }
                connectedProviders.append(BuiltinProvider.chatGPTPlan.rawValue)
            }
            await refreshAccountRows()
            try await configureSavedPools()
            // Recover an older saved login even before the selection ledger existed.
            let name =
                connections.selected == BuiltinProvider.unconfigured.rawValue && chatGPTEmail != nil
                ? BuiltinProvider.chatGPTPlan.rawValue : connections.selected
            if connectedProviders.contains(name) {
                selectedProvider = name
                connectedModel =
                    name == BuiltinProvider.chatGPTPlan.rawValue
                    ? model : (connections.entries.first { $0.name == name }?.model ?? "")
            }
            if let selection = connectionDefaults[ConnectionRole.general.rawValue] {
                if selection.accountID.hasPrefix("chat:") { selectedProvider = BuiltinProvider.chatGPTPlan.rawValue }
                else if let entry = connections.entries.first(where: { "api:" + $0.id == selection.accountID }) { selectedProvider = entry.name }
                connectedModel = selection.model
            }
        } catch { self.error = error.localizedDescription }
    }
    func announce(_ message: String) {
        toastTask?.cancel()
        toast = message
        toastTask = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { toast = nil }
        }
    }
    private func processHostRequests() {
        guard hostRequestTask == nil, !(snapshot.hostRequests ?? []).isEmpty else { return }
        hostRequestTask = Task { [weak self] in
            guard let self else { return }
            defer { self.hostRequestTask = nil }
            while let request = self.snapshot.hostRequests?.first {
                if self.approvalWindow != nil {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    continue
                }
                self.activeHostRequestID = request.id
                let approved: Bool
                switch request.kind {
                case .approval(let spec, let call, _):
                    let risk = self.snapshot.nodes.first {
                        $0.actionCall?.id == call.id && $0.parentID == request.operationID
                    }?.actionRisk
                    let assessment = risk.map { "\($0.level.rawValue): \($0.reason)\n\n" } ?? ""
                    if spec.name == BuiltinAction.resourceRemove.rawValue,
                        let ids = call.arguments[ActionField.resourceIDs.rawValue]?.strings,
                        let plan = try? RemovalSelection(ids: ids, snapshot: self.snapshot)
                    {
                        let prompt = RemovalPrompt(selection: plan, snapshot: self.snapshot)
                        approved = await self.approve(
                            title: prompt.title, message: assessment + prompt.message,
                            confirmLabel: prompt.action, destructive: true, removal: prompt)
                    } else {
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [
                            .prettyPrinted, .sortedKeys, .withoutEscapingSlashes,
                        ]
                        let arguments = String(
                            decoding: (try? encoder.encode(call.arguments)) ?? Data(), as: UTF8.self
                        )
                        approved = await self.approve(
                            title: "Allow \(spec.name)?",
                            message: assessment + spec.description + "\n\n" + arguments,
                            preformatted: true)
                    }
                case .present(let id, let view):
                    approved = self.onPresentResource?(id, view) ?? false
                case .arrange(let arrangement):
                    approved = self.onArrangePanes?(arrangement) ?? false
                }
                self.activeHostRequestID = nil
                do {
                    try await self.engine.answerHostRequest(id: request.id, approved: approved)
                } catch {
                    self.error = error.localizedDescription
                    return
                }
                // A newer subscription snapshot may already contain the next request.
                self.snapshot.hostRequests?.removeAll { $0.id == request.id }
            }
        }
    }
    func approve(
        title: String, message: String, confirmLabel: String = "Allow once",
        destructive: Bool = false, removal: RemovalPrompt? = nil, preformatted: Bool = false
    ) async -> Bool {
        guard approvalWindow == nil else { return false }
        attentionReason = title
        let noticeKey = activeHostRequestID.map(NoticeKey.approval) ?? .localApproval()
        activeApprovalKey = noticeKey
        recordNotice(key: noticeKey, kind: .approval, title: title, detail: message)
        return await withCheckedContinuation { continuation in
            var finished = false
            let finish: (Bool) -> Void = { [weak self] approved in
                guard !finished else { return }
                finished = true
                let window = self?.approvalWindow
                self?.approvalWindow = nil
                self?.approvalResponse = nil
                self?.activeApprovalKey = nil
                self?.attentionReason = nil
                window?.close()
                self?.updateInbox { $0.resolve(key: noticeKey) }
                continuation.resume(returning: approved)
            }
            approvalResponse = finish
            do {
                approvalWindow = try NoticeWindow(
                    title: title, message: message,
                    choices: destructive ? ["Cancel", confirmLabel] : [confirmLabel, "Cancel"],
                    destructiveIndex: destructive ? 1 : nil,
                    confirmationKeys: ConfirmationKeys(
                        affirmative: destructive ? 1 : 0, negative: destructive ? 0 : 1,
                        affirmativeKey: commandRegistry.binding(for: .confirmYes),
                        negativeKey: commandRegistry.binding(for: .confirmNo)), removal: removal,
                    preformatted: preformatted
                ) { finish($0 == (destructive ? 1 : 0)) }
                approvalWindow?.didClose = { finish(false) }
                approvalWindow?.showWindow(nil)
            } catch { finish(false) }
        }
    }
    func showAttention() {
        if let onShowNotifications {
            onShowNotifications()
            return
        }
        if let approvalWindow {
            approvalWindow.showWindow(nil)
        } else if let attentionNodeID {
            selectedID = attentionNodeID
            self.attentionNodeID = nil
            attentionReason = nil
        } else {
            onAttention?()
        }
    }
    func attachFiles(_ urls: [URL], parent: String?) async throws -> [String] {
        guard urls.count <= ContextDrop.maximumFiles else {
            throw WorkspaceError.invalid("Attach up to 16 files at a time.")
        }
        var ids: [String] = []
        for url in urls {
            let content: NodeContent = try await importIO.run {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if values.isDirectory == true { return .directory(path: url.path) }
                if (values.fileSize ?? Int.max) <= 65_536,
                    let text = try? String(contentsOf: url, encoding: .utf8), !text.contains("\0")
                {
                    return .textFile(path: url.path, body: text)
                }
                return .artifact(path: url.path)
            }
            if let id = try await engine.send(
                .create(parentID: parent, title: url.lastPathComponent, content: content))
            {
                ids.append(id)
            }
        }
        return ids
    }

    private var paneFileImport: Task<[String], Error>?

    func linkFilesForOpening(_ urls: [URL]) async throws -> [String] {
        // Concurrent drops share the same resource IDs, including across windows.
        let previous = paneFileImport
        let task = Task {
            _ = try? await previous?.value
            return try await resolveDroppedFiles(urls)
        }
        paneFileImport = task
        return try await task.value
    }

    private func resolveDroppedFiles(_ urls: [URL]) async throws -> [String] {
        var current = snapshot
        for await latest in await engine.snapshots() {
            current = latest
            break
        }
        guard let machine = current.localMachine else {
            throw WorkspaceError.invalid("The local workspace is still loading. Try again.")
        }
        let urls = urls.map(\.standardizedFileURL)
        let paths = Set(urls.map(\.path))
        let existing = try await importIO.run { [nodes = current.nodes] in
            var resources: [String: String] = [:]
            for node in nodes where node.remoteFileSource == nil {
                let path: String
                switch node.content {
                case .project(let value), .directory(let value),
                    .textFile(let value, _), .artifact(let value):
                    path = value
                default: continue
                }
                guard path.hasPrefix("/") else { continue }
                let standard = URL(fileURLWithPath: path).standardizedFileURL.path
                if paths.contains(standard), resources[standard] == nil {
                    resources[standard] = node.id
                }
            }
            return resources
        }

        var opened: [String] = []
        var seen = Set<String>()
        for url in urls where seen.insert(url.path).inserted {
            if let id = existing[url.path] {
                opened.append(id)
                continue
            }
            do {
                let ids = try await withFileAccess(path: url.path) {
                    try await attachFiles([url], parent: machine.id)
                }
                opened.append(contentsOf: ids)
            } catch is CancellationError {
                continue
            } catch {
                self.error = "Could not open \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
        return opened
    }

    /// A draft has an owning chat before media is imported. Media remains out of
    /// the transcript until the sent message references its resource IDs.
    private var chatImportTask: Task<[String], Error>?

    func attachChatFiles(_ urls: [URL], parent: String) async throws -> [String] {
        let previous = chatImportTask
        let task = Task { @MainActor in
            _ = try? await previous?.value
            return try await self.importChatFiles(urls, parent: parent)
        }
        chatImportTask = task
        return try await task.value
    }

    private func importChatFiles(_ urls: [URL], parent: String) async throws -> [String] {
        guard urls.count <= ContextDrop.maximumFiles else {
            throw WorkspaceError.invalid("Attach up to 16 files at a time.")
        }
        var current = snapshot
        for await latest in await engine.snapshots() {
            current = latest
            break
        }
        let chat = SessionIdentity.root(for: parent, snapshot: current) ?? parent
        guard let owner = current.node(chat),
            [.conversation, .agent, .message, .process].contains(owner.content.kind)
        else {
            throw WorkspaceError.invalid("Choose a chat before attaching files.")
        }
        guard
            let folderID = try await engine.send(.ensureResource(parentID: chat, role: .chatMedia))
        else {
            throw WorkspaceError.invalid("Could not create the chat media folder.")
        }
        let component = ConversationStorage.directoryName(for: chat)
        let directory = composerHistoryURL.deletingLastPathComponent()
            .appendingPathComponent("chats", isDirectory: true)
            .appendingPathComponent(component, isDirectory: true)
            .appendingPathComponent("img", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copies = try await importIO.run {
            try PrivateStorage.prepareDirectory(directory)
            return try urls.enumerated().map { index, source in
                guard try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true
                else {
                    throw WorkspaceError.invalid("Attach files or reference an existing folder.")
                }
                let copy = directory.appendingPathComponent(
                    "\(index + 1)-" + source.lastPathComponent)
                try FileManager.default.copyItem(at: source, to: copy)
                return copy
            }
        }
        return try await attachFiles(copies, parent: folderID)
    }

    var workspaceAssistantTitle: String {
        guard let workspace = snapshot.primaryWorkspace?.id else {
            return ResourceRole.workspaceAssistant.initialTitle
        }
        return ResourceRole.workspaceAssistant.resource(in: snapshot, parentID: workspace)?.title
            ?? ResourceRole.workspaceAssistant.initialTitle
    }

    func orchestratorID() async throws -> String {
        guard let workspace = snapshot.primaryWorkspace?.id,
            let id = try await engine.send(
                .ensureResource(parentID: workspace, role: .workspaceAssistant))
        else {
            throw WorkspaceError.invalid("Could not create the workspace assistant.")
        }
        return id
    }
    private func showAgentStart() {
        if let agentStartWindow, agentStartWindow.window?.isVisible == true {
            agentStartWindow.showWindow(nil)
            return
        }
        let provider = defaultRequestProvider
        guard provider != BuiltinProvider.unconfigured.rawValue else {
            showProxies = true
            return
        }
        guard let parent = AgentSpawn.destination(for: selectedID, snapshot: snapshot, index: index)
        else {
            error = "The workspace is still loading. Try again."
            return
        }
        let scope = (index.ancestors(of: parent.id) + [parent]).map(\.title).joined(separator: " › ")
        let connection = provider == ConnectionRole.general.routingID ? "General model route" : provider
        do {
            agentStartWindow = try AgentStartWindow(
                scope: scope, connection: connection,
                failed: { [weak self] error in
                    self?.recordNotice(kind: .error, title: "Agent wasn’t created", detail: error.localizedDescription)
                }
            ) { [weak self] id, name, objective in
                guard let self else { return }
                let request = AgentSpawn(
                    id: id, parentID: parent.id, name: name, providerID: provider,
                    objective: objective, approvalMode: approvalMode, options: inferenceOptions)
                guard let agent = try await execute(.spawnAgent(request)) else {
                    throw WorkspaceError.invalid("The agent was not created.")
                }
                pendingAgentSelection = agent
                selectSpawnedAgent()
                announce(objective == nil ? "Agent created" : "Agent created · First objective submitted")
            }
            agentStartWindow?.showWindow(nil)
        } catch { self.error = error.localizedDescription }
    }

    private func selectSpawnedAgent() {
        guard let id = pendingAgentSelection, index.node(id) != nil else { return }
        pendingAgentSelection = nil
        selectedID = id
    }

    func createConversation(parentID: String?) {
        let parentTitle = snapshot.node(parentID)?.title ?? "workspace root"
        Task {
            do {
                guard
                    let id = try await execute(
                        .create(
                            parentID: parentID, title: "New conversation", content: .conversation))
                else { return }
                recordNotice(
                    kind: .review, title: "New conversation",
                    detail: "Created under \(parentTitle). Open when you're ready.", resourceID: id)
                announce("Conversation created under \(parentTitle)")
            } catch { self.error = error.localizedDescription }
        }
    }
    func prompt(
        title: String, initial: String, fieldLabel: String = "Name", allowsEmpty: Bool = false,
        completion: @escaping (String) -> Void
    ) {
        do {
            promptWindow = try TextPromptWindow(
                title: title, initial: initial, fieldLabel: fieldLabel, allowsEmpty: allowsEmpty,
                submit: completion)
            promptWindow?.showWindow(nil)
        } catch { self.error = error.localizedDescription }
    }
    private var openingFolder: Task<Void, Never>?

    func openFolder(_ url: URL) {
        let previous = openingFolder
        openingFolder = Task {
            await previous?.value
            do { try await openFolderNow(url) } catch { self.error = error.localizedDescription }
        }
    }

    private func openFolderNow(_ url: URL) async throws {
        let url = url.standardizedFileURL
        let isDirectory = try await importIO.run {
            try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        }
        guard isDirectory else { throw WorkspaceError.invalid("Choose an existing folder.") }
        guard let machine = snapshot.localMachine else {
            throw WorkspaceError.invalid("The local workspace is still loading. Try again.")
        }
        let existing = snapshot.nodes.first {
            guard $0.remoteFileSource == nil,
                [NodeKind.folder, .project].contains($0.content.kind), let path = $0.filePath
            else { return false }
            return URL(fileURLWithPath: path).standardizedFileURL == url
                && CommandLocation.resolve(
                    resourceID: $0.id, index: index, localFallback: url.path
                ).targetID == machine.id
        }
        let id: String
        if let existing {
            id = existing.id
        } else {
            guard
                let created = try await engine.send(
                    .create(
                        parentID: machine.id,
                        title: url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent,
                        content: .project(path: url.path)))
            else { throw WorkspaceError.invalid("The folder could not be opened.") }
            id = created
        }
        workingDirectory = url.path
        settings.update { $0.workspaceFolders.record(url) }
        selectedID = id
        if await discover(id) {
            announce("Opened \(url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent)")
        }
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.title = "Open Folder"
        panel.prompt = "Open"
        panel.directoryURL = URL(fileURLWithPath: workingDirectory)
        if panel.runModal() == .OK, let url = panel.url { openFolder(url) }
    }
    private func importFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        guard panel.runModal() == .OK else { return }
        let parent = defaultParentID
        let urls = panel.urls
        Task {
            do {
                for url in urls {
                    let directory = try await importIO.run {
                        try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                    }
                    if directory {
                        try await openFolderNow(url)
                    } else {
                        _ = try await attachFiles([url], parent: parent)
                    }
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
