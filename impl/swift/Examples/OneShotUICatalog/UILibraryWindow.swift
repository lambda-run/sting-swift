import StingAppKit
import AppKit
@testable import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

/// A real native test bench, isolated from production workspaces, providers and preferences.
@MainActor final class UILibraryWindow: SurfaceWindowController, NSTextFieldDelegate {
    var state = UILibraryState()
    var interactions = UILibraryPresentation.Interactions()
    lazy var hostLifecycle = makeHostLifecycle()
    static var navigationContexts: [UILibraryWindow] = []
    var navigationToolbarHover: String?
    var navigationToolbarPress: String?
    var playgroundAppearance = Appearance()
    var playgroundAppearanceValue: Appearance { playgroundAppearance }
    var sourcesPanelPlayback: UISourcesPanel { state.sourcesPanel }
    var motionPlaygroundPlayback: UIMotionPlayground { state.motionPlayground }
    var carouselPlayback: UICarousel { state.carousel }
    var monthYearPlayback: UILibraryMonthYearState { state.monthYear }
    var magnetSliderPlayback: UIMagnetSliderDemo { state.magnetSliders }
    var signaturePadPlayback: UISignaturePad { state.signaturePad }
    var ghostTextPlayback: UIGhostTextInput { state.ghostText }
    var suggestedEditPlayback: UISuggestedEdit { state.suggestedEdit }
    var tagsOverTimePlayback: UITagsOverTime { state.tagsOverTime }
    var upgradePromptPlayback: UIUpgradePrompt { state.upgradePrompt }
    var cookieConsentPlayback: UILibraryCookieConsentState { state.cookieConsent }
    var offlineIndicatorPlayback: UIOfflineIndicator { state.offlineIndicator.indicator }
    var offlineAnnouncement = ""
    var feedbackToast: String?
    var feedbackToastInk: Ink = .text
    var feedbackToastDeadline: Double?
    var ghostTextField: NSTextField { ghostInput.field }
    var ghostInput: UILibraryGhostInput!
    var ghostHorizontalScroll = 0.0
    var ghostPlaceholderKey = ""
    var ghostAnnouncement = ""
    var tagsAnnouncement = ""
    var tagsFocus: String?
    var timelineFocus: String?
    var suggestedTask: Task<Void, Never>?
    var suggestedGeneration: UInt64 = 0
    var suggestedPhase: UISuggestedEdit.Phase?
    var tagsToast: String?
    var tagsToastDeadline: Double?
    typealias AsyncOwner = UILibraryAsyncOptionsState.Owner
    var asyncInputs: [AsyncOwner: NativeTextInput] = [:]
    var emojiInput: NativeTextInput!
    var emojiSearch: NativeTextInput!
    var formInputMonitor: Any?
    var monitoredHostKey: MonitoredHostKey?
    var formPopupOcclusion: UILibraryPopupOcclusion!
    var placingFormInputs = false, formNativeTransaction = false, formOwnerAvailable = false
    var pendingAsyncFocus: AsyncOwner?
    var pendingEmojiFocus: UIEmojiInput.Focus?
    var emojiPopup: UIEmojiInput.Popup?
    var asyncRevealedOwner: AsyncOwner?
    var formAnnouncements: [String: String] = [:]
    var dateHost: UILibraryDateHost!
    var diagramHost: UILibraryDiagramHost!
    var rowHost: UILibraryRowGraphsHost!
    var collaborationHost: UILibraryCollaborationHost!
    var overlayHost: UILibraryOverlayHost!
    var pagesHost: UILibraryPagesHost!
    var mapRunHost: UILibraryMapRunHost!
    var layoutHost: UILibraryLayoutHost!
    var mediaHost: UILibraryMediaHost!
    var dataHost: UILibraryDataHost!
    var compositeHost: UILibraryCompositeHost!
    var showcaseHost: UILibraryShowcaseHost!
    var containerHost: UILibraryContainerHost!
    var formWorkflowHost: UILibraryFormWorkflowHost!
    var pagesFocusedID: String?
    var overlayAccessibilityTitle: String?
    let galleryGeometryCache = UILibrary.GalleryGeometryCache()
    let performanceTrace = UILibraryPerformanceTrace()
    var hasMeasuredRenderInputs = false
    var galleryRenderTime: Double?
    var preparedHostPlacements: [UILibraryHostLifecycle.ID: GalleryPlacementContext]?
    private var coalescesInvalidation = false
    var diagramFocusLast: String?

