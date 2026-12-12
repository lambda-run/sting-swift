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
    override var canBeginDirectCornerResize: Bool {
        unzoomedFrame == nil && super.canBeginDirectCornerResize
    }
    override func sendUnhandledWindowEvent(_ event: NSEvent) {
        // Route tree context clicks before AppKit dispatches a disclosure or drag gesture.
        if event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
            attachedSheet == nil, let workspace = (contentView as? GlassHost)?.content as? MetalWorkspaceView,
            workspace.presentResourceMenu(at: workspace.convert(event.locationInWindow, from: nil))
        {
            return
        }
        super.sendUnhandledWindowEvent(event)
    }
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
    private var pendingPathURLs: [URL] = []
    private var openingPaths = false
    private let menu = MenuRouter()
    private let exitsAfterProfileFrame =
        ProcessInfo.processInfo.environment["STING_PROFILE_EXIT_AFTER_FRAME"] == "1"
    private var profileShutdownStarted = false
    private var palette: MetalCommandPalette?
    private var mobileLink: MobileLinkController?
    private var keyboardSettings: KeyboardSettingsController?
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
        guard !terminating else { return }
        if urls.contains(where: { $0.scheme == "sting" && $0.host == "open" && $0.query == nil }) {
            showMainWindow()
        }
        pendingPathURLs.append(contentsOf: urls.filter(\.isFileURL))
        openPendingPaths()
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
                    key: .error(error), kind: .error, title: "Settings error",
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
            menu.onStartMeeting = { prepareVoice()?.startMeeting() }
            store.onEnableDictation = { prepareVoice()?.enableGlobalShortcut() }
            store.onStartMeeting = { prepareVoice()?.startMeeting() }
            store.onResumeMeeting = { prepareVoice()?.resumeMeeting($0) }
            store.onResumeInterruptedMeeting = { prepareVoice()?.resumeInterruptedMeeting($0) }
            store.onStopMeeting = { self.dictation?.stopMeeting(id: $0) }
            store.onRerunMeetingDiarization = { prepareVoice()?.rerunMeetingDiarization($0) }
            store.onStopVoice = { self.dictation?.stopRecording() }
            store.onRequestMicrophone = { prepareVoice()?.requestMicrophoneAccess() }
            store.onRequestTypingAccess = { prepareVoice()?.requestTypingAccess() }
            let normalIcon = Bundle.main.url(forResource: "StingAppIcon", withExtension: "png")
                .flatMap(NSImage.init(contentsOf:))
            let attentionIcon = Bundle.main.url(
                forResource: "StingAppIconAttention", withExtension: "png"
            ).flatMap(NSImage.init(contentsOf:))
            if let normalIcon { NSApp.applicationIconImage = normalIcon }
            store.onShowNotifications = { [weak self] id in
                self?.showNotifications(resourceID: id)
            }
            let menuBar = MenuBarController()
            menuBar.onOpen = { [weak self] button in self?.showOverview(from: button) }
            menuBar.update(store.inbox.badge)
            self.menuBar = menuBar
            var lastBadge: NotificationBadge?
            store.observe(self) { [weak self, weak store] in
                if let store, store.receivedFirstSnapshot {
                    self?.dictation?.restoreMeetingsIfNeeded(index: store.index)
                }
                guard let store else { return }
                let badge = store.inbox.badge
                guard lastBadge != badge else { return }
                let wasWaiting = lastBadge?.needsDecision ?? false
                lastBadge = badge
                self?.menuBar?.update(badge)
                NSApp.dockTile.badgeLabel = badge.count > 0 ? badge.text : nil
                guard wasWaiting != badge.needsDecision else { return }
                if let icon = badge.needsDecision ? attentionIcon : normalIcon {
                    NSApp.applicationIconImage = icon
                }
            }
            store.onNewBuffer = { [weak self] inNewWindow in self?.openBlankBuffer(inNewWindow: inNewWindow) }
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
                guard memory.panes.leaves.contains(where: { !$0.tabs.isEmpty }) else {
                    store.settings.update { $0.paneWindows.removeValue(forKey: id) }
                    continue
                }
                _ = try makePaneWindow(id: id, panes: memory.panes, memory: memory)
            }
            window.makeKeyAndOrderFront(nil)
            store.onShowConnections = { [weak self] in self?.openModelAccounts() }
            store.onShowSSHHosts = { [weak self] in self?.showSSHHosts() }
            store.onShowPalette = { [weak self] in self?.showCommandPalette() }
            store.onError = { [weak self] message in
                self?.notice = try? NoticeWindow(title: "Sting", message: message)
                self?.notice?.showWindow(nil)
                store.error = nil
            }
            NSApp.activate(ignoringOtherApps: true)
            openPendingPaths()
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
            controller.openMeetingView = { [weak self] id, allowLive in
                self?.openMeetingInWorkspace(id, allowLive: allowLive) == true
            }
            controller.cleanup = { [weak store] text, mode, onPartial in
                guard let store else { return text }
                return try await store.cleanupDictation(text, mode: mode, onPartial: onPartial)
            }
            controller.publishMeeting = { [weak store] url, entry in
                try await store?.publishMeeting(entryURL: url, entry: entry)
            }
            controller.publishMeetingCapture = { [weak store] id, display in
                store?.updateMeetingCapture(id: id, display: display)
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
            if store.receivedFirstSnapshot { controller.restoreMeetingsIfNeeded(index: store.index) }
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
        window.usesDirectCornerResize = true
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
        guard let store else { throw WorkspaceError.workspaceUnavailable }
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
    private func openBlankBuffer(inNewWindow: Bool) {
        guard !terminating else { return }
        do {
            let view: MetalWorkspaceView
            if !inNewWindow, let window = windows.first(where: { $0.isVisible || $0.isMiniaturized }),
                let existing = (window.contentView as? GlassHost)?.content as? MetalWorkspaceView {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
                view = existing
            } else {
                view = try makePaneWindow(id: UUID().uuidString, panes: .leaf(Pane()))
            }
            view.newBlankBuffer()
        } catch { store?.error = error.localizedDescription }
    }

    private func openDetail(_ id: String) {
        guard !terminating else { return }
        do { _ = try makePaneWindow(id: UUID().uuidString, panes: .leaf(Pane(resourceID: id))) }
        catch { store?.error = error.localizedDescription }
    }

    private func openMeetingInWorkspace(_ id: String, allowLive: Bool) -> Bool {
        guard !terminating, let source = store?.index.node(id)?.meetingSource,
            allowLive || source.historyPath != nil
        else { return false }
        let visible = windows.filter { $0.isVisible || $0.isMiniaturized }
        let existing = visible.first { window in
            workspaceView(in: window)?.canvas.panes.leaves.contains { pane in
                pane.tabs.contains { $0.resourceID == id && $0.view == .automatic }
            } == true
        }
        guard let window = existing ?? visible.first ?? mainWindow,
            let view = workspaceView(in: window)
        else { return false }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.unhide(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return view.openMeetingTab(id)
    }

    private func workspaceView(in window: NSWindow) -> MetalWorkspaceView? {
        (window.contentView as? GlassHost)?.content as? MetalWorkspaceView
    }

    private func openPendingPaths() {
        guard !terminating, !openingPaths, !pendingPathURLs.isEmpty,
            let store, mainWindow?.contentView != nil
        else { return }
        openingPaths = true
        Task {
            defer { openingPaths = false }
            while !terminating, !pendingPathURLs.isEmpty {
                let paths = pendingPathURLs
                pendingPathURLs.removeAll()
                for url in paths where !terminating {
                    do { try await openPath(url, store: store) }
                    catch is CancellationError {}
                    catch { store.error = error.localizedDescription }
                }
            }
        }
    }

    private func openPath(_ url: URL, store: WorkspaceStore) async throws {
        let isFolder = try await store.isFolder(url)
        guard !terminating else { return }
        let ids: [String]
        if isFolder {
            guard let id = await store.openFolder(url).value else { return }
            ids = [id]
        } else {
            ids = try await store.linkFilesForOpening([url])
        }
        let deadline = ContinuousClock.now + .seconds(5)
        for id in ids {
            while !terminating, ContinuousClock.now < deadline, store.index.node(id) == nil {
                try await Task.sleep(for: .milliseconds(25))
            }
            guard !terminating else { return }
            guard let node = store.index.node(id) else {
                throw WorkspaceError.requestedPathUnavailable
            }
            if isFolder {
                openDetail(id)
            } else {
                try await openFile(node, store: store)
            }
        }
    }

    private func openFile(_ node: ResourceNode, store: WorkspaceStore) async throws {
        let id = node.id, kind = ResourceViewKind.preferred(for: node)
        if kind == .csv || kind == .image || (kind == .markdown && node.markupFormat == nil) {
            _ = try makePaneWindow(id: UUID().uuidString, panes: .leaf(Pane(resourceID: id)))
            return
        }
        for window in windows {
            guard let view = (window.contentView as? GlassHost)?.content as? MetalWorkspaceView,
                let editor = view.documentEditor, editor.document.resourceID == id
            else { continue }
            window.makeKeyAndOrderFront(nil)
            editor.focus(in: view)
            return
        }
        let document: EditableDocument?
        do {
            document = try await store.openDocument(id)
        } catch is CancellationError {
            throw CancellationError()
        } catch where kind == .hex || kind == .automatic {
            // Unclassified artifacts can still be editable text. When they
            // exceed the editor's limits, the workspace can preview their bytes.
            document = nil
        }
        let pane = Pane(resourceID: id)
        let view = try makePaneWindow(id: UUID().uuidString, panes: .leaf(pane))
        guard let document, document.resourceID == id, document.path != nil else { return }
        do {
            try view.installDocumentEditor(document, paneID: pane.id)
        } catch {
            view.window?.close()
            throw error
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard !terminating, let window = notification.object as? NSWindow,
            let view = (window.contentView as? GlassHost)?.content as? MetalWorkspaceView
        else { return }
        // Keep workspace recency even while a utility panel has keyboard focus.
        windows.removeAll { $0 === window }
        windows.insert(window, at: 0)
        view.activateWindowRouting()
    }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard !terminating, let window = notification.object as? NSWindow,
            let view = (window.contentView as? GlassHost)?.content as? MetalWorkspaceView
        else { return }
        view.updateDrawableVisibility()
    }
    private func openModelAccounts() {
        guard !terminating else { return }
        guard let store else { return }
        do {
            if keyboardSettings == nil {
                keyboardSettings = try KeyboardSettingsController(store: store)
            }
            keyboardSettings?.showModelAccounts()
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
            // A chat-only window is a transcript the user explicitly dismissed.
            // Keep multi-tab workspace layouts available to the menu-bar app.
            let panes = workspace.canvas.panes.leaves
            if panes.count == 1, let pane = panes.first, pane.tabs.count == 1,
                let tab = pane.activeTab, store?.index.node(tab.resourceID)?.content.kind == .conversation {
                workspace.changeTab(PaneControlTarget(pane.id, tab.id), close: true)
            }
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
        store.onNewBuffer = nil
        store.onOpenWindow = nil
        store.onShowComposer = nil
        store.onDictationText = nil
        store.onError = nil
        store.onShowConnections = nil
        store.onShowSSHHosts = nil
        store.onShowPhonePairing = nil
        store.onShowPalette = nil
        store.onEditKeymap = nil
        store.onSlots = nil
        store.onGlassOpacity = nil
        store.onShowNotifications = nil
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
