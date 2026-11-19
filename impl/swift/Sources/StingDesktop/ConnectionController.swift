import StingAppKit
import AppKit
import StingProtocol
import StingProviders
import StingRender

/// Fixtureable native boundary: tests exercise request ownership without a
/// browser launch, network connection or credential write.
@MainActor struct ConnectionOperations {
    var catalog: @MainActor (Bool, ProxyEndpoint) async throws -> [String]
    var connect: @MainActor (Bool, ConnectionPreset, ProxyEndpoint) async throws -> Void
    var signIn: @MainActor (@escaping @Sendable (String) async -> Void) async throws -> [String]
    var openConsole: @MainActor () -> Void
    var testChatGPT: (@MainActor (String) async throws -> String)? = nil
    var testAPI: (@MainActor (ProxyEndpoint) async throws -> String)? = nil
    static func live(store: WorkspaceStore) -> Self {
        Self(
            catalog: { account, endpoint in
                if !account, !endpoint.suggestedModelIDs.isEmpty {
                    return endpoint.suggestedModelIDs
                }
                return try await
                    (account
                    ? store.chatGPT.models() : ProxyModelProvider(endpoint: endpoint).models())
            },
            connect: { account, preset, endpoint in
                if account {
                    try await store.useChatGPT(model: endpoint.model)
                } else {
                    try await store.connectProxy(name: preset.title, endpoint: endpoint)
                }
            }, signIn: { progress in try await store.signInChatGPT(progress: progress) },
            openConsole: {
                NSWorkspace.shared.open(URL(string: "https://platform.claude.com/settings/keys")!)
            }, testChatGPT: { model in try await store.testChatGPT(model: model) },
            testAPI: { endpoint in
                let request = ModelRequest(messages: [
                    .init(role: .user, content: "Reply exactly OK. Do not call tools.")
                ])
                var text = ""
                for try await event in ProxyModelProvider(endpoint: endpoint).stream(request) {
                    if case .text(let delta) = event { text += delta }
                }
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw WorkspaceError.invalid("The connection test returned no text.")
                }
                return "\(endpoint.model) replied: \(String(text.prefix(120)))"
            })
    }
}
@MainActor final class ConnectionController: SurfaceWindowController, NSSearchFieldDelegate {
    private enum Operation { case signIn, catalog, connect, test }
    private let store: WorkspaceStore
    private let operations: ConnectionOperations
    private let endpointField = NSTextField(string: "http://127.0.0.1:8317/v1")
    private let keyField = NSSecureTextField()
    private var secretInput: NativeSecretInput!
    private let modelField = NSTextField()
    private let searchField = NSSearchField()
    private var editingChatID: String?
    private let accountNameField = NSTextField()
    private var connection = ConnectionPreset.custom
    private var style = ProxyStyle.openAI
    private var authentication = ModelAuthentication.apiKey
    private var models: [String] = []
    private var choices: ChoicePopover?
    private var statusTitle = "Connect an account or an API"
    private var status =
        "Connect your own ChatGPT account, or enter your own API credentials. Usage is charged to your provider account."
    private var tone = UIControls.Tone.information
    private var usePlan = false
    private var operation: Operation?
    private var requestID: UUID?
    private var task: Task<Void, Never>?
    private var invalidField: ConnectionFormLayout.Field?
    private var closed = false
    private var embedded = false
    private var selectedSource = false
    private var showingAccounts = true {
        didSet {
            if showingAccounts != oldValue {
                embeddedScroll?.contentView.scroll(to: .zero)
            }
        }
    }
    private var embeddedScroll: NSScrollView?
    private let returnsToAccounts: Bool
    private var accountPage = 0
    private var accountSort: String?
    private var accountFilter: ConnectionAccountFilter = .all
    private var descending = true
    private var focusedAccount: String?
    private var draggingAccount: String?
    private var dropAccount: String?
    private var tableHeight = 780.0
    private var tableWidth = 740.0
    private var allowances: [String: ConnectionAllowance] = [:]
    private var accountUsage = ConnectionUsageOverview(snapshot: WorkspaceSnapshot())
    private var balanceTask: Task<Void, Never>?
    private var lastBalanceRefresh = Date.distantPast
    private var lastUsageRevision = -1
    private var busy: Bool { operation != nil }
    private var endpoint: ProxyEndpoint {
        ProxyEndpoint(
            baseURL: endpointField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            model: modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            style: style,
            apiKey: keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            authentication: authentication)
    }
    init(store: WorkspaceStore, operations: ConnectionOperations? = nil, showsAccounts: Bool = true)
        throws
    {
        self.store = store
        self.operations = operations ?? .live(store: store)
        self.showingAccounts = showsAccounts
        self.returnsToAccounts = showsAccounts
        try super.init(title: "Connections", width: 740, height: 780)
        for (field, label, placeholder) in [
            (endpointField, "Base URL", "https://example.com/v1"),
            (accountNameField, "Account name", "e.g. Work or Personal"),
            (keyField, "API or proxy key", "API or proxy key, if required"),
            (modelField, "Model ID", "Choose or enter a model ID"),
        ] {
            textInput(field, placeholder: placeholder)
            field.delegate = self
            field.setAccessibilityLabel(label)
        }
        secretInput = NativeSecretInput(
            in: surface, secure: keyField, label: "API or proxy key",
            placeholder: "API or proxy key, if required")
        secretInput.changed = { [weak self] _ in
            guard let self else { return }
            self.controlTextDidChange(
                Notification(name: NSControl.textDidChangeNotification, object: self.keyField))
        }
        secretInput.focusChanged = { [weak self] _ in self?.invalidate() }
        secretInput.command = { [weak self] selector, editor in
            guard let self else { return false }
            return self.control(self.keyField, textView: editor, doCommandBy: selector)
        }
        searchField.placeholderString = "Find an account…"
        searchField.delegate = self
        searchField.font = .systemFont(ofSize: 12)
        surface.addSubview(searchField)
        searchField.isHidden = true
        if store.chatGPTEmail != nil { restoreAccount() }
        surface.pointerAction = { [weak self] point in self?.beginAccountDrag(point) ?? false }
        surface.pointerDragged = { [weak self] point in self?.updateAccountDrag(point) }
        surface.pointerEnded = { [weak self] point in self?.endAccountDrag(point) }
        surface.keyAction = { [weak self] event in self?.reorderAccountKey(event) ?? false }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func showWindow(_ sender: Any?) {
        closed = false
        if !selectedSource, !busy, store.chatGPTEmail != nil { restoreAccount() }
        super.showWindow(sender)
        refreshBalances()
    }
    /// Reuse the connection form inside Settings without another window or header.
    func embed(in parent: SurfaceCanvas) {
        embedded = true
        surface.removeFromSuperview()
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = surface
        parent.addSubview(scroll)
        embeddedScroll = scroll
        surface.wheelEventAction = { [weak scroll] event, _ in
            scroll?.scrollWheel(with: event)
            return true
        }
        surface.layer?.cornerRadius = 0
        surface.compose = { [weak self] width, height in
            var list = DisplayList(width: width, height: height)
            list.fill(Rect(0, 0, width, height), .panel)
            self?.render(&list, width: width, height: height)
            self?.surface.prepareImagePreviews(&list)
            return list
        }
    }
    func layoutEmbedded(in frame: NSRect) {
        guard let scroll = embeddedScroll else { return }
        scroll.frame = frame
        resizeEmbeddedDocument()
        surface.draw()
    }
    private func resizeEmbeddedDocument() {
        guard let scroll = embeddedScroll else { return }
        let editing = store.editingConnectionID != nil || editingChatID != nil
        var contentHeight = 12.0 + 84 + (connection == .chatGPT ? 48 : 0)
        contentHeight += usePlan ? 32 : 202 + (connection == .custom ? 120 : 0)
        if editing || tone == .danger { contentHeight += 74 }
        contentHeight += (tone == .danger || tone == .warning || busy) ? 186 : 60
        let accountsHeight = 12.0 + 354 + 140 + Double(max(1, accountRows.count)) * 78
        let frame = NSRect(
            x: 0, y: 0, width: scroll.contentSize.width,
            height: showingAccounts
                ? max(accountsHeight, scroll.contentSize.height)
                : max(scroll.contentSize.height, contentHeight))
        if surface.frame != frame { surface.frame = frame }
    }
    func dismissForm() {
        closed = true
        balanceTask?.cancel()
        choices?.close()
        choices = nil
        secretInput.reset()
        if operation != .connect { cancelRequest() }
    }
    func resumeForm() {
        closed = false
        refreshBalances()
        invalidate()
    }
    private func refreshBalances() {
        guard Date().timeIntervalSince(lastBalanceRefresh) >= 60 else { return }
        lastBalanceRefresh = Date()
        balanceTask?.cancel()
        let entries = store.connectionEntries
        balanceTask = Task { [weak self] in
            for entry in entries {
                guard !Task.isCancelled else { return }
                if let value = try? await ConnectionBalance.load(endpoint: entry.endpoint) {
                    guard let self, !Task.isCancelled else { return }
                    allowances["api:" + entry.id] = .init(
                        remaining: value.remaining, limit: value.limit,
                        label: String(format: "$%.2f left", value.remaining), detail: value.detail)
                    invalidate()
                }
            }
        }
    }
    private func restoreAccount() {
        if !usePlan || modelField.stringValue.isEmpty {
            modelField.stringValue = store.savedChatGPTModel
        }
        usePlan = true
        connection = .chatGPT
        style = .responses
        endpointField.stringValue = "https://api.openai.com/v1"
        setStatus(
            "ChatGPT sign-in is saved",
            detail: "Load available models or choose a model to continue.", tone: .success)
    }
    private var allAccountRows: [ConnectionTableRow] {
        store.chatGPTAccounts.map {
            .init(
                id: "chat:" + $0.id, provider: "ChatGPT", account: $0.email,
                model: store.savedChatGPTModel, enabled: $0.enabled,
                needsAttention: accountUsage.accounts["chat:" + $0.id]?.lastRequestFailed
                    ?? false)
        }
            + store.connectionEntries.map {
                .init(
                    id: "api:" + $0.id, provider: $0.name == "ChatGPT" ? "OpenAI API" : $0.name,
                    account: $0.label ?? "Account · \(URL(string:$0.baseURL)?.host ?? $0.name)",
                    model: $0.model, enabled: $0.enabled ?? true,
                    allowance: allowances["api:" + $0.id],
                    needsAttention: accountUsage.accounts["api:" + $0.id]?.lastRequestFailed
                        ?? false)
            }
    }
    private var accountRows: [ConnectionTableRow] {
        let values = allAccountRows
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return values.filter {
            (accountFilter == .all || (accountFilter == .enabled && $0.enabled)
                || (accountFilter == .attention && $0.needsAttention))
                && (query.isEmpty
                    || ($0.provider + " " + $0.account + " " + $0.model)
                        .localizedCaseInsensitiveContains(query))
        }.sorted { a, b in
            if store.connectionRouting != .priority, let accountSort {
                if accountSort == "account" {
                    let left = a.provider + a.account, right = b.provider + b.account
                    return descending ? left > right : left < right
                }
                let left =
                    accountSort == "speed"
                    ? accountUsage.accounts[a.id]?.outputRate ?? 0
                    : Double(accountUsage.accounts[a.id]?.tokens ?? 0)
                let right =
                    accountSort == "speed"
                    ? accountUsage.accounts[b.id]?.outputRate ?? 0
                    : Double(accountUsage.accounts[b.id]?.tokens ?? 0)
                if left != right { return descending ? left > right : left < right }
            }
            let left = store.connectionOrder.firstIndex(of: a.id) ?? Int.max
            let right = store.connectionOrder.firstIndex(of: b.id) ?? Int.max
            return left == right
                ? (values.firstIndex { $0.id == a.id } ?? 0)
                    < (values.firstIndex { $0.id == b.id } ?? 0) : left < right
        }
    }
    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        resizeEmbeddedDocument()
        if showingAccounts {
            endpointField.isHidden = true
            modelField.isHidden = true
            accountNameField.isHidden = true
            secretInput.place(in: Rect(0, 0, 0, 0), hidden: true)
            searchField.isHidden = false
            searchField.frame = NSRect(
                x: width - 220, y: (embedded ? 12 : 52) + 330, width: 196, height: 26)
            tableWidth = width
            tableHeight = height
            if lastUsageRevision != store.snapshot.revision {
                accountUsage = ConnectionUsageOverview(snapshot: store.snapshot)
                lastUsageRevision = store.snapshot.revision
            }
            ConnectionTableLayout.draw(
                rows: accountRows, roundRobin: store.roundRobinConnections, page: accountPage,
                width: width, height: height,
                usage: accountUsage,
                credentialStorage: CredentialStore.shared.mode.title,
                routing: store.connectionRouting, defaults: displayedDefaults,
                draggingID: draggingAccount, dropTarget: dropAccount, filter: accountFilter,
                accountCount: store.chatGPTAccounts.count + store.connectionEntries.count,
                enabledCount: store.chatGPTAccounts.filter(\.enabled).count
                    + store.connectionEntries.filter { $0.enabled ?? true }.count,
                defaultAccounts: allAccountRows,
                top: embedded ? 12 : 52,
                into: &list)
            if tone == .danger {
                list.text(status, 24, height - 105, width - 48, size: 10, ink: .danger)
            }
            return
        }
        searchField.isHidden = true
        let top = embedded ? 12.0 : 52.0
        let editing = store.editingConnectionID != nil || editingChatID != nil
        let manualModel = editing || tone == .danger
        let locked = busy
        button(&list, Rect(24, top, 126, 28), "‹ All accounts", .connections)
        let removalID =
            editingChatID.map { "chat:" + $0 } ?? store.editingConnectionID.map { "api:" + $0 }
        if let removalID {
            UIControls.button(
                "Remove", in: Rect(width - 110, top, 86, 28), variant: .destructive,
                action: .close, value: removalID, into: &list)
        }
        list.text(
            editing ? "Edit " + connection.title : "Connect " + connection.title,
            24, top + 48, width - 48, size: 18)
        var y = top + 84
        if connection == .chatGPT {
            for (i, label) in ["Browser sign-in", "API key"].enumerated() {
                UIControls.button(
                    label, in: Rect(24 + Double(i) * 150, y, 144, 30),
                    variant: usePlan == (i == 0) ? .primary : .ghost,
                    state: locked ? .disabled : .normal, action: .select,
                    value: i == 0 ? "form.browser" : "form.api", into: &list)
            }
            y += 48
        }
        accountNameField.isHidden = usePlan
        endpointField.isHidden = usePlan || connection != .custom
        modelField.isHidden = !manualModel
        secretInput.place(in: Rect(0, 0, 0, 0), hidden: usePlan)
        for field in [endpointField, keyField, modelField, accountNameField] {
            field.isEditable = !locked
            field.isSelectable = !locked
        }
        if usePlan {
            list.text(
                store.chatGPTEmail ?? "Use your ChatGPT account and plan.", 24, y, width - 48,
                size: 12, ink: .muted)
            y += 32
        } else {
            list.text("Account name (optional)", 24, y, width - 48, size: 11, ink: .muted)
            UIControls.field(in: Rect(24, y + 20, width - 48, 36), into: &list)
            accountNameField.frame = NSRect(x: 36, y: y + 27, width: width - 72, height: 22)
            y += 76
            if connection == .custom {
                list.text("Base URL", 24, y, width - 48, size: 11, ink: .muted)
                UIControls.field(
                    in: Rect(24, y + 20, width - 48, 36), invalid: invalidField == .endpoint,
                    into: &list)
                endpointField.frame = NSRect(x: 36, y: y + 27, width: width - 72, height: 22)
                y += 72
                for (i, format) in ProviderFormat.allCases.enumerated() {
                    let w = (width - 64) / Double(ProviderFormat.allCases.count)
                    UIControls.button(
                        format == .openAI
                            ? "OpenAI" : format == .responses ? "Responses" : "Anthropic",
                        in: Rect(24 + Double(i) * (w + 8), y, w, 30),
                        variant: format == style ? .primary : .ghost,
                        action: .select, value: "form.format:" + format.rawValue, into: &list)
                }
                y += 48
            }
            list.text("Credential", 24, y, width - 200, size: 11, ink: .muted)
            if connection == .claude && authentication == .apiKey {
                UIControls.button(
                    "Get API key ↗", in: Rect(width - 168, y - 6, 144, 28),
                    variant: .ghost, state: locked ? .disabled : .normal,
                    action: .select, value: "form.console", into: &list)
            }
            let authentications = ModelAuthentication.allCases
            UIControls.segments(
                authentications.map(\.title),
                selected: authentications.firstIndex(of: authentication) ?? 0,
                in: Rect(24, y + 26, min(300, width - 48), 32),
                action: .select, values: authentications.map { "form.auth:" + $0.rawValue },
                into: &list)
            let keyRect = Rect(24, y + 70, width - 48, 36)
            UISecretField.draw(
                "", id: "connection.key", label: authentication.title,
                revealed: secretInput.revealed, nativeEditor: true, focused: secretInput.focused,
                enabled: !locked, invalid: invalidField == .key, in: keyRect, into: &list)
            secretInput.place(
                in: UISecretFieldLayout(in: keyRect).editor, hidden: false, enabled: !locked)
            y += 126
        }
        if manualModel {
            list.text("Model", 24, y, width - 48, size: 11, ink: .muted)
            UIControls.field(
                in: Rect(24, y + 20, width - 170, 36), invalid: invalidField == .model, into: &list)
            modelField.frame = NSRect(x: 36, y: y + 27, width: width - 194, height: 22)
            UIControls.button(
                "Choose", in: Rect(width - 138, y + 20, 114, 36),
                state: locked ? .disabled : .normal, action: .models, into: &list)
            y += 74
        }
        button(
            &list, Rect(width - 164, y, 140, 36),
            busy
                ? "Connecting…"
                : usePlan && !editing ? "Continue in browser" : editing ? "Save" : "Connect",
            usePlan && !editing ? .signin : .use,
            primary: true, enabled: !locked, loading: busy)
        if busy { button(&list, Rect(width - 272, y, 100, 36), "Cancel", .cancel) }
        if editing {
            button(&list, Rect(24, y, 118, 36), "Load models", .load, enabled: !locked)
            button(
                &list, Rect(150, y, 130, 36), "Test connection", .testConnection, enabled: !locked)
        }
        if tone == .danger || tone == .warning || busy {
            UIControls.alert(
                statusTitle, detail: status, tone: tone,
                in: Rect(24, y + 54, width - 48, min(108, max(72, height - y - 70))), into: &list)
        }
    }
    override func handle(_ hit: HitRegion) {
        if hit.action == .connections, !busy {
            showingAccounts = true
            secretInput.reset()
            invalidate()
            return
        }
        if showingAccounts {
            guard !busy else { return }
            if handleAccountAction(hit) { return }
            if hit.value == "credentials.storage" || hit.value == "credentials.import" {
                let importing = hit.value == "credentials.import"
                let alert = NSAlert()
                alert.messageText =
                    importing ? "Import existing Keychain accounts?" : "Credential storage"
                alert.informativeText =
                    importing
                    ? "This may ask for access to old Keychain records once. Credentials are copied into the selected store."
                    : "Local JSON stores secrets unencrypted in an owner-only file and avoids Keychain prompts during development. Switching copies saved credentials; the previous store is retained."
                alert.addButton(withTitle: importing ? "Import" : "Keychain")
                alert.addButton(withTitle: importing ? "Cancel" : "Local JSON (Development)")
                if !importing { alert.addButton(withTitle: "Cancel") }
                let response = alert.runModal()
                if importing && response != .alertFirstButtonReturn { return }
                if !importing && response == .alertThirdButtonReturn { return }
                let mode: CredentialStore.Mode? =
                    importing ? nil : (response == .alertFirstButtonReturn ? .keychain : .localJSON)
                operation = .connect
                task = Task { [weak self] in
                    guard let self else { return }
                    defer {
                        operation = nil
                        invalidate()
                    }
                    do { try await store.changeCredentialStorage(mode) } catch {
                        store.error = error.localizedDescription
                    }
                }
                return
            }
            if hit.value == "pool.page" {
                accountPage = max(0, accountPage + (hit.action == .up ? -1 : 1))
                invalidate()
                return
            }
            if hit.action == .toggle || hit.action == .close {
                let id = String(hit.value.dropFirst(hit.value.hasPrefix("chat:") ? 5 : 4)),
                    chat = hit.value.hasPrefix("chat:")
                operation = .connect
                task = Task { [weak self] in
                    guard let self else { return }
                    defer {
                        operation = nil
                        invalidate()
                    }
                    do {
                        if hit.value == "pool.routing" {
                            try await store.setRoundRobinConnections(!store.roundRobinConnections)
                        } else {
                            try await store.updateConnectionAccount(
                                id, chat: chat, remove: hit.action == .close)
                        }
                    } catch {
                        self.error(error)
                        showingAccounts = false
                    }
                    invalidate()
                }
                return
            }
            if hit.action == .select {
                showingAccounts = false
                editingChatID = nil
                if hit.value.hasPrefix("chat:") {
                    let id = String(hit.value.dropFirst(5))
                    editingChatID = id
                    task = Task { [weak self] in
                        guard let self else { return }
                        do {
                            try await store.chatGPT.selectAccount(id)
                            await store.refreshAccountRows()
                            restoreAccount()
                        } catch { self.error(error) }
                        invalidate()
                    }
                } else if let entry = store.connectionEntries.first(where: {
                    "api:" + $0.id == hit.value
                }) {
                    store.editingConnectionID = entry.id
                    selectPreset(
                        ConnectionPreset.allCases.first(where: { $0.title == entry.name })
                            ?? .custom)
                }
                invalidate()
                return
            }
            guard [.signin, .claude, .connection].contains(hit.action) else { return }
            showingAccounts = false
            store.editingConnectionID = nil
            editingChatID = nil
            if hit.action == .connection {
                selectPreset(
                    ConnectionPreset(rawValue: hit.value.replacingOccurrences(of: "add:", with: ""))
                        ?? .custom)
                if connection == .chatGPT { usePlan = true }
                invalidate()
                return
            }
        }
        if hit.action == .close, hit.value.hasPrefix("api:") || hit.value.hasPrefix("chat:") {
            runAccountChange { [self] in
                let chat = hit.value.hasPrefix("chat:")
                try await store.updateConnectionAccount(
                    String(hit.value.dropFirst(chat ? 5 : 4)), chat: chat, remove: true)
                showingAccounts = true
            }
            return
        }
        if hit.value == "form.console", connection == .claude, !busy {
            operations.openConsole()
            return
        }
        if hit.value == "form.browser" || hit.value == "form.api" {
            usePlan = hit.value == "form.browser"
            secretInput.reset()
            invalidate()
            return
        }
        if hit.value.hasPrefix("form.format:"),
            let format = ProviderFormat(rawValue: String(hit.value.dropFirst(12)))
        {
            style = format
            models = []
            invalidate()
            return
        }
        if hit.value.hasPrefix("form.auth:"),
            !busy,
            let auth = ModelAuthentication(rawValue: String(hit.value.dropFirst(10)))
        {
            authentication = auth
            updateCredentialLabels()
            invalidate()
            return
        }
        if hit.action == .cancel {
            cancelRequest()
            return
        }
        guard operation != .signIn, operation != .connect, operation != .test else { return }
        switch hit.action {
        case .toggleSecret: if hit.value == "connection.key", !usePlan { secretInput.toggle() }
        case .signin: if !busy { signIn() }
        case .chatGPTUsage:
            NSWorkspace.shared.open(URL(string: ModelRequestFailure.chatGPTUsageURL)!)
        case .testConnection: if !busy { if usePlan { testChatGPT() } else { testAPI() } }
        case .claude:
            if !busy {
                if hit.value == "add" { selectPreset(.claude) }
                connectClaude()
            }
        case .connection, .protocol, .models, .authentication: showChoices(hit)
        case .load: if !busy { loadModels() }
        case .use:
            if !busy {
                if !usePlan, connection == .claude,
                    keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    connectClaude()
                } else {
                    connect()
                }
            }
        default: break
        }
        invalidate()
    }
    private func connectClaude() {
        if usePlan || connection != .claude { selectPreset(.claude) }
        if keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            keyField.placeholderString =
                authentication == .apiKey
                ? "Paste your Claude API key" : "Paste your Claude API access token"
            setStatus(
                authentication == .apiKey
                    ? "Add your Claude API key" : "Add your Claude access token",
                detail: authentication == .apiKey
                    ? "Create a key in your Claude Console, paste it here, then click Connect. Usage is billed to your API account."
                    : "Paste an API access token obtained through your organization's workload federation. Raw OIDC identity tokens must be exchanged first."
            )
            // Lay out the selected API form before focusing its secure editor.
            invalidate()
            secretInput.focus()
            if authentication == .apiKey { operations.openConsole() }
        } else if endpoint.model.isEmpty {
            loadModels()
        } else {
            connect()
        }
    }
    private var displayedDefaults: [String: ConnectionSelection] {
        var values = store.connectionDefaults
        if values[ConnectionRole.general.rawValue] == nil,
            let row = accountRows.first(where: {
                $0.enabled
                    && ($0.provider == store.selectedProvider
                        || ($0.provider == "ChatGPT"
                            && store.selectedProvider == BuiltinProvider.chatGPTPlan.rawValue))
            })
        {
            values[ConnectionRole.general.rawValue] = .init(accountID: row.id, model: row.model)
        }
        return values
    }
    private func runAccountChange(_ change: @escaping @MainActor () async throws -> Void) {
        operation = .connect
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                operation = nil
                invalidate()
            }
            do { try await change() } catch { self.error(error) }
        }
    }
    private func handleAccountAction(_ hit: HitRegion) -> Bool {
        if hit.value.hasPrefix("filter:"),
            let filter = ConnectionAccountFilter(rawValue: String(hit.value.dropFirst(7)))
        {
            accountFilter = filter
            accountPage = 0
            invalidate()
            return true
        }
        if hit.value.hasPrefix("routing:"),
            let mode = ConnectionRouting(rawValue: String(hit.value.dropFirst(8)))
        {
            runAccountChange { [store] in try await store.setConnectionRouting(mode) }
            return true
        }
        if hit.action == .sort {
            descending = accountSort == hit.value ? !descending : true
            accountSort = hit.value
            accountPage = 0
            invalidate()
            return true
        }
        if hit.value.hasPrefix("default:"),
            let role = ConnectionRole(rawValue: String(hit.value.dropFirst(8)))
        {
            chooseDefault(role, at: hit.rect)
            return true
        }
        if hit.value == "credentials.localJSON" || hit.value == "credentials.keychain" {
            let mode: CredentialStore.Mode =
                hit.value == "credentials.localJSON" ? .localJSON : .keychain
            guard mode != CredentialStore.shared.mode else { return true }
            runAccountChange { [store] in try await store.changeCredentialStorage(mode) }
            return true
        }
        if hit.value.hasPrefix("drag:") {
            focusedAccount = String(hit.value.dropFirst(5))
            return true
        }
        return false
    }
    private func chooseDefault(_ role: ConnectionRole, at rect: Rect) {
        let rows = allAccountRows.filter { $0.enabled && !$0.model.isEmpty }
        var items = rows.map { row in
            PopoverChoice(
                title: row.provider + " · " + row.model, detail: row.account,
                selected: store.connectionDefaults[role.rawValue]?.accountID == row.id)
        }
        let inherits = role != .general
        if inherits {
            items.insert(
                PopoverChoice(
                    title: "Same as default model", detail: "",
                    selected: store.connectionDefaults[role.rawValue] == nil), at: 0)
        }
        guard !items.isEmpty else { return }
        do {
            choices?.close()
            choices = try ChoicePopover(
                title: role.title, choices: items, width: 390,
                choose: { [weak self] index in
                    guard let self else { return }
                    let selection: ConnectionSelection?
                    if inherits && index == 0 {
                        selection = nil
                    } else {
                        let row = rows[index - (inherits ? 1 : 0)]
                        chooseDefaultModel(role, row: row, at: rect)
                        return
                    }
                    runAccountChange { [store] in
                        try await store.setConnectionDefault(role, selection: selection)
                    }
                }, dismissed: { [weak self] in self?.choices = nil })
            choices?.show(
                above: NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
                in: surface)
        } catch { self.error(error) }
    }
    private func chooseDefaultModel(_ role: ConnectionRole, row: ConnectionTableRow, at rect: Rect)
    {
        let account = row.id.hasPrefix("chat:")
        let endpoint: ProxyEndpoint
        if account {
            endpoint = .init(
                baseURL: "https://api.openai.com/v1", model: row.model, style: .responses)
        } else if let entry = store.connectionEntries.first(where: { "api:" + $0.id == row.id }) {
            endpoint = entry.endpoint
        } else {
            return
        }
        operation = .catalog
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                operation = nil
                invalidate()
            }
            do {
                let isGeminiDecision = role == .decision && GeminiDecisionClient.recognizes(endpoint)
                let available: [String]
                do { available = try await operations.catalog(account, endpoint) }
                catch {
                    guard isGeminiDecision else { throw error }
                    available = [] // The typed service is not always in the chat model catalog.
                }
                guard !closed, !Task.isCancelled else { return }
                let ids = Array(Set(available + [row.model]
                    + (isGeminiDecision ? [GeminiDecisionClient.modelID] : [])))
                    .filter { !$0.isEmpty && (role == .decision || $0 != GeminiDecisionClient.modelID) }.sorted()
                choices = try ChoicePopover(
                    title: role.title + " · " + row.provider,
                    choices: ids.map {
                        PopoverChoice(
                            title: $0, detail: $0 == GeminiDecisionClient.modelID
                                ? "Dedicated Decisions API · four-choice routing" : "",
                            selected: store.connectionDefaults[role.rawValue]?.model == $0)
                    },
                    width: 420,
                    choose: { [weak self] index in
                        guard let self else { return }
                        let selection = ConnectionSelection(accountID: row.id, model: ids[index])
                        runAccountChange { [store] in
                            try await store.setConnectionDefault(role, selection: selection)
                        }
                    }, dismissed: { [weak self] in self?.choices = nil })
                choices?.show(
                    above: NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
                    in: surface)
            } catch { self.error(error) }
        }
    }
    private func account(at point: CGPoint) -> String? {
        let rows = accountRows
        let geometry = ConnectionTableGeometry(
            width: tableWidth, height: tableHeight, top: embedded ? 12 : 52)
        let start = geometry.start(page: accountPage, count: rows.count)
        for (offset, row) in rows.dropFirst(start).prefix(geometry.pageSize).enumerated() {
            let rect = geometry.row(offset)
            if point.y >= rect.y && point.y < rect.y + rect.height { return row.id }
        }
        return nil
    }
    private func beginAccountDrag(_ point: CGPoint) -> Bool {
        guard showingAccounts, !busy, store.connectionRouting == .priority,
            point.x >= 24, point.x < 48, let id = account(at: point)
        else { return false }
        draggingAccount = id
        focusedAccount = id
        surface.window?.makeFirstResponder(surface)
        invalidate()
        return true
    }
    private func updateAccountDrag(_ point: CGPoint) {
        guard draggingAccount != nil else { return }
        let next = account(at: point)
        if dropAccount != next {
            dropAccount = next
            invalidate()
        }
    }
    private func endAccountDrag(_ point: CGPoint) {
        defer {
            dropAccount = nil
            invalidate()
        }
        guard let source = draggingAccount else { return }
        draggingAccount = nil
        guard let target = account(at: point), target != source else { return }
        let rows = accountRows
        let geometry = ConnectionTableGeometry(
            width: tableWidth, height: tableHeight, top: embedded ? 12 : 52)
        let start = geometry.start(page: accountPage, count: rows.count)
        let offset = (rows.firstIndex { $0.id == target } ?? start) - start
        moveAccount(
            source, relativeTo: target,
            after: point.y > geometry.row(offset).y + geometry.rowHeight / 2)
    }
    private func moveAccount(_ source: String, relativeTo target: String, after: Bool) {
        var ids = accountRows.map(\.id)
        ids.removeAll { $0 == source }
        guard let index = ids.firstIndex(of: target) else { return }
        ids.insert(source, at: index + (after ? 1 : 0))
        runAccountChange { [store] in try await store.reorderConnections(ids) }
    }
    private func reorderAccountKey(_ event: NSEvent) -> Bool {
        guard showingAccounts, store.connectionRouting == .priority,
            let selected = focusedAccount, [125, 126].contains(event.keyCode)
        else { return false }
        let ids = accountRows.map(\.id)
        guard let index = ids.firstIndex(of: selected) else { return false }
        let next = index + (event.keyCode == 125 ? 1 : -1)
        guard ids.indices.contains(next) else { return true }
        var reordered = ids
        reordered.swapAt(index, next)
        runAccountChange { [store] in try await store.reorderConnections(reordered) }
        return true
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool
    {
        guard selector == #selector(NSResponder.insertNewline(_:)), control === keyField,
            connection == .claude, !busy
        else { return false }
        connect()
        return true
    }
    private func setStatus(_ title: String, detail: String, tone: UIControls.Tone = .information) {
        statusTitle = title
        status = detail
        self.tone = tone
        if !closed { invalidate() }
    }
    private func error(_ error: Error, key: String = "") {
        var text = error.localizedDescription
        for secret in [key, keyField.stringValue] where !secret.isEmpty {
            text = text.replacingOccurrences(of: secret, with: "••••")
        }
        setStatus("Connection needs attention", detail: text, tone: .danger)
    }
    private func selectPreset(_ preset: ConnectionPreset) {
        if let entry = store.connectionEntries.first(where: { $0.id == store.editingConnectionID }),
            entry.name != preset.title
        {
            store.editingConnectionID = nil
        }
        cancelRequest(announce: false)
        selectedSource = true
        usePlan = false
        connection = preset
        style = preset.format
        authentication = .apiKey
        models = preset.suggestedModels
        modelField.stringValue = preset.defaultModel ?? ""
        secretInput.reset()
        invalidField = nil
        keyField.placeholderString =
            preset == .claude
            ? "Paste your Claude API key"
            : (preset == .morph ? "Paste your Morph API key" : "API or proxy key, if required")
        endpointField.stringValue = preset.baseURL ?? "http://localhost:11434/v1"
        accountNameField.stringValue =
            store.connectionEntries.first(where: {
                $0.id == store.editingConnectionID && $0.name == preset.title
            })?.label ?? ""
        if let saved = store.savedConnection(for: preset) {
            endpointField.stringValue = saved.baseURL
            modelField.stringValue = saved.model
            style = saved.style
            authentication = saved.authentication
            keyField.stringValue = saved.apiKey
        }
        updateCredentialLabels()
        setStatus(
            "Set up \(preset.apiTitle)",
            detail:
                preset == .morph
                ? "Paste your Morph API key. Kimi K3.1 is selected; choose a Flash model for faster responses. Test the connection, then use it."
                : "Use your own API key, or select Bearer token for an exchanged API access token. Load models, choose one, then use the connection."
        )
    }
    private func showChoices(_ hit: HitRegion) {
        choices?.close()
        choices = nil
        let items: [PopoverChoice]
        let selectedPreset = connection, selectedStyle = style, model = modelField.stringValue,
            modelIDs = models
        let hasAccount = store.chatGPTEmail != nil
        switch hit.action {
        case .connection:
            items =
                (hasAccount
                    ? [
                        PopoverChoice(
                            title: "ChatGPT account", detail: "Browser sign-in", selected: usePlan)
                    ] : [])
                + ConnectionPreset.allCases.map {
                    PopoverChoice(
                        title: $0.apiTitle, detail: "Your API credentials",
                        selected: !usePlan && $0 == selectedPreset)
                }
        case .authentication:
            items = ModelAuthentication.allCases.map {
                PopoverChoice(
                    title: $0.title,
                    detail: $0 == .apiKey
                        ? "Your provider API key"
                        : "Exchanged API access token; renew when expired",
                    selected: $0 == authentication)
            }
        case .protocol:
            items = ProviderFormat.allCases.map {
                PopoverChoice(title: $0.title, detail: "", selected: $0 == selectedStyle)
            }
        case .models:
            if modelIDs.isEmpty {
                loadModels()
                return
            }
            items = modelIDs.map { PopoverChoice(title: $0, detail: "", selected: $0 == model) }
        default: return
        }
        guard !items.isEmpty else { return }
        do {
            choices = try ChoicePopover(
                title: "", choices: items, width: max(390, hit.rect.width),
                choose: { [weak self] index in
                    guard let self else { return }
                    switch hit.action {
                    case .connection:
                        if hasAccount, index == 0 {
                            self.cancelRequest(announce: false)
                            self.selectedSource = false
                            self.models = []
                            self.secretInput.reset()
                            self.restoreAccount()
                        } else {
                            self.selectPreset(
                                ConnectionPreset.allCases[index - (hasAccount ? 1 : 0)])
                        }
                    case .protocol:
                        self.cancelRequest(announce: false)
                        self.style = ProviderFormat.allCases[index]
                        self.models = []
                        self.setStatus(
                            "Protocol changed",
                            detail: "Load models again, or enter a model ID for this protocol.")
                    case .authentication:
                        self.cancelRequest(announce: false)
                        self.authentication = ModelAuthentication.allCases[index]
                        self.secretInput.reset()
                        self.models = []
                        self.keyField.placeholderString =
                            self.authentication == .apiKey
                            ? "Paste your API key" : "Paste your API access token (without Bearer)"
                        self.updateCredentialLabels()
                        self.setStatus(
                            "Enter your \(self.authentication.title.lowercased())",
                            detail: self.authentication == .apiKey
                                ? "This connection uses your own provider account."
                                : "Use an API access token, not a raw OIDC identity token. Reconnect with a new token when it expires; headless deployments can rotate a token file."
                        )
                    case .models:
                        self.modelField.stringValue = modelIDs[index]
                        self.invalidField = nil
                    default: break
                    }
                    self.invalidate()
                }, dismissed: { [weak self] in self?.choices = nil })
            choices?.show(
                above: NSRect(
                    x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height),
                in: surface)
        } catch { self.error(error) }
    }
    private func begin(_ operation: Operation) -> UUID {
        self.operation = operation
        invalidField = nil
        let id = UUID()
        requestID = id
        choices?.close()
        choices = nil
        surface.window?.makeFirstResponder(surface)
        return id
    }
    private func updateCredentialLabels() {
        let label = authentication == .apiKey ? "API or proxy key" : "Bearer token"
        keyField.setAccessibilityLabel(label)
        secretInput.visible.setAccessibilityLabel(label)
        if authentication == .bearerToken {
            keyField.placeholderString = "Paste your API access token (without Bearer)"
        } else {
            keyField.placeholderString = connection == .claude
                ? "Paste your Claude API key" : "API or proxy key, if required"
        }
    }
    private func finish(_ id: UUID) {
        guard requestID == id else { return }
        requestID = nil
        operation = nil
        task = nil
        if !closed { invalidate() }
    }
    private func cancelRequest(announce: Bool = true) {
        guard operation != .connect else { return }
        let wasBusy = busy
        requestID = nil
        task?.cancel()
        task = nil
        operation = nil
        if announce, wasBusy {
            setStatus(
                "Request cancelled",
                detail: "Your current model is unchanged. You can load models again when ready.")
        }
    }
    private func validateEndpoint() -> Bool {
        guard !usePlan else { return true }
        do {
            _ = try endpoint.url("models")
            return true
        } catch {
            invalidField = .endpoint
            self.error(error)
            return false
        }
    }
    private func adoptModels(_ values: [String]) {
        var seen = Set<String>()
        models = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
            !$0.isEmpty && seen.insert($0).inserted
        }
        if modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            modelField.stringValue =
                models.contains(store.connectedModel) ? store.connectedModel : (models.first ?? "")
        }
    }
    private func loadModels() {
        guard validateEndpoint() else { return }
        let snapshot = endpoint, account = usePlan, id = begin(.catalog)
        setStatus(
            "Loading models", detail: "You can keep typing a model ID while the catalogue loads.")
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.finish(id) }
            do {
                let values = try await operations.catalog(account, snapshot)
                guard requestID == id, !Task.isCancelled else { return }
                adoptModels(values)
                setStatus(
                    models.isEmpty
                        ? "No models returned"
                        : "\(models.count) "
                            + (models.count == 1 ? "model available" : "models available"),
                    detail: models.isEmpty
                        ? "Enter a model ID manually, or check the endpoint and try loading again."
                        : "Choose a loaded model or keep your entered model ID, then use the connection.",
                    tone: models.isEmpty ? .warning : .success)
            } catch {
                if requestID == id, !Task.isCancelled { self.error(error, key: snapshot.apiKey) }
            }
        }
    }
    private func connect() {
        guard validateEndpoint() else { return }
        store.editingConnectionLabel = accountNameField.stringValue
        var snapshot = endpoint
        let preset = connection, account = usePlan, id = begin(.connect)
        setStatus("Connecting", detail: "Saving the selected connection and model.")
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.finish(id) }
            do {
                if snapshot.model.isEmpty {
                    let available = try await operations.catalog(account, snapshot)
                    guard let model = available.first else {
                        throw WorkspaceError.invalid(
                            "No models returned. Enter a model in the account editor.")
                    }
                    snapshot.model = model
                    modelField.stringValue = model
                }
                try await operations.connect(account, preset, snapshot)
                guard requestID == id else { return }
                secretInput.reset()
                showingAccounts = returnsToAccounts
                if !closed {
                    if embedded {
                        setStatus(
                            "Connection saved",
                            detail:
                                "\(snapshot.model) is ready. Use Test connection to verify a reply.",
                            tone: .success)
                    } else {
                        invalidate()
                    }
                }
            } catch { if requestID == id { self.error(error, key: snapshot.apiKey) } }
        }
    }
    private func testAPI() {
        guard validateEndpoint(), let test = operations.testAPI, !endpoint.model.isEmpty else {
            return
        }
        let snapshot = endpoint, id = begin(.test)
        setStatus(
            "Testing \(connection.title)",
            detail: "Sending one short prompt without conversation history or tools.")
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.finish(id) }
            do {
                let result = try await test(snapshot)
                guard requestID == id, !Task.isCancelled else { return }
                setStatus("Connection works", detail: result, tone: .success)
            } catch {
                guard requestID == id, !Task.isCancelled else { return }
                self.error(error, key: snapshot.apiKey)
            }
        }
    }
    private func testChatGPT() {
        guard let test = operations.testChatGPT, !endpoint.model.isEmpty else { return }
        let model = endpoint.model, id = begin(.test)
        setStatus(
            "Testing ChatGPT sign-in",
            detail: "Sending one short prompt with no history, tools, thinking or speed overrides.")
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.finish(id) }
            do {
                let result = try await test(model)
                guard requestID == id, !Task.isCancelled else { return }
                setStatus("ChatGPT connection works", detail: result, tone: .success)
            } catch {
                guard requestID == id, !Task.isCancelled else { return }
                if let failure = error as? ModelRequestFailure {
                    var detail = "The direct test was rejected: \(failure.code ?? "unknown code")."
                    if let status = failure.httpStatus { detail += " HTTP \(status)." }
                    if let request = failure.requestID { detail += " Request \(request)." }
                    detail += " No history, tools, thinking or speed overrides were sent."
                    setStatus("ChatGPT test blocked", detail: detail, tone: .warning)
                } else {
                    self.error(error)
                }
            }
        }
    }
    private func signIn() {
        let id = begin(.signIn)
        selectedSource = false
        setStatus(
            "Starting browser sign-in",
            detail: "Complete sign-in in your browser, then return to Sting.")
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.finish(id) }
            do {
                let reportProgress: @MainActor @Sendable (String) -> Void = { [weak self] message in
                    self?.signInProgress(message, id: id)
                }
                let values = try await operations.signIn { message in
                    await reportProgress(message)
                }
                guard requestID == id, !Task.isCancelled else { return }
                NSApp.activate(ignoringOtherApps: true)
                if !embedded { window?.makeKeyAndOrderFront(nil) }
                usePlan = true
                connection = .chatGPT
                style = .responses
                endpointField.stringValue = "https://api.openai.com/v1"
                modelField.stringValue = ""
                secretInput.reset()
                adoptModels(values)
                guard !modelField.stringValue.isEmpty else {
                    setStatus(
                        "Sign-in saved",
                        detail: "No models were returned. Retry Load models or enter a model ID.",
                        tone: .warning)
                    return
                }
                operation = .connect
                setStatus("Finishing sign-in", detail: "Saving your selected model.")
                try await operations.connect(true, .chatGPT, endpoint)
                if requestID == id, !closed {
                    showingAccounts = returnsToAccounts
                    if embedded {
                        setStatus(
                            "ChatGPT connected",
                            detail: "Your model is ready. You can test the connection below.",
                            tone: .success)
                    } else {
                        invalidate()
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
            } catch {
                guard requestID == id, !Task.isCancelled else { return }
                if store.chatGPTEmail != nil {
                    if !usePlan {
                        modelField.stringValue = store.savedChatGPTModel
                        secretInput.reset()
                        models = []
                    }
                    usePlan = true
                    connection = .chatGPT
                    style = .responses
                    endpointField.stringValue = "https://api.openai.com/v1"
                    setStatus(
                        "Sign-in is saved",
                        detail:
                            "\(error.localizedDescription) Retry Load models; you do not need to sign in again.",
                        tone: .warning)
                } else {
                    self.error(error)
                }
            }
        }
    }
    private func signInProgress(_ message: String, id: UUID) {
        guard requestID == id else { return }
        setStatus("Browser sign-in", detail: message)
    }
    func controlTextDidChange(_ notification: Notification) {
        if notification.object as AnyObject? === searchField {
            accountPage = 0
            invalidate()
            return
        }
        invalidField = nil
        if notification.object as AnyObject? === endpointField
            || notification.object as AnyObject? === keyField
        {
            choices?.close()
            choices = nil
            cancelRequest(announce: false)
            models =
                !usePlan && endpoint.baseURL == connection.baseURL && style == connection.format
                ? connection.suggestedModels : []
            setStatus(
                "Connection details changed",
                detail: "Load models for this endpoint, or enter a model ID manually.")
        }
        invalidate()
    }
    func controlTextDidBeginEditing(_ notification: Notification) { invalidate() }
    func controlTextDidEndEditing(_ notification: Notification) {
        if notification.object as AnyObject? === endpointField, !busy, !usePlan,
            !endpointField.stringValue.isEmpty
        {
            _ = validateEndpoint()
        }
        invalidate()
    }
    override func windowWillClose(_ notification: Notification) {
        closed = true
        balanceTask?.cancel()
        choices?.close()
        choices = nil
        secretInput.reset()
        // A submitted connection finishes its save. Discovery and browser waits
        // are cancelled; a late response cannot repaint a closed/reopened form.
        if operation != .connect { cancelRequest(announce: false) }
        super.windowWillClose(notification)
    }
}