    var signaturePNGData: Data? { lastSignaturePNG }
    var focusedControl: String? { state.focusedValue }
    var lastSignaturePNG: Data?
    enum MagnetCapture { case volume, lower, upper }
    var magnetCapture: MagnetCapture?
    var magnetAnnouncementRevisions: [UInt64] = [0, 0, 0]
    var inputViewport = NSSize.zero
    var monthYearPicker: MonthYearPickerWindow?
    var monthYearTrigger: String?
    var monthYearSession: UInt64 = 0
    var sourcesFocusLast: String?
    var carouselAnnouncementIndex = 0
    var thinkingPlayback: UIThinkingSteps { state.thinking }
    var agentPlanPlayback: UIAgentPlanDemo { state.agentPlan }
    var citationDiagnostics: String {
        let values = state.citations.items.map {
            "open=\($0.isOpen), pinned=\($0.pinned), deadline=\(String(describing:$0.deadline))"
        }.joined(separator: "; ")
        return
            "hover=\(state.hoveredValue ?? "nil"), focus=\(state.focusedValue ?? "nil"), visible=\(window?.isVisible == true), occluded=\(window?.occlusionState.contains(.visible) != true), key=\(window?.isKeyWindow == true), hidden=\(NSApp.isHidden), active=\(NSApp.isActive); \(values)"
    }
    var offset = 0.0
    enum GraphCapture { case network, flow, stress(origin: CGPoint, previous: CGPoint) }
    var graphCapture: GraphCapture?
    var regressionDragging = false
    var networkTime: Double?
    var networkStressTask: Task<Void, Never>?
    var networkStressWindow: UILibraryNetworkStressWindow?
    let networkPhysics = UILibraryNetworkPhysics()
    var workflowVisible = false
    var graphLogicalTask: Task<Void, Never>?
    var catalogWakeTask: Task<Void, Never>?
    var catalogWakeDeadline: Double?
    var catalogSchedule = UILibraryLiveSchedule()
    var agentLastHostTime: Double?
    var agentLogicalTask: Task<Void, Never>?
    var subscriptionNextAuto: Double?
    var subscriptionSeed: UInt64 = 17
    var traceCollapse: [String: Double] = [:]
    var navigationSpring: ControlSpring?
    var navigationCardTarget: Int?
    var navigationLast: String?
    var navigationFollowing = false
    let email = NSTextField()
    var permissionSubject: NativeTextInput!
    var permissionMessage: NativeTextArea!
    var permissionNeedsFocus = false
    var permissionTask: Task<Void, Never>?
    var inlineInput: NativeTextInput!
    var inlineNeedsFocus = false
    var finishingInline = false
    var objective: NativeTextArea!
    var runTask: Task<Void, Never>?
    var componentWakeTask: Task<Void, Never>?
    var componentWakeDeadline: Double?
    var holdPointerTracking = false
    var saveTask: Task<Void, Never>?
    var hexTask: Task<Void, Never>?
    var editorTask: Task<Void, Never>?
    var contentTask: Task<Void, Never>?
    var choices: ChoicePopover?
    var activeDialog: SurfaceWindowController?
    var sliderDrag = UISliderDrag()
    var tagsInput: NativeTagInput!
    var codeInput: NativeCodeInput!
    var codeAttemptRevision: UInt64 = 0
    var calendarPicker: CalendarPickerWindow?
    var secretInput: NativeSecretInput!
    var colorInput: NativeTextInput!
    var fileInput: NativeFileInput!
    var phoneInput: NativeFormattedInput!
    var currencyInput: NativeFormattedInput!
    var skeletonTask: Task<Void, Never>?
    var closed = false
    var hierarchyInputs: [String: NativeTextInput] = [:]
    var hierarchyCopy: ((String) -> Bool)!
    var renameNeedsFocus = false
    var taskInput: NativeTextInput!
    var taskPositions: [String: Double] = [:]
    var sortPositions: [String: Double] = [:]
    var sortOriginal: [UIListItem]?
    var sortGrab = 0.0
    var calendarViewportWidth = 0.0
    var listWheelPoint: CGPoint?
    var contextMenu: NativeContextMenu?
    let tooltipIntent = HoverIntentController()
    let profileIntent = HoverIntentController(openDelay: 0.3, closeDelay: 0.15)
    var drawerPresented = false
    var drawerAccessibility = false
    var drawerReturnFocus = "drawer.open.end"
    var drawerDragStart: CGPoint?
    var drawerDragLast: (y: Double, time: Double)?
    var drawerVelocity = 0.0
    let calendarToday: UICivilDate?
    let calendarLocale: Locale

