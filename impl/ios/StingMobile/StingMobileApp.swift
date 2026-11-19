import UIKit
import OneShotUIUIKit
import MetalKit
import StingProtocol
import StingRender
import StingLink

@main
final class StingMobileApp: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Sting", sessionRole: session.role)
        configuration.delegateClass = StingSceneDelegate.self
        return configuration
    }
}

@MainActor
final class StingSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(
        _ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions
    ) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let controller = MobileWorkspaceController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window
        if let url = options.urlContexts.first?.url { controller.pair(url) }
    }
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        guard let url = contexts.first?.url else { return }
        (window?.rootViewController as? MobileWorkspaceController)?.pair(url)
    }
    func sceneDidBecomeActive(_ scene: UIScene) {
        #if DEBUG
            if ProcessInfo.processInfo.environment["STING_LINK_DIAGNOSTICS"] == "1" {
                UIApplication.shared.isIdleTimerDisabled = true
            }
        #endif
        (window?.rootViewController as? MobileWorkspaceController)?.restoreConnectionIfNeeded()
    }
    func sceneDidEnterBackground(_ scene: UIScene) {
        (window?.rootViewController as? MobileWorkspaceController)?.pauseDiscovery()
    }
}

@MainActor
final class MobileWorkspaceController: UIViewController, UITextFieldDelegate,
    UIGestureRecognizerDelegate
{
    private var state = MobileWorkspaceState()
    private var snapshot = WorkspaceSnapshot()
    private var client: NetworkWorkspaceClient?
    private let pairingStore = LinkPairingStore()
    private let workspaceDiscovery = NearbyPairingDiscovery(serviceType: LinkPairing.serviceType)
    private var updates: Task<Void, Never>?
    private var connectionGeneration = 0
    private var host: LinkHostInfo?
    private var connectionError: String?
    private var sending = false
    private var followTail = false
    private var metal: MTKView!
    private var renderer: MetalBackend?
    private var presentation: MobileWorkspaceFrame?
    private var keyboardHeight = 0.0
    private var dragStart = 0.0
    private var draggingDetail = false
    private var chromeMetal: MobileChromeSurface!
    private var chromeRenderer: MetalBackend?
    private var stickyMetal: MTKView!
    private var stickyRenderer: MetalBackend?
    private let floatingTray = UIFloatingSheetView()
    private var trayMetal: MTKView!
    private var trayRenderer: MetalBackend?
    private var pendingRedraw = false
    private var rendering = false
    private var renderPasses = 0
    private var lastLayoutBounds: CGRect?
    private var lastLayoutInsets: UIEdgeInsets?
    private var menuAnchor: CGRect?
    private var dropdown: MobileDropdownSurface?
    private var themeChoice = UserDefaults.standard.string(forKey: "sting.mobile.theme") ?? "mac"
    private var effectiveTheme: ColorTheme {
        if themeChoice == "mac" { return host?.theme.flatMap(ColorTheme.init(rawValue:)) ?? .sting }
        return ColorTheme(rawValue: themeChoice) ?? .sting
    }
    private struct ChatDraft {
        var text = ""
        var revision: UInt64 = 0
    }
    private var chatDrafts: [String: ChatDraft] = [:]
    private var navigationRevision: UInt64 = 0
    private let dictation = MobileDictation()
    private let input = UITextField()
    private let inputBackdrop = UIView()
    private var observerTokens: [NSObjectProtocol] = []
    private var markPath: String? {
        Bundle.main.path(forResource: "sting-mark-white", ofType: "png")
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        effectiveTheme.isLight ? .darkContent : .lightContent
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.085, green: 0.09, blue: 0.105, alpha: 1)
        overrideUserInterfaceStyle = .dark
        guard let device = MTLCreateSystemDefaultDevice() else {
            showUnavailable("Metal is unavailable on this device.")
            return
        }
        do { renderer = try MetalBackend(device: device) } catch {
            showUnavailable("The workspace renderer could not start.")
            return
        }
        metal = MTKView(frame: view.bounds, device: device)
        metal.colorPixelFormat = .bgra8Unorm
        metal.clearColor = MTLClearColorMake(0.085, 0.09, 0.105, 1)
        metal.isPaused = true
        metal.enableSetNeedsDisplay = true
        metal.delegate = renderer
        view.addSubview(metal)
        // Fixed floating controls sit above the scrolling canvas and pass through gaps.
        do { chromeRenderer = try MetalBackend(device: device) } catch {
            showUnavailable("The controls renderer could not start.")
            return
        }
        chromeMetal = MobileChromeSurface(frame: view.bounds, device: device)
        chromeMetal.colorPixelFormat = .bgra8Unorm
        chromeMetal.clearColor = MTLClearColorMake(0, 0, 0, 0)
        chromeMetal.isOpaque = false
        chromeMetal.backgroundColor = .clear
        chromeMetal.isPaused = true
        chromeMetal.enableSetNeedsDisplay = true
        chromeMetal.delegate = chromeRenderer
        view.addSubview(chromeMetal)
        chromeMetal.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(chromeTapped(_:))))
        // A separate composited layer lets the tray move without rebuilding the workspace.
        do { trayRenderer = try MetalBackend(device: device) } catch {
            showUnavailable("The composer renderer could not start.")
            return
        }
        floatingTray.onSettled = { [weak self] detent in
            guard let self else { return }
            self.state.trayDetent = detent
            self.redraw()
        }
        floatingTray.isHidden = true
        view.addSubview(floatingTray)
        trayMetal = MTKView(frame: .zero, device: device)
        trayMetal.colorPixelFormat = .bgra8Unorm
        trayMetal.clearColor = MTLClearColorMake(0, 0, 0, 0)
        trayMetal.isOpaque = false
        trayMetal.backgroundColor = .clear
        trayMetal.isPaused = true
        trayMetal.enableSetNeedsDisplay = true
        trayMetal.delegate = trayRenderer
        trayMetal.layer.cornerRadius = 34
        trayMetal.layer.masksToBounds = true
        floatingTray.contentView.addSubview(trayMetal)
        stickyRenderer = try? MetalBackend(device: device)
        stickyMetal = MTKView(frame: CGRect(x: 0, y: 0, width: 44, height: 44), device: device)
        stickyMetal.colorPixelFormat = .bgra8Unorm
        stickyMetal.clearColor = MTLClearColorMake(0, 0, 0, 0)
        stickyMetal.isOpaque = false
        stickyMetal.backgroundColor = .clear
        stickyMetal.isPaused = true
        stickyMetal.enableSetNeedsDisplay = true
        stickyMetal.delegate = stickyRenderer
        floatingTray.accessoryView.addSubview(stickyMetal)
        stickyMetal.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(stickyTapped(_:))))
        trayMetal.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(trayTapped(_:))))
        inputBackdrop.backgroundColor = UIColor(red: 0.14, green: 0.15, blue: 0.17, alpha: 1)
        inputBackdrop.isUserInteractionEnabled = false
        view.addSubview(inputBackdrop)
        input.placeholder = MobileWorkspaceLayout.composerPlaceholder
        input.accessibilityLabel = "Workspace message"
        input.font = UIFont.preferredFont(forTextStyle: .body)
        input.adjustsFontForContentSizeCategory = true
        input.textColor = .white
        input.tintColor = UIColor(red: 0.32, green: 0.81, blue: 0.76, alpha: 1)
        input.returnKeyType = .send
        input.delegate = self
        input.addTarget(self, action: #selector(draftChanged), for: .editingChanged)
        dictation.onText = { [weak self] text in
            self?.input.text = text
            self?.draftChanged()
        }
        dictation.onState = { [weak self] recording in
            guard let self else { return }
            state.isDictating = recording
            redraw()
        }
        dictation.onError = { [weak self] text in self?.showMessage(title: "Dictation", body: text)
        }
        input.autocorrectionType = .yes
        view.addSubview(input)
        metal.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        metal.addGestureRecognizer(
            UIPanGestureRecognizer(target: self, action: #selector(panned(_:))))
        observerTokens.append(
            NotificationCenter.default.addObserver(
                forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main
            ) { [weak self] notification in
                guard
                    let rect = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey]
                        as? CGRect
                else { return }
                MainActor.assumeIsolated { self?.keyboardChanged(rect) }
            })
        observerTokens.append(
            NotificationCenter.default.addObserver(
                forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.redraw() }
            })
        // Fixtures are now explicit developer-only previews, never the app default.
        if ProcessInfo.processInfo.arguments.contains("--demo") {
            snapshot = MobilePreviewData.snapshot
            if ProcessInfo.processInfo.arguments.contains("--conversation") {
                state.section = .conversations
                state.selectedID = "chat"
            }
        }
    }
    // iOS can deny an initial local-network request before the scene is active
    // without showing its permission alert. Restore only once foregrounded.
    func restoreConnectionIfNeeded() {
        guard !ProcessInfo.processInfo.arguments.contains("--demo"),
            viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
        else { return }
        if client != nil {
            workspaceDiscovery.start()
            return
        }
        let generation = connectionGeneration
        Task {
            do {
                if let pairing = try await pairingStore.load(), client == nil,
                    generation == connectionGeneration
                {
                    connect(pairing)
                }
            } catch {
                connectionError = error.localizedDescription
                redraw()
            }
        }
    }
    func pauseDiscovery() {
        dictation.stop()
        workspaceDiscovery.stop()
        stopTrayAnimation()
        dropdown?.removeFromSuperview()
        dropdown = nil
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if ProcessInfo.processInfo.arguments.contains("--focus-composer") {
            input.becomeFirstResponder()
        }
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--motion-check") { runMotionCheck() }
        #endif
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard lastLayoutBounds != view.bounds || lastLayoutInsets != view.safeAreaInsets else {
            return
        }
        lastLayoutBounds = view.bounds
        lastLayoutInsets = view.safeAreaInsets
        metal?.frame = view.bounds
        redraw()
    }
    #if DEBUG
        private func runMotionCheck() {
            UIApplication.shared.isIdleTimerDisabled = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                var samples: [[String: Double]] = []
                var sequence = 0
                floatingTray.onSample = { time, position, _ in
                    samples.append([
                        "time": time, "position": position, "sequence": Double(sequence),
                    ])
                }
                let started = renderPasses
                for detent in [
                    MobileTrayDetent.minimized, .compact, .expanded, .compact, .minimized,
                    .expanded,
                ] {
                    sequence += 1
                    state.trayDetent = detent
                    floatingTray.setDetent(detent)
                    try? await Task.sleep(for: .milliseconds(900))
                }
                floatingTray.onSample = nil
                let report: [String: Any] = [
                    "samples": samples, "renderPasses": renderPasses - started,
                    "maximumFramesPerSecond": view.window?.screen.maximumFramesPerSecond ?? 0,
                    "test":
                        "Native iPhone settling ticks; no screenshot capture or live workspace polling",
                ]
                if let folder = FileManager.default.urls(
                    for: .documentDirectory, in: .userDomainMask
                ).first,
                    let data = try? JSONSerialization.data(
                        withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                {
                    do {
                        try FileManager.default.createDirectory(
                            at: folder, withIntermediateDirectories: true)
                        try data.write(
                            to: folder.appendingPathComponent("StingMotionCheck.json"),
                            options: .atomic)
                        print(
                            "STING_MOTION_CHECK_COMPLETE samples=\(samples.count) layouts=\(renderPasses-started)"
                        )
                    } catch { print("STING_MOTION_CHECK_FAILED \(error)") }
                }
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
    #endif
    private func redraw() {
        guard let renderer, let metal, !rendering else { return }
        if floatingTray.isInteracting {
            pendingRedraw = true
            return
        }
        pendingRedraw = false
        rendering = true
        renderPasses += 1
        defer { rendering = false }
        state.theme = effectiveTheme
        overrideUserInterfaceStyle = state.theme.isLight ? .light : .dark
        let safe = view.safeAreaInsets
        let scale = Double(UIFont.preferredFont(forTextStyle: .body).pointSize / 17)
        if followTail { state.detailScrollOffset = Double.greatestFiniteMagnitude }
        let result = MobileWorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: view.bounds.width, height: view.bounds.height,
            insets: MobileInsets(
                top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right),
            keyboard: keyboardHeight, textScale: scale, markPath: markPath, nativeEditor: true)
        state.detailScrollOffset = min(result.detailScrollLimit, max(0, state.detailScrollOffset))
        presentation = result
        renderer.frame = result.backgroundDisplayList ?? result.displayList
        chromeMetal.frame = view.bounds
        chromeMetal.isHidden = result.chromeDisplayList == nil
        if let chrome = result.chromeDisplayList {
            chromeRenderer?.frame = chrome
            chromeMetal.touchRects = chrome.hits.map { cg($0.rect) }
            chromeMetal.setNeedsDisplay()
        }
        if result.tray != nil, let surface = result.trayDisplayList, let editor = result.trayInput {
            if let sticky = result.stickyDisplayList {
                stickyRenderer?.frame = sticky
                stickyMetal.setNeedsDisplay()
                rebuildAccessibility(sticky, in: stickyMetal)
            }
            let bounds = CGRect(x: 0, y: 0, width: surface.width, height: surface.height)
            floatingTray.configure(
                layout: result.trayGeometry!, width: bounds.width, detent: state.trayDetent)
            floatingTray.isHidden = false
            trayMetal.frame = bounds
            trayRenderer?.frame = surface
            if input.superview !== floatingTray.contentView {
                floatingTray.contentView.addSubview(inputBackdrop)
                floatingTray.contentView.addSubview(input)
            }
            input.frame = cg(editor)
            trayMetal.setNeedsDisplay()
        } else {
            stopTrayAnimation()
            floatingTray.isHidden = true
            if input.superview !== view {
                view.addSubview(inputBackdrop)
                view.addSubview(input)
            }
            input.frame = cg(result.input)
        }
        inputBackdrop.frame = input.frame
        input.accessibilityLabel =
            snapshot.node(state.selectedID).map { "Message to " + $0.title } ?? "Workspace message"
        setNeedsStatusBarAppearanceUpdate()
        func nativeColor(_ ink: Ink) -> UIColor {
            let color = state.theme.resolve(ink)
            return UIColor(red: color.r, green: color.g, blue: color.b, alpha: color.a)
        }
        floatingTray.surfaceView.backgroundColor = nativeColor(.raised)
        floatingTray.surfaceView.layer.borderColor = nativeColor(.line).cgColor
        floatingTray.grabberColor = nativeColor(.muted)
        inputBackdrop.backgroundColor = nativeColor(.raised)
        input.textColor = nativeColor(.text)
        input.tintColor = nativeColor(.accent)
        input.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        input.attributedPlaceholder = NSAttributedString(
            string: MobileWorkspaceLayout.composerPlaceholder,
            attributes: [.foregroundColor: nativeColor(.muted)])
        // The native field owns text input, selection, dictation, and keyboard avoidance.
        if let background = result.backgroundDisplayList, let surface = result.trayDisplayList {
            let safe = result.geometry.safe
            rebuildAccessibility(
                background, in: metal,
                visible: Rect(
                    safe.x, safe.y, safe.width, max(0, floatingTray.presentedTop - safe.y)))
            if let chrome = result.chromeDisplayList {
                rebuildAccessibility(chrome, in: chromeMetal)
            }
            let visibleHeight = Double(floatingTray.surfaceView.bounds.height)
            rebuildAccessibility(
                surface, in: trayMetal, visible: Rect(0, 0, surface.width, visibleHeight))
        } else {
            rebuildAccessibility(result.displayList, in: metal)
        }
        metal.setNeedsDisplay()
    }
    private func rebuildAccessibility(_ list: DisplayList, in target: MTKView, visible: Rect? = nil)
    {
        var elements: [Any] = []
        // Respect the display list's clip stack when exposing GPU text.
        var clips = DisplayClipStack(
            viewport: visible ?? Rect(0, 0, target.bounds.width, target.bounds.height))
        for command in list.commands {
            clips.consume(command)
            switch command {
            case .text(let rect, let text, _, _, _):
                let visible = rect.clipped(to: clips.current)
                guard !text.isEmpty, visible.width > 0, visible.height > 0 else { continue }
                let element = UIAccessibilityElement(accessibilityContainer: target)
                element.accessibilityLabel = text
                element.accessibilityFrameInContainerSpace = cg(visible)
                element.accessibilityTraits = .staticText
                elements.append(element)
            default: break
            }
        }
        for hit in list.hits where hit.rect.width > 0 && hit.rect.height > 0 {
            let element = MobileAccessibilityElement(accessibilityContainer: target)
            element.accessibilityLabel = hit.accessibilityLabel ?? hit.value
            let hitRect = hit.rect.clipped(
                to: visible ?? Rect(0, 0, target.bounds.width, target.bounds.height))
            guard hitRect.width > 0, hitRect.height > 0 else { continue }
            element.accessibilityFrameInContainerSpace = cg(hitRect)
            element.accessibilityTraits = .button
            element.activate = { [weak self, weak target] in self?.activate(hit, source: target) }
            elements.append(element)
        }
        target.accessibilityElements = elements
    }
    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: metal)
        guard
            let hit = (presentation?.backgroundDisplayList ?? presentation?.displayList)?.hit(
                x: point.x, y: point.y)
        else {
            input.resignFirstResponder()
            return
        }
        activate(hit)
    }
    @objc private func chromeTapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: chromeMetal)
        guard let hit = presentation?.chromeDisplayList?.hit(x: point.x, y: point.y) else { return }
        activate(hit, source: chromeMetal)
    }
    @objc private func stickyTapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: stickyMetal)
        guard let hit = presentation?.stickyDisplayList?.hit(x: point.x, y: point.y) else { return }
        activate(hit, source: stickyMetal)
    }
    @objc private func trayTapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: trayMetal)
        guard let hit = presentation?.trayDisplayList?.hit(x: point.x, y: point.y) else { return }
        activate(hit, source: trayMetal)
    }
    private func activate(_ hit: HitRegion, source: UIView? = nil) {
        menuAnchor = (source ?? metal).convert(cg(hit.rect), to: view)
        if hit.action == .nav && ["overview-tray", "overview-minimize"].contains(hit.value) {
            state.activate(hit)
            settleTray(velocity: 0)
            return
        }
        switch hit.action {
        case .settings: showSettings()
        case .microphoneRequest:
            let wasRecording = dictation.recording
            input.resignFirstResponder()
            dictation.toggle(initialText: input.text ?? "")
            if wasRecording { input.becomeFirstResponder() }
        case .choose:
            if let request = snapshot.hostRequests?.first(where: { $0.id == hit.value }) {
                review(request)
            }
        case .select:
            navigationRevision &+= 1
            dictation.stop()
            chatDrafts[state.selectedID ?? "workspace", default: ChatDraft()].text = input.text ?? ""
            state.activate(hit)
            input.text = chatDrafts[state.selectedID ?? "workspace"]?.text ?? ""
            input.resignFirstResponder()
            state.trayDetent = .minimized
            floatingTray.setDetent(.minimized)
            redraw()
        case .connections:
            if state.requiresLocalNetworkAccess {
                openConnectionSettings()
            } else if state.isConnected {
                showConnectionStatus()
            } else {
                showPairing()
            }
        case .send: sendDraft()
        case .cancel:
            perform { client in _ = try await client.send(.cancel(id: hit.value)) }
        case .expand:
            let shouldDiscover = !state.expanded.contains(hit.value)
            state.activate(hit)
            redraw()
            if shouldDiscover, snapshot.node(hit.value)?.content.canDiscoverChildren == true {
                perform { client in try await client.discover(hit.value) }
            }
        default:
            input.resignFirstResponder()
            let changesScope = hit.action == .close || hit.action == .nav
            if changesScope {
                navigationRevision &+= 1
                dictation.stop()
                chatDrafts[state.selectedID ?? "workspace", default: ChatDraft()].text = input.text ?? ""
            }
            state.activate(hit)
            if changesScope { input.text = chatDrafts[state.selectedID ?? "workspace"]?.text ?? "" }
            redraw()
        }
    }
    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        guard let frame = presentation else { return }
        if gesture.state == .began {
            followTail = false
            let point = gesture.location(in: metal)
            draggingDetail =
                state.selectedID != nil
                && (!frame.geometry.isWide || point.x >= frame.geometry.detail.x)
            dragStart = draggingDetail ? state.detailScrollOffset : state.scrollOffset
        }
        let offset = dragStart - gesture.translation(in: metal).y
        if draggingDetail {
            state.detailScrollOffset = min(frame.detailScrollLimit, max(0, offset))
        } else {
            state.scrollOffset = min(frame.masterScrollLimit, max(0, offset))
        }
        redraw()
    }
    private func stopTrayAnimation() { floatingTray.stop() }
    private func settleTray(velocity: Double) { floatingTray.setDetent(state.trayDetent) }
    private func keyboardChanged(_ rect: CGRect) {
        stopTrayAnimation()
        let local = view.convert(rect, from: nil)
        keyboardHeight = max(0, view.bounds.maxY - local.minY)
        redraw()
    }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        dictation.stop()
        sendDraft()
        return false
    }
    @objc private func draftChanged() {
        let id = state.selectedID ?? "workspace"
        chatDrafts[id, default: ChatDraft()].text = input.text ?? ""
        chatDrafts[id, default: ChatDraft()].revision &+= 1
    }
    private func sendDraft() {
        guard let text = input.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else {
            input.becomeFirstResponder()
            return
        }
        guard let client else {
            showPairing()
            return
        }
        guard host?.canSend == true else {
            showMessage(
                title: "Connect a model on your Mac",
                body: connectionError
                    ?? "Open Connections in Sting on your Mac and choose a model. The phone will use that same connection."
            )
            return
        }
        guard !sending else { return }
        let generation = connectionGeneration
        let selectedID = state.selectedID, navigation = navigationRevision
        let draftID = selectedID ?? "workspace", revision = (chatDrafts[draftID]?.revision ?? 0)
        chatDrafts[draftID, default: ChatDraft()].text = input.text ?? ""
        let selected = snapshot.node(selectedID)
        let container = selected?.id ?? snapshot.primaryWorkspace?.id
        guard let container else { return }
        sending = true
        Task {
            defer {
                sending = false
                redraw()
            }
            do {
                let parent: String
                if let selected, [.conversation, .agent, .message].contains(selected.content.kind) {
                    parent = selected.id
                } else {
                    guard
                        let id = try await client.send(
                            .create(
                                parentID: container, title: String(text.prefix(50)),
                                content: .conversation))
                    else { throw WorkspaceError.invalid("The Mac did not create a conversation.") }
                    parent = id
                }
                guard generation == connectionGeneration else { return }
                _ = try await client.send(.send(parentID: parent, text: text))
                guard generation == connectionGeneration else { return }
                guard (chatDrafts[draftID]?.revision ?? 0) == revision else { return }
                chatDrafts[draftID, default: ChatDraft()].text = ""
                if state.selectedID == selectedID { input.text = "" }
                // An acknowledgement owns its submitted draft, not subsequent navigation.
                guard navigationRevision == navigation, state.selectedID == selectedID else { return }
                state.section = .conversations
                state.selectedID = parent
                followTail = true
                state.detailScrollOffset = Double.greatestFiniteMagnitude
                input.resignFirstResponder()
                redraw()
            } catch {
                if generation == connectionGeneration {
                    showMessage(title: "Message not sent", body: error.localizedDescription)
                }
            }
        }
    }
    func pair(_ url: URL) {
        do {
            let pairing = try LinkPairing(url: url)
            loadViewIfNeeded()
            let alert = UIAlertController(
                title: "Pair with this Mac?",
                message:
                    "This phone will be able to view the shared workspace, send messages, edit notes and answer approval requests. Only continue if you scanned the code in Sting on your own Mac.",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(
                UIAlertAction(title: "Pair", style: .default) { [weak self] _ in
                    guard let self else { return }
                    acceptPairing(pairing)
                })
            present(alert, animated: true)
        } catch { showMessage(title: "Could not pair", body: error.localizedDescription) }
    }
    private func acceptPairing(_ pairing: LinkPairing) {
        Task {
            do {
                try await pairingStore.save(pairing)
                connect(pairing)
            } catch {
                showMessage(title: "Could not save pairing", body: error.localizedDescription)
            }
        }
    }
    private func connect(_ pairing: LinkPairing) {
        if view.window?.windowScene?.activationState == .foregroundActive {
            workspaceDiscovery.start()
        }
        let previous = client
        updates?.cancel()
        connectionGeneration += 1
        if let previous { Task { await previous.shutdown() } }
        let vault = pairingStore
        let client = NetworkWorkspaceClient(
            pairing: pairing, savePairing: { value in try await vault.refreshEndpoints(value) })
        self.client = client
        let generation = connectionGeneration
        state.connectionLabel = "CONNECTING"
        state.connectionDetail = "Looking for Sting on your Mac…"
        connectionError = nil
        redraw()
        updates = Task { [weak self] in
            for await update in await client.updates() {
                guard let self, generation == self.connectionGeneration else { return }
                self.connectionError = update.error
                self.state.requiresLocalNetworkAccess = update.requiresLocalNetworkAccess
                if let error = update.error {
                    self.state.isConnected = false
                    self.state.connectionLabel =
                        update.requiresLocalNetworkAccess ? "ACCESS NEEDED" : "RECONNECTING"
                    self.state.connectionDetail = error
                } else if let snapshot = update.snapshot {
                    if self.snapshot.nodes.isEmpty {
                        if let id = snapshot.localMachine?.id { self.state.expanded.insert(id) }
                    }
                    self.snapshot = snapshot
                    self.host = update.host
                    self.state.isConnected = true
                    self.state.connectionLabel = update.host?.name.uppercased() ?? "CONNECTED"
                    self.state.connectionDetail =
                        update.host?.model ?? "Connected to your workspace"
                    if let id = self.state.selectedID, snapshot.node(id) == nil {
                        self.state.selectedID = nil
                    }
                }
                self.redraw()
            }
        }
    }
    private struct DropdownAction {
        var item: MobileMenuItem
        var perform: () -> Void
        init(
            _ id: String, _ title: String, danger: Bool = false, checked: Bool? = nil,
            perform: @escaping () -> Void
        ) {
            item = MobileMenuItem(
                id, title, kind: checked.map { .radio(group: "theme", selected: $0) } ?? .action,
                danger: danger)
            self.perform = perform
        }
    }
    private func presentDropdown(title: String, detail: String = "", actions: [DropdownAction]) {
        input.resignFirstResponder()
        dropdown?.removeFromSuperview()
        var items = [MobileMenuItem("title", title, kind: .label)]
        for (index, line) in detail.components(separatedBy: "\n").filter({ !$0.isEmpty })
            .enumerated()
        {
            // Keep label rows compact; each line is drawn by the shared menu component.
            items.append(MobileMenuItem("detail.\(index)", line, kind: .label))
        }
        items.append(MobileMenuItem("separator", "", kind: .separator))
        items += actions.map(\.item)
        guard let device = metal?.device else { return }
        do {
            let anchor = menuAnchor ?? input.convert(input.bounds, to: view)
            let surface = try MobileDropdownSurface(
                device: device, items: items, anchor: anchor, theme: effectiveTheme
            ) { [weak self] id in
                self?.dropdown = nil
                if let id, let action = actions.first(where: { $0.item.id == id }) {
                    action.perform()
                }
            }
            surface.frame = view.bounds
            surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(surface)
            dropdown = surface
            surface.layoutIfNeeded()
            surface.presentAnimated()
            UIAccessibility.post(notification: .screenChanged, argument: surface)
        } catch { showMessage(title: "Could not open menu", body: error.localizedDescription) }
    }
    private func showConnectionStatus() {
        presentDropdown(
            title: "Connection",
            detail: "\(host?.name ?? "Your Mac")\n\(host?.model ?? state.connectionDetail)",
            actions: [])
    }
    private func showPairing() {
        presentDropdown(
            title: "Connect to your Mac", detail: "Pair once. Reconnect automatically.",
            actions: [
                DropdownAction("code", "Connect with code") { [weak self] in
                    guard let self else { return }
                    let picker = ShortCodePairingController { [weak self] pairing in
                        self?.acceptPairing(pairing)
                    }
                    present(UINavigationController(rootViewController: picker), animated: true)
                },
                DropdownAction("paste", "Paste pairing link") { [weak self] in
                    self?.pastePairingLink()
                },
            ])
    }
    private func pastePairingLink() {
        let alert = UIAlertController(
            title: "Connect to your Mac",
            message:
                "In Sting on your Mac, choose Workspace → Connect iPhone. Scan the pairing code with Camera, or paste a pairing link here.",
            preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "Pairing link"
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.isSecureTextEntry = true
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(
            UIAlertAction(title: "Connect", style: .default) { [weak self, weak alert] _ in
                guard let text = alert?.textFields?.first?.text, let url = URL(string: text) else {
                    return
                }
                self?.pair(url)
            })
        present(alert, animated: true)
    }
    private func openConnectionSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
    private func showSettings() {
        let appearance = themeChoice == "mac" ? "Follow Mac" : effectiveTheme.title
        presentDropdown(
            title: "Your profile",
            actions: [
                DropdownAction("appearance", "Appearance · " + appearance) { [weak self] in
                    self?.showAppearance()
                },
                DropdownAction("mac", state.isConnected ? "Connected Mac" : "Connect your Mac") {
                    [weak self] in self?.showMacSettings()
                },
            ])
    }
    private func showAppearance() {
        let choices =
            [("mac", "Follow Mac")]
            + ColorTheme.allCases.filter { $0 != .glass }.map { ($0.rawValue, $0.title) }
        var actions = [
            DropdownAction("back", "‹ Your profile") { [weak self] in self?.showSettings() }
        ]
        actions += choices.map { value, title in
            DropdownAction("theme." + value, title, checked: themeChoice == value) { [weak self] in
                guard let self else { return }
                themeChoice = value
                UserDefaults.standard.set(value, forKey: "sting.mobile.theme")
                redraw()
            }
        }
        presentDropdown(title: "Appearance", actions: actions)
    }
    private func showMacSettings() {
        var actions = [
            DropdownAction("back", "‹ Your profile") { [weak self] in self?.showSettings() }
        ]
        if state.requiresLocalNetworkAccess {
            actions.append(
                DropdownAction("network", "Allow Local Network in Settings") { [weak self] in
                    self?.openConnectionSettings()
                })
        }
        if !state.isConnected {
            actions.append(
                DropdownAction("pair", "Pair with Mac") { [weak self] in self?.showPairing() })
        }
        if client != nil {
            actions.append(
                DropdownAction("forget", "Disconnect and forget Mac", danger: true) { [weak self] in
                    self?.disconnect()
                })
        }
        let detail =
            connectionError
            ?? (state.isConnected
                ? "\(host?.name ?? "Your Mac")\n\(host?.model ?? "")" : "Not connected")
        presentDropdown(title: "Connected Mac", detail: detail, actions: actions)
    }
    private func rename(_ node: ResourceNode) {
        let alert = UIAlertController(title: "Rename", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = node.title }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(
            UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
                guard let title = alert?.textFields?.first?.text, !title.isEmpty else { return }
                self?.perform { _ = try await $0.send(.rename(id: node.id, title: title)) }
            })
        present(alert, animated: true)
    }
    private func edit(_ id: String) {
        perform { [weak self] client in
            guard let self, let document = try await client.openDocument(id) else { return }
            var source = document
            let editor = MobileTextEditor(text: document.originalText) { text in
                let saved = try await client.saveDocument(source, text: text)
                guard saved.resourceID == source.resourceID, saved.path == source.path,
                    saved.encoding == source.encoding, saved.originalText == text
                else { throw WorkspaceError.invalid("The save response did not match this document.") }
                source = saved
            }
            self.present(UINavigationController(rootViewController: editor), animated: true)
        }
    }
    private func review(_ request: HostRequest) {
        guard case .approval(let spec, let call, _) = request.kind else { return }
        let detail =
            (try? JSONEncoder().encode(call.arguments)).flatMap {
                String(data: $0, encoding: .utf8)
            } ?? ""
        let alert = UIAlertController(
            title: spec.description, message: detail, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(
            UIAlertAction(title: "Deny", style: .destructive) { [weak self] _ in
                self?.perform { try await $0.answerHostRequest(id: request.id, approved: false) }
            })
        alert.addAction(
            UIAlertAction(title: "Approve", style: .default) { [weak self] _ in
                self?.perform { try await $0.answerHostRequest(id: request.id, approved: true) }
            })
        present(alert, animated: true)
    }
    private func disconnect() {
        workspaceDiscovery.stop()
        updates?.cancel()
        updates = nil
        connectionGeneration += 1
        let old = client
        client = nil
        host = nil
        snapshot = WorkspaceSnapshot()
        state = MobileWorkspaceState()
        redraw()
        Task {
            await old?.shutdown()
            do { try await pairingStore.remove() } catch {
                showMessage(title: "Could not forget pairing", body: error.localizedDescription)
            }
        }
    }
    private func perform(
        _ action: @escaping @MainActor (NetworkWorkspaceClient) async throws -> Void
    ) {
        guard let client else {
            showPairing()
            return
        }
        Task {
            do { try await action(client) } catch {
                showMessage(title: "Could not complete action", body: error.localizedDescription)
            }
        }
    }
    private func showMessage(title: String, body: String) {
        let alert = UIAlertController(title: title, message: body, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
    private func showUnavailable(_ message: String) {
        let label = UILabel(frame: view.bounds.insetBy(dx: 24, dy: 24))
        label.text = message
        label.textColor = .white
        label.numberOfLines = 0
        view.addSubview(label)
    }
    private func cg(_ r: Rect) -> CGRect {
        CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
    }
}

/// Transparent gaps remain part of the scrolling workspace underneath.
@MainActor
private final class MobileChromeSurface: MTKView {
    var touchRects: [CGRect] = []
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        touchRects.contains { $0.contains(point) }
    }
}

/// Non-modal workspace overlay rendered by OneShotUI's real dropdown component.
@MainActor
private final class MobileDropdownSurface: UIView {
    private let metal: MTKView
    private let renderer: MetalBackend
    private let items: [MobileMenuItem]
    private let anchor: CGRect
    private let theme: ColorTheme
    private let selection: (String?) -> Void
    private var display = DisplayList(width: 1, height: 1)
    private var scrollOffset = 0.0
    private var scrollStart = 0.0
    private var menuAnimator: UIViewPropertyAnimator?
    private var dismissing = false

    init(
        device: any MTLDevice, items: [MobileMenuItem], anchor: CGRect, theme: ColorTheme,
        selection: @escaping (String?) -> Void
    ) throws {
        self.items = items
        self.anchor = anchor
        self.theme = theme
        self.selection = selection
        renderer = try MetalBackend(device: device)
        metal = MTKView(frame: .zero, device: device)
        super.init(frame: .zero)
        accessibilityViewIsModal = true
        backgroundColor = .clear
        metal.colorPixelFormat = .bgra8Unorm
        metal.clearColor = MTLClearColorMake(0, 0, 0, 0)
        metal.isOpaque = false
        metal.backgroundColor = .clear
        metal.isPaused = true
        metal.enableSetNeedsDisplay = true
        metal.delegate = renderer
        addSubview(metal)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(scrolled(_:))))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        metal.bounds = bounds
        metal.center = CGPoint(x: bounds.midX, y: bounds.midY)
        let safe = safeAreaInsets
        display = MobileDropdownLayout.draw(
            items: items, anchor: Rect(anchor.minX, anchor.minY, anchor.width, anchor.height),
            viewport: Rect(
                safe.left, safe.top, max(0, bounds.width - safe.left - safe.right),
                max(0, bounds.height - safe.top - safe.bottom)), theme: theme,
            scrollOffset: scrollOffset)
        renderer.frame = display
        metal.setNeedsDisplay()
        metal.accessibilityElements = display.hits.map { hit in
            let element = MobileAccessibilityElement(accessibilityContainer: metal)
            element.accessibilityLabel = hit.accessibilityLabel
            element.accessibilityFrameInContainerSpace = CGRect(
                x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height)
            element.accessibilityTraits =
                hit.accessibilityChecked == true ? [.button, .selected] : .button
            element.activate = { [weak self] in self?.dismissAnimated(hit.value) }
            return element
        }
    }
    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: metal)
        dismissAnimated(display.hit(x: point.x, y: point.y)?.value)
    }
    @objc private func scrolled(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began { scrollStart = scrollOffset }
        let limit = MobileDropdownLayout.scrollLimit(
            items: items,
            viewport: Rect(
                0, 0, bounds.width,
                max(0, bounds.height - safeAreaInsets.top - safeAreaInsets.bottom)))
        scrollOffset = min(limit, max(0, scrollStart - Double(gesture.translation(in: self).y)))
        setNeedsLayout()
    }
    func presentAnimated() {
        menuAnimator?.stopAnimation(true)
        metal.alpha = 0
        metal.transform = menuTransform(scale: 0.92)
        let animator = UIViewPropertyAnimator(
            duration: UIAccessibility.isReduceMotionEnabled ? 0.15 : 0.3, dampingRatio: 0.88
        ) {
            self.metal.alpha = 1
            self.metal.transform = .identity
        }
        menuAnimator = animator
        animator.startAnimation()
    }
    private func menuTransform(scale: CGFloat) -> CGAffineTransform {
        guard !UIAccessibility.isReduceMotionEnabled else { return .identity }
        return CGAffineTransform(
            translationX: (anchor.midX - bounds.midX) * (1 - scale),
            y: (anchor.midY - bounds.midY) * (1 - scale)
        ).scaledBy(x: scale, y: scale)
    }
    private func dismissAnimated(_ id: String?) {
        guard !dismissing else { return }
        dismissing = true
        isUserInteractionEnabled = false
        menuAnimator?.stopAnimation(true)
        let animator = UIViewPropertyAnimator(duration: 0.16, curve: .easeOut) {
            self.metal.alpha = 0
            self.metal.transform = self.menuTransform(scale: 0.96)
        }
        animator.addCompletion { [weak self] _ in
            guard let self else { return }
            removeFromSuperview()
            selection(id)
        }
        menuAnimator = animator
        animator.startAnimation()
    }
    override func accessibilityPerformEscape() -> Bool {
        dismissAnimated(nil)
        return true
    }
}

