import StingRender
import OneShotUI
import Foundation
import StingProtocol

/// An isolated, deterministic exercise of the controls used by production windows.
public struct UILibraryState: Sendable {
    public enum ContentScenario: Int, CaseIterable, Sendable {
        case failure, loading, empty, conversation, shell, ready
    }
    public enum ResponseScenario: Int, CaseIterable, Sendable {
        case thinking, writing, failed, stopped, empty, complete, waiting
    }
    public enum DocumentScenario: Int, CaseIterable, Sendable {
        case formatted, empty, partial, table, linked, large
    }
    public enum ChartScenario: Int, CaseIterable, Sendable {
        case activity, weeklyChange, measurement, empty
    }

    private static func nextScenario<S: CaseIterable & Equatable>(_ scenario: S) -> S {
        let cases = Array(S.allCases)
        guard let index = cases.firstIndex(of: scenario) else {
            preconditionFailure("Scenario is missing from allCases")
        }
        return cases[(index + 1) % cases.count]
    }
    private static func advanceScenario<S: CaseIterable & Equatable>(_ scenario: inout S) {
        scenario = nextScenario(scenario)
    }
    private static func advanceExample(_ index: inout Int, closed: inout Bool, count: Int) {
        index = closed ? 0 : (max(0, index) % count + 1) % count
        closed = false
    }
    public var fileTree = UIHierarchyState(
        UILibrary.fileTreeDocument, expanded: ["project", "src"])
    public var jsonTree = UILibrary.jsonTreeDocument.state(collapsed: ["steps"])
    public var fileTreeScroll = 0.0
    public var jsonTreeScroll = 0.0
    public var jsonHorizontal = 0.0
    public var hierarchyStatus = "Select a file; Enter opens it and F2 renames it."
    public var jsonPathStatus = "Click a key to copy its path."
    public var hierarchyEditing: String?
    public var moreUpdated: Set<String> = []
    public var moreSelected: [String: Int] = [:]
    public var navigationSelected: String?
    public var navigationScroll = 0.0
    public var themeLabel = "Sting"
    public var themeMenuOpen = false
    public var exampleNavigationSelected = "overview"
    public var thinking = UIThinkingSteps(steps: UILibrary.thinkingSteps, autoPlay: true)
    public var catalog = UILibraryCatalogState.initial
    public var agents = UILibraryAgentState()
    public var subscription = UIStateMachine<UISubscriptionContext>.subscriptionExample()
    public var subscriptionAuto = false
    public var subscriptionHorizontal = 0.0
    public var statistics = UILibraryStatisticsState.initial
    public var network = UINetworkGraph.example()
    public var networkStress: UILibraryNetworkStress?
    public var networkStressRunning = false
    public var processFlow = UIProcessFlow.example()
    public var workflow = UIWorkflowEngine.example()
    public var selectedWorkflowJob: Int?
    public var reviewMachine = UIStateMachine<UIReviewContext>.reviewExample()
    public var radarHover: Int?
    public var polarHover: Int?
    public var bubbleHover: Int?
    public var calendarScroll: Double?
    public var statUpdated = false
    public var statPrevious = ["12,480", "120"]
    public var statAt: Double?
    public var presencePhase = 0
    public var timeline = UITimelineState([
        .init("deploy", "Deployed the preview", time: "10:42", day: "Today", kind: .deploy),
        .init("review", "Reviewed the changes", time: "10:20", day: "Today", kind: .comment),
        .init(
            "file", "Added the design notes", time: "16:30", day: "Yesterday", kind: .file,
            attachment: "Design notes.pdf · 240 KB"),
    ])
    public var timelineCount = 0
    public var timelineScroll = 0.0
    public var compactUpdated: Set<String> = []
    public var compactSelection: [String: Int] = [:]
    public var compactSeen: [String: Double] = [:]
    public var sankeySelection: UISankeyChart.Selection?
    public var sankeyHover: UISankeyChart.Selection?
    public var confidenceFields = UILibrary.confidenceFields
    public var confidenceMenu: Int?
    public var holdConfirm = UIHoldToConfirm()
    public var holdConfirmCount = 0
    public var installCommand = UIInstallCommand(package: "motion number-flow")
    public var sourcesPanel = UILibrary.sourcesPanelFixture()
    public var motionPlayground = UIMotionPlayground()
    public var carousel = UILibrary.carouselFixture()
    public var monthYear = UILibraryMonthYearState()
    public var magnetSliders = UIMagnetSliderDemo()
    public var signaturePad = UISignaturePad()
    public var ghostText = UILibrary.ghostTextFixture()
    public var suggestedEdit = UILibrary.suggestedEditFixture()
    public var tagsOverTime = UILibrary.tagsOverTimeFixture()
    @CopyOnWrite public var timelineViews = UILibraryTimelineViews()
    public var upgradePrompt = UILibrary.upgradePromptFixture()
    public var cookieConsent = UILibraryCookieConsentState()
    public var offlineIndicator = UILibraryOfflineIndicatorState()
    public var advancedTabs = UILibraryAdvancedTabsState()
    public var toolbar = UILibrary.toolbarFixture()
    public var linksAsButtons = UILibrary.linksAsButtonsFixture()
    public var asyncOptions = UILibraryAsyncOptionsState()
    public var emojiPicker = UILibrary.emojiPickerFixture()
    public var datePorts = UILibraryDatePortsState()
    public var diagramPorts = UILibraryDiagramPortsState()
    public var collaborationPorts = UILibraryCollaborationPortsState()
    public var overlayPorts = UILibraryOverlayPortsState()
    public var pagePorts = UILibraryPagePortsState()
    public var mapRunPorts = UILibraryMapRunPortsState()
    public var layoutPorts = UILibraryLayoutPortsState()
    public var mediaPorts = UILibraryMediaPortsState()
    public var dataPorts = UILibraryDataPortsState()
    public var compositePorts = UILibraryCompositePortsState()
    // Keep new catalog families behind this stable value-sized reference. Adding
    // a specimen cannot inflate every nested draw frame's UILibraryState copy.
    private struct Composition: Sendable {
        var code = UILibraryCodeTabsState()
        var showcase = UILibraryShowcasePortsState()
        var containers = UILibraryContainerPortsState()
        var formWorkflows = UILibraryFormWorkflowsState()
    }
    @CopyOnWrite private var composition = Composition()
    public var codeTabs: UILibraryCodeTabsState {
        get { composition.code }
        _modify { yield &composition.code }
    }
    public var showcasePorts: UILibraryShowcasePortsState {
        get { composition.showcase }
        _modify { yield &composition.showcase }
    }
    public var containerPorts: UILibraryContainerPortsState {
        get { composition.containers }
        _modify { yield &composition.containers }
    }
    public var formWorkflows: UILibraryFormWorkflowsState {
        get { composition.formWorkflows }
        _modify { yield &composition.formWorkflows }
    }
    public var permissionRequest = UILibrary.permissionRequestFixture()
    public var citations = UILibraryCitationState()
    public var diff = UILibrary.diffSpecimen
    public var agentPlan = UIAgentPlanDemo()
    public var inlineEdit = UIInlineEdit(
        value: "Q4 planning notes", label: "title", helper: "Last edited 2 h ago")
    public var imageCompare = UIImageCompare(
        before: .init(
            path: UILibrary.exampleCompareBefore, description: "Mountain landscape before"),
        after: .init(path: UILibrary.exampleCompareAfter, description: "Mountain landscape after"))
    public var bannerOpen = true
    public var bannerLong = false
    public var badgePhase = 0
    public var deltaValue = 3.2
    public var deltaRevision = 0
    public var tasks = UIListState([
        .init("design", "Review the design"), .init("build", "Build the prototype"),
        .init("test", "Test with the team"),
    ])
    public var taskDraft = ""
    public var taskErrorAt: Double?
    public var taskScroll = 0.0
    public var sortable = UIListState([
        .init("research", "Research"), .init("design", "Design"), .init("build", "Build"),
        .init("review", "Review"),
    ])
    public var sortDragging: String?
    public var sortDragY: Double?
    public var sortLifted: String?
    public var sortLiftedAt: Double?
    public var sortAnnouncement = "Option-Up or Option-Down moves a focused row."
    public var breadcrumbDepth = 3
    public var page = 5
    public var wizard = UIWizardState([
        .init("Details", "Add the details for your project."),
        .init("Review", "Check everything before continuing."),
        .init("Done", "Your project is ready."),
    ])
    public var contextPreview = true
    public var contextSort = "name"
    public var contextCopies = 0
    public var contextResult = "Right-click the document, or use Shift+F10."
    public var notifications = true
    public var autosave = false
    public var selectedView = 0
    public var email = "alex@workspace.dev"
    public var validationShown = false
    public var saved = false
    public var saving = false
    public var deleted = false
    public var lastAction: String?
    public var recovered = false
    public var runProgress = 0.0
    public var running = false
    public var complete = false
    public var focusedValue: String?
    public var hoveredValue: String?
    public var objective = "Review the changes and explain the result."
    public var objectiveValidationShown = false
    public var feedbackIndex = 0
    public var emailUpdates = true
    public var weeklyDigest = false
    public var billingYearly = false
    public var chosenModel = 0
    public var pickerStatus: String?
    public var exampleName = "Planning notes"
    public var exampleRemoved = false
    public var dialogResult: String?
    public var tableSort = "name"
    public var tableDescending = false
    public var tableSelection: String?
    public var emptySearchCleared = false
    public var selectedTab = 0
    public var contentState: ContentScenario = .failure
    public var responseState: ResponseScenario = .thinking
    public var documentState: DocumentScenario = .formatted
    public var chartState: ChartScenario = .activity
    public var chartUpdated = false
    public var quantity = 3
    public var tooltip = UIHoverIntent()
    public var tooltipID: String?
    public var profilePreview = UIHoverIntent(openDelay: 0.3, closeDelay: 0.15)
    public var previewMessage = false
    public var formatting: Set<String> = []
    public var drawerOpen = false
    public var drawerSide: UISheetSide = .end
    public var drawerDrag = 0.0
    public var drawerDragging = false
    public var drawerNotifications = true
    public var drawerAutosave = false
    public var drawerSaved = false
    public var rating = 0
    public var ratingChosenAt: Double?
    public var like = UILikeState(count: 147)
    public var celebrationBegan: Double?
    public var celebrationSeed: UInt64 = 1
    public var celebrated = false
    public var volume = 62.0
    public var priceRange = UIRangeSliderValue(lower: 200, upper: 750, range: 0...1000, step: 10)
    public var draggedSlider: String?
    public var tags = UITagCollection(["Design", "Swift"], maximumCount: 6, maximumLength: 24)
    public var tagDraft = ""
    public var tagStatus: String?
    public var labels = UIMultiSelectState(UILibrary.labelOptions, selected: ["design"])
    public var code = UIOneTimeCode()
    public var codeSuccessBegan: Double?
    public var codeFailureBegan: Double?
    public var dueDate: UICivilDate?
    public var periodStart = UICivilDate(year: 2026, month: 11, day: 1)
    public var periodEnd = UICivilDate(year: 2026, month: 11, day: 7)
    public var startTime = UITimeOfDay(minutes: 570)
    public var codeVerified: Bool { code.complete && code.value == "123456" }
    public mutating func updateCode(_ next: UIOneTimeCode, completedAttempt: Bool, at time: Double)
    {
        if next != code || !next.complete {
            codeSuccessBegan = nil
            codeFailureBegan = nil
        }
        code = next
        guard completedAttempt, code.complete, time.isFinite else { return }
        if codeVerified {
            codeSuccessBegan = time
            codeFailureBegan = nil
        } else {
            codeFailureBegan = time
            codeSuccessBegan = nil
        }
    }
    public var password = ""
    public var passwordRevealed = false
    private static let initialColor = UIRGBColor(0x25, 0x63, 0xEB)
    public var color = initialColor
    public var colorDraft = "#2563EB"
    public var colorHue = initialColor.hue
    public var colorRevision = 0
    public var colorInvalid = false
    public var files = UIFileInputState()
    public var skeletonReady = false
    public var accordion = UIAccordionState(UILibrary.accordionItems, open: ["shared"])
    public var phone = UIPhoneInputState()
    public var currency = UICurrencyInputState()
    public var imageExampleFailed = false
    public var audioExampleFailed = false
    public var mediaExampleVideo = false
    public var hexStateIndex = 0
    public var hexExampleClosed = false
    public var hexBytes = Data("Sting native UI!".utf8)
    public var hexSelection = 0
    private static let hexStatuses: [UIEditorStatus] = [
        .clean, .modified, .saving, .saved,
        .failure("The file is unavailable. Check access, then retry."),
    ]
    public var hexStatus: UIEditorStatus {
        Self.hexStatuses[min(Self.hexStatuses.count - 1, max(0, hexStateIndex))]
    }
    public var editorStateIndex = 0
    public var editorExampleClosed = false
    private static let editorStatuses: [UIEditorStatus] = [
        .modified, .saving, .saved,
        .failure("The file changed outside the editor. Reopen it before saving."),
    ]
    public var editorStatus: UIEditorStatus {
        Self.editorStatuses[min(Self.editorStatuses.count - 1, max(0, editorStateIndex))]
    }
    public var emailIsValid: Bool {
        let pieces = email.split(separator: "@", omittingEmptySubsequences: false)
        return pieces.count == 2 && !pieces[0].isEmpty && pieces[1].contains(".")
            && !email.contains(where: \.isWhitespace)
    }
    public init() {}