    init(
        copyText: ((String) -> Void)? = nil, openLink: ((URL) -> Void)? = nil,
        calendarToday: UICivilDate? = nil,
        calendarLocale: Locale = .autoupdatingCurrent, initialWidth: Double = 1280,
        initialHeight: Double = 840
    ) throws {
        self.calendarToday = calendarToday
        self.calendarLocale = calendarLocale
        try super.init(
            title: "UI Library", width: initialWidth, height: initialHeight, copyText: copyText,
            openLink: openLink)
        surface.coalescesInteractiveDraws = true
        surface.showsFocusOutlines = false
        surface.focusRingType = .none
        useDirectCornerResize()
        hierarchyCopy = { text in
            if let copyText {
                copyText(text)
                return true
            }
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(text, forType: .string)
        }
        configureHierarchyInputs()
        configureInlineEdit()
        configurePermissionEditors()
        configureGhostInput()
        configureFormInputs()
        configureDateInputs()
        configureDiagramInputs()
        configureCollaborationInputs()
        configureOverlayInputs()
        configurePageInputs()
        configureMapRunInputs()
        configureLayoutInputs()
        configureMediaInputs()
        configureDataInputs()
        configureCompositeInputs()
        configureShowcaseInputs()
        configureContainerInputs()
        configureFormWorkflowInputs()
        window?.minSize = NSSize(width: 420, height: 560)
        textInput(email, placeholder: "alex@workspace.dev")
        email.stringValue = state.email
        email.delegate = self
        email.setAccessibilityLabel("Email address")
        objective = NativeTextArea(
            in: surface, id: "objective", label: "Objective", placeholder: "Describe an outcome…")
        objective.synchronize(state.objective)
        objective.changed = { [weak self] in
            guard let self else { return }
            self.state.objective = self.objective.text
            self.state.objectiveValidationShown = false
            self.invalidate()
        }
        objective.focusChanged = { [weak self] _ in
            guard let self else { return }
            if self.objective.focused {
                self.state.focusedValue = "objective"
            } else if self.state.focusedValue == "objective" {
                self.state.focusedValue = nil
            }
            self.invalidate()
        }
        objective.submit = { [weak self] in
            self?.state.objectiveValidationShown = true
            self?.invalidate()
        }
        tagsInput = NativeTagInput(in: surface, collection: state.tags)
        tagsInput.changed = { [weak self] tags, draft, status in
            self?.state.tags = tags
            self?.state.tagDraft = draft
            self?.state.tagStatus = status
            self?.invalidate()
        }
        tagsInput.focusChanged = { [weak self] focused in
            guard let self else { return }
            if focused {
                self.state.focusedValue = "taginput:input.tags"
            } else if self.state.focusedValue == "taginput:input.tags" {
                self.state.focusedValue = nil
            }
            self.invalidate()
        }
        tagsInput.navigate = { [weak self] backward in
            self?.state.focusedValue = "taginput:input.tags"
            self?.moveFocus(backward: backward)
        }
        codeInput = NativeCodeInput(in: surface)
        codeInput.changed = { [weak self] code in
            guard let self else { return }
            let attempt = self.codeInput.completionRevision != self.codeAttemptRevision
            self.codeAttemptRevision = self.codeInput.completionRevision
            self.state.updateCode(
                code, completedAttempt: attempt, at: ProcessInfo.processInfo.systemUptime)
            self.invalidate()
        }
        codeInput.focusChanged = { [weak self] index in
            guard let self else { return }
            if let index {
                self.state.focusedValue = "otp.\(index)"
            } else if self.state.focusedValue?.hasPrefix("otp.") == true {
                self.state.focusedValue = nil
            }
            self.invalidate()
        }
        codeInput.navigate = { [weak self] index, backward in
            self?.state.focusedValue = "otp.\(index)"
            self?.moveFocus(backward: backward)
        }
        secretInput = NativeSecretInput(
            in: surface, label: "Example password", placeholder: "At least 8 characters", textColor: { [weak self] _ in
                self?.playgroundInputColor ?? .labelColor
            })
        secretInput.changed = { [weak self] value in
            self?.state.password = value
            self?.invalidate()
        }
        secretInput.focusChanged = { [weak self] focused in
            guard let self else { return }
            if focused {
                self.state.focusedValue = "secret:input.password"
            } else if self.state.focusedValue == "secret:input.password" {
                self.state.focusedValue = nil
            }
            self.invalidate()
        }
        secretInput.command = { [weak self] selector, _ in
            self?.inputCommand(selector, id: "secret:input.password") ?? false
        }
        colorInput = NativeTextInput(in: surface, id: "color.hex", label: "Hex colour", placeholder: "#2563EB")
        colorInput.synchronize(state.colorDraft)
        colorInput.changed = { [weak self] in
            guard let self else { return }
            let text = self.colorInput.text
            self.state.colorDraft = text
            self.state.colorInvalid = UIRGBColor(hex: text) == nil
            if let color = UIRGBColor(hex: text) {
                self.state.color = color
                self.state.colorHue = color.hue
                self.state.colorRevision += 1
            }
            self.invalidate()
        }
        colorInput.focusChanged = { [weak self] focused in
            guard let self else { return }
            if focused {
                self.state.focusedValue = "color.hex"
            } else if self.state.focusedValue == "color.hex" {
                self.state.focusedValue = nil
            }
            self.invalidate()
        }
        colorInput.command = { [weak self] selector in
            guard let self else { return false }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                self.state.colorDraft = self.state.color.hex
                self.state.colorInvalid = false
                self.colorInput.synchronize(self.state.colorDraft)
                self.invalidate()
                return true
            }
            return self.inputCommand(selector, id: "color.hex")
        }
        fileInput = NativeFileInput(in: surface)
        fileInput.changed = { [weak self] state in
            self?.state.files = state
            self?.invalidate()
        }
        let formattedTextColor: @MainActor @Sendable () -> NSColor = { [weak self] in
            let color = (self?.playgroundAppearance ?? Appearance()).theme.resolve(.text)
            return NSColor(calibratedRed: color.r, green: color.g, blue: color.b, alpha: 1)
        }
        phoneInput = NativeFormattedInput(
            in: surface, label: "Phone number", placeholder: state.phone.placeholder,
            textColor: formattedTextColor)
        phoneInput.transform = { [weak self] raw, range, original, originalRange in
            self?.state.phone.edit(
                raw, selection: range, original: original, originalSelection: originalRange)
                ?? UIFormattedEdit(raw, selection: range)
        }
        currencyInput = NativeFormattedInput(
            in: surface, label: "Amount", placeholder: state.currency.placeholder, monospaced: true,
            textColor: formattedTextColor)
        currencyInput.transform = { [weak self] raw, range, original, originalRange in
            self?.state.currency.edit(
                raw, selection: range, original: original, originalSelection: originalRange)
                ?? UIFormattedEdit(raw, selection: range)
        }
        for (input, id) in [
            (phoneInput!, "phone:input.phone"), (currencyInput!, "currency:input.currency"),
        ] {
            input.changed = { [weak self] in self?.invalidate() }
            input.focusChanged = { [weak self] focused in
                guard let self else { return }
                if focused {
                    self.state.focusedValue = id
                } else if self.state.focusedValue == id {
                    self.state.focusedValue = nil
                }
                self.invalidate()
            }
            input.command = { [weak self] selector in self?.inputCommand(selector, id: id) ?? false
            }
        }
        surface.contextMenuAction = { [weak self] point in self?.showContextMenu(at: point) ?? false
        }
        taskInput = NativeTextInput(in: surface, id: "tasks.input", label: "New task", placeholder: "New task…")
        taskInput.changed = { [weak self] in
            guard let self else { return }
            self.state.taskDraft = self.taskInput.text
            self.state.taskErrorAt = nil
            self.invalidate()
        }
        taskInput.focusChanged = { [weak self] focused in
            guard let self else { return }
            if focused {
                self.state.focusedValue = "tasks.input"
            } else if self.state.focusedValue == "tasks.input" {
                self.state.focusedValue = nil
            }
            self.invalidate()
        }
        taskInput.command = { [weak self] selector in
            guard let self else { return false }
            if (self.taskInput.field.currentEditor() as? NSTextView)?.hasMarkedText() == true {
                return false
            }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                self.addTask()
                return true
            }
            if selector == #selector(NSResponder.insertTab(_:))
                || selector == #selector(NSResponder.insertBacktab(_:))
            {
                self.window?.makeFirstResponder(self.surface)
                self.state.focusedValue = "tasks.input"
                self.moveFocus(backward: selector == #selector(NSResponder.insertBacktab(_:)))
                return true
            }
            return false
        }
        surface.acceptsScrollAt = { [weak self] point in
            self?.listWheelPoint = point
            return true
        }
        tooltipIntent.changed = { [weak self] in self?.invalidate() }
        profileIntent.changed = { [weak self] in self?.invalidate() }
        surface.mouseAction = { [weak self] event, hit in
            guard let self else { return false }
            if self.navigationMouse(event, hit: hit) { return true }
            if event.type == .otherMouseDown { return false }
            let inputPoint = self.surface.convert(event.locationInWindow, from: nil)
            if self.beginSliderOrSignaturePointer(at: inputPoint, event: event) { return true }
            let clickedCitation = self.citationIndex(hit?.value)
            for index in self.state.citations.items.indices where index != clickedCitation {
                self.state.citations.items[index].dismiss(at: ProcessInfo.processInfo.systemUptime)
            }
            let point = self.surface.convert(event.locationInWindow, from: nil)
            let radar = UILibrary.comparisonBody(
                68, width: self.surface.bounds.width, scroll: self.offset)
            if !self.state.drawerOpen, !self.drawerPresented {
                let body = UILibrary.sankeyBody(
                    width: self.surface.bounds.width, scroll: self.offset)
                if point.y >= UILibrary.contentTop - 8, body.contains(point.x, point.y) {
                    self.state.sankeySelection = UILibrary.sankey.layout(in: body).selection(
                        x: point.x, y: point.y)
                    self.state.sankeyHover = nil
                    self.state.focusedValue = "graphs.sankey"
                    self.window?.makeFirstResponder(self.surface)
                    self.invalidate()
                    return true
                }
                self.state.sankeySelection = nil
                self.state.sankeyHover = nil
            }
            if !self.state.drawerOpen, !self.drawerPresented, point.y >= UILibrary.contentTop - 8,
                radar.contains(point.x, point.y),
                let axis = UIRadarChart.index(x: point.x, y: point.y, count: 6, in: radar)
            {
                self.handle(HitRegion(radar, .choose, "more.radar.\(axis)"))
                return true
            }
            if event.clickCount == 2, let value = hit?.value,
                value.hasPrefix("hierarchy.files.row.")
            {
                let id = String(value.dropFirst("hierarchy.files.row.".count))
                if let i = self.state.fileTree.document.indices[id],
                    !self.state.fileTree.document.entries[i].folder
                {
                    self.beginHierarchyRename(id)
                    return true
                }
            }
            if hit?.value.hasPrefix("profile.") != true {
                if self.state.focusedValue?.hasPrefix("profile.") == true {
                    self.state.focusedValue = nil
                }
                self.profileIntent.dismiss()
            }
            return false
        }
        surface.horizontalScrollAction = { [weak self] delta, point in
            guard let self, !self.state.drawerOpen, !self.drawerPresented else { return false }
            let carousel = UILibrary.carouselBody(
                width: self.surface.bounds.width, scroll: self.offset)
            if point.y >= UILibrary.contentTop - 8, carousel.contains(point.x, point.y),
                self.state.carousel.layout(in: carousel).track.contains(point.x, point.y)
            {
                let changed = self.state.carousel.scroll(
                    by: delta, in: carousel, at: ProcessInfo.processInfo.systemUptime,
                    reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                self.listWheelPoint = nil
                if changed { self.invalidate() }
                return true
            }
            let diff = UILibrary.diffBody(width: self.surface.bounds.width, scroll: self.offset)
            if point.y >= UILibrary.contentTop - 8, diff.contains(point.x, point.y),
                let pane = self.state.diff.layout(in: diff).panes.first(where: {
                    $0.rect.contains(point.x, point.y)
                }),
                pane.maximumScroll > 0
            {
                _ = self.state.diff.scrollCode(by: delta, in: diff, pane: pane.pane)
                self.listWheelPoint = nil
                self.invalidate()
                return true
            }
            let install = UILibrary.installCommandBody(
                width: self.surface.bounds.width, scroll: self.offset)
            if point.y >= UILibrary.contentTop - 8, install.contains(point.x, point.y),
                self.state.installCommand.layout(in: install).code.contains(point.x, point.y)
            {
                self.state.installCommand.scrollCommand(by: delta, in: install)
                self.listWheelPoint = nil
                self.invalidate()
                return true
            }
            if self.scrollAgentsHorizontal(delta, at: point) {
                self.listWheelPoint = nil
                return true
            }
            let json = UILibrary.hierarchyViewport(
                true, width: self.surface.bounds.width, scroll: self.offset)
            if json.contains(point.x, point.y) {
                let maximum = max(
                    0, UIHierarchyView.contentWidth(self.state.jsonTree, json: true) - json.width)
                self.state.jsonHorizontal = min(maximum, max(0, self.state.jsonHorizontal + delta))
                self.invalidate()
                return true
            }
            guard
                UILibrary.moreBody(64, width: self.surface.bounds.width, scroll: self.offset)
                    .contains(point.x, point.y)
            else { return false }
            self.listWheelPoint = nil
            self.scrollContributions(delta)
            return true
        }
        surface.wheelEventAction = { [weak self] event, point in
            // AppKit can put Shift-scroll in either axis. Horizontal-dominant
            // events continue through the ordinary horizontal routing below.
            if let self, event.modifierFlags.contains(.shift),
                abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX),
                event.scrollingDeltaY != 0,
                self.scrollAgentsHorizontal(
                    -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20),
                    at: point)
            {
                return true
            }
            guard let self, !event.modifierFlags.intersection([.command, .control]).isEmpty else {
                return false
            }
            let factor = exp(Double(event.scrollingDeltaY) * 0.012)
            return self.zoomNetwork(by: factor, at: point) || self.zoomProcess(by: factor, at: point)
        }
        surface.magnifyAction = { [weak self] amount, point in
            guard let self else { return false }
            let factor = max(0.05, 1 + amount)
            return self.zoomNetwork(by: factor, at: point) || self.zoomProcess(by: factor, at: point)
        }
        surface.pointerHover = { [weak self] point in
            guard let self else { return }
            let network = UILibrary.graphBody(
                72, width: self.surface.bounds.width, scroll: self.offset)
            let old = self.state.network.hoveredID
            let node = point.flatMap {
                !self.state.drawerOpen && !self.drawerPresented && $0.y >= UILibrary.contentTop - 8
                    ? self.state.network.hit(x: $0.x, y: $0.y, in: network) : nil
            }
            self.state.network.hover(node)
            var changed = old != node
            if self.state.holdConfirm.activeInput == .pointer {
                let button = UILibrary.holdConfirmButton(
                    width: self.surface.bounds.width, scroll: self.offset)
                if point.map({ !button.contains($0.x, $0.y) }) ?? true {
                    self.state.holdConfirm.cancel(at: ProcessInfo.processInfo.systemUptime)
                    changed = true
                }
            }
            let sankey = point.flatMap { point -> UISankeyChart.Selection? in
                let body = UILibrary.sankeyBody(
                    width: self.surface.bounds.width, scroll: self.offset)
                guard !self.state.drawerOpen, !self.drawerPresented,
                    point.y >= UILibrary.contentTop - 8,
                    body.contains(point.x, point.y)
                else { return nil }
                return UILibrary.sankey.layout(in: body).selection(x: point.x, y: point.y)
            }
            if sankey != self.state.sankeyHover {
                self.state.sankeyHover = sankey
                changed = true
            }
            let polar = point.flatMap { self.polarIndex(at: $0) }
            if polar != self.state.polarHover {
                self.state.polarHover = polar
                changed = true
            }
            let body = UILibrary.moreBody(62, width: self.surface.bounds.width, scroll: self.offset)
            let next = point.flatMap { point -> Int? in
                guard !self.state.drawerOpen, !self.drawerPresented,
                    body.contains(point.x, point.y),
                    point.y >= UILibrary.contentTop - 8
                else { return nil }
                let marks = UIBubbleChart.marks(
                    UIBubbleChart.points(
                        UILibrary.bubblePoints(updated: self.state.moreUpdated.contains("bubble"))),
                    in: body)
                return UIBubbleChart.nearest(x: point.x, y: point.y, marks: marks)
            }
            let radar = UILibrary.comparisonBody(
                68, width: self.surface.bounds.width, scroll: self.offset)
            let axis = point.flatMap {
                !self.state.drawerOpen && !self.drawerPresented && radar.contains($0.x, $0.y)
                    && $0.y >= UILibrary.contentTop - 8
                    ? UIRadarChart.index(x: $0.x, y: $0.y, count: 6, in: radar) : nil
            }
            if self.state.bubbleHover != next || self.state.radarHover != axis {
                self.state.bubbleHover = next
                self.state.radarHover = axis
                changed = true
            }
            if changed { self.surface.needsDisplay = true }
        }
        surface.pixelScrollAction = { [weak self] delta in
            guard let self else { return }
            self.cancelSliderAndSignatureInteractions(closePicker: true)
            let point = self.listWheelPoint
            self.listWheelPoint = nil
            if let point, UILibrary.sidebarWidth(self.surface.bounds.width) > 0,
                UILibrary.sidebarRect(
                    width: self.surface.bounds.width, height: self.surface.bounds.height
                ).contains(
                    point.x, point.y)
            {
                self.navigationFollowing = false
                let selected = UILibrary.navigationSelection(
                    self.state, width: self.surface.bounds.width,
                    height: self.surface.bounds.height,
                    scroll: self.offset)?.itemID
                let body = UILibrary.sidebarRect(
                    width: self.surface.bounds.width, height: self.surface.bounds.height)
                let next = UIScrollTransfer(
                    delta: delta, offset: self.state.navigationScroll,
                    maximum: UIScrollNavigation.height(
                        UILibrary.navigationGroups, selected: selected) - body.height)
                self.state.navigationScroll = next.offset
                self.scrollRemainder(next.remainder)
                self.invalidate()
                return
            }
            if let point, self.scrollHierarchy(delta, at: point) { return }
            let layout = self.taskLayout()
            if let point, layout.rows.contains(point.x, point.y) {
                let next = UIScrollTransfer(
                    delta: delta, offset: self.state.taskScroll,
                    maximum: self.state.tasks.contentHeight - layout.rows.height)
                self.state.taskScroll = next.offset
                self.scrollRemainder(next.remainder)
                self.invalidate()
            } else if let point,
                UILibrary.moreBody(64, width: self.surface.bounds.width, scroll: self.offset)
                    .contains(point.x, point.y)
            {
                self.scrollContributions(delta, chain: true)
            } else if let point,
                UILibrary.dataBody(61, width: self.surface.bounds.width, scroll: self.offset)
                    .contains(point.x, point.y)
            {
                let body = UILibrary.dataBody(
                    61, width: self.surface.bounds.width, scroll: self.offset)
                let height = UIActivityTimeline.contentHeight(
                    self.state.timeline, width: body.width,
                    at: ProcessInfo.processInfo.systemUptime,
                    reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                let next = UIScrollTransfer(
                    delta: delta, offset: self.state.timelineScroll, maximum: height - body.height)
                self.state.timelineScroll = next.offset
                self.scrollRemainder(next.remainder)
                self.invalidate()
            } else {
                self.scroll(delta)
            }
        }
        surface.keyAction = { [weak self] event in self?.navigate(event) ?? false }
        surface.keyUpAction = { [weak self] event in
            guard let self, [36, 49].contains(event.keyCode),
                self.state.holdConfirm.activeInput == .keyboard
                    || self.state.focusedValue == "hold.confirm"
            else { return false }
            if self.state.holdConfirm.release(
                at: ProcessInfo.processInfo.systemUptime, input: .keyboard)
            {
                self.state.holdConfirmCount += 1
            }
            self.invalidate()
            return true
        }
        surface.keyEquivalentAction = { [weak self] event in self?.browseShortcut(event) ?? false }
        surface.cancelAction = { [weak self] in
            guard let self else { return false }
            if self.mediaHost.isModal {
                if let event = NSApp.currentEvent { _ = self.mediaHost.key(event) }
                return true
            }
            if self.containerHost.isModal {
                if let event = NSApp.currentEvent { _ = self.containerHost.key(event) }
                return true
            }
            if self.mediaHost.isCapturing {
                self.mediaHost.cancel(at: ProcessInfo.processInfo.systemUptime)
                return true
            }
            if self.formWorkflowHost.isCapturing {
                self.formWorkflowHost.cancel(at: ProcessInfo.processInfo.systemUptime)
                return true
            }
            if self.dataHost.isCapturing {
                self.dataHost.cancel(at: ProcessInfo.processInfo.systemUptime)
                return true
            }
            if !self.state.compositePorts.overlayPanels.isEmpty {
                self.compositeHost.cancel(at: ProcessInfo.processInfo.systemUptime)
                return true
            }
            if self.overlayHost.isModal { return self.overlayHost.cancel() }
            if self.rowHost.isModal {
                return self.rowHost.activate(
                    HitRegion(Rect(0, 0, 0, 0), .choose, "graphs.git.close"))
            }
            let traceShown =
                self.state.diagramPorts.gantt.model.activeTaskID != nil
                || self.state.diagramPorts.dataFlow.model.highlight != nil
            if traceShown { self.diagramHost.cancel(at: ProcessInfo.processInfo.systemUptime) }
            if self.dismissHints() { return true }
            if traceShown { return true }
            if self.layoutHost.isCapturing {
                self.layoutHost.cancel(at: ProcessInfo.processInfo.systemUptime)
                return true
            }
            if self.mapRunHost.isCapturing {
                self.mapRunHost.cancel(at: ProcessInfo.processInfo.systemUptime)
                return true
            }
            if !self.state.drawerOpen, !self.drawerPresented, let event = NSApp.currentEvent,
                (self.window?.firstResponder as? NSTextView)?.isEditable != true,
                self.layoutHost.key(event)
            {
                return true
            }
            if !self.state.drawerOpen, !self.drawerPresented, let event = NSApp.currentEvent,
                (self.window?.firstResponder as? NSTextView)?.isEditable != true,
                self.mapRunHost.key(event)
            {
                return true
            }
            if !self.state.drawerOpen, !self.drawerPresented, let event = NSApp.currentEvent,
                self.pagesHost.key(event)
            {
                return true
            }
            if !self.state.drawerOpen, !self.drawerPresented, let event = NSApp.currentEvent,
                self.collaborationHost.key(event)
            {
                return true
            }
            guard self.state.drawerOpen || self.drawerPresented else { return traceShown }
            if self.state.drawerOpen { self.dismissDrawer() }
            return true
        }
        surface.hoverAction = { [weak self] hit in
            guard let self else { return }
            self.synchronizeSourcesFocus()
            let old = self.state.hoveredValue.flatMap {
                self.state.sourcesPanel.sourceIndex(for: $0)
            }
            self.state.hoveredValue = hit?.value
            self.state.containerPorts.tree.hover(
                hit?.value, at: self.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime)
            self.formWorkflowHost.hover(hit)
            self.containerHost.hover(hit)
            if let value = hit?.value {
                let prefixes = [
                    "charts.tags.chart.tag.", "charts.tags.inspect.tag.", "charts.tags.tag.",
                ]
                if let prefix = prefixes.first(where: { value.hasPrefix($0) }) {
                    self.state.tagsOverTime.hover(String(value.dropFirst(prefix.count)))
                }
            }
            let new = hit.flatMap { self.state.sourcesPanel.sourceIndex(for: $0.value) }
            if old != new { self.state.sourcesPanel.highlight(new) }
        }
        surface.pointerAction = { [weak self] point in self?.beginPointer(at: point) ?? false }
        surface.pointerDragged = { [weak self] point in self?.dragPointer(to: point) }
        surface.pointerEnded = { [weak self] point in self?.endPointer(at: point) }
        surface.pointerDraggedEvent = { [weak self] event, point in
            self?.dragPointer(to: point, event: event)
        }
        surface.pointerEndedEvent = { [weak self] event, point in
            self?.endPointer(at: point, event: event)
        }
        var appearance = Appearance()
        appearance.glassNativeBlur = true
        applyPlaygroundAppearance(appearance, redraw: false)
        scopeGalleryCallbacks()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The playground never writes DesktopAppearance or production preferences.
    override func showWindow(_ sender: Any?) {
        closed = false
        catalogSchedule.reset()
        workflowVisible = false
        super.showWindow(sender)
        window?.makeFirstResponder(surface)
    }
    override func invalidate() {
        if coalescesInvalidation {
            surface.needsDisplay = true
        } else {
            super.invalidate()
        }
    }

    func coalesceInvalidations(_ updates: () -> Void) {
        let previous = coalescesInvalidation
        coalescesInvalidation = true
        defer { coalescesInvalidation = previous }
        updates()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        // Each suspended host can publish state. Render their updates together.
        coalesceInvalidations { updateWindowVisibility() }
    }

    private func updateWindowVisibility() {
        cancelSliderAndSignatureInteractions(
            closePicker: window?.occlusionState.contains(.visible) != true || NSApp.isHidden)
        suspendAgentClocks()
        state.agentPlan.advance(at: ProcessInfo.processInfo.systemUptime, visible: false)
        state.motionPlayground.advance(
            at: ProcessInfo.processInfo.systemUptime, visible: false,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        state.carousel.advance(
            at: ProcessInfo.processInfo.systemUptime, visible: false,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        state.imageCompare.advance(at: ProcessInfo.processInfo.systemUptime, visible: false)
        state.imageCompare.cancelPointer()
        state.thinking.advance(at: ProcessInfo.processInfo.systemUptime, visible: false)
        suspendInteractivePorts()
        state.holdConfirm.cancel(at: ProcessInfo.processInfo.systemUptime)
        holdPointerTracking = false
        workflowVisible = false
        networkTime = nil
        state.workflow.synchronize(to: ProcessInfo.processInfo.systemUptime)
        if window?.isVisible == true, window?.isMiniaturized == false { invalidate() }
    }
    func windowDidMiniaturize(_ notification: Notification) {
        cancelSliderAndSignatureInteractions(closePicker: true)
        suspendAgentClocks()
        workflowVisible = false
        networkTime = nil
        state.agentPlan.advance(at: ProcessInfo.processInfo.systemUptime, visible: false)
        state.motionPlayground.advance(
            at: ProcessInfo.processInfo.systemUptime, visible: false,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        state.carousel.advance(
            at: ProcessInfo.processInfo.systemUptime, visible: false,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        state.imageCompare.advance(at: ProcessInfo.processInfo.systemUptime, visible: false)
        state.imageCompare.cancelPointer()
        state.thinking.advance(at: ProcessInfo.processInfo.systemUptime, visible: false)
        suspendInteractivePorts()
        state.holdConfirm.cancel(at: ProcessInfo.processInfo.systemUptime)
        holdPointerTracking = false
        componentWakeTask?.cancel()
        componentWakeTask = nil
        componentWakeDeadline = nil
        let now = ProcessInfo.processInfo.systemUptime
        scheduleComponentWake(hostLifecycle.nextSuspendedDeadline(at: now), at: now)
    }
    func windowDidResignKey(_ notification: Notification) {
        cancelSliderAndSignatureInteractions(closePicker: false)
        layoutHost.cancel(at: ProcessInfo.processInfo.systemUptime)
        mediaHost.cancel(at: ProcessInfo.processInfo.systemUptime)
        dataHost.cancel(at: ProcessInfo.processInfo.systemUptime)
        compositeHost.cancel(at: ProcessInfo.processInfo.systemUptime)
        showcaseHost.cancel(at: ProcessInfo.processInfo.systemUptime)
        containerHost.cancel(at: ProcessInfo.processInfo.systemUptime)
        formWorkflowHost.cancel(at: ProcessInfo.processInfo.systemUptime)
        state.imageCompare.cancelPointer()
        state.holdConfirm.cancel(at: ProcessInfo.processInfo.systemUptime)
        holdPointerTracking = false
        if !closed { invalidate() }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        // Retry pending genuine responder acknowledgments after key return.
        if !closed { invalidate() }
    }
    func windowDidDeminiaturize(_ notification: Notification) {
        suspendAgentClocks()
        workflowVisible = false
        invalidate()
    }
    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        let previous = galleryRenderTime
        galleryRenderTime = now
        defer { galleryRenderTime = previous }
        hostLifecycle.measure(width: width, height: height, at: now)
        prepareCodeTabs(width: width, height: height, at: now)
        hasMeasuredRenderInputs = true
        defer { hasMeasuredRenderInputs = false }
        prepareInputNavigationAndFeedbackPorts(width: width, height: height, at: now)
        state.diagramPorts.measure(
            .init(
                fullWidth: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
                viewport: formViewport(width: width, height: height),
                at: now,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
        // Sizes above are current. Freeze their resulting heights without
        // repeating every component family's measurement before drawing.
        withGalleryLayout(measure: false, freezeGeometry: true) {
            renderGallery(&list, width: width, height: height, at: now)
        }
    }
    override func handle(_ hit: HitRegion) { withGalleryLayout { handleGallery(hit) } }
    override func scroll(_ delta: Double) { withGalleryLayout { scrollGallery(delta) } }
    func controlTextDidChange(_ notification: Notification) {
        state.email = email.stringValue
        state.validationShown = false
        invalidate()
    }
    func controlTextDidBeginEditing(_ notification: Notification) {
        state.focusedValue = "email"
        invalidate()
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        state.validationShown = true
        invalidate()
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool
    {
        if selector == #selector(NSResponder.insertTab(_:))
            || selector == #selector(NSResponder.insertBacktab(_:))
        {
            state.email = email.stringValue
            state.validationShown = true
            window?.makeFirstResponder(surface)
            moveFocus(backward: selector == #selector(NSResponder.insertBacktab(_:)))
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            state.email = email.stringValue
            state.validationShown = true
            window?.makeFirstResponder(surface)
            state.focusedValue = "validate"
            invalidate()
            return true
        }
        return false
    }

    override func windowWillClose(_ notification: Notification) {
        Self.navigationContexts.removeAll { $0 === self }
        cancelSliderAndSignatureInteractions(closePicker: true)
        permissionTask?.cancel()
        permissionTask = nil
        permissionNeedsFocus = false
        state.permissionRequest.reset(at: ProcessInfo.processInfo.systemUptime)
        componentWakeTask?.cancel()
        componentWakeTask = nil
        componentWakeDeadline = nil
        state.holdConfirm.cancel(at: ProcessInfo.processInfo.systemUptime)
        holdPointerTracking = false
        state.agentPlan.advance(at: ProcessInfo.processInfo.systemUptime, visible: false)
        state.motionPlayground.advance(
            at: ProcessInfo.processInfo.systemUptime, visible: false,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        state.carousel.advance(
            at: ProcessInfo.processInfo.systemUptime, visible: false,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        state.imageCompare.advance(at: ProcessInfo.processInfo.systemUptime, visible: false)
        state.imageCompare.cancelPointer()
        for index in state.citations.items.indices {
            state.citations.items[index].dismiss(at: ProcessInfo.processInfo.systemUptime)
        }
        finishInlineEdit(save: true)
        state.thinking = UIThinkingSteps(steps: UILibrary.thinkingSteps, autoPlay: true)
        agentLogicalTask?.cancel()
        agentLogicalTask = nil
        agentLastHostTime = nil
        subscriptionNextAuto = nil
        state.agents.transit.synchronize()
        state.agents.trace.advance(at: ProcessInfo.processInfo.systemUptime, visible: false)
        catalogWakeTask?.cancel()
        catalogWakeTask = nil
        catalogWakeDeadline = nil
        catalogSchedule.reset()
        graphLogicalTask?.cancel()
        stopNetworkStress()
        networkPhysics.reset()
        networkStressWindow?.close()
        graphLogicalTask = nil
        cancelGraphCapture()
        networkTime = nil
        workflowVisible = false
        regressionDragging = false
        state.processFlow.reset(at: ProcessInfo.processInfo.systemUptime)
        suggestedTask?.cancel()
        suggestedTask = nil
        suggestedGeneration &+= 1
        state.suggestedEdit.cancelRequests()
        state.ghostText.cancelAnnouncements()
        state.tagsOverTime.prepare(
            width: max(0, UILibrary.contentWidth(surface.bounds.width) - UILibrary.inset * 2 - 40),
            at: ProcessInfo.processInfo.systemUptime, visible: false, reducedMotion: true,
            coarse: false)
        suspendFeedbackAndInputPorts()
        suspendDiagramInputs(at: ProcessInfo.processInfo.systemUptime)
        ghostInput.place(Rect(0, 0, 0, 0), font: 13, hidden: true)
        if let formInputMonitor {
            NSEvent.removeMonitor(formInputMonitor)
            self.formInputMonitor = nil
        }
        for input in asyncInputs.values { input.remove() }
        emojiInput.remove()
        emojiSearch.remove()
        let collaborationCloseTime = ProcessInfo.processInfo.systemUptime
        suspendCollaborationInputs(at: collaborationCloseTime)
        state.collaborationPorts.inbox.unmount(at: collaborationCloseTime)
        collaborationHost.remove()
        pagesHost.remove()
        mapRunHost.cancel(at: ProcessInfo.processInfo.systemUptime)
        layoutHost.remove(at: ProcessInfo.processInfo.systemUptime)
        mediaHost.remove(at: ProcessInfo.processInfo.systemUptime)
        dataHost.remove(at: ProcessInfo.processInfo.systemUptime)
        compositeHost.remove(at: ProcessInfo.processInfo.systemUptime)
        showcaseHost.remove(at: ProcessInfo.processInfo.systemUptime)
        containerHost.remove(at: ProcessInfo.processInfo.systemUptime)
        formWorkflowHost.remove(at: ProcessInfo.processInfo.systemUptime)
        state.codeTabs.model.cancelCopy()
        _ = state.codeTabs.model.drainEffects()
        state.pagePorts.checkout.unmount(at: ProcessInfo.processInfo.systemUptime)
        overlayHost.remove(at: collaborationCloseTime)
        dateHost.remove()
        rowHost.remove()
        diagramHost.cancel(at: ProcessInfo.processInfo.systemUptime)
        closed = true
        cancelSort()
        contextMenu?.close(restoreFocus: false)
        contextMenu = nil
        tooltipIntent.cancel()
        profileIntent.cancel()
        state.drawerOpen = false
        drawerPresented = false
        drawerAccessibility = false
        overlayAccessibilityTitle = nil
        drawerDragStart = nil
        drawerDragLast = nil
        window?.setAccessibilityModal(false)
        window?.setAccessibilitySubrole(.standardWindow)
        window?.setAccessibilityTitle("UI Library")
        skeletonTask?.cancel()
        skeletonTask = nil
        secretInput.reset()
        state.password = ""
        state.passwordRevealed = false
        fileInput.cancel()
        calendarPicker?.close()
        calendarPicker = nil
        state.codeSuccessBegan = nil
        state.codeFailureBegan = nil
        endSlider()
        activeDialog?.close()
        activeDialog = nil
        choices?.close()
        choices = nil
        runTask?.cancel()
        runTask = nil
        saveTask?.cancel()
        saveTask = nil
        editorTask?.cancel()
        editorTask = nil
        hexTask?.cancel()
        hexTask = nil
        contentTask?.cancel()
        contentTask = nil
        if state.contentState == .loading { state.contentState = .failure }
        if state.hexStatus == .saving { state.hexStateIndex = 0 }
        state.running = false
        state.saving = false
        if state.editorStatus == .saving { state.editorStateIndex = 0 }
        super.windowWillClose(notification)
    }
}

// Media overlays are inline Metal content. This boundary reuses the actual
// catalog window, responder, input shield and shared logical-wake scheduler.
