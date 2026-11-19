import StingAppKit
import AppKit
import StingRuntime
import StingProviders
import StingProtocol
import StingRender
import StingAudioBridge

@MainActor
private final class WorkspaceHostWindow: PointerScrollWindow {
    private var unzoomedFrame: NSRect?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func performClose(_ sender: Any?) {
        guard delegate?.windowShouldClose?(self) ?? true else { return }
        close()
    }
    override func zoom(_ sender: Any?) {
        if let saved = unzoomedFrame {
            unzoomedFrame = nil
            setFrame(saved, display: true, animate: true)
        } else if let screen {
            unzoomedFrame = frame
            setFrame(screen.visibleFrame, display: true, animate: true)
        }
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var windows: [NSWindow] = []
    private var mainWindow: NSWindow?
    private var terminating = false
    private var store: WorkspaceStore?
    private let menu = MenuRouter()
    private let exitsAfterProfileFrame =
        ProcessInfo.processInfo.environment["STING_PROFILE_EXIT_AFTER_FRAME"] == "1"
    private var profileShutdownStarted = false
    private var palette: MetalCommandPalette?
    private var mobileLink: MobileLinkController?
    private var keyboardSettings: KeyboardSettingsController?
    private var resourceWindows: [ResourceWindowController] = []
    private var notice: NoticeWindow?
    private var slotsWindow: MetricSlotsWindow?
    private var glassOpacityWindow: GlassAppearanceWindow?
    private var notifications: NotificationController?
    private var overview: MenuBarOverviewController?
    private var menuBar: MenuBarController?
    private var dictation: DictationController?
    func applicationDidFinishLaunching(_ notification: Notification) {
        StartupTrace.mark("application-ready")
        Task { await launch() }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.scheme == "sting" && $0.host == "open" && $0.query == nil })
        else { return }
        showMainWindow()
    }
    private func launch() async {
        do {
            let args = CommandLine.arguments
            let dataDirectory: URL
            if let i = args.firstIndex(of: "--data-dir"), args.count > i + 1 {
                dataDirectory = URL(fileURLWithPath: args[i + 1])
            } else {
                dataDirectory = FileManager.default.urls(
                    for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("Sting")
            }
            CredentialStore.shared.configure(directory: dataDirectory)
            if !CredentialStore.shared.hasChosenMode {
                let choice = NSAlert()
                choice.messageText = "Where should Sting store credentials?"
                choice.informativeText =
                    "Keychain protects credentials using macOS. Local JSON avoids Keychain prompts during development, but stores secrets unencrypted in an owner-only file. Existing accounts can be imported later in Connections."
                choice.addButton(withTitle: "Keychain")
                choice.addButton(withTitle: "Local JSON (Development)")
                let mode: CredentialStore.Mode =
                    choice.runModal() == .alertFirstButtonReturn ? .keychain : .localJSON
                try CredentialStore.shared.select(mode)
            }
            await DesktopSettings.shared.connect(directory: dataDirectory)
            StartupTrace.mark("settings-ready")
            let daemonURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/stingd")
            let engine: any WorkspaceClient
            if !args.contains("--in-process"),
                FileManager.default.isExecutableFile(atPath: daemonURL.path)
            {
                let client = StdioWorkspaceClient()
                try await client.start(
                    executable: daemonURL,
                    arguments: [
                        "--store", dataDirectory.appendingPathComponent("workspace.json").path,
                    ])
                engine = client
            } else {
                let local = try WorkspaceEngine(
                    file: dataDirectory.appendingPathComponent("workspace.json"),
                    shellConfiguration: .user)
                await local.startMonitoring()
                engine = local
            }
            StartupTrace.mark("daemon-spawned")
            Task {
                guard ProcessInfo.processInfo.environment["STING_PROFILE_OFFLINE"] != "1" else {
                    return
                }
                for await snapshot in await engine.snapshots() {
                    if let machine = snapshot.localMachine {
                        try? await engine.discover(machine.id)
                    }
                    break
                }
            }
            let chatGPT = ChatGPTAccount()
            StartupTrace.mark("account-created")
            let directory =
                ProcessInfo.processInfo.environment["STING_WORKSPACE"]
                ?? DesktopSettings.shared.value.workspaceFolders.availableDirectory(
                    fallback: FileManager.default.homeDirectoryForCurrentUser.path)
            let store = WorkspaceStore(
                engine: engine, workingDirectory: directory, settings: DesktopSettings.shared,
                dataDirectory: dataDirectory, chatGPT: chatGPT)
            self.store = store
            StartupTrace.mark("store-created")
            var settingsError: String?
            store.settings.observe(self) { [weak store] in
                guard let store, let error = store.settings.error, error != settingsError else {
                    return
                }
                settingsError = error
                store.recordNotice(
                    key: .error(error), kind: .error, title: "Settings were not saved",
                    detail: error)
            }
            if let error = store.settings.error {
                settingsError = error
                store.recordNotice(
                    key: .error(error), kind: .error, title: "Settings need attention",
                    detail: error)
            }
            let modelDirectory = URL(
                fileURLWithPath: ProcessInfo.processInfo.environment["STING_PARAKEET_MODELS"]
                    ?? Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent(".models/parakeet-v3").path)
            let prepareVoice = { [weak self, weak store] () -> DictationController? in
                guard let self, let store else { return nil }
                return self.prepareDictation(
                    modelDirectory: modelDirectory, dataDirectory: dataDirectory, store: store)
            }
            menu.onOpenMeetingTranscript = { prepareVoice()?.openMeetingTranscript() }
            store.onEnableDictation = { prepareVoice()?.enableGlobalShortcut() }
            store.onStartMeeting = { prepareVoice()?.startMeeting() }
            store.onStopVoice = { self.dictation?.stopRecording() }
            store.onRequestMicrophone = { prepareVoice()?.requestMicrophoneAccess() }
            store.onRequestTypingAccess = { prepareVoice()?.requestTypingAccess() }
            let normalIcon = Bundle.main.url(forResource: "StingAppIcon", withExtension: "png")
                .flatMap(NSImage.init(contentsOf:))
            let attentionIcon = Bundle.main.url(
                forResource: "StingAppIconAttention", withExtension: "png"
            ).flatMap(NSImage.init(contentsOf:))
            if let normalIcon { NSApp.applicationIconImage = normalIcon }
            store.onShowNotifications = { [weak self] in self?.showNotifications() }
            store.onShowNotificationResource = { [weak self] id in
                self?.showNotifications(resourceID: id)
            }
            let menuBar = MenuBarController()
            menuBar.onOpen = { [weak self] button in self?.showOverview(from: button) }
            menuBar.update(unreadCount: store.unreadCount)
            self.menuBar = menuBar
            var showingAttention = false
            store.observe(self) { [weak self, weak store] in
                let count = store?.unreadCount ?? 0
                self?.menuBar?.update(unreadCount: count)
                NSApp.dockTile.badgeLabel = count > 0 ? String(count) : nil
                let next = store?.requestsAttention == true
                guard next != showingAttention else { return }
                showingAttention = next
                if let icon = next ? attentionIcon : normalIcon {
                    NSApp.applicationIconImage = icon
                }
            }
            store.onAttention = { [weak self] in
                guard let self, !self.terminating else { return }
                self.notice?.showWindow(nil)
            }
            store.onOpenWindow = { [weak self] id in self?.openDetail(id) }
            self.mobileLink = MobileLinkController(store: store, directory: dataDirectory)
            store.onShowPhonePairing = { [weak self] in
                guard let self, !self.terminating else { return }
                self.mobileLink?.showWindow(nil)
            }
            menu.onConnectPhone = { [weak store] in store?.onShowPhonePairing?() }
            menu.install(store: store)
            store.onKeymapChanged = { [weak self] in self?.menu.install(store: store) }
            store.onEditKeymap = { [weak self] in self?.editKeymap() }
            store.onSlots = { [weak self] in
                guard let self, !self.terminating else { return }
                self.slotsWindow = try? MetricSlotsWindow(store: store)
                self.slotsWindow?.showWindow(nil)
            }
            store.onGlassOpacity = { [weak self] in
                guard let self, !self.terminating else { return }
                do {
                    if self.glassOpacityWindow == nil {
                        let controller = try GlassAppearanceWindow()
                        // A closed palette gets a fresh native surface on the next open.
                        // Its values live in DesktopAppearance, independently of this window.
                        controller.didClose = { [weak self] in self?.glassOpacityWindow = nil }
                        self.glassOpacityWindow = controller
                    }
                    self.glassOpacityWindow?.showWindow(nil)
                } catch { store.error = error.localizedDescription }
            }
            guard !terminating else { return }
            let window = makeWindow(title: "Sting", width: 1400, height: 900)
            mainWindow = window
            let workspaceView = try MetalWorkspaceView(store: store)
            workspaceView.onFirstFramePresented = { _ = prepareVoice() }
            workspaceView.onWorkspaceFramePresented = { [weak self] in
                self?.finishStartupProfile()
            }
            configureTabWindows(workspaceView)
            window.contentView = GlassHost(workspaceView)
            StartupTrace.mark("workspace-view-created")
            window.minSize = NSSize(width: 1040, height: 650)
            window.setFrameAutosaveName("StingWorkspace")
            window.center()
            window.makeKeyAndOrderFront(nil)
            StartupTrace.mark("window-ordered")
            for (id, memory) in store.settings.value.paneWindows.sorted(by: { $0.key < $1.key }) {
                _ = try makePaneWindow(id: id, panes: memory.panes, memory: memory)
            }
            window.makeKeyAndOrderFront(nil)
            store.onShowConnections = { [weak self] in self?.openSettings() }
            store.onShowSSHHosts = { [weak self] in self?.showSSHHosts() }
            store.onShowPalette = { [weak self] in self?.showCommandPalette() }
            store.onError = { [weak self] message in
                self?.notice = try? NoticeWindow(title: "Sting", message: message)
                self?.notice?.didClose = { store.attentionReason = nil }
                self?.notice?.showWindow(nil)
                store.error = nil
            }
            NSApp.activate(ignoringOtherApps: true)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Sting could not open the workspace"
            alert.informativeText =
                error.localizedDescription + "\nThe saved file has not been changed."
            alert.runModal()
            NSApp.terminate(nil)
        }
    }
    private func prepareDictation(modelDirectory: URL, dataDirectory: URL, store: WorkspaceStore)
        -> DictationController?
    {
        guard !terminating else { return nil }
        if let dictation { return dictation }
        do {
            let controller = try DictationController(
                modelDirectory: modelDirectory,
                historyDirectory: dataDirectory.appendingPathComponent("dictation"))
            controller.completed = { [weak store] text in store?.onDictationText?(text) }
            controller.prepareComposer = { [weak store] in store?.onShowComposer?() }
            controller.openMeetingView = { [weak self] id in self?.openDetail(id, withComposer: true) }
            controller.cleanup = { [weak store] text, mode, onPartial in
                guard let store else { return text }
                return try await store.cleanupDictation(text, mode: mode, onPartial: onPartial)
            }
            controller.publishMeeting = { [weak store] url, entry in
                try await store?.publishMeeting(entryURL: url, entry: entry)
            }
            controller.guessSpeakerNames = { [weak store] json in
                guard let store else { throw CancellationError() }
                return try await store.guessSpeakerNames(json)
            }
            controller.notice = { [weak store] text in store?.announce(text) }
            controller.inputSettings = { [weak self] in
                NSApp.activate(ignoringOtherApps: true)
                self?.editKeymap()
                self?.keyboardSettings?.showSetting(GeneralSettings.microphone.id)
            }
            controller.historyFailed = { [weak store] detail in store?.error = detail }
            dictation = controller
            controller.restoreMeetings()
            StartupTrace.mark("dictation-created")
            return controller
        } catch {
            store.error = "Voice input could not start: \(error.localizedDescription)"
            return nil
        }
    }
    private func makeWindow(title: String, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = WorkspaceHostWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.identifier = .stingWorkspace
        window.title = title
        window.hasShadow = true
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.appearance = NSAppearance(named: .darkAqua)
        windows.append(window)
        return window
    }
    private func configureTabWindows(_ view: MetalWorkspaceView) {
        view.onTearOut = { [weak self] source, tab, point in
            guard let self else { return false }
            do {
                let pane = Pane()
                let target = try self.makePaneWindow(
                    id: UUID().uuidString, panes: .leaf(pane), point: point)
                guard source.transferTab(tab, to: target, target: PaneControlTarget(pane.id, ""))
                else {
                    target.window?.close()
                    return false
                }
                return true
            } catch {
                self.store?.error = error.localizedDescription
                return false
            }
        }
    }
    private func finishStartupProfile() {
        guard exitsAfterProfileFrame, !profileShutdownStarted, let store else { return }
        profileShutdownStarted = true
        Task {
            await store.settings.flush()
            await store.engine.shutdown()
            exit(EXIT_SUCCESS)
        }
    }

    private func makePaneWindow(
        id: String, panes: PaneTree, point: NSPoint? = nil, memory: PaneLayoutMemory? = nil
    ) throws -> MetalWorkspaceView {
        guard !terminating else { throw CancellationError() }
        guard let store else { throw WorkspaceError.invalid("Workspace is unavailable") }
        let view = try MetalWorkspaceView(store: store, initialPanes: panes, layoutID: id)
        if let memory { view.restoreWindowMemory(memory) }
        let window = makeWindow(title: "Sting", width: 900, height: 700)
        configureTabWindows(view)
        window.contentView = GlassHost(view)
        window.minSize = NSSize(width: 360, height: 260)
        window.setFrameAutosaveName("StingPaneWindow-" + id)
        if let point {
            window.setFrameTopLeftPoint(NSPoint(x: point.x - 60, y: point.y + 25))
        } else if !window.setFrameUsingName("StingPaneWindow-" + id) {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        return view
    }
    private func openDetail(_ id: String, withComposer: Bool = false) {
        guard !terminating else { return }
        do {
            let view = try makePaneWindow(id: UUID().uuidString, panes: .leaf(Pane(resourceID: id)))
            if withComposer {
                _ = view.presentResource(id, kind: .automatic)
                view.showComposer(askAI: true, preservingTab: true)
            }
        } catch { store?.error = error.localizedDescription }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        guard !terminating, let window = notification.object as? NSWindow,
            let view = (window.contentView as? GlassHost)?.content as? MetalWorkspaceView
        else { return }
        view.activateWindowRouting()
    }
    private func openSettings() {
        guard !terminating else { return }
        guard let store else { return }
        do {
            if keyboardSettings == nil {
                keyboardSettings = try KeyboardSettingsController(store: store)
            }
            keyboardSettings?.showConnections()
        } catch { store.error = error.localizedDescription }
        store.showProxies = false
    }
    private func showOverview(from button: NSStatusBarButton) {
        guard !terminating else { return }
        guard let store else { return }
        do {
            if overview == nil {
                overview = try MenuBarOverviewController(
                    store: store,
                    onOpenNotifications: { [weak self] in
                        self?.showNotifications()
                    },
                    onOpenWorkspace: { [weak self] in
                        self?.showMainWindow()
                    })
            }
            if overview?.window?.isVisible == true {
                overview?.close()
                return
            }
            if let host = button.window, let panel = overview?.window,
                let screen = host.screen ?? NSScreen.main
            {
                let anchor = host.convertToScreen(button.convert(button.bounds, to: nil))
                let visible = screen.visibleFrame
                let x = max(
                    visible.minX + 8,
                    min(anchor.maxX - panel.frame.width, visible.maxX - panel.frame.width - 8))
                let y = max(visible.minY + 8, anchor.minY - panel.frame.height - 8)
                panel.setFrameOrigin(NSPoint(x: x, y: y))
            }
            NSApp.activate(ignoringOtherApps: true)
            overview?.showWindow(nil)
        } catch { store.error = error.localizedDescription }
    }

    private func showNotifications(resourceID: String? = nil) {
        guard !terminating else { return }
        guard let store else { return }
        do {
            if notifications == nil { notifications = try NotificationController(store: store) }
            overview?.close()
            if let resourceID { notifications?.reviewResource(resourceID) }
            NSApp.activate(ignoringOtherApps: true)
            notifications?.showWindow(nil)
        } catch { store.error = error.localizedDescription }
    }

    private func showCommandPalette() {
        guard !terminating, let store else { return }
        do {
            if palette == nil {
                palette = try MetalCommandPalette(store: store) { [weak self] setting in
                    self?.editKeymap(revealing: setting)
                }
            }
            palette?.showWindow(nil)
        } catch { store.error = error.localizedDescription }
    }

    private func editKeymap(revealing setting: SettingID? = nil) {
        guard !terminating else { return }
        guard let store else { return }
        do {
            if keyboardSettings == nil {
                keyboardSettings = try KeyboardSettingsController(store: store)
            }
            if let setting {
                keyboardSettings?.showSetting(setting)
            } else {
                keyboardSettings?.showWindow(nil)
            }
        } catch { store.error = error.localizedDescription }
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if !terminating,
            let view = (window.contentView as? GlassHost)?.content as? MetalWorkspaceView,
            let id = view.layoutID
        {
            view.layoutWasClosed = true
            view.scrollSaveTask?.cancel()
            view.scrollSaveTask = nil
            store?.settings.update { $0.paneWindows.removeValue(forKey: id) }
        }
        windows.removeAll { $0 === window }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let workspace = (sender.contentView as? GlassHost)?.content as? MetalWorkspaceView
        else { return true }
        guard workspace.prepareToClose(onReady: { sender.performClose(nil) }) else { return false }
        if sender === mainWindow, !terminating {
            // Keep the workspace and its drafts alive for the menu-bar app.
            workspace.rememberPaneLayout(force: true)
            dictation?.cancelPendingMeetingOpens()
            workspace.suspendPresentation()
            sender.orderOut(nil)
            return false
        }
        return true
    }
    private func showMainWindow() {
        guard !terminating else { return }
        overview?.close()
        guard let window = mainWindow else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.unhide(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    private func showSSHHosts() {
        guard !terminating, let store,
            let workspace = (mainWindow?.contentView as? GlassHost)?.content as? MetalWorkspaceView
        else { return }
        showMainWindow()
        workspace.reopenView(.workspace)
        guard let group = store.snapshot.nodes.first(where: { $0.collection?.source == .ssh })
        else { return }
        for node in store.snapshot.ancestors(of: group.id) + [group] {
            workspace.canvas.expanded.insert(node.id)
            workspace.canvas.collapsed.remove(node.id)
        }
        store.selectedID = group.id
        workspace.revealSelection()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool)
        -> Bool
    {
        showMainWindow()
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating else { return .terminateLater }
        for window in windows {
            if let workspace = (window.contentView as? GlassHost)?.content as? MetalWorkspaceView,
                !workspace.prepareToClose(onReady: { sender.terminate(nil) })
            {
                return .terminateCancel
            }
        }
        guard let store else { return .terminateNow }
        terminating = true
        for window in windows {
            if let workspace = (window.contentView as? GlassHost)?.content as? MetalWorkspaceView {
                workspace.rememberPaneLayout(force: true)
                workspace.suspendPresentation()
            }
        }
        store.onPresentResource = nil
        store.onOpenWindow = nil
        store.onShowComposer = nil
        store.onDictationText = nil
        store.onError = nil
        store.onAttention = nil
        store.onShowConnections = nil
        store.onShowSSHHosts = nil
        store.onShowPhonePairing = nil
        store.onShowPalette = nil
        store.onEditKeymap = nil
        store.onSlots = nil
        store.onGlassOpacity = nil
        store.onShowNotifications = nil
        store.onShowNotificationResource = nil
        mobileLink?.stopForTermination()
        Task {
            await dictation?.shutdown()
            await store.settings.flush()
            await store.engine.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--microphone-engine-helper",
    let device = UInt32(CommandLine.arguments[2])
{
    StingRunMicrophoneEngineHelper(device)
}
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--microphone-helper",
    let device = UInt32(CommandLine.arguments[2])
{
    StingRunMicrophoneHelper(device)
}
StartupTrace.mark("process-entry")
let app = NSApplication.shared
let delegate = ApplicationDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