    @discardableResult public mutating func activate(_ hit: HitRegion, at time: Double? = nil)
        -> Bool
    {
        if let action = GalleryControlAction(value: hit.value) {
            return activate(action, value: hit.value, at: time ?? 0)
        }
        if hit.action == .disclosureToggle,
            hit.keyboardID == UIAccordion.focusID("library.faq", hit.value)
        {
            guard accordion.toggle(hit.value) else { return false }
            focusedValue = hit.keyboardID
            return true
        }
        if hit.value == "accordion.multiple" {
            accordion.setMode(accordion.mode == .multiple ? .single(collapsible: true) : .multiple)
            focusedValue = hit.value
            return true
        }
        if hit.action == .colorSwatch, let color = UIRGBColor(hex: hit.value) {
            self.color = color
            colorDraft = color.hex
            colorHue = color.hue
            colorInvalid = false
            colorRevision += 1
            focusedValue = "swatch:" + color.hex
            return true
        }
        if hit.action == .removeTag {
            guard tags.remove(hit.value) else { return false }
            focusedValue = "taginput:input.tags"
            return true
        }
        if hit.action == .removeSelection {
            guard labels.selected.contains(hit.value), labels.toggle(hit.value) else {
                return false
            }
            focusedValue = "input.labels"
            return true
        }
        if hit.action == .adjustSlider, let key = hit.keyboardID, let value = Double(hit.value),
            value.isFinite
        {
            switch key {
            case "slider:input.volume": volume = UISliderValue(value).value
            case "slider:input.price.lower": priceRange = priceRange.changing(lower: value)
            case "slider:input.price.upper": priceRange = priceRange.changing(upper: value)
            case "slider:input.hue":
                colorHue = UISliderValue(value, range: 0...360).value
                color = UIRGBColor.hue(colorHue)
                colorDraft = color.hex
                colorInvalid = false
                colorRevision += 1
            default: return false
            }
            focusedValue = key
            return true
        }
        if hit.value == "input.quantity" {
            guard [.down, .up, .select].contains(hit.action) else { return false }
            quantity =
                hit.action == .select
                ? 3 : UIStepper.adjusted(quantity, by: hit.action == .up ? 1 : -1, in: 0...10)
            focusedValue = "stepper:input.quantity:\(hit.action.rawValue)"
            return true
        }
        if hit.action == .choose, hit.value.hasPrefix("input.rating."),
            let value = Int(hit.value.dropFirst("input.rating.".count)), (1...5).contains(value)
        {
            rating = value
            ratingChosenAt = time
            focusedValue = hit.value
            return true
        }
        if hit.action == .hexSelect, let byte = HexByteTarget.decode(hit.value),
            byte.owner == UILibrary.hexOwner, hexBytes.indices.contains(byte.offset)
        {
            hexSelection = byte.offset
            focusedValue = hit.value
            return true
        }
        switch hit.value {
        case "notifications": notifications.toggle()
        case "autosave": autosave.toggle()
        case "view.0", "view.1", "view.2":
            selectedView = Int(hit.value.dropFirst("view.".count)) ?? 0
        case "save": saved.toggle()
        case "secondary": lastAction = "Secondary action selected."
        case "ghost": lastAction = "Ghost action selected."
        case "delete":
            deleted.toggle()
            lastAction = deleted ? "Example deleted. Undo to restore it." : "Example restored."
        case "validate": validationShown = true
        case "retry": recovered.toggle()
        case "run":
            running = true
            complete = false
            runProgress = 0
        case "reset": self = Self()
        case "objective.validate": objectiveValidationShown = true
        case "feedback.next": feedbackIndex = (feedbackIndex + 1) % 4
        case "check.email": emailUpdates.toggle()
        case "check.digest": weeklyDigest.toggle()
        case "billing.monthly": billingYearly = false
        case "billing.yearly": billingYearly = true
        case "dialog.undo":
            exampleRemoved = false
            dialogResult = "Example restored."
        case "table.name", "table.role", "table.score":
            let column = String(hit.value.dropFirst("table.".count))
            tableDescending = tableSort == column ? !tableDescending : false
            tableSort = column
        case "table.r0", "table.r1", "table.r2", "table.r3", "table.r4":
            tableSelection = String(hit.value.dropFirst("table.".count))
            focusedValue = hit.value
        case "empty.clear": emptySearchCleared = true
        case "hex.flip":
            guard !hexExampleClosed, hexBytes.indices.contains(hexSelection) else { return false }
            hexBytes[hexSelection] ^= 255
            hexStateIndex = 1
            focusedValue = hit.value
        case "hex.next":
            Self.advanceExample(
                &hexStateIndex, closed: &hexExampleClosed, count: Self.hexStatuses.count)
        case "editor.example.save":
            editorStateIndex = 1
            focusedValue = hit.value
        case "editor.example.done":
            editorExampleClosed = true
            focusedValue = hit.value
        case "editor.next":
            Self.advanceExample(
                &editorStateIndex, closed: &editorExampleClosed, count: Self.editorStatuses.count)
        case "media.example.type":
            mediaExampleVideo.toggle()
            audioExampleFailed = false
        case "audio.example": audioExampleFailed.toggle()
        case "image.example": imageExampleFailed.toggle()
        case "content.next": Self.advanceScenario(&contentState)
        case "response.next": Self.advanceScenario(&responseState)
        case "document.next": Self.advanceScenario(&documentState)
        case "chart.next": Self.advanceScenario(&chartState)
        case "chart.update": chartUpdated.toggle()
        case "feedback.like":
            like.toggle(at: time)
            focusedValue = hit.value
        case "feedback.celebrate":
            celebrationSeed &+= 1
            celebrationBegan = time
            celebrated = true
            focusedValue = hit.value
        case "rating.clear":
            rating = 0
            ratingChosenAt = nil
            focusedValue = "input.rating.1"
        case "content.retry": contentState = .loading
        case "tab.0", "tab.1", "tab.2":
            selectedTab = Int(hit.value.dropFirst("tab.".count)) ?? 0
            focusedValue = hit.value
        default: return false
        }
        return true
    }
}
