import AppKit
import StingRuntime
import StingProviders
import StingProtocol

@MainActor
private final class WorkspaceHostWindow:NSWindow {
    private var unzoomedFrame:NSRect?
    override var canBecomeKey:Bool { true }
    override var canBecomeMain:Bool { true }
    override func performClose(_ sender:Any?) {
        guard delegate?.windowShouldClose?(self) ?? true else { return }; close()
    }
    override func zoom(_ sender:Any?) {
        if let saved=unzoomedFrame { unzoomedFrame=nil; setFrame(saved,display:true,animate:true) }
        else if let screen { unzoomedFrame=frame; setFrame(screen.visibleFrame,display:true,animate:true) }
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var windows: [NSWindow] = []
    private var store: WorkspaceStore?
    private let menu = MenuRouter()
    private var palette: MetalCommandPalette?
    private var connections: ConnectionController?
    private var keyboardSettings:KeyboardSettingsController?
    private var resourceWindows:[ResourceWindowController]=[]
    private var notice:NoticeWindow?
    private var slotsWindow:MetricSlotsWindow?
    private var notifications:NotificationController?
    private var dictation:DictationController?
    func applicationDidFinishLaunching(_ notification: Notification) { Task { await launch() } }
    func application(_ application:NSApplication,open urls:[URL]) {
        guard urls.contains(where:{$0.scheme=="sting" && $0.host=="open" && $0.query==nil}) else { return }
        windows.first?.makeKeyAndOrderFront(nil)
        application.activate(ignoringOtherApps:true)
    }
    private func launch() async {
        do {
            let args = CommandLine.arguments
            let dataDirectory: URL
            if let i = args.firstIndex(of: "--data-dir"), args.count > i + 1 {
                dataDirectory = URL(fileURLWithPath: args[i + 1])
            } else {
                dataDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sting")
            }
            let daemonURL=Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/stingd")
            let engine:any WorkspaceClient
            if !args.contains("--in-process"),FileManager.default.isExecutableFile(atPath:daemonURL.path) {
                let client=StdioWorkspaceClient()
                try await client.start(executable:daemonURL,arguments:["--store",dataDirectory.appendingPathComponent("workspace.json").path])
                engine=client
            } else {
                let local=try WorkspaceEngine(file:dataDirectory.appendingPathComponent("workspace.json"))
                await local.startMonitoring(); engine=local
            }
            Task {
                for await snapshot in await engine.snapshots() {
                    if let machine=snapshot.localMachine { try? await engine.discover(machine.id) }
                    break
                }
            }
            let chatGPT=ChatGPTAccount()
            let directory = ProcessInfo.processInfo.environment["STING_WORKSPACE"] ?? FileManager.default.homeDirectoryForCurrentUser.path
            let store = WorkspaceStore(engine: engine, workingDirectory: directory, keymapFile:dataDirectory.appendingPathComponent("keymap.json"),chatGPT:chatGPT)
            self.store = store
            let modelDirectory=URL(fileURLWithPath:ProcessInfo.processInfo.environment["STING_PARAKEET_MODELS"] ?? Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".models/parakeet-v3").path)
            dictation=try DictationController(modelDirectory:modelDirectory)
            dictation?.completed={ [weak store] text in store?.onDictationText?(text) }
            store.onEnableDictation={ [weak self] in self?.dictation?.enableGlobalShortcut() }
            store.onRequestMicrophone={ [weak self] in self?.dictation?.requestMicrophoneAccess() }
            let normalIcon=Bundle.main.url(forResource:"StingAppIcon",withExtension:"png").flatMap(NSImage.init(contentsOf:))
            let attentionIcon=Bundle.main.url(forResource:"StingAppIconAttention",withExtension:"png").flatMap(NSImage.init(contentsOf:))
            if let normalIcon { NSApp.applicationIconImage=normalIcon }
            store.onShowNotifications={ [weak self,weak store] in
                guard let self,let store else { return }
                if self.notifications==nil { self.notifications=try? NotificationController(store:store) }
                self.notifications?.showWindow(nil)
            }
            var showingAttention=false
            store.observe(self) { [weak store] in
                let count=store?.unreadCount ?? 0
                NSApp.dockTile.badgeLabel=count>0 ? String(count):nil
                let next=store?.requestsAttention == true
                guard next != showingAttention else { return }; showingAttention=next
                if let icon=next ? attentionIcon:normalIcon { NSApp.applicationIconImage=icon }
            }
            store.onAttention={ [weak self] in self?.notice?.showWindow(nil) }
            store.onOpenWindow = { [weak self] id in self?.openDetail(id) }
            menu.install(store: store)
            store.onKeymapChanged={ [weak self] in self?.menu.install(store:store) }
            store.onEditKeymap={ [weak self] in self?.editKeymap() }
            store.onSlots={ [weak self] in
                self?.slotsWindow=try? MetricSlotsWindow(store:store); self?.slotsWindow?.showWindow(nil)
            }
            let window = makeWindow(title: "Sting", width: 1400, height: 900)
            window.contentView = GlassHost(try MetalWorkspaceView(store: store))
            window.minSize = NSSize(width: 1040, height: 650)
            window.setFrameAutosaveName("StingWorkspace")
            window.center(); window.makeKeyAndOrderFront(nil)
            store.onShowConnections = { [weak self] in self?.openSettings() }
            store.onShowPalette = { [weak self] in
                    self?.palette = try? MetalCommandPalette(store:store)
                    self?.palette?.showWindow(nil)
            }
            store.onError = { [weak self] message in
                self?.notice=try? NoticeWindow(title:"Sting",message:message)
                self?.notice?.didClose={ store.attentionReason=nil }
                self?.notice?.showWindow(nil); store.error=nil
            }
            NSApp.activate(ignoringOtherApps: true)
        } catch {
            let alert = NSAlert(); alert.messageText = "Sting could not open the workspace"
            alert.informativeText = error.localizedDescription + "\nThe saved file has not been changed."
            alert.runModal(); NSApp.terminate(nil)
        }
    }
    private func makeWindow(title: String, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = WorkspaceHostWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.identifier=NSUserInterfaceItemIdentifier("sting.workspace")
        window.title = title; window.hasShadow=true; window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false; window.delegate = self
        window.appearance = NSAppearance(named: .darkAqua)
        windows.append(window); return window
    }
    private func openDetail(_ id: String) {
        guard let store else { return }
        do {
            let controller=try ResourceWindowController(store:store,id:id)
            resourceWindows.append(controller)
            controller.didClose={ [weak self,weak controller] in self?.resourceWindows.removeAll { $0 === controller } }
            controller.showWindow(nil)
        } catch { store.error=error.localizedDescription }
    }
    private func openSettings() {
        guard let store else { return }
        do { connections=try ConnectionController(store:store) }
        catch { store.error=error.localizedDescription; return }
        connections?.showWindow(nil)
        store.showProxies=false
    }
    private func editKeymap() {
        guard let store else { return }
        do { keyboardSettings=try KeyboardSettingsController(store:store); keyboardSettings?.showWindow(nil) }
        catch { store.error=error.localizedDescription }
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows.removeAll { $0 === window }
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        guard let workspace=(sender.contentView as? GlassHost)?.content as? MetalWorkspaceView else { return true }
        return workspace.prepareToClose { sender.performClose(nil) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for window in windows {
            if let workspace=(window.contentView as? GlassHost)?.content as? MetalWorkspaceView,
               !workspace.prepareToClose(onReady:{ sender.terminate(nil) }) { return .terminateCancel }
        }
        guard let store else { return .terminateNow }
        Task { await store.engine.shutdown(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

let app = NSApplication.shared
let delegate = ApplicationDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
