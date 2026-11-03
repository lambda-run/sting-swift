import AppKit
import StingProtocol
import StingRuntime
import StingProviders
import StingRender

@MainActor
final class WorkspaceStore {
    var snapshot = WorkspaceSnapshot() { didSet { notify() } }
    private(set) var index=WorkspaceIndex(WorkspaceSnapshot())
    private(set) var structureRevision=0
    private let indexBuilder=WorkspaceIndexBuilder()
    private(set) var treeSelection=TreeSelection()
    var selectedIDs:Set<String> { treeSelection.ids }
    var selectedID:String? {
        get { treeSelection.focus }
        set { var next=treeSelection; next.replace(newValue); applySelection(next) }
    }
    func selectTree(_ id:String,gesture:TreeSelection.Gesture,visible:[String]) {
        var next=treeSelection; next.select(id,gesture:gesture,visible:visible); applySelection(next)
    }
    func toggleVisualRows() {
        var next=treeSelection; next.toggleVisualRows(); applySelection(next)
    }
    func selectAllTree(_ visible:[String]) {
        var next=treeSelection; next.selectAll(visible); applySelection(next)
    }
    private func applySelection(_ next:TreeSelection) {
        guard next != treeSelection else { return }
        let previous=treeSelection.focus
        treeSelection=next
        if let selectedID,selectedID != previous {
            if NSApp.isActive { updateInbox { $0.markResourceRead(selectedID) } }
            if selectedID==attentionNodeID { attentionNodeID=nil; attentionReason=nil }
            if case .artifact = snapshot.node(selectedID)?.content { Task { await discover(selectedID) } }
        }
        notify()
    }
    var highlightedID: String? { didSet { if highlightedID != oldValue { notify() } } }
    var secondaryID: String?
    var query = ""
    var filter = "all"
    var showInspector = true { didSet { notify() } }
    var showTreeGuides = UserDefaults.standard.object(forKey:"Sting.treeGuides") as? Bool ?? true { didSet { UserDefaults.standard.set(showTreeGuides,forKey:"Sting.treeGuides"); notify() } }
    var showSidebar = true { didSet { notify() } }
    var showHiddenFiles = UserDefaults.standard.bool(forKey:"Sting.showHiddenFiles") { didSet { UserDefaults.standard.set(showHiddenFiles,forKey:"Sting.showHiddenFiles"); notify() } }
    var showPalette = false { didSet { if showPalette { onShowPalette?() } } }
    var paletteQuery = ""
    var error: String? { didSet { if let error { recordNotice(key:"error:"+error,kind:.error,title:"Needs attention",detail:error); attentionReason=error; onError?(error) } } }
    var workingDirectory: String
    var composerFocus = 0
    var showProxies = false { didSet { if showProxies { onShowConnections?() } } }
    private(set) var selectedProvider = "demo" { didSet { notify() } }
    var connectedProviders: [String] = []
    var connectedModel = "" { didSet { notify() } }
    var attentionReason:String? { didSet { notify() } }
    var attentionNodeID:String?
    var onAttention:(()->Void)?
    var onShowNotifications:(()->Void)?
    private(set) var inbox:NotificationInbox = {
        guard let data=UserDefaults.standard.data(forKey:"Sting.notifications"),let value=try? JSONDecoder().decode(NotificationInbox.self,from:data) else { return NotificationInbox() }
        return value
    }()
    var unreadCount:Int { inbox.unreadCount }
    var requestsAttention:Bool { unreadCount>0 || approvalWindow != nil }
    private func updateInbox(_ update:(inout NotificationInbox)->Void) {
        var next=inbox; update(&next)
        guard next != inbox else { return }
        inbox=next
        UserDefaults.standard.set(try? JSONEncoder().encode(next),forKey:"Sting.notifications")
        notify()
    }
    func recordNotice(key:String=UUID().uuidString,kind:WorkspaceNotice.Kind,title:String,detail:String="",resourceID:String?=nil) {
        updateInbox { $0.record(key:key,kind:kind,title:title,detail:detail,resourceID:resourceID) }
    }
    func markNoticeRead(_ id:String) { updateInbox { $0.markRead(id) } }
    func markNoticesRead() { updateInbox { $0.markAllRead() } }
    func markNoticesRead(_ ids:Set<String>) { updateInbox { $0.markRead(ids) } }
    func dismissNotices(_ ids:Set<String>) { updateInbox { $0.dismiss(ids) } }
    func dismissNotice(_ id:String) { updateInbox { $0.dismiss(id) } }
    func openNotice(_ notice:WorkspaceNotice) {
        updateInbox { $0.markRead(notice.id) }
        if notice.key==activeApprovalKey,!notice.resolved,let approvalWindow { approvalWindow.showWindow(nil); return }
        if let resourceID=notice.resourceID,snapshot.node(resourceID) != nil {
            selectedID=resourceID; onViewKind?(.automatic)
        } else if notice.kind == .error { onError?(notice.detail) }
    }
    func isActionable(_ notice:WorkspaceNotice)->Bool {
        guard notice.kind == .approval,!notice.resolved else { return false }
        return notice.key==activeApprovalKey || (snapshot.hostRequests ?? []).contains { notice.key=="approval:"+$0.id }
    }
    func respondToNotices(_ ids:Set<String>,approved:Bool) {
        let selected=inbox.notices.filter { ids.contains($0.id) && isActionable($0) }
        guard !selected.isEmpty else { return }
        Task {
            for notice in selected {
                if notice.key==activeApprovalKey { approvalResponse?(approved) }
                else if let request=(snapshot.hostRequests ?? []).first(where:{notice.key=="approval:"+$0.id}) {
                    do {
                        try await engine.answerHostRequest(id:request.id,approved:approved)
                        snapshot.hostRequests?.removeAll { $0.id==request.id }
                        updateInbox { $0.resolve(key:notice.key) }
                    } catch { self.error=error.localizedDescription }
                }
            }
        }
    }
    var toast:String? { didSet { notify() } }
    private var toastTask:Task<Void,Never>?
    private let vault=ConnectionVault()
    private var connections=ConnectionVault.State()
    private var restoring:Task<Void,Never>?
    var approvalMode=ApprovalMode(rawValue:UserDefaults.standard.string(forKey:"Sting.approval") ?? "automatic") ?? .automatic {
        didSet { UserDefaults.standard.set(approvalMode.rawValue,forKey:"Sting.approval"); notify() }
    }
    private var approvalWindow:NoticeWindow?
    private var activeApprovalKey:String?
    private var approvalResponse:((Bool)->Void)?
    private var hostRequestTask:Task<Void,Never>?
    private var activeHostRequestID:String?
    var onPresentResource:((String,ResourceViewKind)->Bool)?
    let engine: any WorkspaceClient
    let chatGPT: ChatGPTAccount
    var chatGPTEmail:String?
    private(set) var commandRegistry = try! CommandRegistry(definitions: CommandRegistry.catalog)
    private let keymapFile: URL
    private let fileAccess:FileAccessController
    var onShowPalette: (() -> Void)?
    var onShowConnections: (() -> Void)?
    var onError: ((String) -> Void)?
    var onOpenWindow: ((String) -> Void)?
    var onDebugReport:(()->String)?
    var onPaneAction: ((String) -> Void)?
    var onShowComposer: (() -> Void)?
    var onInsert: (() -> Void)?
    var onSaveDocument: (() -> Void)?
    var onEditKeymap: (() -> Void)?
    var onKeymapChanged: (() -> Void)?
    var onViewKind:((ResourceViewKind)->Void)?
    var onViewIntent: ((ViewIntent)->Void)?
    var onSlots:(()->Void)?
    var onDictationText:((String)->Void)?
    var onEnableDictation:(()->Void)?
    var onRequestMicrophone:(()->Void)?
    private(set) var metricSlots:MetricSlots = {
        guard let data=UserDefaults.standard.data(forKey:"Sting.slots"),let slots=try? JSONDecoder().decode(MetricSlots.self,from:data) else { return MetricSlots() }; return slots
    }()
    func setSlots(_ columns:[MetricColumn]?) {
        guard let id=selectedID else { return }
        metricSlots.overrides[id]=columns
        UserDefaults.standard.set(try? JSONEncoder().encode(metricSlots),forKey:"Sting.slots")
        notify()
    }
    private var subscription: Task<Void, Never>?
    private var receivedFirstSnapshot=false
    private var promptWindow:TextPromptWindow?
    private final class Observer {
        weak var owner: AnyObject?
        let action: @MainActor ()->Void
        init(_ owner:AnyObject,_ action:@escaping @MainActor ()->Void) { self.owner=owner; self.action=action }
    }
    private var observers:[Observer]=[]
    func observe(_ owner:AnyObject,_ action:@escaping @MainActor ()->Void) { observers.append(Observer(owner,action)) }
    private func notify() {
        observers.removeAll { $0.owner==nil }
        for observer in observers { observer.action() }
    }

