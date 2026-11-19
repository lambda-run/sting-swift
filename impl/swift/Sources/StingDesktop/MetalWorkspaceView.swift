import StingAppKit
import AppKit
import Carbon.HIToolbox
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

enum WorkspaceViewCopy {
    static let unavailable = "Workspace is not open."
    static let orchestrator = "Orchestrator"
    static let findResource = "Find resource"
    static let moved = "Moved · ⌘Z to undo"
    static let linkedFiles = "Files linked to workspace"
    static let hexPreview = "Hex preview only: editing is limited to files up to 4 MiB."
    static let saved = "Saved"
    static let earlierByteEditsSaved = "Earlier byte edits saved. New changes remain unsaved."
    static let saveByteEdits = "Save byte edits?"
    static let unsavedChanges = "Your changes have not been saved."

    static func resources(_ count: Int) -> String { "\(count) resources" }
    static func moveUnder(_ title: String) -> String { "Move under \(title)" }
    static func linkFiles(_ count: Int, under title: String) -> String {
        "Link \(count) file\(count == 1 ? "" : "s") under \(title)"
    }
}

enum WorkspaceViewMetrics {
    static let frameRate = 60
    static let dragThreshold = 5.0
    static let doubleEscapeInterval = 0.7
    static let dropExpansionDelay = Duration.milliseconds(650)
    static let maximumPanes = 8
}

private enum WorkspaceViewAssets {
    static let normalAvatar = "StingAvatar"
    static let attentionAvatar = "StingAvatarAttention"
    static let inscription = "StingInscription"
    static func path(for name: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: "png")?.path
    }
}

/// Physical key codes are interpreted once, then passed to the shared binding grammar.
enum WorkspaceKey {
    static let escape = UInt16(kVK_Escape)
    static let named: [UInt16: NamedKey] = [
        UInt16(kVK_Delete): .backspace, UInt16(kVK_Tab): .tab,
        UInt16(kVK_Return): .return, escape: .escape,
        UInt16(kVK_LeftArrow): .left, UInt16(kVK_RightArrow): .right,
        UInt16(kVK_DownArrow): .down, UInt16(kVK_UpArrow): .up,
    ]

    static func name(for event: NSEvent) -> String {
        named[event.keyCode]?.rawValue ?? event.charactersIgnoringModifiers?.lowercased() ?? ""
    }

    static func chord(for event: NSEvent, key: String) -> String {
        let modifiers: [(NSEvent.ModifierFlags, KeyModifier)] = [
            (.control, .control), (.option, .option), (.shift, .shift),
        ]
        let parts = modifiers.compactMap { flag, modifier in
            event.modifierFlags.contains(flag) ? modifier.rawValue : nil
        }
        return (parts + [key]).joined(separator: "+")
    }
}

enum ByteEditChoice: Int, CaseIterable {
    case save, keepEditing, discard
    var title: String {
        switch self {
        case .save: "Save"
        case .keepEditing: "Keep editing"
        case .discard: "Discard"
        }
    }
}

