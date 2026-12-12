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
            model = role == .general ? connectedModel : connectionDefaults[role.rawValue]?.model ?? connectedModel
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
        let localAccounts = connections.entries.filter { $0.name == LocalModel.route }.map { "api:" + $0.id }
        let summary = ModelUsageSummary(provider: provider, snapshot: snapshot, model: model,
            resourceID: root, index: index, localAccounts: Set(localAccounts),
            selectedLocalModel: provider == defaultRequestProvider && selectedProvider == LocalModel.route)
        modelUsageCache[key] = summary
        return summary
    }
    private(set) var index = WorkspaceIndex(WorkspaceSnapshot())
    private(set) var structureRevision = 0
    private(set) var tubeGraphs: [String: AgentTubeGraph] = [:]
    var activeTaskID: String?
    var onTaskSelected: (() -> Void)?
    private var agentStartWindow: AgentStartWindow?
    private var pendingAgentSelection: String?
    private var pendingResourceOpens: [(id: String, open: (String) -> Void)] = []
    var historyChooser: ChoicePopover?
    var workspaceFolderChooser: ChoicePopover?
    private let indexBuilder = WorkspaceIndexBuilder()
    private let importIO = FileIO(label: "sting.files.import")
    private(set) var treeSelection = RowSelection()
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
        if let root = SessionIdentity.root(for: resourceID, snapshot: snapshot, index: index),
            let node = index.node(root), case .agent(let provider) = node.content {
            return provider
        }
        return defaultRequestProvider
    }
    func selectTree(_ id: String, gesture: RowSelection.Gesture, visible: [String]) {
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
    func restoreTreeSelection(_ selection: RowSelection) {
        var restored = selection
        restored.retain(Set(snapshot.nodes.map(\.id)))
        applySelection(restored)
    }
    private func applySelection(_ next: RowSelection) {
        guard next != treeSelection else { return }
        let previous = treeSelection.focus
        treeSelection = next
        defer { notify() }
        guard let selectedID, selectedID != previous else { return }
        if NSApp.isActive { updateInbox { $0.markResourceRead(selectedID) } }
        if case .artifact = snapshot.node(selectedID)?.content {
            Task { await discover(selectedID, reportError: false) }
        }
    }
    var highlightedID: String? { didSet { if highlightedID != oldValue { notify() } } }
    var secondaryID: String?
    var query = ""
    var showInspector = true { didSet { if showInspector != oldValue { notify() } } }
    var showTreeGuides: Bool {
        get { settings.value.treeGuides }
        set { settings.update { $0.treeGuides = newValue } }
    }
    var showSidebar = true { didSet { if showSidebar != oldValue { notify() } } }
    var showHiddenFiles: Bool {
        get { settings.value.showHiddenFiles }
        set { settings.update { $0.showHiddenFiles = newValue } }
    }
    var error: String? {
        didSet {
            if let error {
                recordNotice(
                    key: .error(error), kind: .error, title: "Workspace error", detail: error)
                onError?(error)
            }
        }
    }
    var workingDirectory: String
    var composerFocus = 0
    var showProxies = false { didSet { if showProxies { onShowConnections?() } } }
    private var generalModel: ConnectionVault.GeneralModel?
    var selectedProvider: String { generalModel?.provider ?? BuiltinProvider.unconfigured.rawValue }
    var generalSelection: ConnectionSelection? { generalModel?.selection }
    private var generalEntry: ConnectionVault.Entry? {
        connections.entries.first { "api:" + $0.id == generalSelection?.accountID }
    }
    var connectedProviders: [String] = []
    var connectedModel: String { generalSelection?.model ?? "" }
    var onShowNotifications: ((String?) -> Void)?
    private let notificationDefaults: UserDefaults
    private(set) var inbox = NotificationInbox()
    var unreadCount: Int { inbox.unreadCount }
    private func updateInbox(
        notifyObservers: Bool = true, _ update: (inout NotificationInbox) -> Void
    ) {
        var next = inbox
        update(&next)
        guard next != inbox else { return }
        inbox = next
        notificationDefaults.set(try? JSONEncoder().encode(next), forKey: .notifications)
        if notifyObservers { notify() }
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
    func reviewInNotifications(_ resourceID: String) {
        guard let node = snapshot.node(resourceID) else { return }
        recordNotice(
            key: NoticeKey(rawValue: "review:" + resourceID), kind: .review, title: node.title,
            detail: "Ready to review", resourceID: resourceID)
        onShowNotifications?(resourceID)
    }
    func markNoticesRead() { updateInbox { $0.markAllRead() } }
    func markNoticesRead(_ ids: Set<String>) { updateInbox { $0.markRead(ids) } }
    func dismissNotices(_ ids: Set<String>) { updateInbox { $0.dismiss(ids) } }
    func dismissNotice(_ id: String) { updateInbox { $0.dismiss(id) } }
    func openNotice(_ notice: WorkspaceNotice) {
        updateInbox { $0.markRead(notice.id) }
        guard let resourceID = notice.resourceID, index.node(resourceID) != nil else { return }
        selectedID = resourceID
        onViewKind?(.automatic)
    }
    func reviewMessage(_ notice: WorkspaceNotice) -> String {
        if let activeApproval, notice.key == activeApproval.key {
            return activeApproval.window.message
        }
        return snapshot.approvalPrompt(for: notice)?.message ?? notice.detail
    }
    func isActionable(_ notice: WorkspaceNotice) -> Bool {
        guard notice.isPending else { return false }
        return notice.key == activeApproval?.key
            || (!handlingRequests.contains(notice.key) && snapshot.approval(for: notice.key) != nil)
    }
    func respondToNotices(_ ids: Set<String>, approved: Bool) {
        let requests = inbox.notices.compactMap { notice -> HostRequest? in
            guard ids.contains(notice.id), isActionable(notice) else { return nil }
            if notice.key == activeApproval?.key {
                activeApproval?.respond(approved)
                return nil
            }
            handlingRequests.insert(notice.key)
            return snapshot.approval(for: notice.key)
        }
        guard !requests.isEmpty else { return }
        notify()
        Task {
            for request in requests { await answer(request, approved: approved) }
        }
    }
    @discardableResult private func answer(_ request: HostRequest, approved: Bool) async -> Bool {
        let key = NoticeKey.approval(request.id)
        guard handlingRequests.contains(key) else { return true }
        do {
            try await engine.answerHostRequest(id: request.id, approved: approved)
            return true
        } catch {
            handlingRequests.remove(key)
            self.error = error.localizedDescription
            notify()
            return false
        }
    }
    var toast: String? { didSet { notify() } }
    private var toastTask: Task<Void, Never>?
    private let vault = ConnectionVault()
    private var connections = ConnectionVault.State() {
        didSet {
            catalogRevision &+= 1
            modelCatalogs.removeAll()
            resolveGeneralModel()
        }
    }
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
    var geminiSpeechClient: GeminiSpeechClient? {
        if let generalEntry, generalEntry.enabled ?? true,
            let client = GeminiSpeechClient(endpoint: generalEntry.endpoint) { return client }
        return connections.entries
            .filter { $0.enabled ?? true }
            .sorted { connectionRank("api:" + $0.id) < connectionRank("api:" + $1.id) }
            .lazy.compactMap { GeminiSpeechClient(endpoint: $0.endpoint) }.first
    }
    private(set) var chatGPTAccounts: [ChatGPTAccount.Account] = [] { didSet { resolveGeneralModel() } }
    var connectionRouting: ConnectionRouting { connections.routing ?? ((connections.roundRobin ?? false) ? .roundRobin : .priority) }
    var roundRobinConnections: Bool { connectionRouting == .roundRobin }
    var connectionDefaults: [String: ConnectionSelection] { connections.defaults ?? [:] }
    var connectionOrder: [String] { connections.accountOrder ?? [] }
    var defaultRequestProvider: String {
        generalModel?.requestProvider ?? BuiltinProvider.unconfigured.rawValue
    }
    private func resolveGeneralModel() {
        generalModel = connections.generalModel(enabledChatIDs: chatGPTAccounts.filter(\.enabled).map(\.id))
        modelUsageCache.removeAll()
        notify()
    }
    func hasTaskVMKey(_ provider: TaskVMProvider) -> Bool {
        connections.taskVMKeys?[provider.rawValue] != nil
    }

    func saveTaskVMKey(_ value: String?, for provider: TaskVMProvider) async throws {
        await restoring?.value
        await beginConnectionEdit()
        defer { endConnectionEdit() }
        let key = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let key, key.isEmpty || key.utf8.count > 4096 || !key.utf8.allSatisfy({ 33...126 ~= $0 }) {
            throw WorkspaceError.invalidAPIKey
        }
        let previous = connections.taskVMKeys?[provider.rawValue]
        try await engine.configureTaskVM(provider: provider, key: key)
        var latest = connections
        var keys = latest.taskVMKeys ?? [:]
        keys[provider.rawValue] = key
        latest.taskVMKeys = keys.isEmpty ? nil : keys
        do { try await vault.save(latest) }
        catch {
            try? await engine.configureTaskVM(provider: provider, key: previous)
            throw error
        }
        connections = latest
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
                throw WorkspaceError.enabledAccountAndModelRequired
            }
        }
        var next = connections
        if next.defaults == nil { next.defaults = [:] }
        next.defaults?[role.rawValue] = selection
        if role == .general, let resolved = next.generalModel(enabledChatIDs: chatGPTAccounts.filter(\.enabled).map(\.id)) {
            next.selected = resolved.provider
        }
        try await vault.save(next)
        connections = next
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
            let pool = connections.credentials(for: role, from: credentials, general: generalSelection,
                routing: connectionRouting)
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
        // The consultation tool addresses the LocalModel protocol even on a custom host.
        for name in Set(connectedProviders + connections.entries.map(\.name) + [LocalModel.route])
        where name != BuiltinProvider.chatGPTPlan.rawValue {
            let entries = connections.entries.filter {
                ($0.enabled ?? true) && (name == LocalModel.route ? $0.style == .chatJimmy : $0.name == name)
            }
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
    private var activeApproval: (key: NoticeKey, window: NoticeWindow, respond: (Bool) -> Void)?
    private var hostRequestTask: Task<Void, Never>?
    private var handlingRequests = Set<NoticeKey>()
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
    var onNewBuffer: ((_ inNewWindow: Bool) -> Void)?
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
    var onResumeMeeting: ((URL) -> Void)?
    var onResumeInterruptedMeeting: ((DictationHistory.Entry) -> Void)?
    var onStopMeeting: ((String) -> Void)?
    var onRerunMeetingDiarization: ((URL) -> Void)?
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
    private struct MeetingCaptureObserver {
        weak var owner: AnyObject?
        let action: @MainActor (String) -> Void
    }
    private var meetingCaptureObservers: [MeetingCaptureObserver] = []
    private(set) var meetingCapture: (id: String, display: MeetingCaptureDisplay)?

    func observeMeetingCapture(_ owner: AnyObject, _ action: @escaping @MainActor (String) -> Void) {
        meetingCaptureObservers.append(.init(owner: owner, action: action))
    }

    func updateMeetingCapture(id: String, display: MeetingCaptureDisplay?) {
        if let display { meetingCapture = (id, display) }
        else if meetingCapture?.id == id { meetingCapture = nil }
        meetingCaptureObservers.removeAll { $0.owner == nil }
        for observer in meetingCaptureObservers { observer.action(id) }
    }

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
        // Keep an answered request claimed until the engine confirms it has gone.
        // Older snapshots may still be waiting for their index.
        if !handlingRequests.isEmpty {
            handlingRequests.formIntersection(
                (snapshot.hostRequests ?? []).map { .approval($0.id) })
        }
        // Publish the new inbox and snapshot together so observers never see a stale target.
        updateInbox(notifyObservers: false) {
            $0.recordTransitions(
                from: self.snapshot, to: snapshot, index: index,
                viewedResourceID: NSApp.isActive ? selectedID : nil,
                activeLocalApproval: activeApproval?.key)
        }
        let isInitialSnapshot = !receivedFirstSnapshot
        receivedFirstSnapshot = true
        self.index = index
        self.structureRevision = structureRevision
        self.tubeGraphs = tubeGraphs
        let previousNotice = self.snapshot.recoveryNotice
        self.snapshot = snapshot
        if let notice = snapshot.recoveryNotice, previousNotice != notice {
            announce(notice)
            recordNotice(kind: .review, title: "Workspace recovery", detail: notice)
        }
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
        openCreatedResources()
        if let key = activeApproval?.key, key.isHostApproval, snapshot.approval(for: key) == nil {
            activeApproval?.window.close()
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
        let current: EditableDocument
        if let path = document.path, document.conversationJSON != true,
            let newPath = movedFilePath(document.resourceID, from: path)
        {
            current = EditableDocument(
                resourceID: document.resourceID, originalText: document.originalText,
                path: newPath, encoding: document.encoding)
        } else {
            current = document
        }
        return try await withFileAccess(path: current.path) {
            try await self.engine.saveDocument(current, text: text)
        }
    }
    func saveBinary(_ document: BinaryDocument, data: Data) async throws -> BinaryDocument {
        let current = movedFilePath(document.resourceID, from: document.path).map { path in
            BinaryDocument(
                resourceID: document.resourceID, path: path, bytes: document.bytes,
                totalBytes: document.totalBytes, digest: document.digest)
        } ?? document
        return try await withFileAccess(path: current.path) {
            try await self.engine.saveBinary(current, data: data)
        }
    }
    private func movedFilePath(_ id: String, from previousPath: String) -> String? {
        guard let node = index.node(id), LocalFileDrop.isLocal(node, in: index),
            let path = node.filePath, path != previousPath else { return nil }
        return path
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
    // Shared across windows. A drop can be awaiting file access before the
    // engine even sees it. Never undo the preceding change in that interval.
    private var pendingDrops = 0
    func performDrop(_ operation: @escaping @MainActor () async throws -> Void) {
        pendingDrops += 1
        Task {
            defer { pendingDrops -= 1 }
            do { try await operation() }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
        }
    }

    func undoChange(_ target: PaneUndoTarget, redo: Bool = false, changeID: UUID? = nil) {
        guard pendingDrops == 0 else {
            announce("Drop in progress · Try Undo again when it finishes")
            return
        }
        Task {
            do {
                let command: WorkspaceCommand
                if let changeID {
                    command = redo ? .redoChange(id: changeID) : .undoChange(id: changeID)
                } else if redo {
                    switch target {
                    case .workspace: command = .redo
                    case .resource(let id): command = .redoResource(id: id)
                    }
                } else { command = target.command }
                let id = try await execute(command)
                if target == .workspace, let id { selectedID = id }
                announce(redo ? "Change redone" : "Change undone")
            } catch {
                announce(error.localizedDescription)
                self.error = error.localizedDescription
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
        if case .queueMessage(let message) = command, ChatCompactionCommand.matches(message.text) {
            return try await engine.send(command)
        }
        if case .send(_, let text, _, _, _, _, _) = command, ChatCompactionCommand.matches(text) {
            return try await engine.send(command)
        }
        let requestProvider: String?
        switch command {
        case .startTask(_, _, let provider, _, _, _): requestProvider = provider
        case .taskChat(let message):
            if case .start = TaskChatCommand.parse(message.text) { requestProvider = message.providerID }
            else { requestProvider = nil }
        case .spawnAgent(let request): requestProvider = request.objective == nil ? nil : request.providerID
        case .send(_, _, let provider, _, _, _, _): requestProvider = provider
        case .queueMessage(let message): requestProvider = message.providerID
        default: requestProvider = nil
        }
        let needsRolePools: Bool
        if case .queueMessage(let message) = command, requestProvider == LocalModel.route {
            // Saved pools are configured at startup and after account changes. Only a
            // busy chat with automatic queueing may need fresh decision credentials.
            let root = ConversationDestination.queueRoot(for: message, snapshot: snapshot, index: index)
            needsRolePools = message.startsNewConversation != true && message.action == nil && snapshot.nodes.contains {
                $0.status == .running && $0.isChatMessage && $0.actionCall == nil
                    && SessionIdentity.root(for: $0.id, snapshot: snapshot, index: index) == root
            }
        } else if case .queueMessage = command {
            needsRolePools = true
        } else {
            needsRolePools = requestProvider == ConnectionRole.general.routingID
                || requestProvider == ConnectionRole.vision.routingID
        }
        if needsRolePools || requestProvider == BuiltinProvider.chatGPTPlan.rawValue {
            await restoring?.value
            await beginConnectionEdit()
            defer { endConnectionEdit() }
            if needsRolePools { try await configureDefaultPools() }
            if requestProvider == BuiltinProvider.chatGPTPlan.rawValue {
                // Only short-lived access tokens cross the private daemon channel.
                try await engine.configureConnectionPool(
                    id: BuiltinProvider.chatGPTPlan.rawValue,
                    credentials: chatGPT.poolCredentials(
                        model: savedChatGPTModel, roundRobin: true).map { credential in
                            var value = credential; value.routing = connectionRouting; return value
                        }.sorted { connectionRank($0.accountID ?? "") < connectionRank($1.accountID ?? "") })
            }
        }
        if case .taskChat(var message) = command {
            await restoring?.value
            message.approvalMode = approvalMode
            return try await engine.send(.taskChat(message))
        }
        if case .queueMessage(var message) = command {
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
    func promptToRename(_ node: ResourceNode) {
        prompt(title: "Rename item", initial: node.title) { [weak self] title in
            guard let self else { return }
            repeatCommand.record(.rename)
            if let path = node.meetingSource?.historyPath, node.content == .conversation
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
                send(.rename(id: node.id, title: title))
            }
        }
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
        if [.resetLayout, .bufferCommand, .nextPane, .split, .splitDown, .nestPane, .ungroupPane,
            .splitOutside, .splitOutsideDown].contains(action)
            || PaneFocusCommand(rawValue: action.rawValue) != nil
            || TabCommand(rawValue: action.rawValue) != nil
            || PaneResizeCommand(rawValue: action.rawValue) != nil
            || PaneMoveCommand(rawValue: action.rawValue) != nil
            || NavigationShortcut(rawValue: action.rawValue) != nil
        {
            // Shared stores must route to the focused workspace, rather than
            // the last window that registered a pane callback.
            let candidates = [window, NSApp.mainWindow].compactMap { $0 } + NSApp.orderedWindows
            let workspace = candidates.lazy.compactMap { window -> MetalWorkspaceView? in
                (window.contentView as? MetalWorkspaceView)
                    ?? ((window.contentView as? GlassHost)?.content as? MetalWorkspaceView)
            }.first
            if let workspace { workspace.paneAction(action) }
            else if let onPaneAction { onPaneAction(action) }
            else if action == .split || action == .splitDown { secondaryID = secondaryID == nil ? selectedID : nil }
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
        case .notifications: onShowNotifications?(nil)
        case .palette: onShowPalette?()
        case .newBuffer, .newWindow:
            onNewBuffer?(action == .newWindow)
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
            chooseWorkspace(for: selected)
        case .folder:
            prompt(title: "New group", initial: "Untitled group") { [weak self] title in
                guard let self else { return }
                repeatCommand.record(.folder)
                self.send(
                    .create(parentID: self.selectedID, title: title, content: .folder), select: true
                )
            }
        case .rename:
            if let selected { promptToRename(selected) }
        case .closePane, .tree, .bufferCommand:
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
        case .undo: undoChange(.workspace)
        case .redo: undoChange(.workspace, redo: true)
        case .changeHistory: showChangeHistory(in: window)
        case .remove, .removeLine:
            let workspace = (window?.contentView as? MetalWorkspaceView)
                ?? (window?.contentView as? GlassHost)?.content as? MetalWorkspaceView
            workspace?.performWorkspaceChange(action)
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
        guard let node = snapshot.node(id), node.task != nil || tubeGraphs[id]?.workspaceID == id else { return }
        activeTaskID = id
        selectedID = node.task?.coordinatorID ?? id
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
                        title: prompt.title, message: prompt.reviewMessage,
                        confirmLabel: prompt.action,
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
        connections.entries.first(where: { $0.id == editingConnectionID && $0.name == preset.routingName }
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
            throw WorkspaceError.modelIDRequired
        }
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
        if saved.defaults?[ConnectionRole.general.rawValue]?.accountID == "api:" + entry.id {
            saved.defaults?[ConnectionRole.general.rawValue]?.model = endpoint.model
        }
        editingConnectionID = entry.id
        try await vault.save(saved)
        connections = saved
        if !connectedProviders.contains(name) { connectedProviders.append(name) }
        try await configureSavedPools()
        let provider = ConnectionPreset.apiAccountTitle(routingName: name, baseURL: endpoint.baseURL)
        let title = LocalModel.providerTitle(provider) + " connection saved"
        recordNotice(kind: .connection, title: title, detail: endpoint.style == .chatJimmy ? LocalModel.title : endpoint.model)
        announce(endpoint.style == .chatJimmy ? title : title + " · " + endpoint.model)
    }
    func signInChatGPT(accountID: String?, progress: @escaping @Sendable (String) async -> Void) async throws {
        await restoring?.value
        _ = try await chatGPT.signIn(
            accountID: accountID,
            openBrowser: { url in
                let opened = await MainActor.run { NSWorkspace.shared.open(url) }
                guard opened else {
                    throw WorkspaceError.browserOpenFailed
                }
            }, progress: progress)
        await refreshAccountRows()
    }
    func reloadChatGPTAccountPools() async throws {
        await beginConnectionEdit()
        defer { endConnectionEdit() }
        try await configureSavedPools()
        notify()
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
            throw WorkspaceError.chatGPTTestEmpty
        }
        return
            "\(model) replied: \(String(text.prefix(120))). No conversation history, tools, thinking or speed overrides were sent."
    }
    private var catalogRevision = 0
    private var modelCatalogs: [String: [ModelDescriptor]] = [:]
    private var selectedCatalog: [ModelDescriptor]? { generalSelection.flatMap { modelCatalogs[$0.accountID] } }
    private var modelPreferences: [String: InferenceOptions] { settings.value.inferenceOptions }
    private var modelPreferenceKey: String { selectedProvider + ":" + connectedModel }
    var currentModel: ModelDescriptor {
        if let known = selectedCatalog?.first(where: { $0.id == connectedModel }) {
            return known
        }
        let endpoint =
            selectedProvider == BuiltinProvider.chatGPTPlan.rawValue
            ? ProxyEndpoint(
                baseURL: "https://api.openai.com/v1", model: connectedModel, style: .responses)
            : generalEntry?.endpoint
        return endpoint.map { ModelDescriptor.documented(id: connectedModel, endpoint: $0) }
            ?? ModelDescriptor(id: connectedModel)
    }
    var inferenceOptions: InferenceOptions {
        currentModel.validated(modelPreferences[modelPreferenceKey] ?? InferenceOptions())
    }
    var availableModels: [ModelDescriptor] {
        var models = selectedCatalog ?? []
        if !connectedModel.isEmpty, !models.contains(where: { $0.id == connectedModel }) {
            models.append(currentModel)
        }
        return models.filter { $0.id != GeminiDecisionClient.modelID }
    }
    func setInferenceOptions(_ value: InferenceOptions) {
        let key = modelPreferenceKey
        let options = currentModel.validated(value)
        settings.update { $0.inferenceOptions[key] = options }
    }
    func loadModelCatalog() async throws {
        guard let accountID = generalSelection?.accountID else { return }
        let revision = catalogRevision
        let provider = selectedProvider
        let models: [ModelDescriptor]
        if provider == BuiltinProvider.chatGPTPlan.rawValue {
            guard accountID.hasPrefix("chat:") else { return }
            models = try await chatGPT.catalog(accountID: String(accountID.dropFirst(5)))
        } else if let entry = generalEntry {
            models = try await ProxyModelProvider(endpoint: entry.endpoint).catalog()
        } else {
            return
        }
        try Task.checkCancellation()
        guard revision == catalogRevision, generalSelection?.accountID == accountID else { return }
        modelCatalogs[accountID] = models
        notify()
    }
    func selectInferenceModel(_ model: String) {
        guard let active = generalModel else { return }
        let provider = active.provider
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
                } else if let index = saved.entries.firstIndex(where: { "api:" + $0.id == active.selection.accountID }) {
                    saved.entries[index].model = model
                } else { return }
                if saved.defaults == nil { saved.defaults = [:] }
                saved.defaults?[ConnectionRole.general.rawValue] = .init(accountID: active.selection.accountID, model: model)
                saved.selected = provider
                try await vault.save(saved)
                connections = saved
                try await configureSavedPools()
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
                if saved.defaults == nil { saved.defaults = [:] }
                if name == BuiltinProvider.chatGPTPlan.rawValue, let account = chatGPTAccounts.first(where: { $0.enabled }) {
                    saved.defaults?[ConnectionRole.general.rawValue] = .init(accountID: "chat:" + account.id, model: savedChatGPTModel)
                } else if let entry = saved.entries.first(where: { $0.name == name && ($0.enabled ?? true) }) {
                    saved.defaults?[ConnectionRole.general.rawValue] = .init(accountID: "api:" + entry.id, model: entry.model)
                }
                try await vault.save(saved)
                connections = saved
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
        let isRecording = entry.meeting?.isRecording == true
        // A queued restore can run after a resumed recording was saved.
        let entry = isRecording ? entry : try await history.readEntry(entryURL)
        let audio = isRecording ? nil : try await history.audioURL(for: entryURL)
        let clips: [MeetingAudioClip]
        if let segments = entry.diarization?.segments, !segments.isEmpty, let audio {
            clips = (try? await importIO.run {
                try MeetingAudioClips.export(
                    audio: audio, segments: segments,
                    directory: entryURL.deletingPathExtension().appendingPathExtension("clips"),
                    startingAt: entry.meeting?.audioStart ?? 0)
            }) ?? []
        } else {
            clips = []
        }
        let (root, children) = MeetingConversation.project(
            entry: entry, historyURL: entryURL,
            clips: clips, parentID: defaultParentID, recording: audio)
        _ = try await engine.send(.syncMeeting(root: root, children: children))
        for _ in 0..<40 where snapshot.node(root.id) == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    func rerunMeetingDiarization(for node: ResourceNode) {
        guard let path = node.meetingSource?.historyPath else { return }
        onRerunMeetingDiarization?(URL(fileURLWithPath: path))
    }

    func performMeetingRecording(_ target: MeetingRecordingTarget) -> Bool {
        guard let root = index.node(target.rootID), let source = root.meetingSource,
            target.rootID == "meeting:" + source.id
        else { return false }
        let capture = meetingCapture?.id == source.id ? meetingCapture?.display : nil
        let recording = MeetingPlaybackRecording(index.node(target.rootID + ":recording"), source: source)
        guard MeetingRecordingAction.resolve(capture: capture, source: source, hasRecording: recording != nil)
            == target.action
        else { return false }
        switch target.action {
        case .stop:
            onStopMeeting?(source.id)
        case .resume:
            if let path = source.historyPath {
                onResumeMeeting?(URL(fileURLWithPath: path))
            } else {
                guard let entry = MeetingConversation.interruptedEntry(root: root, index: index) else { return false }
                onResumeInterruptedMeeting?(entry)
            }
        }
        return true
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
        } else if let entry = generalEntry {
            var endpoint = entry.endpoint
            endpoint.model = connectedModel
            provider = ProxyModelProvider(endpoint: endpoint)
        } else {
            throw WorkspaceError.speakerSuggestionModelRequired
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
            throw WorkspaceError.dictationCleanupConnectionRequired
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
        await restoreConnections()
        notify()
    }

    private func restoreConnections() async {
        do {
            connections = try await vault.load()
            for provider in TaskVMProvider.allCases {
                if let key = connections.taskVMKeys?[provider.rawValue] {
                    try await engine.configureTaskVM(provider: provider, key: key)
                }
            }
            chatGPTEmail = await chatGPT.connectedEmail()
            var model = connections.chatGPTModel ?? ""
            if chatGPTEmail != nil {
                if model.isEmpty {
                    do { model = try await chatGPT.models().first ?? "" }
                    catch { self.error = error.localizedDescription }
                }
                if !model.isEmpty {
                    connections.chatGPTModel = model
                    if connections.selected == BuiltinProvider.unconfigured.rawValue {
                        connections.selected = BuiltinProvider.chatGPTPlan.rawValue
                    }
                    try await vault.save(connections)
                }
                connectedProviders.append(BuiltinProvider.chatGPTPlan.rawValue)
            }
            await refreshAccountRows()
            try await configureSavedPools()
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
        guard hostRequestTask == nil, activeApproval == nil, snapshot.hostRequests?.isEmpty == false
        else { return }
        hostRequestTask = Task { [weak self] in
            guard let self else { return }
            defer { self.hostRequestTask = nil }
            while self.activeApproval == nil,
                let request = self.snapshot.hostRequests?.first(where: {
                    !self.handlingRequests.contains(.approval($0.id))
                })
            {
                let key = NoticeKey.approval(request.id)
                self.handlingRequests.insert(key)
                let approved: Bool
                switch request.kind {
                case .approval(let spec, let call, _):
                    let prompt = ApprovalPrompt(
                        spec: spec, call: call, operationID: request.operationID,
                        snapshot: self.snapshot)
                    approved = await self.approve(
                        title: prompt.title, message: prompt.message,
                        confirmLabel: prompt.removal?.action ?? "Allow once",
                        destructive: prompt.removal != nil, removal: prompt.removal,
                        preformatted: prompt.removal == nil, noticeKey: key)
                case .present(let id, let view):
                    approved = self.onPresentResource?(id, view) ?? false
                case .arrange(let arrangement):
                    approved = self.onArrangePanes?(arrangement) ?? false
                }
                guard await self.answer(request, approved: approved) else { return }
            }
        }
    }
    func approve(
        title: String, message: String, confirmLabel: String = "Allow once",
        destructive: Bool = false, removal: RemovalPrompt? = nil, preformatted: Bool = false,
        noticeKey: NoticeKey = .localApproval()
    ) async -> Bool {
        guard activeApproval == nil else { return false }
        return await withCheckedContinuation { continuation in
            let finish: (Bool) -> Void = { [weak self] approved in
                guard let self, let activeApproval = self.activeApproval,
                    activeApproval.key == noticeKey
                else { return }
                self.activeApproval = nil
                activeApproval.window.close()
                if noticeKey.isHostApproval {
                    self.notify()
                } else {
                    self.updateInbox { $0.resolve(key: noticeKey) }
                    self.processHostRequests()
                }
                continuation.resume(returning: approved)
            }
            do {
                let window = try NoticeWindow(
                    title: title, message: message,
                    choices: destructive ? ["Cancel", confirmLabel] : [confirmLabel, "Cancel"],
                    destructiveIndex: destructive ? 1 : nil,
                    confirmationKeys: ConfirmationKeys(
                        affirmative: destructive ? 1 : 0, negative: destructive ? 0 : 1,
                        affirmativeKey: commandRegistry.binding(for: .confirmYes),
                        negativeKey: commandRegistry.binding(for: .confirmNo)), removal: removal,
                    preformatted: preformatted
                ) { finish($0 == (destructive ? 1 : 0)) }
                activeApproval = (noticeKey, window, finish)
                window.didClose = { finish(false) }
                if !noticeKey.isHostApproval {
                    recordNotice(
                        key: noticeKey, kind: .approval, title: title,
                        detail: removal?.message ?? message)
                }
                window.showWindow(nil)
            } catch { continuation.resume(returning: false) }
        }
    }
    func attachFiles(_ urls: [URL], parent: String?) async throws -> [String] {
        guard urls.count <= ContextDrop.maximumFiles else {
            throw WorkspaceError.attachmentLimitExceeded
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

    func transferDroppedFiles(_ drop: LocalFileDrop) async throws {
        let entries = try drop.entries(in: index)
        let directories = entries.map { $0.destination.deletingLastPathComponent().path }
        try await withFileAccess(paths: entries.map { $0.source.path } + directories) {
            _ = try await engine.send(.transferFiles(drop))
        }
    }

    func linkDroppedResources(_ ids: [String], parent: String) async throws {
        guard let target = index.node(parent), ResourceDrop.canLinkFiles(ids, to: target, index: index)
        else { throw WorkspaceError.attachmentDestinationRequired }
        var linked = Set(index.children(of: parent).compactMap(\.content.filePath))
        for id in ids {
            guard let node = index.node(id), let path = node.content.filePath,
                linked.insert(path).inserted
            else { continue }
            _ = try await engine.send(
                .create(parentID: parent, title: node.title, content: .artifact(path: path)))
        }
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
        let current = await snapshotForPathOpening()
        guard let machine = current.localMachine else {
            throw WorkspaceError.localWorkspaceLoading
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
            throw WorkspaceError.attachmentLimitExceeded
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
            throw WorkspaceError.attachmentChatRequired
        }
        guard
            let folderID = try await engine.send(.ensureResource(parentID: chat, role: .chatMedia))
        else {
            throw WorkspaceError.chatMediaFolderCreationFailed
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
                    throw WorkspaceError.attachmentFileRequired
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
            throw WorkspaceError.workspaceAssistantCreationFailed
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
        let connection = provider == ConnectionRole.general.routingID ? "General model route" : LocalModel.providerTitle(provider)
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
                    throw WorkspaceError.agentCreationFailed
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

    private func openCreatedResources() {
        let ready = pendingResourceOpens.filter { index.node($0.id) != nil }
        pendingResourceOpens.removeAll { index.node($0.id) != nil }
        for request in ready { request.open(request.id) }
    }

    func createResource(parentID: String?, title: String, content: NodeContent,
        open: @escaping (String) -> Void) {
        Task {
            do {
                guard let id = try await execute(.create(parentID: parentID, title: title, content: content))
                else { throw WorkspaceError.resourceCreationFailed }
                pendingResourceOpens.append((id, open))
                openCreatedResources()
            } catch { self.error = error.localizedDescription }
        }
    }

    func createConversation(parentID: String?, open: @escaping () -> Void = {}) {
        createResource(parentID: parentID, title: "New conversation", content: .conversation) { [weak self] id in
            self?.selectedID = id
            open()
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
    private var openingFolder: Task<String?, Never>?

    @discardableResult func openFolder(_ url: URL) -> Task<String?, Never> {
        let previous = openingFolder
        let task = Task<String?, Never> {
            _ = await previous?.value
            do {
                return try await openFolderNow(url)
            } catch is CancellationError {
                return nil
            } catch {
                self.error = error.localizedDescription
                return nil
            }
        }
        openingFolder = task
        return task
    }

    func isFolder(_ url: URL) async throws -> Bool {
        try await importIO.run { try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
    }

    private func snapshotForPathOpening() async -> WorkspaceSnapshot {
        for await latest in await engine.snapshots() { return latest }
        return snapshot
    }

    private func openFolderNow(_ url: URL) async throws -> String {
        let url = url.standardizedFileURL
        guard try await isFolder(url) else { throw WorkspaceError.existingFolderRequired }
        let current = await snapshotForPathOpening()
        guard let machine = current.localMachine else {
            throw WorkspaceError.localWorkspaceLoading
        }
        let currentIndex = current.revision == snapshot.revision && snapshot.localMachine != nil
            ? index : WorkspaceIndex(current)
        let existing = current.nodes.first { node in
            guard node.remoteFileSource == nil else { return false }
            let path: String
            switch node.content {
            case .project(let value), .directory(let value): path = value
            default: return false
            }
            return URL(fileURLWithPath: path).standardizedFileURL.path == url.path
                && CommandLocation.resolve(
                    resourceID: node.id, index: currentIndex, localFallback: url.path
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
            else { throw WorkspaceError.folderOpenFailed }
            id = created
        }
        workingDirectory = url.path
        settings.update { $0.workspaceFolders.record(url) }
        selectedID = id
        if await discover(id) {
            announce("Opened \(url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent)")
        }
        return id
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
                    if try await isFolder(url) {
                        _ = try await openFolderNow(url)
                    } else {
                        _ = try await attachFiles([url], parent: parent)
                    }
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