    init(engine: any WorkspaceClient, workingDirectory: String, keymapFile: URL, chatGPT:ChatGPTAccount) {
        self.engine = engine; self.workingDirectory = workingDirectory
        self.chatGPT=chatGPT
        self.keymapFile=keymapFile
        self.fileAccess=FileAccessController(engine:engine,directory:keymapFile.deletingLastPathComponent())
        Task { await self.fileAccess.restore() }
        if let data=try? Data(contentsOf:keymapFile), let document=try? JSONDecoder().decode(KeymapDocument.self,from:data), let registry=try? commandRegistry.applying(document) { commandRegistry=registry }
        DesktopCommands.registry=commandRegistry
        restoring=Task { [weak self] in await self?.restoreConnections() }
        subscription = Task { [weak self] in
            let updates = await engine.snapshots()
            for await snapshot in updates {
                guard let self else { return }
                let prepared=await self.indexBuilder.prepare(snapshot)
                if self.receivedFirstSnapshot,let failed=snapshot.nodes.first(where:{$0.status == .failed && $0.actionResult?.failure != .denied && self.snapshot.node($0.id)?.status != .failed}) {
                    self.attentionNodeID=failed.id; self.attentionReason=failed.title
                }
                if self.receivedFirstSnapshot {
                    self.updateInbox { $0.recordTransitions(from:self.snapshot,to:snapshot,viewedResourceID:NSApp.isActive ? self.selectedID:nil) }
                }
                self.receivedFirstSnapshot=true
                self.index=prepared.index; self.structureRevision=prepared.structureRevision
                self.snapshot = snapshot
                var selection=self.treeSelection; selection.retain(Set(snapshot.nodes.map(\.id))); self.applySelection(selection)
                if let id=self.activeHostRequestID,!(snapshot.hostRequests ?? []).contains(where:{$0.id==id}) { self.approvalWindow?.close() }
                self.processHostRequests()
                if self.selectedID != nil && snapshot.node(self.selectedID) == nil { self.selectedID = snapshot.nodes.first?.id }
                if let error = await engine.lastError() { self.error = "Could not save workspace: \(error)" }
            }
        }
    }
    var selected: ResourceNode? { index.node(selectedID) }
    private var defaultParentID: String? { selected?.id ?? snapshot.localMachine?.id ?? snapshot.primaryWorkspace?.id }
    var activeCount: Int { snapshot.nodes.filter { $0.status == .running }.count }