@MainActor
final class MetalWorkspaceView: MTKView, NSDraggingSource {
    let store: WorkspaceStore
    let routingIdentity = UUID()
    var layoutWasClosed = false
    let layoutID: String?
    var onTearOut: ((MetalWorkspaceView, PaneControlTarget, NSPoint) -> Bool)?
    let renderer: MetalBackend
    var displayList: DisplayList { renderer.frame }
    let layoutEngine = WorkspaceLayout()
    var canvas = CanvasState()
    let terminals = WorkspaceTerminalCoordinator()
    var motion = PaneMotion()
    var treeMotion = UIListMotion()
    var treeMotionFilter: String?
    var resourceSortPicker: ChoicePopover?
    var tabsPicker: ChoicePopover?
    var chromeMotion = ControlMotion()
    struct TabRevealKey: Equatable {
        let ids: [String]
        let active: String?
        let vertical: Bool
        let extent, length: Double
    }
    var tabRevealKeys: [String: TabRevealKey] = [:]
    struct NavigationRevealKey: Equatable {
        let value: QuickView
        let height: Double
    }
    var navigationRevealKeys: [String: NavigationRevealKey] = [:]
    var openViewsKey: OpenViewsProjection.Key?
    var openViewsMotion = UIListMotion()
    var openViewsMotionQuery = ""
    var openViewsInputs: [String: NativeSearchInput] = [:]
    var lastSavedPaneLayout: PaneLayoutMemory?
    var scrollSaveTask: Task<Void, Never>?
    var lastPreviewedResourceID: String?
    var loadedContainerIDs = Set<String>()
    var lastResourcePaneID: String?
    var resourceBrowsePaneID: String?
    let accessibilityHits = HitAccessibility()
    var dividerDrag: PaneDivider?
    var sessionInputDrag: (paneID: String, grabOffset: Double)?
    var sessionInputHeights: [String: Double] = [:]
    var hoveringSessionDivider = false
    var junctionDrag:
        (handle: PaneJunction, drag: PaneJunctionDrag, startX: Double, startWidth: Double)?
    var resizingSidebar = false
    var sidebarGrabOffset = 0.0
    var paneDrag: (id: String, point: CGPoint)?
    var tabDrag: (target: PaneControlTarget, point: CGPoint)?
    var tabDropTarget: PaneControlTarget?
    var tabDropPosition: PaneDropPosition = .center
    var paneDropTarget: String?
    var paneDropPosition: PaneDropPosition = .center
    var hoveredPaneHandle: PaneHandle?
    var handlePointer = CGPoint.zero
    var targetFrames: [String: Rect] = [:]
    var floating: FloatingComposer?
    let chatContentActions: ChatContentActions
    let imagePreviews = ImagePreviewController()
    let documentPreviews: DocumentPreviewController
    let fullTextPreviews = FullTextPreviews()
    var documentPreparationCount: Int { documentPreviews.pendingCount }
    var chartMotion = UIChartMotion()
    var chartIsAnimating: Bool { chartMotion.isAnimating }
    var chartTrackedCount: Int { chartMotion.trackedCount }
    var sessionSurface: SessionSurface?
    var sessionPaneID: String?
    var pendingSession: String?
    var knownSessionIDs: Set<String>?
    var followSessionOutput = true
    let notebooks = WorkspaceNotebookCoordinator()
    var attentionPulseUntil = 0.0
    var documentEditor: DocumentEditor?
    var hexEditor: HexEditor?
    var hexPrompt: NoticeWindow?
    var hexHoveredControl: HitAction?
    var hexPressedControl: HitAction?
    var hexCloseCompletion: (() -> Void)?
    var documentOpenGeneration = UUID()
    var documentWindowObservation: WindowCloseObservation?
    var documentOpenTask: Task<Void, Never>?
    struct BinaryLoad {
        let token: UUID
        let task: Task<Void, Never>
    }
    struct BinaryEditRequest {
        let pane: String
        let view: ResourceViewKind
        let tabID: String?
        let generation: UUID
        weak var window: NSWindow?
    }
    var binaryLoads: [String: BinaryLoad] = [:]
    var binaryEditRequests: [String: BinaryEditRequest] = [:]
    var normalKeys = NormalKeyState()
    var previewPolicy = ResourcePreviewPolicy()
    var rowJump = RowJumpInput()
    var lineNumberCapture = LineNumberCapture()
    var lineNumberJumpTask: Task<Void, Never>?
    var lineNumberFocusObservation: LineNumberFocusObservation?
    var bufferCommandBar: BufferCommandBar?
    var search = ""
    var lastEscape = 0.0
    let diagnostics = WorkspaceDiagnostics()
    var showsFPS: Bool { DesktopAppearance.shared.value.displaysFPS }
    var nextFrameScheduled = false
    var presentationSuspended = false
    let textSelection = RenderedTextSelection()
    var pendingSelection: String?
    var resourceDrag: (id: String, point: CGPoint)?
    var selectingText = false
    var audioSeekHit: HitRegion?
    var hoverTracking: NSTrackingArea?
    var fileDropPaneID: String?
    var dropTarget: HitRegion?
    var dropLabel: String?
    var expandDropTask: Task<Void, Never>?
    var projectionKey: TreeProjectionKey?
    private let profilesStartup = StartupTrace.enabled
    private var workspacePresentationArmed = false
    private var workspacePresentationReported = false
    var onWorkspaceFramePresented: (() -> Void)?
    var onFirstFramePresented: (() -> Void)?
    var cachedProjection = TreeProjection(rows: [])
    var scopedProjectionKey: TreeProjectionKey?
    var scopedProjections: [String: TreeProjection] = [:]
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(
        store: WorkspaceStore, initialPanes: PaneTree? = nil, layoutID: String? = nil,
        copyText: ((String) -> Void)? = nil, openLink: ((URL) -> Void)? = nil,
        documentLoader: DocumentPreviewController.Loader? = nil
    ) throws {
        documentPreviews = DocumentPreviewController(loader: documentLoader)
        chatContentActions = ChatContentActions(copyText: copyText, openLink: openLink)
        self.layoutID = layoutID
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw MetalBackend.RenderError.unavailable
        }
        self.store = store
        renderer = try MetalBackend(device: device)
        let initial = WorkspaceInitialLayout(
            panes: initialPanes, saved: store.settings.value.paneLayout,
            showNavigation: store.showSidebar,
            navigationOnRight: store.settings.value.appearance.sidebarPlacement == .right)
        canvas = initial.canvas
        sessionInputHeights = initial.inputHeights
        lastSavedPaneLayout = initial.saved
        lastPreviewedResourceID =
            initial.canvas.panes.leaves.first {
                $0.id == initial.canvas.activePane
            }?.resourceID ?? store.selectedID
        canvas.avatarNormalPath = WorkspaceViewAssets.path(for: WorkspaceViewAssets.normalAvatar)
        canvas.avatarAttentionPath = WorkspaceViewAssets.path(
            for: WorkspaceViewAssets.attentionAvatar)
        canvas.inscriptionPath = WorkspaceViewAssets.path(for: WorkspaceViewAssets.inscription)
        super.init(frame: .zero, device: device)
        registerForDraggedTypes([.stingTab, .stingResource, .fileURL])
        colorPixelFormat = .bgra8Unorm
        clearColor = DesktopAppearance.workspaceClearColor
        delegate = renderer
        // Frames are demand-driven; scheduleNextFrame drives active animations.
        isPaused = true
        enableSetNeedsDisplay = true
        renderer.onFirstFramePresented = { [weak self] in
            StartupTrace.mark("first-frame-presented")
            // Metal's drawable presentation callback may run off the main thread.
            Task { @MainActor [weak self] in
                let callback = self?.onFirstFramePresented
                self?.onFirstFramePresented = nil
                callback?()
            }
        }
        renderer.beforeDraw = { [weak self] in
            guard let self else { return }
            self.armWorkspacePresentation()
            self.makeFrame()
        }
        renderer.onFrameSubmitted = { [weak self] time, duration in
            guard self?.showsFPS == true else { return }
            self?.diagnostics.recordFrame(at: time, duration: duration)
        }
        configureStoreCallbacks()
        store.observe(self) { [weak self] in
            guard let self else { return }
            self.fullTextPreviews.discard(self.store.previewLoading)
            self.revealNewSessions()
            self.needsDisplay = true
            self.floating?.refresh()
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("Use init(store:)") }

    private func armWorkspacePresentation() {
        guard profilesStartup, !workspacePresentationArmed, store.receivedFirstSnapshot else {
            return
        }
        workspacePresentationArmed = true
        renderer.onFramePresented = { [weak self] time in
            StartupTrace.mark("workspace-frame-presented", at: time)
            Task { @MainActor [weak self] in
                guard let self, !self.workspacePresentationReported else { return }
                self.workspacePresentationReported = true
                self.renderer.onFramePresented = nil
                let callback = self.onWorkspaceFramePresented
                self.onWorkspaceFramePresented = nil
                callback?()
            }
        }
    }
}