@MainActor
private final class MobileAccessibilityElement: UIAccessibilityElement {
    var activate: (() -> Void)?
    override func accessibilityActivate() -> Bool {
        activate?()
        return activate != nil
    }
}

@MainActor
private final class MobileTextEditor: UIViewController {
    private var saving = false
    private let textView = UITextView()
    private let saveText: @MainActor (String) async throws -> Void
    init(text: String, save: @escaping @MainActor (String) async throws -> Void) {
        self.saveText = save
        super.init(nibName: nil, bundle: nil)
        textView.text = text
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Edit text"
        view.backgroundColor = .systemBackground
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.frame = view.bounds
        textView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(textView)
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel,
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .save, primaryAction: UIAction { [weak self] _ in self?.save() })
    }
    private func save() {
        guard !saving, textView.markedTextRange == nil else { return }
        let submitted = textView.text ?? ""
        saving = true
        navigationItem.rightBarButtonItem?.isEnabled = false
        Task {
            do {
                try await saveText(submitted)
                saving = false
                navigationItem.rightBarButtonItem?.isEnabled = true
                if textView.text == submitted, textView.markedTextRange == nil {
                    dismiss(animated: true)
                }
            } catch {
                saving = false
                navigationItem.rightBarButtonItem?.isEnabled = true
                guard viewIfLoaded?.window != nil else { return }
                let alert = UIAlertController(
                    title: "Could not save", message: error.localizedDescription,
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                present(alert, animated: true)
            }
        }
    }
}