    private var discoveries=Set<String>()
    func discover(_ id:String) async {
        guard discoveries.insert(id).inserted else { return }
        defer { discoveries.remove(id) }
        let path:String?
        switch snapshot.node(id)?.content {
        case .directory(let value),.project(let value),.artifact(let value),.textFile(let value,_):path=value
        default:path=nil
        }
        do { try await withFileAccess(path:path) { try await self.engine.discover(id) } }
        catch is CancellationError { }
        catch { self.error="Could not open \(snapshot.node(id)?.title ?? "folder"): \(error.localizedDescription)" }
    }
    func openDocument(_ id:String) async throws -> EditableDocument? {
        try await withFileAccess(path:snapshot.node(id)?.filePath) { try await self.engine.openDocument(id) }
    }
    func openBinary(_ id:String) async throws -> BinaryDocument {
        try await withFileAccess(path:snapshot.node(id)?.filePath) { try await self.engine.openBinary(id) }
    }
    func removeResources(_ plan:RemovalSelection) async throws {
        _=try await withFileAccess(paths:plan.filePaths) { try await self.engine.send(.removeMany(ids:Array(plan.selectedIDs))) }
    }
    func saveDocument(_ document:EditableDocument,text:String) async throws -> EditableDocument {
        try await withFileAccess(path:document.path) { try await self.engine.saveDocument(document,text:text) }
    }
    func saveBinary(_ document:BinaryDocument,data:Data) async throws -> BinaryDocument {
        try await withFileAccess(path:document.path) { try await self.engine.saveBinary(document,data:data) }
    }
    private func withFileAccess<T:Sendable>(path:String?,operation:() async throws -> T) async throws -> T {
        try await withFileAccess(paths:path.map { [$0] } ?? [],operation:operation)
    }
    private func withFileAccess<T:Sendable>(paths:[String],operation:() async throws -> T) async throws -> T {
        var retried=Set<String>()
        while true {
            do { return try await operation() }
            catch {
                guard WorkspaceError.isFileAccessDenied(error),!paths.isEmpty else { throw error }
                let path=paths.first(where:{error.localizedDescription.contains($0)}) ?? paths.first(where:{!retried.contains($0)}) ?? paths[0]
                if retried.contains(path),!(await fileAccess.recoverAfterDeniedRetry(for:path)) { throw CancellationError() }
                guard try await fileAccess.request(for:path) else { throw CancellationError() }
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
    func execute(_ command:WorkspaceCommand) async throws -> String? {
        if case .send(_,_,let provider,_,_,_) = command,provider=="ChatGPT plan" {
            // Refresh in the desktop before every inference; the daemon receives no refresh token.
            try await engine.connectChatGPT(session:chatGPT.inferenceSession(model:connections.chatGPTModel ?? connectedModel))
        }
        if case .send(let parent,let text,let provider,let ids,_,let options) = command {
            return try await engine.send(.send(parentID:parent,text:text,providerID:provider,contextIDs:ids,approvalMode:approvalMode,options:options ?? inferenceOptions))
        }
        return try await engine.send(command)
    }
    func perform(_ action: String) {
        guard FocusManager.allows(action) else { return }
        showPalette = false
        if PaneResizeCommand(rawValue:action) != nil { onPaneAction?(action); return }
        if action=="theme.glass" {
            DesktopAppearance.shared.update { $0.glass=true }; announce("Glass on"); return
        }
        if action=="glass.blur" {
            DesktopAppearance.shared.update { $0.glassBlur = !$0.blursBackground }
            announce(DesktopAppearance.shared.value.blursBackground ? "Background blur on":"Background blur off"); return
        }
        if ["glass.opacity.increase","glass.opacity.decrease","glass.opacity.reset"].contains(action) {
            DesktopAppearance.shared.update {
                $0.glass=true
                if action=="glass.opacity.reset" { $0.glassOpacity=nil }
                else { $0.adjustGlassOpacity(by:action=="glass.opacity.increase" ? 0.05:-0.05) }
            }
            announce("Glass opacity: \(Int((DesktopAppearance.shared.value.surfaceOpacity*100).rounded()))%")
            return
        }
        if action.hasPrefix("theme."),let theme=ColorTheme(rawValue:String(action.dropFirst(6))) {
            DesktopAppearance.shared.update { $0.selectTheme(theme) }; announce("Theme: \(theme.title)"); return
        }
        if action=="style.glass" {
            DesktopAppearance.shared.update { $0.toggleGlass() }
            announce(DesktopAppearance.shared.value.glass ? (NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? "Glass on · macOS Reduce Transparency is enabled":"Glass on"):"Glass off")
            return
        }
        if action=="style.rounded" { DesktopAppearance.shared.update { $0.rounded.toggle() }; return }
        switch action {
        case "debug.copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(onDebugReport?() ?? "Workspace is not open.",forType:.string)
            announce("Debug report copied")
        case "notifications":onShowNotifications?()
        case "palette": paletteQuery = ""; showPalette = true
        case "conversation":
            send(.create(parentID: defaultParentID, title: "New conversation", content: .conversation), select: true)
        case "workspace":
            prompt(title:"New workspace",initial:"Untitled workspace") { [weak self] title in
                self?.send(.create(parentID:nil,title:title,content:.workspace),select:true)
            }
        case "folder": prompt(title: "New folder", initial: "Untitled folder") { [weak self] title in
            guard let self else { return }; self.send(.create(parentID: self.selectedID, title: title, content: .folder), select: true)
        }
        case "rename":
            guard let selected else { return }
            prompt(title: "Rename item", initial: selected.title) { [weak self] title in self?.send(.rename(id: selected.id, title: title)) }
        case "split", "splitDown", "closePane", "tree":
            if let onPaneAction { onPaneAction(action) }
            else { secondaryID = secondaryID == nil ? selectedID : nil }
        case "window": if let selectedID { onOpenWindow?(selectedID) }
        case "inspector": showInspector.toggle()
        case "sidebar": showSidebar.toggle()
        case "files.hidden": showHiddenFiles.toggle(); announce(showHiddenFiles ? "Hidden files shown":"Hidden files hidden")
        case "guides": showTreeGuides.toggle()
        case "import": importFiles()
        case "directory": chooseDirectory()
        case "connect": if let selectedID { send(.connect(id:selectedID),select:true) }
        case "cancel": if let selectedID { send(.cancel(id: selectedID)) }
        case "undo": send(.undo,select:true)
        case "remove", "removeLine":
            let ids=Array(selectedIDs) // Freeze the group before awaiting confirmation.
            guard !ids.isEmpty else { return }
            Task {
                do {
                    let plan=try RemovalSelection(ids:ids,snapshot:snapshot)
                    let prompt=RemovalPrompt(selection:plan,snapshot:snapshot)
                    guard await approve(title:prompt.title,message:prompt.message,confirmLabel:prompt.action,destructive:true,removal:prompt) else { return }
                    try await removeResources(plan)
                    if let current=selectedID,plan.removedIDs.contains(current) { selectedID=nil }
                    announce("Removed \(plan.nodes.count) \(plan.nodes.count==1 ? "item":"items") · ⌘Z to undo")
                } catch is CancellationError {} catch { self.error=error.localizedDescription }
            }
        case "voice.enable": onEnableDictation?()
        case "voice.access": onRequestMicrophone?()
        case "file.access":
            let path=selected?.filePath ?? workingDirectory
            Task {
                do { if try await fileAccess.request(for:path) { announce("Folder access granted") } }
                catch { self.error=error.localizedDescription }
            }
        case "focus": onInsert?()
        case "composer", "askAI": composerFocus += 1; onShowComposer?()
        case "save": onSaveDocument?()
        case "minimizeWindow":NSApp.keyWindow?.miniaturize(nil)
        case "zoomWindow":NSApp.keyWindow?.zoom(nil)
        case "closeWindow": NSApp.keyWindow?.performClose(nil)
        case "keymap", "settings": onEditKeymap?()
        case "discover":
            if let id=defaultParentID { Task { await discover(id) } }
        case "proxies": showProxies = true
        case "slots": onSlots?()
        case let action where action.hasPrefix("view."):
            if let kind=ResourceViewKind(rawValue:String(action.dropFirst(5))) { onViewKind?(kind) }
        default: break
        }
    }
    func commandState(_ id:String)->String? {
        let appearance=DesktopAppearance.shared.value
        switch id {
        case "style.glass":return appearance.glass ? "On":"Off"
        case "glass.blur":return appearance.blursBackground ? "On":"Off"
        case "style.rounded":return appearance.rounded ? "On":"Off"
        case "files.hidden":return showHiddenFiles ? "Shown":"Hidden"
        case "guides":return showTreeGuides ? "On":"Off"
        case "sidebar":return showSidebar ? "Shown":"Hidden"
        case "inspector":return showInspector ? "Shown":"Hidden"
        default:
            if id=="theme."+appearance.theme.rawValue { return "Current" }
            return nil
        }
    }
    func keymapJSON() -> String {
        let encoder=JSONEncoder(); encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        return (try? String(data:encoder.encode(commandRegistry.keymap),encoding:.utf8)) ?? "{}"
    }
    func saveKeymap(_ json:String) throws {
        let data=Data(json.utf8)
        let document=try JSONDecoder().decode(KeymapDocument.self,from:data)
        let registry=try commandRegistry.applying(document)
        try FileManager.default.createDirectory(at:keymapFile.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:keymapFile,options:.atomic)
        commandRegistry=registry; DesktopCommands.registry=registry; onKeymapChanged?()
    }
    func submit(_ text: String, mode: String, parentID: String?) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if mode == "run" {
            let target=parentID ?? defaultParentID
            let location=CommandLocation.resolve(resourceID:target,index:index,localFallback:workingDirectory)
            send(.shell(parentID:target,command:text,directory:location.directory,executionTargetID:location.targetID),select:true)
        } else if let parentID { send(.send(parentID: parentID, text: text, providerID: selectedProvider == "demo" ? nil : selectedProvider), select: true) }
    }
    func connectProxy(name: String, endpoint: ProxyEndpoint) async throws {
        await restoring?.value
        _ = try endpoint.url("models")
        guard !endpoint.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw WorkspaceError.invalid("Enter a model ID") }
        try await engine.configureProxy(id: name, baseURL: endpoint.baseURL, model: endpoint.model, style: endpoint.style.rawValue, key: endpoint.apiKey)
        var saved=connections; saved.upsert(.init(name:name,endpoint:endpoint))
        try await vault.save(saved); connections=saved
        if !connectedProviders.contains(name) { connectedProviders.append(name) }
        selectedProvider = name; connectedModel=endpoint.model
        recordNotice(kind:.connection,title:"Connected to \(name)",detail:endpoint.model)
        announce("Connected to \(name) · \(endpoint.model)")
    }
    func signInChatGPT(progress:@escaping @Sendable (String) async -> Void = { _ in }) async throws -> [String] {
        chatGPTEmail=try await chatGPT.signIn(openBrowser: { url in
            let opened=await MainActor.run { NSWorkspace.shared.open(url) }
            guard opened else { throw WorkspaceError.invalid("macOS could not open the browser. Check your default browser setting and retry.") }
        },progress:progress)
        await progress("Signed in. Loading the models available to your account…")
        return try await chatGPT.models()
    }
    func useChatGPT(model:String) async throws {
        await restoring?.value
        await chatGPT.selectModel(model)
        try await engine.connectChatGPT(session:chatGPT.inferenceSession(model:model))
        var saved=connections; saved.selected="ChatGPT plan"; saved.chatGPTModel=model
        try await vault.save(saved); connections=saved
        if !connectedProviders.contains("ChatGPT plan") { connectedProviders.append("ChatGPT plan") }
        selectedProvider="ChatGPT plan"; connectedModel=model
        recordNotice(kind:.connection,title:"ChatGPT connected",detail:model)
        announce("ChatGPT connected · \(model)")
    }
    private var modelCatalogs:[String:[ModelDescriptor]]=[:]
    private var modelPreferences:[String:InferenceOptions] = {
        guard let data=UserDefaults.standard.data(forKey:"Sting.inferenceOptions") else { return [:] }
        return (try? JSONDecoder().decode([String:InferenceOptions].self,from:data)) ?? [:]
    }()
    private var modelPreferenceKey:String { selectedProvider+":"+connectedModel }
    var currentModel:ModelDescriptor {
        if let known=modelCatalogs[selectedProvider]?.first(where:{$0.id==connectedModel}) { return known }
        let endpoint=selectedProvider=="ChatGPT plan" ? ProxyEndpoint(baseURL:"https://api.openai.com/v1",model:connectedModel,style:.responses):connections.entries.first(where:{$0.name==selectedProvider})?.endpoint
        return endpoint.map { ModelDescriptor.documented(id:connectedModel,endpoint:$0) } ?? ModelDescriptor(id:connectedModel)
    }
    var inferenceOptions:InferenceOptions { currentModel.validated(modelPreferences[modelPreferenceKey] ?? InferenceOptions()) }
    var availableModels:[ModelDescriptor] { modelCatalogs[selectedProvider] ?? (connectedModel.isEmpty ? []:[currentModel]) }
    func setInferenceOptions(_ value:InferenceOptions) {
        modelPreferences[modelPreferenceKey]=currentModel.validated(value)
        if let data=try? JSONEncoder().encode(modelPreferences) { UserDefaults.standard.set(data,forKey:"Sting.inferenceOptions") }
        notify()
    }
    func loadModelCatalog() async throws {
        let provider=selectedProvider
        let models:[ModelDescriptor]
        if provider=="ChatGPT plan" { models=try await chatGPT.catalog() }
        else if let entry=connections.entries.first(where:{$0.name==provider}) { models=try await ProxyModelProvider(endpoint:entry.endpoint).catalog() }
        else { return }
        modelCatalogs[provider]=models; notify()
    }
    func selectInferenceModel(_ model:String) {
        let provider=selectedProvider
        guard availableModels.contains(where:{$0.id==model}) else { return }
        Task {
            do {
                var saved=connections
                if provider=="ChatGPT plan" { saved.chatGPTModel=model; await chatGPT.selectModel(model) }
                else if let index=saved.entries.firstIndex(where:{$0.name==provider}) {
                    saved.entries[index].model=model
                    let entry=saved.entries[index]
                    try await engine.configureProxy(id:entry.name,baseURL:entry.baseURL,model:model,style:entry.style.rawValue,key:entry.key)
                }
                try await vault.save(saved); connections=saved
                if provider==selectedProvider { connectedModel=model }
            } catch { self.error=error.localizedDescription }
        }
    }
    func selectProvider(_ name:String) {
        guard connectedProviders.contains(name) else { return }
        Task {
            do {
                var saved=connections; saved.selected=name; try await vault.save(saved); connections=saved
                selectedProvider=name
                connectedModel=name=="ChatGPT plan" ? (connections.chatGPTModel ?? "") : (saved.entries.first { $0.name==name }?.model ?? "")
            } catch { self.error=error.localizedDescription }
        }
    }
    private func restoreConnections() async {
        do {
            connections=try await vault.load()
            for entry in connections.entries {
                try await engine.configureProxy(id:entry.name,baseURL:entry.baseURL,model:entry.model,style:entry.style.rawValue,key:entry.key)
                connectedProviders.append(entry.name)
            }
            chatGPTEmail=await chatGPT.connectedEmail()
            var model=connections.chatGPTModel ?? ""
            if chatGPTEmail != nil {
                if model.isEmpty { model=try await chatGPT.models().first ?? "" }
                if !model.isEmpty {
                    connections.chatGPTModel=model
                    if connections.selected=="demo" { connections.selected="ChatGPT plan" }
                    try await vault.save(connections)
                    try await engine.connectChatGPT(session:chatGPT.inferenceSession(model:model))
                }
                connectedProviders.append("ChatGPT plan")
            }
            // Recover an older saved login even before the selection ledger existed.
            let name=connections.selected=="demo" && chatGPTEmail != nil ? "ChatGPT plan":connections.selected
            if connectedProviders.contains(name) {
                selectedProvider=name
                connectedModel=name=="ChatGPT plan" ? model:(connections.entries.first { $0.name==name }?.model ?? "")
            }
        } catch { self.error=error.localizedDescription }
    }
    func announce(_ message:String) {
        toastTask?.cancel(); toast=message
        toastTask=Task { try? await Task.sleep(for:.seconds(5)); if !Task.isCancelled { toast=nil } }
    }
    private func processHostRequests() {
        guard hostRequestTask==nil,!(snapshot.hostRequests ?? []).isEmpty else { return }
        hostRequestTask=Task { [weak self] in
            guard let self else { return }
            defer { self.hostRequestTask=nil }
            while let request=self.snapshot.hostRequests?.first {
                if self.approvalWindow != nil {
                    do { try await Task.sleep(for:.milliseconds(100)) } catch { return }; continue
                }
                self.activeHostRequestID=request.id
                let approved:Bool
                switch request.kind {
                case .approval(let spec,let call,_):
                    if spec.name==BuiltinAction.resourceRemove.rawValue,let ids=call.arguments["resourceIDs"]?.strings,
                       let plan=try? RemovalSelection(ids:ids,snapshot:self.snapshot) {
                        let prompt=RemovalPrompt(selection:plan,snapshot:self.snapshot)
                        approved=await self.approve(title:prompt.title,message:prompt.message,confirmLabel:prompt.action,destructive:true,removal:prompt)
                    } else {
                        let encoder=JSONEncoder(); encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
                        let arguments=String(decoding:(try? encoder.encode(call.arguments)) ?? Data(),as:UTF8.self)
                        approved=await self.approve(title:"Allow \(spec.name)?",message:spec.description+"\n\n"+arguments,preformatted:true)
                    }
                case .present(let id,let view):approved=self.onPresentResource?(id,view) ?? false
                }
                self.activeHostRequestID=nil
                do { try await self.engine.answerHostRequest(id:request.id,approved:approved) }
                catch { self.error=error.localizedDescription; return }
                // A newer subscription snapshot may already contain the next request.
                self.snapshot.hostRequests?.removeAll { $0.id==request.id }
            }
        }
    }
    func approve(title:String,message:String,confirmLabel:String="Allow once",destructive:Bool=false,removal:RemovalPrompt?=nil,preformatted:Bool=false) async -> Bool {
        guard approvalWindow == nil else { return false }
        attentionReason=title
        let noticeKey=activeHostRequestID.map { "approval:"+$0 } ?? "local-approval:"+UUID().uuidString
        activeApprovalKey=noticeKey
        recordNotice(key:noticeKey,kind:.approval,title:title,detail:message)
        return await withCheckedContinuation { continuation in
            var finished=false
            let finish:(Bool)->Void = { [weak self] approved in
                guard !finished else { return }; finished=true
                let window=self?.approvalWindow
                self?.approvalWindow=nil; self?.approvalResponse=nil; self?.activeApprovalKey=nil; self?.attentionReason=nil
                window?.close()
                self?.updateInbox { $0.resolve(key:noticeKey) }; continuation.resume(returning:approved)
            }
            approvalResponse=finish
            do {
                approvalWindow=try NoticeWindow(title:title,message:message,choices:destructive ? ["Cancel",confirmLabel]:[confirmLabel,"Cancel"],destructiveIndex:destructive ? 1:nil,confirmationKeys:ConfirmationKeys(affirmative:destructive ? 1:0,negative:destructive ? 0:1,affirmativeKey:commandRegistry.binding(for:"confirmYes"),negativeKey:commandRegistry.binding(for:"confirmNo")),removal:removal,preformatted:preformatted) { finish($0==(destructive ? 1:0)) }
                approvalWindow?.didClose={ finish(false) }
                approvalWindow?.showWindow(nil)
            } catch { finish(false) }
        }
    }
    func showAttention() {
        if let onShowNotifications { onShowNotifications(); return }
        if let approvalWindow { approvalWindow.showWindow(nil) }
        else if let attentionNodeID { selectedID=attentionNodeID; self.attentionNodeID=nil; attentionReason=nil }
        else { onAttention?() }
    }
    func attachFiles(_ urls:[URL],parent:String?) async throws -> [String] {
        guard urls.count<=16 else { throw WorkspaceError.invalid("Attach up to 16 files at a time.") }
        var ids:[String]=[]
        for url in urls {
            let values=try url.resourceValues(forKeys:[.isDirectoryKey,.fileSizeKey])
            let content:NodeContent
            if values.isDirectory==true { content = .directory(path:url.path) }
            else if (values.fileSize ?? Int.max)<=65_536,let text=try? String(contentsOf:url,encoding:.utf8),!text.contains("\0") {
                content = .textFile(path:url.path,body:text)
            } else { content = .artifact(path:url.path) }
            if let id=try await engine.send(.create(parentID:parent,title:url.lastPathComponent,content:content)) { ids.append(id) }
        }
        return ids
    }
    func orchestratorID() async throws -> String {
        if let existing=snapshot.nodes.first(where:{$0.title=="Workspace orchestrator" && $0.content == .conversation}) { return existing.id }
        guard let id=try await engine.send(.create(parentID:snapshot.primaryWorkspace?.id,title:"Workspace orchestrator",content:.conversation)) else { throw WorkspaceError.invalid("Could not create the orchestrator conversation.") }
        return id
    }
    func prompt(title: String, initial: String, completion: @escaping (String) -> Void) {
        do { promptWindow=try TextPromptWindow(title:title,initial:initial,submit:completion); promptWindow?.showWindow(nil) }
        catch { self.error=error.localizedDescription }
    }
    private func chooseDirectory() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.prompt = "Use Directory"; panel.directoryURL = URL(fileURLWithPath: workingDirectory)
        if panel.runModal() == .OK, let url = panel.url { workingDirectory = url.path }
    }
    private func importFiles() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = true
        panel.allowsMultipleSelection = true; panel.prompt = "Import"
        guard panel.runModal() == .OK else { return }
        let parent = defaultParentID; let urls = panel.urls
        Task {
            do {
                var remaining = 300
                for url in urls {
                    try await importURL(url, parent: parent, remaining: &remaining)
                }
                if remaining == 0 { error = "Imported the first 300 items. Import a smaller folder to add more." }
            } catch { self.error = error.localizedDescription }
        }
    }
    private func importURL(_ url: URL, parent: String?, remaining: inout Int) async throws {
        guard remaining > 0 else { return }; remaining -= 1
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let id = try await engine.send(.create(parentID: parent, title: url.lastPathComponent, content: .artifact(path: url.path)))
        if values.isDirectory == true && values.isSymbolicLink != true {
            let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                try await importURL(child, parent: id, remaining: &remaining)
                if remaining == 0 { break }
            }
        }
    }
}
