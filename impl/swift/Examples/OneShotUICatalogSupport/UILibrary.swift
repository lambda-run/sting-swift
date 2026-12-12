import StingRender
@testable import OneShotUI
import Foundation
import StingProtocol

public enum UILibrary {
    public static let inset = 28.0
    public struct HeaderLayout: Sendable {
        public var branding: Rect
        public var theme: Rect
        public var reset: Rect
    }
    /// Reserve the native close target before allocating compact header actions.
    public static func headerLayout(width: Double) -> HeaderLayout {
        let right = max(inset, SurfaceChrome.closeTarget(width: width).x - 8)
        let available = max(0, right - inset)
        let compact = available < 298
        let themeWidth = width >= 760 ? 160.0 : 88.0
        let resetWidth = compact ? min(60, max(30, available * 0.28)) : 76.0
        let reset = Rect(right - resetWidth, 7, resetWidth, 30)
        let theme = Rect(reset.x - 8 - themeWidth, 7, themeWidth, 30)
        return HeaderLayout(
            branding: Rect(inset, 7, max(0, theme.x - inset - 8), 30), theme: theme,
            reset: reset)
    }
    public static func bannerText(long: Bool) -> String {
        long
            ? "Explore the new controls, try their motion, and share feedback."
            : "A fresh workspace is ready."
    }
    public static func compactBody(_ index: Int, width: Double, scroll: Double = 0) -> Rect {
        let box = card(index, width: width, scroll: scroll)
        return Rect(box.x + cardInset, box.y + cardBodyTop, box.width - cardInset * 2, 148)
    }
    public static func donutValues(updated: Bool) -> [Double] {
        updated ? [24, 46, 30] : [48, 32, 20]
    }
    public static func sparkValues(updated: Bool) -> [Double] {
        updated
            ? [14, 18, 16, 22, 25, 21, 29, 32, 30, 36, 40, 44]
            : [10, 14, 12, 18, 16, 21, 19, 25, 23, 28, 27, 34]
    }
    public static func heatValues(updated: Bool) -> [[Double]] {
        let shift = updated ? 19 : 0
        return (0..<5).map { row in
            (0..<8).map { column in Double((row * 7 + column * 11 + shift) % 37) }
        }
    }
    public static func dataBody(_ index: Int, width: Double, scroll: Double = 0) -> Rect {
        let box = card(index, width: width, scroll: scroll)
        return Rect(box.x + cardInset, box.y + cardBodyTop, box.width - cardInset * 2, 142)
    }
    public static func statTrend(_ metric: Int, updated: Bool) -> [Double] {
        if metric == 0 {
            return updated ? [10, 12, 11, 15, 17, 16, 19, 21] : [8, 9, 7, 10, 12, 11, 14, 16]
        }
        return updated
            ? [160, 150, 155, 140, 135, 124, 110, 94] : [160, 158, 150, 148, 139, 134, 128, 120]
    }
    public static let avatarPeople = [
        UIAvatarPerson("Alex Chen"), UIAvatarPerson("Sam Rivera"), UIAvatarPerson("Mina Park"),
        UIAvatarPerson("Jo Silva"), UIAvatarPerson("Taylor Reed"),
    ]
    public static func moreBody(_ index: Int, width: Double, scroll: Double = 0) -> Rect {
        let box = card(index, width: width, scroll: scroll)
        return Rect(
            box.x + cardInset, box.y + cardBodyTop, box.width - cardInset * 2,
            index == 64 ? 146 : 142)
    }
    public static func bubblePoints(updated: Bool) -> [UIPlotPoint] {
        let xs: [Double] = [8, 2, 5, 10, 1, 9, 3, 7, 4, 6, 11, 12]
        var result: [UIPlotPoint] = []
        for i in 0..<12 {
            let shift: Double = if !updated { 0 } else if i % 2 == 0 { 0.4 } else { -0.3 }
            let y = Double(10 + (i * 17) % 86) + (updated ? 8 : 0)
            result.append(
                UIPlotPoint(
                    "p\(i)", "Sample \(i+1)", x: xs[i] + shift, y: y,
                    radius: Double(6 + (i % 3) * 2), group: i % 2 == 0 ? "Core" : "Edge"))
        }
        return result
    }
    public static func rankedItems(updated: Bool) -> [UIBarListItem] {
        [
            .init("overview", "Overview", updated ? 95 : 90),
            .init("docs", "Docs", updated ? 76 : 72),
            .init("pricing", "Pricing", updated ? 60 : 55),
            .init("blog", "Blog", updated ? 38 : 30),
        ]
    }
    private static func makeContributions(updated: Bool) -> UICalendarHeatmap {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.firstWeekday = 2
        calendar.locale = Locale(identifier: "en_US")
        guard let end = calendar.date(from: DateComponents(year: 2026, month: 11, day: 10)) else {
            preconditionFailure("Invalid contribution calendar end date")
        }
        var values: [String: Int] = [:]
        for i in 0..<182 {
            guard let date = calendar.date(byAdding: .day, value: -i, to: end) else {
                preconditionFailure("Contribution calendar date overflow")
            }
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            guard let year = c.year, let month = c.month, let day = c.day else {
                preconditionFailure("Contribution calendar is missing date components")
            }
            let key = String(format: "%04d-%02d-%02d", year, month, day)
            values[key] = (i * 7 + (updated ? 11 : 0)) % 16
        }
        return UICalendarHeatmap(values: values, weeks: 26, end: end, calendar: calendar)
    }
    private static let baseContributions = makeContributions(updated: false)
    private static let nextContributions = makeContributions(updated: true)
    public static func contributionCalendar(updated: Bool) -> UICalendarHeatmap {
        updated ? nextContributions : baseContributions
    }
    public enum ComparisonChart: String, CaseIterable {
        case waterfall, radar, funnel, bullet
    }
    public static let comparisonKeys = ComparisonChart.allCases.map(\.rawValue)
    public static let radarAxes = ["Speed", "Quality", "Cost", "Support", "Docs", "Scale"]
    public static let chartPointCounts = [
        "more.waterfall": comparisonTargets(.waterfall, updated: false).count,
        "more.radar": radarAxes.count,
        "more.funnel": comparisonTargets(.funnel, updated: false).count,
        "more.bullet": comparisonTargets(.bullet, updated: false).count,
        "more.bars": rankedItems(updated: false).count,
        "more.calendar": baseContributions.days.count,
        "more.stacked": UIStackedAreaChart.exampleRows.count,
        "more.histogram": UIHistogramChart.example().count,
        "more.candles": UICandlestickChart.example.count,
    ]
    public static func comparisonBody(_ index: Int, width: Double, scroll: Double = 0) -> Rect {
        let box = card(index, width: width, scroll: scroll)
        return Rect(box.x + cardInset, box.y + cardBodyTop, box.width - cardInset * 2, 242)
    }
    static func chartBodyVisible(_ body: Rect, height: Double) -> Bool {
        body.y + body.height > contentTop - 8 && body.y < height
    }
    public static func comparisonTargets(_ chart: ComparisonChart, updated: Bool) -> [Double] {
        switch chart {
        case .waterfall: updated ? [42, 28, -8, -4, 20, 78] : [40, 25, -10, -6, 18, 67]
        case .radar:
            updated
                ? [92, 72, 64, 68, 90, 80, 58, 78, 50, 76, 64, 72]
                : [80, 65, 70, 50, 85, 60, 55, 80, 45, 75, 60, 70]
        case .funnel: updated ? [11000, 4800, 2600, 1250] : [10000, 4100, 1900, 820]
        case .bullet: updated ? [90, 48, 65, 92] : [72, 58, 41, 88]
        }
    }
    public static func waterfallItems(updated: Bool) -> [UIWaterfallItem] {
        let values = comparisonTargets(.waterfall, updated: updated)
        return ["Start", "New", "Churn", "Fees", "Upsell", "End"].enumerated().map {
            UIWaterfallItem($0.element, values[$0.offset], total: $0.offset == 0 || $0.offset == 5)
        }
    }
    public static func funnelSteps(updated: Bool) -> [UIFunnelStep] {
        let values = comparisonTargets(.funnel, updated: updated)
        return ["Visits", "Signups", "Activated", "Paid"].enumerated().map {
            UIFunnelStep($0.element, values[$0.offset])
        }
    }
    public static func bulletRows(updated: Bool) -> [UIBulletRow] {
        let values = comparisonTargets(.bullet, updated: updated), targets = [85.0, 50, 60, 80]
        return ["Revenue", "Margin", "NPS", "Retention"].enumerated().map {
            UIBulletRow($0.element, values[$0.offset], target: targets[$0.offset])
        }
    }
    public static func radarSeries(updated: Bool) -> [UIRadarSeries] {
        let v = comparisonTargets(.radar, updated: updated)
        return [
            .init("Ours", Array(v.prefix(6)), color: .accent),
            .init(
                "Competitor", Array(v.suffix(6)), color: .syntaxNumber, dashed: true, fill: false),
        ]
    }
    public static let fileTreeDocument = UIHierarchyDocument([
        .init(
            "project", "Sting",
            children: [
                .init(
                    "src", "Sources",
                    children: [
                        .init("app", "App.swift", detail: "3.2 KB"),
                        .init("theme", "Theme.swift", detail: "1.8 KB"),
                    ]), .init("readme", "README.md", detail: "2.1 KB"),
                .init("assets", "Assets", children: [.init("logo", "Icon.png", detail: "12 KB")]),
            ])
    ])
    public static let jsonTreeDocument: UIJSONDocument = {
        do {
            return try UIJSONDocument(
                #"{"name":"Sting","enabled":true,"description":"A native Metal interface with reusable controls and expressive motion.","owner":{"name":"Alex","role":"Designer"},"steps":[{"name":"Read","failed":false},{"name":"Build","failed":false}],"value":9007199254740993,"a.b":{"x y":null}}"#
            )
        } catch { preconditionFailure("Invalid JSON tree fixture: \(error)") }
    }()

    public static func hierarchyToolbar(_ json: Bool, width: Double, scroll: Double = 0) -> Rect {
        let box = card(json ? 66 : 65, width: width, scroll: scroll)
        return Rect(box.x + cardInset, box.y + cardBodyTop, box.width - cardInset * 2, 36)
    }
    public static func hierarchyViewport(_ json: Bool, width: Double, scroll: Double = 0) -> Rect {
        let box = card(json ? 66 : 65, width: width, scroll: scroll)
        return Rect(box.x + cardInset, box.y + 120, box.width - cardInset * 2, 242)
    }
    public static let cardHeight = 272.0
    public static let cardGap = 16.0
    public static let contentTop = 172.0
    public static let accordionItems = [
        UIAccordionItem(
            "shared", "Shared native controls",
            "Yes. These controls share the app’s native theme and accessibility."),
        UIAccordionItem(
            "keyboard", "Keyboard and motion",
            "Use Tab to focus, Enter or Space to toggle, and arrows to move."),
    ]
    public static let labelOptions = [
        UIMultiSelectOption("design", "Design"), .init("engineering", "Engineering"),
        .init("research", "Research"), .init("product", "Product"), .init("support", "Support"),
        .init("marketing", "Marketing"),
    ]
    public static let hexOwner = PaneControlTarget("library", "hex.example")
    private static func fixturePath(_ name: String, extension suffix: String, fallback: String)
        -> String
    {
        Bundle.main.url(forResource: name, withExtension: suffix)?.path
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(fallback).path
    }
    public static var exampleVideo: String {
        fixturePath("StingVideoDemo", extension: "mp4", fallback: "assets/qa/ui-video.mp4")
    }
    public static var exampleAudio: String {
        fixturePath(
            "StingAudioDemo", extension: "wav", fallback: "assets/qa/oneshot-night-drive-v013.wav")
    }
    public static var exampleImage: String {
        fixturePath("StingAppIcon", extension: "png", fallback: "assets/brand/StingAppIcon.png")
    }
    public static let demoTabs = [
        UITab("tab.0", "Overview", closable: false), UITab("tab.1", "Activity", closable: false),
        UITab("tab.2", "Settings", closable: false),
    ]
    public static let sourceExample =
        "// Read every character\nlet greeting = \"Hello, café 👩🏽‍💻 — a longer line stays readable.\"\n\tprint(greeting)"
    public static let largeDocumentExample =
        "### A longer document\nRead rich text while the workspace stays responsive.\n\n```swift\nlet reader = \"Ready\"\n```\n\n"
        + String(
            repeating: "A paragraph with **emphasis**, café 👩🏽‍💻 and readable wrapping.\n\n",
            count: 180)
    public static func tableRows(_ state: UILibraryState) -> [UITableRow] {
        let samples = [
            ("Alex Lee", "Design", 92), ("Bea Kim", "Engineering", 87),
            ("Chris Moe", "Product", 78), ("Dana Ng", "Research", 95), ("Eli Park", "Sales", 71),
        ]
        return samples.enumerated().sorted { a, b in
            let comparison: ComparisonResult
            if state.tableSort == "score" {
                if a.element.2 == b.element.2 {
                    comparison = .orderedSame
                } else if a.element.2 < b.element.2 {
                    comparison = .orderedAscending
                } else {
                    comparison = .orderedDescending
                }
            } else {
                comparison = (state.tableSort == "role" ? a.element.1 : a.element.0)
                    .localizedStandardCompare(state.tableSort == "role" ? b.element.1 : b.element.0)
            }
            guard comparison != .orderedSame else { return a.offset < b.offset }
            return state.tableDescending
                ? comparison == .orderedDescending : comparison == .orderedAscending
        }.map { UITableRow("r\($0.offset)", [$0.element.0, $0.element.1, String($0.element.2)]) }
    }
    public static func modelChoices(selected: Int) -> [UIChoice] {
        (0..<12).map {
            UIChoice(
                title: String(format: "Model %02d", $0 + 1),
                detail: ["Fast", "Balanced", "Detailed"][$0 % 3], selected: $0 == selected)
        }
    }
    public static func columns(width: Double) -> Int { contentWidth(width) >= 760 ? 2 : 1 }
    public static var exampleCompareBefore: String { compareFixturePath("before") }
    public static var exampleCompareAfter: String { compareFixturePath("after") }
    private static func compareFixturePath(_ variant: String) -> String {
        let name = "before-after-v013-seed21-" + variant
        return fixturePath(name, extension: "png", fallback: "assets/qa/" + name + ".png")
    }
    static let citationsSpecimenHeight = UILibraryCitationState.height(width: 224) + 116
    static let thinkingSpecimenHeight =
        UIThinkingSteps(steps: thinkingSteps, autoPlay: true).expandedHeight(width: 224) + 140
    /// Async fixture geometry includes its own header offset: inset only x.
    public static func asyncComboBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(118, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y, max(0, frame.width - 40), frame.height)
    }
    public static func asyncMultipleBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(119, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y, max(0, frame.width - 40), frame.height)
    }
    public static func emailRect(width: Double, scroll: Double = 0) -> Rect {
        let card = card(1, width: width, scroll: scroll)
        return UITextFieldLayout(
            in: Rect(card.x + cardInset, card.y + cardBodyTop, card.width - cardInset * 2, 100),
            trailingWidth: 20
        ).field
    }
    public static func objectiveRect(width: Double, scroll: Double = 0) -> Rect {
        let card = card(6, width: width, scroll: scroll)
        return Rect(card.x + cardInset, card.y + cardBodyTop, card.width - cardInset * 2, 138)
    }

    /// Compatibility adapter for callers that render a disposable state snapshot.
    /// Stateful hosts should use `prepare(state:...)` followed by `draw(_:)`.
    /// Reports command spans emitted by each visible specimen, excluding gallery card chrome.
    /// The ranges index the returned display list and support headless render diagnostics.
    public static func draw(
        state: UILibraryState, width: Double, height: Double,
        scroll: Double = 0, nativeField: Bool = false, nativeRowSearch: Bool = false,
        nativeCollaborationInputs: Set<String> = [], nativeOverlayInputs: Set<String> = [],
        nativePageInputs: Set<String> = [], nativeLayoutInputs: Set<String> = [],
        nativeDataInputs: Set<String> = [], nativeCompositeInputs: Set<String> = [],
        nativeFormWorkflowInputs: Set<String> = [], nativeContainerInputs: Set<String> = [],
        overlayOwnerAvailable: Bool = true, pageOwnerAvailable: Bool = true,
        mapRunOwnerAvailable: Bool = true, layoutOwnerAvailable: Bool = true,
        mediaOwnerAvailable: Bool = true, dataOwnerAvailable: Bool = true,
        compositeOwnerAvailable: Bool = true, formWorkflowOwnerAvailable: Bool = true,
        ghostHorizontalScroll: Double = 0,
        presentation: UILibraryPresentation = .init(),
        preparedDocuments: [String: MarkdownRenderer.Prepared] = [:],
        defersDocumentPreparation: Bool = false,
        specimenCommands: ((Int, Range<Int>) -> Void)? = nil
    ) -> DisplayList {
        var preparedState = state
        var options = GalleryRenderOptions()
        options.nativeField = nativeField
        options.nativeRowSearch = nativeRowSearch
        options.nativeInputs = [
            .collaboration: nativeCollaborationInputs, .overlays: nativeOverlayInputs,
            .pages: nativePageInputs, .layout: nativeLayoutInputs, .data: nativeDataInputs,
            .composite: nativeCompositeInputs, .forms: nativeFormWorkflowInputs,
            .containers: nativeContainerInputs,
        ]
        options.ownerAvailability = [
            .overlays: overlayOwnerAvailable, .pages: pageOwnerAvailable,
            .maps: mapRunOwnerAvailable, .layout: layoutOwnerAvailable,
            .media: mediaOwnerAvailable, .data: dataOwnerAvailable,
            .showcase: compositeOwnerAvailable, .containers: compositeOwnerAvailable,
            .forms: formWorkflowOwnerAvailable, .composite: compositeOwnerAvailable,
        ]
        options.ghostHorizontalScroll = ghostHorizontalScroll
        options.preparedDocuments = preparedDocuments
        options.defersDocumentPreparation = defersDocumentPreparation
        let frame = prepare(
            state: &preparedState, width: width, height: height, scroll: scroll,
            options: options, presentation: presentation)
        return draw(frame, specimenCommands: specimenCommands)
    }

    /// Explicitly commits layout and presentation preparation to the caller's state.
    public static func prepare(
        state: inout UILibraryState, width: Double, height: Double, scroll: Double = 0,
        options: GalleryRenderOptions = .init(), presentation: UILibraryPresentation = .init()
    ) -> PreparedFrame {
        let tagsWidth = max(0, contentWidth(width) - inset * 2 - cardInset * 2)
        if state.tagsOverTime.height(at: presentation.hintTime) <= 0 {
            state.tagsOverTime.prepare(
                width: tagsWidth, at: presentation.hintTime, visible: false, reducedMotion: true,
                coarse: false)
        }
        state.suggestedEdit.prepare(width: tagsWidth)
        state.upgradePrompt.prepare(
            width: columnBodyWidth(width: width), coarse: false)
        state.offlineIndicator.indicator.prepare(width: columnBodyWidth(width: width))
        let navigationWidth = columnBodyWidth(width: width)
        if state.advancedTabs.geometry(in: Rect(0, 0, navigationWidth, 0)) == nil {
            state.advancedTabs.prepare(
                width: navigationWidth, viewportWidth: width,
                at: max(presentation.hintTime, state.advancedTabs.lastTime), visible: false,
                reducedMotion: true)
        }
        state.toolbar.prepare(width: navigationWidth)
        state.linksAsButtons.prepare(width: navigationWidth)
        let formWidth = componentFullBodyWidth(width: width),
            readableViewport = Rect(0, contentTop - 8, width, max(0, height - contentTop + 8))
        if state.asyncOptions.comboGeometry(in: Rect(0, 0, formWidth, 0)) == nil {
            state.asyncOptions.prepare(
                width: formWidth, viewportWidth: width, viewportHeight: readableViewport.height,
                at: max(presentation.hintTime, state.asyncOptions.lastTime), comboVisible: false,
                multipleVisible: false, reducedMotion: true)
        }
        state.emojiPicker.prepare(width: navigationWidth, viewportHeight: readableViewport.height)
        let frameContext = GalleryFrameContext(
            measurement: .init(
                fullWidth: formWidth, columnWidth: navigationWidth,
                viewport: readableViewport, at: presentation.hintTime,
                reducedMotion: presentation.reduceMotion),
            canvas: Rect(0, 0, width, height), scroll: scroll,
            availability: options.ownerAvailability)
        for owner in preparationOwners where !options.preparedOwners.contains(owner.id) {
            owner.measure(&state, frame: frameContext)
        }
        state.codeTabs.measure(width: formWidth, viewportWidth: width, at: presentation.hintTime)
        var dataAppearance = Appearance()
        if let theme = ColorTheme.allCases.first(where: { $0.title == state.themeLabel }) {
            dataAppearance.selectTheme(theme)
        }
        state.dataPorts.binary.setPalette(
            UIBinaryPalette(resolveInk: { dataAppearance.resolve($0, reduceTransparency: false) }),
            at: presentation.hintTime)
        state.compositePorts.canvas.setPreviewTheme(
            UIAICanvasPreview.Theme(
                dark: !dataAppearance.theme.isLight,
                resolveInk: { dataAppearance.resolve($0, reduceTransparency: false) }),
            at: presentation.hintTime)
        let geometry = sampledGeometry(state: state, width: width, at: presentation.hintTime)
        return $frameGeometry.withValue(geometry) {
            state.cookieConsent.consent.prepare(
                in: cookieConsentBody(width: width, scroll: scroll), coarse: false)
            let foregroundAvailable =
                (options.ownerAvailability[.composite] ?? true) && !state.drawerOpen
                && !state.overlayPorts.hasPresentedModal && !state.mediaPorts.isModal
            state.codeTabs.prepare(
                in: codeTabsBody(width: width, scroll: scroll), viewport: readableViewport,
                at: presentation.hintTime,
                available: foregroundAvailable,
                reducedMotion: presentation.reduceMotion)
            let body = emojiPickerBody(width: width, scroll: scroll)
            if let layout = state.emojiPicker.layout(in: body) {
                _ = state.emojiPicker.preparePopup(anchor: layout.field, viewport: readableViewport)
            }
            for owner in preparationOwners where !options.preparedOwners.contains(owner.id) {
                owner.prepare(&state, frame: frameContext)
            }
            let timelineBody = timelineViewsBody(width: width, scroll: scroll)
            state.timelineViews.prepare(
                in: timelineBody, at: presentation.hintTime,
                visible: (options.ownerAvailability[.composite] ?? true) && !state.drawerOpen
                    && !state.overlayPorts.hasPresentedModal && !state.mediaPorts.isModal
                    && timelineBody.y + timelineBody.height > contentTop - 8
                    && timelineBody.y < height,
                reducedMotion: presentation.reduceMotion)
            return PreparedFrame(
                context: .init(
                    geometry: geometry, state: state, width: width, height: height, scroll: scroll,
                    options: options, presentation: presentation))
        }
    }

    /// Rendering a prepared frame neither measures nor advances semantic state.
    public static func draw(
        _ frame: PreparedFrame, specimenCommands: ((Int, Range<Int>) -> Void)? = nil
    ) -> DisplayList {
        $frameGeometry.withValue(frame.geometry) {
            drawGallery(frame.context, specimenCommands: specimenCommands)
        }
    }

    private static func drawGallery(
        _ context: GalleryRenderContext, specimenCommands: ((Int, Range<Int>) -> Void)?
    ) -> DisplayList {
        let state = context.state, presentation = context.presentation
        let width = context.width, height = context.height, scroll = context.scroll
        // Resolve the top interactive layer once, before any hit regions are exported.
        enum HitLayer { case base, shortcuts, drawer, overlay, media }
        let activeLayer: HitLayer =
            state.mediaPorts.isModal
            ? .media
            : state.overlayPorts.hasPresentedModal
                ? .overlay
                : state.drawerOpen
                    ? .drawer
                    : state.containerPorts.isModal ? .shortcuts : .base
        var exportedHits: [HitRegion] = []
        var list = DisplayList(width: width, height: height)
        func finishLayer(_ layer: HitLayer) {
            if activeLayer == .base || activeLayer == layer {
                exportedHits.append(contentsOf: list.hits)
            }
            list.hits.removeAll(keepingCapacity: true)
        }
        list.fill(Rect(0, 0, width, height), .background)
        heading("UI library", x: inset, y: 60, width: width - inset * 2, size: 26, into: &list)
        list.text(
            "Native controls, interactive examples, and real app states.", inset, 102,
            width - inset * 2, size: 13, ink: .muted)
        list.text(
            "COMPONENTS", sidebarWidth(width) + inset, 142, contentWidth(width) - inset * 2,
            size: 10, ink: .muted)
        if sidebarWidth(width) > 0 {
            let selected = navigationSelection(
                state, geometry: context.geometry, height: height, scroll: scroll)?
                .itemID
            list.text("SECTIONS", 24, 142, sidebarWidth(width) - 36, size: 10, ink: .muted)
            UIScrollNavigation.draw(
                navigationGroups, id: "library.nav", in: sidebarRect(width: width, height: height),
                selected: selected, scroll: state.navigationScroll,
                progress: presentation.navigationProgress,
                selectionY: presentation.navigationSelectionY, focused: state.focusedValue,
                into: &list)
        }
        let viewport = Rect(0, contentTop - 8, width, max(0, height - contentTop + 8))
        list.commands.append(.clip(viewport))
        drawGalleryComponents(context, into: &list, specimenCommands: specimenCommands)
        let linksCard = card(117, width: width, scroll: scroll)
        if !state.drawerOpen, linksCard.y + linksCard.height >= viewport.y, linksCard.y < height {
            state.linksAsButtons.drawMenu(
                id: "navigation.links", in: linksAsButtonsBody(width: width, scroll: scroll),
                viewport: viewport, into: &list)
        }
        list.commands.append(.unclip)
        // Drawing clips do not constrain input. Export only fully visible targets.
        list.hits = list.hits.filter { hit in
            hit.rect.y >= viewport.y && hit.rect.y + hit.rect.height <= height && hit.rect.x >= 0
                && hit.rect.x + hit.rect.width <= width
        }
        list.fill(Rect(0, 0, width, 44), .panel)
        let header = headerLayout(width: width)
        if header.branding.width >= 96 {
            list.text(
                "OneShot UI  /  Native playground", header.branding.x, 14, header.branding.width,
                size: 11, ink: .muted)
        }
        list.commands.append(.line(0, 44, width, 44, 0.75, .line))
        UIControls.select(
            width >= 760 ? "Theme · " + state.themeLabel : "Theme", in: header.theme,
            state: interaction("library.theme", state: state), value: "library.theme", into: &list)
        if let index = list.hits.indices.last, list.hits[index].value == "library.theme" {
            list.hits[index].accessibility.label = "Theme, " + state.themeLabel
            list.hits[index].accessibility.expanded = state.themeMenuOpen
        }
        UIControls.button(
            "Browse ⌘K", in: browseRect(width: width), variant: .secondary,
            state: interaction("library.catalog", state: state), action: .choose,
            value: "library.catalog", accessibilityLabel: "Browse all components", into: &list)
        UIControls.button(
            "Reset", in: header.reset, state: interaction("reset", state: state),
            pressProgress: presentation.presses["reset"],
            hoverProgress: presentation.hovers["reset"], action: .reset, value: "reset", into: &list
        )
        let celebration = card(42, width: width, scroll: scroll)
        if celebration.y + celebration.height > viewport.y, celebration.y < height {
            UIConfetti.draw(
                x: celebration.x + 83, y: celebration.y + 120, began: state.celebrationBegan,
                at: presentation.time, seed: state.celebrationSeed, viewport: viewport,
                reduceMotion: presentation.reduceMotion, into: &list)
        }
        if !state.drawerOpen {
            let hintViewport = Rect(0, 44, width, max(0, height - 44))
            for index in state.citations.items.indices {
                let id = "citation.\(index)"
                if let anchor = list.hits.first(where: { $0.value == id })?.rect {
                    state.citations.items[index].drawPreview(
                        id: id, anchor: anchor, viewport: hintViewport,
                        at: presentation.hintTime, reducedMotion: presentation.reduceMotion,
                        into: &list)
                }
            }
            if let id = state.tooltipID,
                let anchor = list.hits.first(where: { $0.value == id })?.rect
            {
                let text = tooltipText(id, fields: state.confidenceFields)
                let tipWidth: Double =
                    if id.hasPrefix("confidence.") { 196 } else if id == "hint.bold" { 96 } else {
                        100
                    }
                UITooltip.draw(
                    text,
                    layout: UIFloatingLayout(
                        anchor: anchor, width: tipWidth, height: 30, viewport: hintViewport),
                    opacity: state.tooltip.opacity(
                        at: presentation.hintTime, reduceMotion: presentation.reduceMotion),
                    into: &list)
            }
            if let anchor = list.hits.first(where: { $0.value == "profile.trigger" })?.rect {
                UIHoverCard.draw(
                    profile, id: "profile",
                    layout: UIFloatingLayout(
                        anchor: anchor, width: 280, height: 176, viewport: hintViewport,
                        alignStart: true),
                    opacity: state.profilePreview.opacity(
                        at: presentation.hintTime, reduceMotion: presentation.reduceMotion),
                    interactive: state.profilePreview.isOpen, focused: state.focusedValue,
                    into: &list)
            }
        }
        if let origin = state.upgradePrompt.burstOrigin {
            let body = upgradePromptBody(width: width, scroll: scroll)
            UIConfetti.draw(
                x: origin.x + (state.upgradePrompt.burstOriginIsLocal ? body.x : 0),
                y: origin.y + (state.upgradePrompt.burstOriginIsLocal ? body.y : 0),
                began: state.upgradePrompt.confettiBegan, at: state.upgradePrompt.lastTime,
                seed: state.upgradePrompt.confettiSeed, viewport: Rect(0, 0, width, height),
                reduceMotion: presentation.reduceMotion || !state.upgradePrompt.visible, into: &list
            )
        }
        state.pagePorts.drawConfetti(into: &list)
        if !state.drawerOpen {
            // Popup surfaces escape every specimen/hint clip and paint above
            // later cards, while the following blocking overlays remain on top.
            func visible(_ index: Int) -> Bool {
                let frame = card(index, width: width, scroll: scroll)
                return frame.y + frame.height > viewport.y && frame.y < height
            }
            list.commands.append(.clip(viewport))
            if visible(118) || visible(119) {
                state.asyncOptions.drawPopup(
                    combo: asyncComboBody(width: width, scroll: scroll),
                    multiple: asyncMultipleBody(width: width, scroll: scroll), viewport: viewport,
                    focused: state.focusedValue, into: &list)
            }
            if visible(120) {
                emojiPickerOverlay(
                    in: emojiPickerBody(width: width, scroll: scroll), model: state.emojiPicker,
                    viewport: viewport, nativeSearch: context.options.nativeField,
                    hovered: state.hoveredValue,
                    into: &list)
            }
            drawOwnerOverlays(.content, context: context, into: &list)
            list.commands.append(.unclip)
        }
        finishLayer(.base)
        drawOwnerOverlays(.shortcuts, context: context, into: &list)
        finishLayer(.shortcuts)
        let drawerProgress = presentation.drawerProgress ?? (state.drawerOpen ? 1 : 0)
        if state.drawerOpen || drawerProgress > 0.001 {
            let layout = UISheetLayout(
                in: Rect(0, 0, width, height), side: state.drawerSide, progress: drawerProgress,
                drag: presentation.drawerDrag)
            UISheet.draw(
                "Preferences", description: "Make this workspace feel like yours.", id: "drawer",
                layout: layout, viewport: Rect(0, 0, width, height), progress: drawerProgress,
                interactive: state.drawerOpen, focused: state.focusedValue, into: &list
            ) { sheet, list in
                UIControls.checkbox(
                    "Notifications", checked: state.drawerNotifications,
                    in: Rect(sheet.body.x, sheet.body.y, sheet.body.width, 32),
                    state: state.focusedValue == "drawer.notifications" ? .focused : .normal,
                    value: "drawer.notifications", into: &list)
                UIControls.checkbox(
                    "Auto-save", checked: state.drawerAutosave,
                    in: Rect(sheet.body.x, sheet.body.y + 40, sheet.body.width, 32),
                    state: state.focusedValue == "drawer.autosave" ? .focused : .normal,
                    value: "drawer.autosave", into: &list)
                UIControls.button(
                    "Apply preferences", in: sheet.footer, variant: .primary,
                    state: state.focusedValue == "drawer.apply" ? .focused : .normal,
                    action: .choose, value: "drawer.apply", into: &list)
            }
        }
        finishLayer(.drawer)
        drawOwnerOverlays(.modal, context: context, into: &list)
        finishLayer(.overlay)
        drawOwnerOverlays(.media, context: context, into: &list)
        finishLayer(.media)
        list.hits = exportedHits
        return list
    }

    public static let breadcrumbItems = [
        UIBreadcrumb("0", "Workspace"), .init("1", "Projects"), .init("2", "Planning notes"),
    ]
    public static func contextItems(_ state: UILibraryState) -> [UIMenuItem] {
        [
            .init("heading", "Document", kind: .label),
            .init("open", "Open details", shortcut: "↵"),
            .init("duplicate", "Duplicate", shortcut: "⌘D"), .init("rule", "", kind: .separator),
            .init("preview", "Show preview", kind: .checkbox(state.contextPreview)),
            .init(
                "sort", "Sort by",
                children: [
                    .init(
                        "name", "Name",
                        kind: .radio(group: "sort", selected: state.contextSort == "name")),
                    .init(
                        "recent", "Recently edited",
                        kind: .radio(group: "sort", selected: state.contextSort == "recent")),
                ]),
            .init("archive", "Move to archive", enabled: false),
            .init("reset", "Reset example", danger: true),
        ]
    }
    public static let profile = UIHoverProfile(
        name: "Alex Lee", initials: "AL", subtitle: "Design lead · Zürich",
        bio: "Working on the onboarding redesign.",
        statistics: "128 commits   24 reviews   6 projects")
    public static func tooltipText(_ id: String, fields: [UIConfidenceField] = []) -> String {
        if id.hasPrefix("confidence.field."),
            let index = Int(id.dropFirst("confidence.field.".count)), fields.indices.contains(index)
        {
            return fields[index].confidenceLabel
        }
        return switch id {
        case "hint.bold": "Bold ⌘B"
        case "hint.italic": "Italic"
        default: "Insert link"
        }
    }

    public static func sliderLayout(_ index: Int, width: Double, scroll: Double = 0)
        -> UISliderLayout
    {
        let r = card(index, width: width, scroll: scroll)
        return UISliderLayout(in: Rect(r.x + cardInset, r.y + 108, r.width - cardInset * 2, 44))
    }

    public static func tagLayout(_ state: UILibraryState, width: Double, scroll: Double = 0)
        -> UITagFieldLayout
    {
        let r = card(28, width: width, scroll: scroll)
        return UITagFieldLayout(
            state.tags.values,
            in: Rect(r.x + cardInset, r.y + cardBodyTop, r.width - cardInset * 2, 144))
    }

    public static func codeRect(width: Double, scroll: Double = 0) -> Rect {
        let r = card(30, width: width, scroll: scroll)
        return Rect(r.x + cardInset, r.y + 90, r.width - cardInset * 2, 48)
    }

    private static func heading(
        _ text: String, x: Double, y: Double, width: Double, size: Double = 14,
        into list: inout DisplayList
    ) {
        list.commands.append(
            .styledText(
                Rect(x, y, width, size * 1.6),
                [StyledTextRun(text, .text, style: TextStyle(bold: true))], size, false))
    }
    static func title(
        _ title: String, _ detail: String, in rect: Rect, into list: inout DisplayList
    ) {
        heading(
            title, x: rect.x + cardInset, y: rect.y + 18, width: rect.width - cardInset * 2,
            into: &list)
        list.text(
            detail, rect.x + cardInset, rect.y + 44, rect.width - cardInset * 2, size: 11,
            ink: .muted)
    }
    private static func interaction(_ value: String, state: UILibraryState) -> UIControls.State {
        if state.focusedValue == value { return .focused }
        return state.hoveredValue == value ? .hovered : .normal
    }
    static func buttons(
        _ state: UILibraryState, presentation p: UILibraryPresentation, in r: Rect,
        into list: inout DisplayList
    ) {
        title("Buttons", "A clear hierarchy. One primary action.", in: r, into: &list)
        let w = (r.width - 48) / 2
        let saveLabel: String
        let saveIcon: IconName?
        let saveMessage: String
        if state.saving {
            saveLabel = "Saving…"
            saveIcon = .spinner
            saveMessage = "Saving your changes…"
        } else if state.saved {
            saveLabel = "Saved"
            saveIcon = .check
            saveMessage = "Changes saved."
        } else {
            saveLabel = "Save changes"
            saveIcon = nil
            saveMessage = "Save to try the confirmation state."
        }
        UIControls.button(
            saveLabel,
            in: Rect(r.x + cardInset, r.y + 82, w, 36), variant: .primary,
            state: interaction("save", state: state),
            icon: saveIcon,
            pressProgress: p.presses["save"], hoverProgress: p.hovers["save"],
            iconProgress: state.saving ? 1 : p.success,
            iconRotation: state.saving ? p.time * Double.pi * 3 : 0, loading: state.saving,
            action: .run, value: "save", into: &list)
        UIControls.button(
            "Secondary", in: Rect(r.x + 28 + w, r.y + 82, w, 36),
            state: interaction("secondary", state: state),
            pressProgress: p.presses["secondary"], hoverProgress: p.hovers["secondary"],
            action: .run, value: "secondary", into: &list)
        UIControls.button(
            "Ghost", in: Rect(r.x + cardInset, r.y + 130, w, 36), variant: .ghost,
            state: interaction("ghost", state: state),
            pressProgress: p.presses["ghost"], hoverProgress: p.hovers["ghost"], action: .run,
            value: "ghost", into: &list)
        UIControls.button(
            state.deleted ? "Undo delete" : "Delete", in: Rect(r.x + 28 + w, r.y + 130, w, 36),
            variant: .destructive, state: interaction("delete", state: state),
            pressProgress: p.presses["delete"], hoverProgress: p.hovers["delete"], action: .run,
            value: "delete", into: &list)
        UIControls.button(
            "Unavailable", in: Rect(r.x + cardInset, r.y + 194, w, 36), state: .disabled,
            into: &list)
        list.text(
            state.lastAction ?? saveMessage,
            r.x + cardInset, r.y + 242, r.width - cardInset * 2, size: 10, ink: .muted)
    }

    static func textArea(
        _ state: UILibraryState, presentation p: UILibraryPresentation, in r: Rect,
        nativeField: Bool, into list: inout DisplayList
    ) {
        title(
            "Textarea", "Native selection, scrolling, undo and keyboard input.", in: r, into: &list)
        let invalid =
            state.objectiveValidationShown
            && (state.objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || state.objective.utf8.count > 512)
        let area = UIControls.textArea(
            "Objective", text: state.objective, placeholder: "Describe an outcome…",
            help: invalid ? "Enter 1–512 bytes." : "⌘ Return validates.", limit: 512,
            in: Rect(r.x + cardInset, r.y + cardBodyTop, r.width - cardInset * 2, 138),
            state: interaction("objective", state: state), invalid: invalid,
            nativeEditor: nativeField, into: &list)
        list.hits.append(
            HitRegion(area.field, .select, "objective", accessibility: .init(label: "Objective")))
        UIControls.button(
            "Validate objective",
            in: Rect(r.x + cardInset, r.y + 222, min(156, r.width - cardInset * 2), 32),
            state: interaction("objective.validate", state: state),
            pressProgress: p.presses["objective.validate"],
            hoverProgress: p.hovers["objective.validate"], action: .run,
            value: "objective.validate", into: &list)
    }
    static func inlineFeedback(
        _ state: UILibraryState, presentation p: UILibraryPresentation, in r: Rect,
        into list: inout DisplayList
    ) {
        title(
            "Inline alert", "Working, success and recovery in the real forms.", in: r, into: &list)
        let states: [(String, UIControls.Tone, Bool)] = [
            ("Starting your task…", .information, true),
            ("Task started. Your draft is ready for a follow-up.", .success, false),
            ("Couldn’t start. Your draft is preserved; try again.", .danger, false),
            ("Add an objective before starting.", .warning, false),
        ]
        let item = states[state.feedbackIndex % states.count]
        UIControls.inlineFeedback(
            item.0, tone: item.1, loading: item.2, at: p.time,
            in: Rect(r.x + cardInset, r.y + 86, r.width - cardInset * 2, 56), into: &list)
        list.text(
            "Shared with the composer and task-start window.", r.x + cardInset, r.y + 162,
            r.width - cardInset * 2,
            size: 11, ink: .muted)
        UIControls.button(
            "Next state", in: Rect(r.x + cardInset, r.y + 212, 116, 36),
            state: interaction("feedback.next", state: state),
            pressProgress: p.presses["feedback.next"], hoverProgress: p.hovers["feedback.next"],
            action: .run, value: "feedback.next", into: &list)
    }

    /// The gallery exercises the production transcript, including selection.
    public static func responseExample(_ index: Int) -> (
        root: ResourceNode, snapshot: WorkspaceSnapshot
    ) {
        let scenarios = UILibraryState.ResponseScenario.allCases
        return responseExample(scenarios[min(scenarios.count - 1, max(0, index))])
    }
    public static func responseExample(_ state: UILibraryState.ResponseScenario) -> (
        root: ResourceNode, snapshot: WorkspaceSnapshot
    ) {
        let root = ResourceNode(
            id: "response.example", title: "Conversation", content: .conversation)
        let stage: (NodeStatus, String, String)
        switch state {
        case .thinking: stage = (.running, "", "")
        case .writing: stage = (.running, "Here is the first part of the response…", "")
        case .failed:
            stage = (
                .failed, "The first part of the response is retained.",
                "The connection ended before the response finished."
            )
        case .stopped: stage = (.cancelled, "The first part of the response is retained.", "")
        case .empty: stage = (.complete, "", "")
        case .complete: stage = (.complete, "The response is ready to review.", "")
        case .waiting: stage = (.idle, "", "")
        }
        var reply = ResourceNode(
            id: "response.reply", parentID: root.id, title: "Assistant",
            content: .message(role: .assistant, body: stage.1), status: stage.0)
        reply.output = stage.2
        return (root, WorkspaceSnapshot(nodes: [root, reply]))
    }

    public static func chartExample(_ index: Int, updated: Bool = false) -> Plot {
        chartExample(UILibraryState.ChartScenario(rawValue: index) ?? .activity, updated: updated)
    }
    public static func chartExample(_ state: UILibraryState.ChartScenario, updated: Bool = false)
        -> Plot
    {
        if updated {
            var chart = chartExample(state)
            for index in chart.series.indices {
                for point in chart.series[index].points.indices {
                    let old = chart.series[index].points[point].y
                    chart.series[index].points[point].y =
                        state == .measurement ? -old : old * 0.7 + Double((point + index) % 3) * 5
                }
            }
            return chart
        }
        func points(_ values: [Double]) -> [Plot.Point] {
            values.enumerated().map { .init(Double($0.offset + 1), $0.element) }
        }
        switch state {
        case .weeklyChange:
            return Plot(
                title: "Weekly change", xLabel: "Day", yLabel: "Change",
                series: [
                    .init("Current", style: .bar, points: points([12, -8, 18, 5])),
                    .init("Previous", style: .bar, points: points([8, -4, 12, -3])),
                ])
        case .measurement:
            return Plot(
                title: "First measurement", xLabel: "Time", yLabel: "Value",
                series: [.init("Observation", style: .line, points: [.init(3, 7)])])
        case .empty: return Plot(title: "Weekly activity", series: [])
        case .activity:
            return Plot(
                title: "Weekly activity", xLabel: "Day", yLabel: "Completed",
                series: [
                    .init("Current", points: points([8, 12, 10, 18, 16, 22, 24])),
                    .init("Previous", points: points([5, 9, 8, 12, 14, 13, 17])),
                ])
        }
    }

    static func imagePreview(
        _ state: UILibraryState, in r: Rect, into list: inout DisplayList
    ) {
        title(
            "Image preview", "Background decoding, a quiet reveal, and explicit retry.", in: r,
            into: &list)
        list.commands.append(
            .imagePreview(
                Rect(r.x + cardInset, r.y + 66, r.width - cardInset * 2, 162),
                exampleImage + (state.imageExampleFailed ? ".unavailable" : ""), true))
        UIControls.button(
            state.imageExampleFailed ? "Restore image" : "Simulate error",
            in: Rect(r.x + cardInset, r.y + r.height - 40, 136, 32), variant: .ghost,
            action: .apply, value: "image.example", into: &list)
    }

    static func renderValidation(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Text fields", "Labels stay visible. Errors explain the next step.", in: rect,
            into: &list)
        let invalid = context.state.validationShown && !context.state.emailIsValid
        let help: String
        if !context.state.validationShown {
            help = "Use your workspace email address."
        } else if invalid {
            help = "Enter an address like alex@workspace.dev."
        } else {
            help = "Email address looks good."
        }
        let layout = UIControls.labeledField(
            "Email address", text: context.state.email, help: help,
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 100),
            state: interaction("email", state: context.state), invalid: invalid,
            nativeEditor: context.options.nativeField,
            trailingIcon: context.state.validationShown && context.state.emailIsValid
                ? .check : nil,
            reserveTrailing: 20, into: &list)
        list.hits.append(
            HitRegion(layout.field, .select, "email", accessibility: .init(label: "Email address")))
        UIControls.button(
            "Validate email",
            in: Rect(rect.x + cardInset, rect.y + 194, min(142, rect.width - cardInset * 2), 36),
            state: interaction("validate", state: context.state),
            pressProgress: context.presentation.presses["validate"],
            hoverProgress: context.presentation.hovers["validate"], action: .run, value: "validate",
            into: &list)
    }

    static func renderSelection(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Selection", "Generous targets. Predictable feedback.", in: rect, into: &list)
        UIControls.toggle(
            "Notifications", on: context.state.notifications,
            in: Rect(rect.x + cardInset, rect.y + 80, rect.width - cardInset * 2, 36),
            state: interaction("notifications", state: context.state),
            position: context.presentation.notifications,
            value: "notifications", into: &list)
        UIControls.toggle(
            "Auto-save", on: context.state.autosave,
            in: Rect(rect.x + cardInset, rect.y + 126, rect.width - cardInset * 2, 36),
            state: interaction("autosave", state: context.state),
            position: context.presentation.autosave, value: "autosave",
            into: &list)
        let values = ["view.0", "view.1", "view.2"]
        UIControls.segments(
            ["List", "Board", "Timeline"], selected: context.state.selectedView,
            in: Rect(rect.x + cardInset, rect.y + 190, rect.width - cardInset * 2, 40),
            values: values, focused: values.firstIndex(where: { $0 == context.state.focusedValue }),
            position: context.presentation.selection, into: &list)
        list.text(
            ["List view selected", "Board view selected", "Timeline view selected"][
                min(2, max(0, context.state.selectedView))], rect.x + cardInset, rect.y + 242,
            rect.width - cardInset * 2, size: 10,
            ink: .muted)
    }

    static func renderFeedback(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Feedback", "Say what happened and what to do next.", in: rect, into: &list)
        for (i, item) in [
            ("Live", UIControls.Tone.success), ("Pending", .warning), ("Failed", .danger),
        ].enumerated() {
            UIControls.badge(
                item.0, tone: item.1,
                in: Rect(rect.x + cardInset + Double(i) * 86, rect.y + 84, 76, 24),
                into: &list)
        }
        UIControls.alert(
            context.state.recovered ? "Connection restored" : "Sync interrupted",
            detail: context.state.recovered
                ? "Your changes are up to date." : "Your changes are saved on this Mac.",
            tone: context.state.recovered ? .success : .warning,
            in: Rect(rect.x + cardInset, rect.y + 130, rect.width - cardInset * 2, 66), into: &list)
        UIControls.button(
            context.state.recovered ? "Try offline state" : "Retry connection",
            in: Rect(rect.x + cardInset, rect.y + 212, min(156, rect.width - cardInset * 2), 36),
            state: interaction("retry", state: context.state),
            pressProgress: context.presentation.presses["retry"],
            hoverProgress: context.presentation.hovers["retry"], action: .run, value: "retry",
            into: &list)
    }

    static func renderFoundations(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        let r = rect
        title(
            "Foundations", "Neutral surfaces. Deliberate spacing. Useful colour.", in: r,
            into: &list)
        heading(
            "Room to think.", x: r.x + cardInset, y: r.y + 82, width: r.width - cardInset * 2,
            size: 24, into: &list)
        list.text(
            "Comfortable text, without the visual noise.", r.x + cardInset, r.y + 126,
            r.width - cardInset * 2,
            size: 13, ink: .muted)
        let inks: [Ink] = [.background, .raised, .line, .text, .accent]
        let labels = ["Canvas", "Subtle", "Border", "Text", "Accent"]
        let w = (r.width - cardInset * 2) / 5
        for i in inks.indices {
            let swatch = Rect(r.x + cardInset + Double(i) * w, r.y + 178, w - 8, 32)
            list.commands.append(.rounded(swatch, 6, inks[i]))
            list.commands.append(.roundedStroke(swatch, 6, 0.75, .line))
            list.text(labels[i], swatch.x, r.y + 220, w - 4, size: 10, ink: .muted)
        }
    }

    static func renderActivity(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Progress", "Show the work. Keep the outcome visible.", in: rect, into: &list)
        let progress =
            context.state.runProgress.isFinite ? min(1, max(0, context.state.runProgress)) : 0
        let titles = ["Read the brief", "Build the changes", "Review the result"]
        for i in 0..<3 {
            let y = rect.y + 82 + Double(i) * 34
            let done = context.state.complete || progress >= Double(i + 1) / 3
            let active = context.state.running && !done && progress >= Double(i) / 3
            if active {
                UILoadingIndicator.draw(
                    in: Rect(rect.x + cardInset, y + 2, 14, 14), ink: .accent,
                    at: context.presentation.time, into: &list)
            } else {
                list.commands.append(
                    .icon(
                        Rect(rect.x + cardInset, y + 2, 14, 14), done ? .check : .process,
                        done ? .success : .muted))
            }
            list.text(
                titles[i] + (active ? "…" : ""), rect.x + 46, y, rect.width - 66, size: 12,
                ink: done || active ? .text : .muted)
        }
        let track = Rect(rect.x + cardInset, rect.y + 190, rect.width - cardInset * 2, 4)
        list.commands.append(.rounded(track, 2, .raised))
        if progress > 0 {
            list.commands.append(
                .rounded(Rect(track.x, track.y, track.width * progress, track.height), 2, .accent))
        }
        let runLabel =
            if context.state.running {
                "Running…"
            } else if context.state.complete {
                "Run again"
            } else {
                "Run preview"
            }
        UIControls.button(
            runLabel,
            in: Rect(rect.x + cardInset, rect.y + 212, min(142, rect.width - cardInset * 2), 36),
            state: context.state.running ? .disabled : interaction("run", state: context.state),
            icon: context.state.complete ? .check : .play,
            pressProgress: context.presentation.presses["run"],
            hoverProgress: context.presentation.hovers["run"], action: .run, value: "run",
            into: &list)
    }

    static func renderModelPicker(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Select and combobox", "Search a long list. Keep the actual selected value.", in: rect,
            into: &list)
        list.text("Model", rect.x + cardInset, rect.y + 80, rect.width - cardInset * 2, size: 12)
        let choices = modelChoices(selected: context.state.chosenModel)
        UIControls.select(
            choices[min(choices.count - 1, max(0, context.state.chosenModel))].title,
            in: Rect(rect.x + cardInset, rect.y + 106, rect.width - cardInset * 2, 36),
            state: interaction("picker.model", state: context.state), value: "picker.model",
            accessibilityLabel: "Choose library model", into: &list)
        list.text(
            "12 options · type to filter · ↑↓ and Return to choose", rect.x + cardInset,
            rect.y + 160,
            rect.width - cardInset * 2, size: 11, ink: .muted)
        list.text(
            context.state.pickerStatus ?? "Used by connections and model settings.",
            rect.x + cardInset,
            rect.y + 220,
            rect.width - cardInset * 2, size: 11, ink: .muted)
    }

    static func renderCheckboxAndRadio(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Checkbox and radio", "Drawn checkmarks and springing selection dots.", in: rect,
            into: &list)
        UIControls.checkbox(
            "Email updates", checked: context.state.emailUpdates,
            in: Rect(rect.x + cardInset, rect.y + 78, rect.width - cardInset * 2, 36),
            state: interaction("check.email", state: context.state),
            position: context.presentation.checks["check.email"],
            value: "check.email", into: &list)
        UIControls.checkbox(
            "Weekly digest", checked: context.state.weeklyDigest,
            in: Rect(rect.x + cardInset, rect.y + 124, rect.width - cardInset * 2, 36),
            state: interaction("check.digest", state: context.state),
            position: context.presentation.checks["check.digest"],
            value: "check.digest", into: &list)
        list.text(
            "Billing period", rect.x + cardInset, rect.y + 180, rect.width - cardInset * 2,
            size: 11, ink: .muted)
        let width = (rect.width - 48) / 2
        UIControls.radio(
            "Monthly", selected: !context.state.billingYearly,
            in: Rect(rect.x + cardInset, rect.y + 210, width, 36),
            state: interaction("billing.monthly", state: context.state),
            position: context.presentation.checks["billing.monthly"], value: "billing.monthly",
            into: &list)
        UIControls.radio(
            "Yearly", selected: context.state.billingYearly,
            in: Rect(rect.x + 28 + width, rect.y + 210, width, 36),
            state: interaction("billing.yearly", state: context.state),
            position: context.presentation.checks["billing.yearly"], value: "billing.yearly",
            into: &list)
    }

    static func renderDialogs(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Dialogs", "Focused entry. Fixed actions. A readable review.", in: rect, into: &list)
        list.text(
            context.state.exampleName, rect.x + cardInset, rect.y + 82, rect.width - cardInset * 2,
            size: 16)
        UIControls.button(
            "Rename example", in: Rect(rect.x + cardInset, rect.y + 120, 156, 36),
            state: interaction("dialog.rename", state: context.state),
            pressProgress: context.presentation.presses["dialog.rename"],
            hoverProgress: context.presentation.hovers["dialog.rename"],
            action: .run, value: "dialog.rename", into: &list)
        UIControls.button(
            "Review details", in: Rect(rect.x + cardInset, rect.y + 168, 156, 36),
            state: interaction("dialog.review", state: context.state),
            pressProgress: context.presentation.presses["dialog.review"],
            hoverProgress: context.presentation.hovers["dialog.review"],
            action: .run, value: "dialog.review", into: &list)
        list.text(
            context.state.dialogResult ?? "These open the production native dialog windows.",
            rect.x + cardInset,
            rect.y + 232, rect.width - cardInset * 2, size: 11, ink: .muted)
    }

    static func renderConfirmation(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Confirmation", "Name the consequence. Keep cancellation clear.", in: rect, into: &list)
        UIControls.alert(
            context.state.exampleRemoved ? "Example removed" : "Remove this example?",
            detail: context.state.exampleRemoved
                ? "Use Undo to restore the local example."
                : "The example stays here until you confirm.",
            tone: context.state.exampleRemoved ? .success : .warning,
            in: Rect(rect.x + cardInset, rect.y + 82, rect.width - cardInset * 2, 80), into: &list)
        let value = context.state.exampleRemoved ? "dialog.undo" : "dialog.remove"
        UIControls.button(
            context.state.exampleRemoved ? "Undo removal" : "Remove example",
            in: Rect(rect.x + cardInset, rect.y + 196, min(164, rect.width - cardInset * 2), 36),
            variant: context.state.exampleRemoved ? .secondary : .destructive,
            state: interaction(value, state: context.state),
            pressProgress: context.presentation.presses[value],
            hoverProgress: context.presentation.hovers[value], action: .run, value: value,
            into: &list)
    }

    static func renderSortableTable(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Table", "Sort a column. Rows keep their identity as they move.", in: rect, into: &list)
        UITable.draw(
            columns: [
                .init("name", "Name", weight: 1.25, sortable: true),
                .init("role", "Role", weight: 1.2, sortable: true),
                .init(
                    "score", "Score", weight: 0.65, trailing: true, monospaced: true, sortable: true
                ),
            ],
            rows: tableRows(context.state),
            in: Rect(rect.x + 10, rect.y + 70, rect.width - 20, 194), rowHeight: 32,
            selectedID: context.state.tableSelection,
            hoveredID: context.state.hoveredValue.flatMap {
                $0.hasPrefix("table.r") ? String($0.dropFirst("table.".count)) : nil
            },
            focusedID: context.state.focusedValue, sortColumn: context.state.tableSort,
            descending: context.state.tableDescending,
            positions: context.presentation.tableRows, rowAction: .choose, sortAction: .sort, valuePrefix: "table.",
            into: &list)
    }

    static func renderEmptyState(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Empty state", "Explain what happened and give a useful next step.", in: rect,
            into: &list)
        let body = Rect(rect.x + 12, rect.y + 72, rect.width - 24, rect.height - 84)
        if context.state.emptySearchCleared {
            UITable.draw(
                columns: [
                    .init("property", "Property"),
                    .init("value", "Value", trailing: true, monospaced: true),
                ],
                rows: [
                    .init("status", ["Status", "Ready"]), .init("items", ["Resources", "5"]),
                    .init("search", ["Search", "Cleared"]),
                ], in: body, header: false, into: &list)
        } else {
            UIControls.emptyState(
                "No matching resources", detail: "Try another search or view.", in: body,
                actionTitle: "Clear search", action: .reset, value: "empty.clear", into: &list)
        }
    }

    static func renderTabs(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Tabs", "A moving underline and keyboard navigation.", in: rect, into: &list)
        let frame = Rect(rect.x + cardInset, rect.y + 78, rect.width - cardInset * 2, 36)
        let selected = min(max(0, context.state.selectedTab), demoTabs.count - 1)
        let initial = UITabStripLayout(in: frame, count: demoTabs.count, preferredExtent: tabExtent)
        let layout = UITabStripLayout(
            in: frame, count: demoTabs.count, preferredExtent: tabExtent,
            scroll: initial.revealing(selected))
        UITabs.draw(
            demoTabs, selectedID: demoTabs[selected].id, layout: layout,
            selectionPosition: context.presentation.tabSelection,
            hoveredID: context.state.hoveredValue, focusedID: context.state.focusedValue,
            selectAction: .tabSelect, closeAction: .tabClose, overflowAction: .tabList, overflowValue: "library.tabs", into: &list)
        let titles = ["Every view, in one place.", "See what changed.", "Tune the workspace."]
        list.text(
            titles[selected], rect.x + cardInset, rect.y + 142, rect.width - cardInset * 2, size: 16
        )
        list.text(
            "The workspace uses the same tab renderer.", rect.x + cardInset, rect.y + 184,
            rect.width - cardInset * 2,
            size: 11, ink: .muted)
        list.text(
            "← → to switch · Tab to continue", rect.x + cardInset, rect.y + 232,
            rect.width - cardInset * 2, size: 11,
            ink: .muted)
    }

    static func renderContentStates(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Content states", "Try again to preview loading and completion.", in: rect, into: &list)
        let body = Rect(rect.x + 12, rect.y + 70, rect.width - 24, 150)
        switch context.state.contentState {
        case .failure:
            UIContentState.draw(
                "Couldn’t open bytes",
                detail: "The file is unavailable. Check its location and try again.",
                kind: .failure, in: body,
                action: .init("Try again", .apply, value: "content.retry"), into: &list)
        case .loading:
            UIContentState.draw(
                "Loading bytes…", detail: "Reading the file for a hex preview.", kind: .loading,
                in: body, at: context.presentation.time, into: &list)
        case .empty:
            UIContentState.draw(
                "Empty file", detail: "This file contains no bytes.", icon: .artifact, in: body,
                into: &list)
        case .conversation: UISessionState.draw(.conversation, in: body, into: &list)
        case .shell: UISessionState.draw(.shell, in: body, into: &list)
        case .ready:
            UIContentState.draw(
                "Preview ready", detail: "Loading finished successfully.", kind: .success,
                icon: .check, in: body, into: &list)
        }
        UIControls.button(
            "Next state", in: Rect(rect.x + cardInset, rect.y + rect.height - 40, 110, 30),
            variant: .ghost,
            action: .apply, value: "content.next", into: &list)
    }

    static func renderMediaPlayer(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Media player", "Native playback, seeking and recovery.", in: rect, into: &list)
        let source =
            (context.state.mediaExampleVideo ? exampleVideo : exampleAudio)
            + (context.state.audioExampleFailed ? ".unavailable" : "")
        if !context.state.mediaExampleVideo, !context.state.audioExampleFailed {
            sharedAudioPreview(
                context.state.showcasePorts.audio, in: Rect(rect.x, rect.y + 66, rect.width, 108),
                focused: context.state.focusedValue, into: &list)
        } else if let media = MediaContent(
            source: source,
            title: context.state.mediaExampleVideo ? "Sample video" : "Sample recording",
            kind: context.state.mediaExampleVideo ? .video : .audio)
        {
            media.draw(
                in: Rect(
                    rect.x, rect.y + 66, rect.width, context.state.mediaExampleVideo ? 156 : 108),
                viewport: rect,
                id: "library.video", into: &list)
        }
        if !context.state.mediaExampleVideo {
            list.text(
                "Space plays or pauses · Arrow keys seek on the slider", rect.x + cardInset,
                rect.y + 200,
                rect.width - cardInset * 2, size: 11, ink: .muted)
        }
        UIControls.button(
            context.state.mediaExampleVideo ? "Show audio" : "Show video",
            in: Rect(rect.x + cardInset, rect.y + rect.height - 40, 110, 32), variant: .ghost,
            action: .apply, value: "media.example.type", into: &list)
        UIControls.button(
            context.state.audioExampleFailed ? "Restore media" : "Simulate error",
            in: Rect(rect.x + 138, rect.y + rect.height - 40, 136, 32), variant: .ghost,
            action: .apply, value: "audio.example", into: &list)
    }

    static func renderEditorToolbar(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Editor toolbar", "Save feedback from the native document editor.", in: rect,
            into: &list)
        let body = Rect(rect.x + 12, rect.y + 68, rect.width - 24, 152)
        if context.state.editorExampleClosed {
            UIControls.emptyState(
                "Editing finished", detail: "Next state reopens the example.", icon: .check,
                in: body, into: &list)
        } else {
            let status = context.state.editorStatus, height = UIEditorLayout.height(for: status)
            let focused: HitAction? =
                switch context.state.focusedValue {
                case "editor.example.save": .editorSave
                case "editor.example.done": .editorDone
                default: nil
                }
            UIEditorChrome.draw(
                status: status, dirty: status != .saved,
                in: Rect(body.x, body.y, body.width, height),
                value: "editor.example", at: context.presentation.time,
                success: context.presentation.editorSuccess, focused: focused,
                presses: [
                    .editorSave: context.presentation.presses["editor.example.save"] ?? 0,
                    .editorDone: context.presentation.presses["editor.example.done"] ?? 0,
                ],
                hovers: [
                    .editorSave: context.presentation.hovers["editor.example.save"] ?? 0,
                    .editorDone: context.presentation.hovers["editor.example.done"] ?? 0,
                ],
                saveAction: .editorSave, doneAction: .editorDone, into: &list)
            SourceTextRenderer().draw(
                text: "let message = \"Hello, workspace.\"\nprint(message)", path: "example.swift",
                in: Rect(body.x, body.y + height + 8, body.width, max(0, body.height - height - 8)),
                lineNumbers: false, into: &list)
        }
        UIControls.button(
            "Next state", in: Rect(rect.x + cardInset, rect.y + rect.height - 40, 112, 32),
            variant: .ghost,
            pressProgress: context.presentation.presses["editor.next"],
            hoverProgress: context.presentation.hovers["editor.next"],
            action: .apply, value: "editor.next", into: &list)
    }

    static func renderHexEditor(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Byte editor", "Select a byte, edit it, and try saving.", in: rect, into: &list)
        let body = Rect(rect.x + 12, rect.y + 68, rect.width - 24, 152)
        if context.state.hexExampleClosed {
            UIControls.emptyState(
                "Editing finished", detail: "Next state reopens the example.", icon: .check,
                in: body, into: &list)
        } else {
            let save = UIHexEditor.controlValue(.editorSave, owner: hexOwner),
                done = UIHexEditor.controlValue(.editorDone, owner: hexOwner)
            let focused: HitAction? =
                switch context.state.focusedValue {
                case save: .editorSave
                case done: .editorDone
                default: nil
                }
            var chrome = UIHexEditorState(
                status: context.state.hexStatus,
                dirty: context.state.hexStatus != .clean && context.state.hexStatus != .saved,
                focused: focused)
            chrome.success = context.presentation.hexSuccess
            chrome.presses = [
                .editorSave: context.presentation.presses[save] ?? 0,
                .editorDone: context.presentation.presses[done] ?? 0,
            ]
            chrome.hovers = [
                .editorSave: context.presentation.hovers[save] ?? 0,
                .editorDone: context.presentation.hovers[done] ?? 0,
            ]
            UIHexEditor.draw(
                context.state.hexBytes, totalBytes: context.state.hexBytes.count,
                selection: context.state.hexSelection,
                state: chrome, owner: hexOwner,
                in: body, at: context.presentation.time, into: &list)
            UIControls.button(
                "Flip byte", in: Rect(rect.x + 136, rect.y + rect.height - 40, 100, 32),
                variant: .ghost,
                pressProgress: context.presentation.presses["hex.flip"],
                hoverProgress: context.presentation.hovers["hex.flip"],
                action: .apply, value: "hex.flip", into: &list)
        }
        UIControls.button(
            "Next state", in: Rect(rect.x + cardInset, rect.y + rect.height - 40, 112, 32),
            variant: .ghost,
            pressProgress: context.presentation.presses["hex.next"],
            hoverProgress: context.presentation.hovers["hex.next"],
            action: .apply, value: "hex.next", into: &list)
    }

    static func renderAssistantResponses(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Assistant responses", "Clear progress, with partial work kept intact.", in: rect,
            into: &list)
        let example = responseExample(context.state.responseState)
        Notebook(root: example.root, snapshot: example.snapshot).draw(
            snapshot: example.snapshot,
            in: Rect(rect.x + 8, rect.y + cardBodyTop, rect.width - 16, rect.height - 126),
            scroll: 0, into: &list)
        UIControls.button(
            "Next state", in: Rect(rect.x + cardInset, rect.y + rect.height - 40, 110, 30),
            variant: .ghost,
            action: .apply, value: "response.next", into: &list)
    }

    static func renderSourcePreview(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Source preview", "Read every line. Copy the original source.", in: rect, into: &list)
        UISourcePreview.draw(
            sourceExample, path: "example.swift",
            in: Rect(rect.x + 8, rect.y + 70, rect.width - 16, rect.height - 82),
            focused: context.state.focusedValue == sourceExample, into: &list)
    }

    static func renderDocumentPreview(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Document preview", "Readable structure, with useful native controls.", in: rect,
            into: &list)
        let sample: String
        switch context.state.documentState {
        case .formatted:
            sample =
                "### A readable document\nA short paragraph with **emphasis**.\n```swift\nlet value = 42\n```"
        case .empty: sample = ""
        case .partial: sample = "### Release notes\nThe full file contains more text."
        case .table:
            sample = "| Name | State | Owner |\n| --- | --- | --- |\n| Preview | Ready | Design |"
        case .linked:
            sample =
                "### Reference links\n[Read the complete guide with practical examples, keyboard tips, and café 👩🏽‍💻](https://example.invalid/guide)"
        case .large: sample = largeDocumentExample
        }
        UIDocumentPreview.draw(
            sample, resourceID: "library.document",
            partial: context.state.documentState == .partial,
            prepared: context.options.preparedDocuments["library.document"],
            defersPreparation: context.options.defersDocumentPreparation,
            at: context.presentation.time,
            in: Rect(rect.x + 8, rect.y + 70, rect.width - 16, rect.height - 118), into: &list)
        UIControls.button(
            "Next state", in: Rect(rect.x + cardInset, rect.y + rect.height - 40, 110, 30),
            variant: .ghost,
            action: .apply, value: "document.next", into: &list)
    }

    static func renderCharts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        UIChart.draw(
            chartExample(context.state.chartState, updated: context.state.chartUpdated),
            namespace: "library.chart",
            in: Rect(rect.x + 8, rect.y + 8, rect.width - 16, rect.height - 50), into: &list)
        UIControls.button(
            "Next chart", in: Rect(rect.x + cardInset, rect.y + rect.height - 38, 112, 30),
            state: interaction("chart.next", state: context.state), action: .choose,
            value: "chart.next",
            fillsBackground: false, into: &list)
        UIControls.button(
            "Update data",
            in: Rect(
                rect.x + 140, rect.y + rect.height - 38, min(112, max(0, rect.width - 160)), 30),
            state: context.state.chartState == .empty
                ? .disabled : interaction("chart.update", state: context.state), action: .choose,
            value: "chart.update", fillsBackground: false, into: &list)
    }

    static func renderNumberStepper(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Number stepper", "Adjust a value, one step at a time.", in: rect, into: &list)
        list.text("Quantity", rect.x + cardInset, rect.y + 84, rect.width - cardInset * 2, size: 12)
        let focus = [HitAction.down, .select, .up].first {
            "stepper:input.quantity:\($0.rawValue)" == context.state.focusedValue
        }
        UIStepper.draw(
            "Quantity", value: String(context.state.quantity), id: "input.quantity",
            in: Rect(rect.x + cardInset, rect.y + 110, min(240, rect.width - cardInset * 2), 40),
            canDecrease: context.state.quantity > 0, canIncrease: context.state.quantity < 10,
            focusedAction: focus,
            rollingValue: context.presentation.quantity,
            decreaseAction: .down, selectAction: .select, increaseAction: .up, into: &list)
        list.text(
            "0–10 · Arrow keys adjust · Select the number to reset", rect.x + cardInset,
            rect.y + 174,
            rect.width - cardInset * 2, size: 11, ink: .muted)
    }

    static func renderRating(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Rating", "Choose a score, then clear it to start again.", in: rect, into: &list)
        UIRating.draw(
            context.state.rating, id: "input.rating",
            in: Rect(rect.x + cardInset, rect.y + 90, min(260, rect.width - cardInset * 2), 44),
            focusedValue: context.state.focusedValue, hoveredValue: context.state.hoveredValue,
            chosenAt: context.state.ratingChosenAt, at: context.presentation.time,
            reduceMotion: context.presentation.reduceMotion, into: &list)
        list.text(
            context.state.rating == 0 ? "No rating yet" : "\(context.state.rating) of 5 stars",
            rect.x + cardInset, rect.y + 156,
            rect.width - cardInset * 2, size: 12, ink: .muted)
        UIControls.button(
            "Clear rating", in: Rect(rect.x + cardInset, rect.y + 198, 112, 32), variant: .ghost,
            state: context.state.rating == 0
                ? .disabled : interaction("rating.clear", state: context.state),
            pressProgress: context.presentation.presses["rating.clear"],
            hoverProgress: context.presentation.hovers["rating.clear"],
            action: .apply, value: "rating.clear", into: &list)
    }

    static func renderSlider(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Slider", "Keep the current value in view.", in: rect, into: &list)
        list.text("Volume", rect.x + cardInset, rect.y + 82, rect.width - 120, size: 12)
        list.commands.append(
            .rightText(
                Rect(rect.x + rect.width - 100, rect.y + 80, 80, 24),
                "\(Int(UISliderValue(context.state.volume).value))%", 14, .text, true))
        UISlider.draw(
            UISliderValue(context.state.volume), label: "Volume", id: "input.volume",
            layout: UISliderLayout(
                in: Rect(rect.x + cardInset, rect.y + 108, rect.width - cardInset * 2, 44)),
            focused: context.state.focusedValue == "slider:input.volume",
            emphasis: context.presentation.sliderPress["slider:input.volume"] ?? 0,
            action: .adjustSlider, into: &list)
        list.text(
            "Drag to adjust · Arrow keys for a precise step", rect.x + cardInset, rect.y + 180,
            rect.width - cardInset * 2,
            size: 11, ink: .muted)
    }

    static func renderRangeSlider(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Range slider", "Choose the minimum and maximum together.", in: rect, into: &list)
        let lower = min(
            context.state.priceRange.bounds.maximum,
            max(0, context.presentation.priceLower ?? context.state.priceRange.lower))
        let upper = min(
            context.state.priceRange.bounds.maximum,
            max(lower, context.presentation.priceUpper ?? context.state.priceRange.upper))
        list.text("Price", rect.x + cardInset, rect.y + 82, 80, size: 12)
        list.commands.append(
            .rightText(
                Rect(rect.x + 104, rect.y + 80, rect.width - 124, 24),
                "$\(Int(lower.rounded())) to $\(Int(upper.rounded()))", 14, .text, true))
        UISlider.drawRange(
            context.state.priceRange, label: "price", id: "input.price",
            layout: UISliderLayout(
                in: Rect(rect.x + cardInset, rect.y + 108, rect.width - cardInset * 2, 44)),
            focused: context.state.focusedValue, emphasis: context.presentation.sliderPress,
            action: .adjustSlider, into: &list)
        list.text(
            "Two handles · Each stays within the selected range", rect.x + cardInset, rect.y + 180,
            rect.width - cardInset * 2,
            size: 11, ink: .muted)
    }

    static func renderTagInput(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Tag input", "Enter adds a tag. Backspace removes the last one.", in: rect, into: &list)
        UITagField.draw(
            context.state.tags, draft: context.state.tagDraft, id: "input.tags",
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 144),
            nativeEditor: context.options.nativeField,
            focusedValue: context.state.focusedValue, reveals: context.presentation.tagReveals,
            editAction: .editTags, removeAction: .removeTag, into: &list)
        let message = context.state.tagStatus ?? "Up to 6 tags · 24 characters each"
        list.text(
            message, rect.x + cardInset, rect.y + 234, rect.width - cardInset * 2, size: 11,
            ink: context.state.tagStatus == nil ? .muted : .danger)
        list.hits.append(
            HitRegion(
                Rect(rect.x + cardInset, rect.y + 230, rect.width - cardInset * 2, 24),
                .feedbackStatus, message,
                accessibility: .init(label: message)))
    }

    static func renderMultiSelect(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Multi-select", "Keep several choices together in one field.", in: rect, into: &list)
        list.text(
            "Labels", rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, size: 12
        )
        UIMultiSelect.draw(
            context.state.labels, id: "input.labels",
            in: Rect(rect.x + cardInset, rect.y + 102, rect.width - cardInset * 2, 110),
            focusedValue: context.state.focusedValue, reveals: context.presentation.labelReveals,
            removeAction: .removeSelection, into: &list)
        list.text(
            "Choose several · Escape closes the list", rect.x + cardInset, rect.y + 234,
            rect.width - cardInset * 2,
            size: 11,
            ink: .muted)
    }

    static func renderOneTimeCode(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("One-time code", "Type or paste six digits. Try 123456.", in: rect, into: &list)
        let focus = context.state.focusedValue.flatMap {
            $0.hasPrefix("otp.") ? Int($0.dropFirst(4)) : nil
        }
        UIOneTimeCodeField.draw(
            context.state.code,
            in: Rect(rect.x + cardInset, rect.y + 90, rect.width - cardInset * 2, 48),
            focused: focus,
            nativeEditor: context.options.nativeField, verified: context.state.codeVerified,
            invalid: context.state.code.complete && !context.state.codeVerified,
            offsets: context.presentation.codeOffsets,
            horizontalOffset: context.presentation.codeErrorOffset,
            editAction: .editCode, into: &list)
        let message: String
        let tone: UIControls.Tone
        let errorShift: Double
        if context.state.codeVerified {
            message = "Verified"
            tone = .success
            errorShift = 0
        } else if context.state.code.complete {
            message = "That code didn’t match. Try 123456."
            tone = .danger
            errorShift = 6 * (1 - context.presentation.codeErrorEntrance)
        } else {
            message = "Enter the 6-digit demo code."
            tone = .information
            errorShift = 0
        }
        UIControls.inlineFeedback(
            message, tone: tone,
            in: Rect(rect.x + cardInset, rect.y + 168 + errorShift, rect.width - cardInset * 2, 48),
            into: &list)
    }

    static func renderDatePicker(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Date picker", "Choose a day, move between months, or clear it.", in: rect, into: &list)
        list.text("Due date", rect.x + cardInset, rect.y + 82, rect.width - cardInset * 2, size: 12)
        UIControls.select(
            context.state.dueDate?.label() ?? "Choose a date",
            in: Rect(rect.x + cardInset, rect.y + 110, rect.width - cardInset * 2, 40),
            state: interaction("input.date", state: context.state), action: .calendarControl,
            value: "input.date", accessibilityLabel: "Due date", into: &list)
        list.text(
            "Today uses your local date.", rect.x + cardInset, rect.y + 184,
            rect.width - cardInset * 2, size: 11,
            ink: .muted)
    }

    static func renderDateRangePicker(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Date range picker", "Choose a start and end, or use a preset.", in: rect, into: &list)
        list.text("Period", rect.x + cardInset, rect.y + 82, rect.width - cardInset * 2, size: 12)
        let label =
            context.state.periodStart.flatMap { start in
                context.state.periodEnd.map { start.label() + " to " + $0.label() }
            } ?? "Choose a period"
        UIControls.select(
            label, in: Rect(rect.x + cardInset, rect.y + 110, rect.width - cardInset * 2, 40),
            state: interaction("input.period", state: context.state), action: .calendarControl,
            value: "input.period", accessibilityLabel: "Period", into: &list)
        list.text(
            "A draft range is saved when both dates are chosen.", rect.x + cardInset, rect.y + 184,
            rect.width - cardInset * 2,
            size: 11, ink: .muted)
    }

    static func renderTimePicker(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Time picker", "15-minute slots, with the current time in view.", in: rect, into: &list)
        list.text(
            "Start time", rect.x + cardInset, rect.y + 82, rect.width - cardInset * 2, size: 12)
        UIControls.select(
            context.state.startTime.label,
            in: Rect(rect.x + cardInset, rect.y + 110, rect.width - cardInset * 2, 40),
            state: interaction("input.time", state: context.state), action: .choose,
            value: "input.time",
            accessibilityLabel: "Start time", into: &list)
        list.text(
            "Arrow keys browse · Enter selects · Escape cancels", rect.x + cardInset, rect.y + 184,
            rect.width - cardInset * 2,
            size: 11, ink: .muted)
    }

    static func renderPasswordInput(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Password input", "Show or hide your entry without losing your place.",
            in: rect, into: &list)
        UISecretField.draw(
            context.state.password, id: "input.password", revealed: context.state.passwordRevealed,
            nativeEditor: context.options.nativeField,
            focused: context.state.focusedValue == "secret:input.password",
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 40),
            editAction: .editSecret, toggleAction: .toggleSecret, into: &list)
        UISecretField.checks(
            UIPasswordChecks(context.state.password),
            in: Rect(rect.x + cardInset, rect.y + 136, rect.width - cardInset * 2, 68),
            positions: context.presentation.passwordChecks, into: &list)
        list.text(
            "Demo only · Use a made-up password", rect.x + cardInset, rect.y + 228,
            rect.width - cardInset * 2, size: 11, ink: .muted)
    }

    static func renderColourPicker(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Colour picker", "Choose a swatch, adjust hue, or enter a hex value.", in: rect,
            into: &list)
        UIColorPicker.draw(
            context.state.color, draft: context.state.colorDraft, hue: context.state.colorHue,
            id: "input.color",
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 160),
            nativeEditor: context.options.nativeField, focused: context.state.focusedValue,
            invalid: context.state.colorInvalid, pop: context.presentation.colorPop,
            editAction: .editColor, swatchAction: .colorSwatch, hueAction: .adjustSlider, into: &list)
    }

    static func renderFileInput(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "File input", "Read local files with progress and a way to retry.", in: rect,
            into: &list)
        UIFileInput.draw(
            context.state.files, id: "input.files",
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 180),
            at: context.presentation.time,
            focused: context.state.focusedValue,
            limits: "Up to 2 files · 20 MB each", help: "Local import demo · Nothing is sent", browseAction: .browseFiles, retryAction: .retryFile, removeAction: .removeFile, into: &list)
    }

    static func renderSkeletonLoading(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Skeleton loading", "A quiet placeholder gives way to real content.", in: rect,
            into: &list)
        for (index, name) in ["Design notes", "Release checklist", "Research summary"]
            .enumerated()
        {
            let row = Rect(
                rect.x + cardInset, rect.y + cardBodyTop + Double(index) * 44,
                rect.width - cardInset * 2, 36)
            if context.state.skeletonReady {
                let y = row.y + 8 + 4 * (1 - context.presentation.skeletonReveal)
                list.commands.append(
                    .icon(
                        Rect(row.x + 5, y, 18, 18), .artifact,
                        Ink.muted.opacity(context.presentation.skeletonReveal)))
                list.text(
                    name, row.x + 40, y, row.width - 40, size: 12,
                    ink: Ink.text.opacity(context.presentation.skeletonReveal))
            } else {
                UISkeleton.row(
                    in: row, at: context.presentation.time, phase: Double(index) * 0.3, into: &list)
            }
        }
        UIControls.button(
            "Reload", in: Rect(rect.x + cardInset, rect.y + 222, 96, 32),
            pressProgress: context.presentation.presses["skeleton.reload"],
            hoverProgress: context.presentation.hovers["skeleton.reload"], action: .apply,
            value: "skeleton.reload", into: &list)
        list.hits.append(
            HitRegion(
                Rect(rect.x + 128, rect.y + 222, rect.width - 148, 32), .feedbackStatus,
                context.state.skeletonReady ? "3 documents loaded" : "Loading documents",
                accessibility: .init(label: "Loading status")))
    }

    static func renderAccordion(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Accordion", "Expand details while keeping the rest in view.", in: rect,
            into: &list)
        UIAccordion.draw(
            context.state.accordion, id: "library.faq",
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 152),
            positions: context.presentation.accordionPositions, focused: context.state.focusedValue,
            toggleAction: .disclosureToggle, into: &list)
        UIControls.checkbox(
            "Allow multiple sections", checked: context.state.accordion.mode == .multiple,
            in: Rect(rect.x + cardInset, rect.y + 232, rect.width - cardInset * 2, 32),
            state: context.state.focusedValue == "accordion.multiple" ? .focused : .normal,
            value: "accordion.multiple", into: &list)
    }

    static func renderPhoneInput(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Phone input", "Country prefixes and a readable number format.", in: rect,
            into: &list)
        UIPhoneInput.draw(
            context.state.phone, id: "input.phone",
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 160),
            nativeEditor: context.options.nativeField, focused: context.state.focusedValue,
            pop: context.presentation.phonePop,
            countryAction: .choosePhoneCountry, editAction: .editPhone, into: &list)
        list.text(
            "Formatting demo · Country masks do not validate numbers", rect.x + cardInset,
            rect.y + cardBodyTop + 112, rect.width - cardInset * 2, size: 10, ink: .muted)
    }

    static func renderCurrencyInput(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Currency input", "Local separators with an exact decimal amount.", in: rect,
            into: &list)
        UICurrencyInput.draw(
            context.state.currency, id: "input.currency",
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 160),
            nativeEditor: context.options.nativeField, focused: context.state.focusedValue,
            pop: context.presentation.currencyPop,
            currencyAction: .chooseCurrency, editAction: .editCurrency, into: &list)
        list.text(
            "Display formatting only · No currency conversion", rect.x + cardInset,
            rect.y + cardBodyTop + 112, rect.width - cardInset * 2, size: 10, ink: .muted)
    }

    static func renderLikeWithBurst(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Like with burst", "A playful heart and a rolling count.", in: rect, into: &list
        )
        UILikeButton.draw(
            context.state.like, id: "feedback.like",
            in: Rect(rect.x + cardInset, rect.y + 100, 112, 44),
            at: context.presentation.time, reduceMotion: context.presentation.reduceMotion,
            focused: context.state.focusedValue == "feedback.like", into: &list)
        list.text(
            "Click again to unlike · Your count stays accurate", rect.x + cardInset, rect.y + 180,
            rect.width - cardInset * 2, size: 11, ink: .muted)
    }

    static func renderCelebration(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Celebration", "A little delight for a job well done.", in: rect, into: &list)
        UIControls.button(
            "Celebrate", in: Rect(rect.x + cardInset, rect.y + 100, 126, 40), variant: .primary,
            state: interaction("feedback.celebrate", state: context.state), action: .apply,
            value: "feedback.celebrate", into: &list)
        list.text(
            context.state.celebrated ? "Nicely done!" : "Ready when you are.", rect.x + cardInset,
            rect.y + 180, rect.width - cardInset * 2, size: 13,
            ink: context.state.celebrated ? .success : .muted)
    }

    static func renderSheetDrawer(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Sheet / drawer", "A focused panel that slides in from the edge.", in: rect,
            into: &list)
        for (index, item) in [
            ("End", UISheetSide.end), ("Start", .start), ("Bottom", .bottom),
        ].enumerated() {
            UIControls.button(
                item.0, in: Rect(rect.x + cardInset + Double(index) * 88, rect.y + 100, 80, 36),
                variant: .secondary,
                state: interaction("drawer.open." + item.1.rawValue, state: context.state),
                action: .choose, value: "drawer.open." + item.1.rawValue, into: &list)
        }
        list.text(
            context.state.drawerSaved
                ? "Preferences applied." : "Escape or click outside to dismiss.",
            rect.x + cardInset, rect.y + 180, rect.width - cardInset * 2, size: 12, ink: .muted)
    }

    static func renderTooltip(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Tooltip", "A little context, right when you need it.", in: rect, into: &list)
        for (index, item) in [("B", "hint.bold"), ("I", "hint.italic"), ("↗", "hint.link")]
            .enumerated()
        {
            let first = list.hits.count
            UIControls.button(
                item.0, in: Rect(rect.x + cardInset + Double(index) * 52, rect.y + 100, 40, 36),
                variant: context.state.formatting.contains(item.1) ? .primary : .secondary,
                state: interaction(item.1, state: context.state), action: .choose, value: item.1,
                accessibilityLabel: tooltipText(item.1), into: &list)
            if list.hits.count > first {
                list.hits[first].accessibility.help = tooltipText(item.1)
            }
        }
        list.text(
            "Hover or focus · Escape dismisses", rect.x + cardInset, rect.y + 180,
            rect.width - cardInset * 2,
            size: 12, ink: .muted)
    }

    static func renderHoverCard(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Hover card", "Peek at a profile without leaving your work.", in: rect,
            into: &list)
        list.text("Assigned to", rect.x + cardInset, rect.y + 104, 90, size: 13, ink: .muted)
        UIControls.button(
            "@alexlee", in: Rect(rect.x + 112, rect.y + 94, 116, 36), variant: .ghost,
            state: interaction("profile.trigger", state: context.state), action: .choose,
            value: "profile.trigger", accessibilityLabel: "Preview Alex Lee’s profile",
            into: &list)
        list.text(
            context.state.previewMessage
                ? "Message example opened." : "Hover, focus or click to pin the preview.",
            rect.x + cardInset, rect.y + 180, rect.width - cardInset * 2, size: 12, ink: .muted)
    }

    static func renderContextMenu(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Context menu", "Useful actions, right where you are working.", in: rect,
            into: &list)
        UIControls.button(
            "Planning notes  ···",
            in: Rect(rect.x + cardInset, rect.y + 90, rect.width - cardInset * 2, 64),
            state: interaction("context.trigger", state: context.state), action: .choose,
            value: "context.trigger", accessibilityLabel: "Actions for Planning notes",
            into: &list)
        list.text(
            context.state.contextResult, rect.x + cardInset, rect.y + 180,
            rect.width - cardInset * 2, size: 12,
            ink: .muted)
    }

    static func renderBreadcrumbs(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Breadcrumbs", "Find your way back through a hierarchy.", in: rect, into: &list)
        UIBreadcrumbs.draw(
            Array(breadcrumbItems.prefix(context.state.breadcrumbDepth)), id: "nav.breadcrumb",
            in: Rect(rect.x + cardInset, rect.y + 88, rect.width - cardInset * 2, 80),
            focused: context.state.focusedValue, into: &list)
        UIControls.button(
            "Open document", in: Rect(rect.x + cardInset, rect.y + 194, 140, 32), action: .choose,
            value: "nav.breadcrumb.open", into: &list)
    }

    static func renderPagination(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Pagination", "Move through results without losing your place.", in: rect,
            into: &list)
        let area = Rect(rect.x + cardInset, rect.y + 96, rect.width - cardInset * 2, 32),
            pages = UIPagination(page: context.state.page, total: 20)
        pages.draw(
            id: "nav.page", in: area, focused: context.state.focusedValue,
            indicatorX: context.presentation.paginationX, into: &list)
        list.text(
            "Page \(context.state.page) of 20", rect.x + cardInset, rect.y + 168,
            rect.width - cardInset * 2,
            size: 12, ink: .muted)
    }

    static func renderWizardStepper(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Wizard stepper", "Clear steps, with a little momentum.", in: rect, into: &list)
        UIWizard.draw(
            context.state.wizard, id: "nav.wizard",
            in: Rect(rect.x + cardInset, rect.y + 88, rect.width - cardInset * 2, 160),
            focused: context.state.focusedValue, progress: context.presentation.wizardReveal,
            lines: context.presentation.wizardLines, at: context.presentation.time,
            reduceMotion: context.presentation.reduceMotion, into: &list)
    }

    static func renderAnimatedList(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Animated list", "Add a task, tick it off, or remove it.", in: rect, into: &list
        )
        UITaskList.draw(
            context.state.tasks, id: "tasks", draft: context.state.taskDraft,
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 168),
            scroll: context.state.taskScroll, positions: context.presentation.taskPositions,
            checks: context.presentation.taskChecks, focused: context.state.focusedValue,
            nativeEditor: context.options.nativeField, at: context.presentation.time,
            errorAt: context.state.taskErrorAt,
            reduceMotion: context.presentation.reduceMotion, into: &list)
    }

    static func renderSortableList(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Sortable list", "Drag a handle to change the order.", in: rect, into: &list)
        UISortableList.draw(
            context.state.sortable.items, id: "sort",
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 146),
            positions: context.presentation.sortPositions, focused: context.state.focusedValue,
            dragging: context.state.sortDragging, dragY: context.state.sortDragY,
            lifted: context.state.sortLifted,
            into: &list)
        list.hits.append(
            HitRegion(
                Rect(rect.x + cardInset, rect.y + 236, rect.width - cardInset * 2, 24),
                .feedbackStatus,
                context.state.sortAnnouncement, accessibility: .init(label: "Reorder status")))
        list.text(
            context.state.sortAnnouncement, rect.x + cardInset, rect.y + 236,
            rect.width - cardInset * 2, size: 10,
            ink: .muted)
    }

    static func renderBadgesAndStatus(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Badges and status", "Small signals, with words as well as colour.", in: rect,
            into: &list)
        var x = rect.x + cardInset, y = rect.y + 80
        for (label, tone) in [
            ("Draft", UIBadgeTone.neutral), ("New", .accent), ("Ready", .success),
            ("Attention", .warning), ("Failed", .danger),
        ] {
            let width = UIBadge.width(label, dot: true)
            if x + width > rect.x + rect.width - 20 {
                x = rect.x + cardInset
                y += 30
            }
            UIBadge.draw(
                label, tone: tone, dot: true, id: "badge." + label,
                in: Rect(x, y, width, 20), into: &list)
            x += width + 8
        }
        let status = ["Queued", "Building", "Ready"][context.state.badgePhase % 3],
            tone: [UIBadgeTone] = [.neutral, .accent, .success]
        UIBadge.draw(
            status, tone: tone[context.state.badgePhase % 3], size: .small, dot: true,
            id: "badge.current", in: Rect(rect.x + cardInset, rect.y + 164, 110, 18), into: &list)
        UIBadge.draw(
            "12", size: .small, id: "badge.count",
            in: Rect(rect.x + 144, rect.y + 164, 40, 18), into: &list)
        UIControls.button(
            "Next status", in: Rect(rect.x + cardInset, rect.y + 218, 132, 32),
            state: interaction("badge.next", state: context.state),
            pressProgress: context.presentation.presses["badge.next"],
            hoverProgress: context.presentation.hovers["badge.next"], action: .choose,
            value: "badge.next", into: &list)
    }

    static func renderDeltaBadges(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Delta badges", "Direction and meaning move together.", in: rect, into: &list)
        list.text("Revenue", rect.x + cardInset, rect.y + 88, 100, size: 13)
        UIDeltaBadge(context.state.deltaValue).draw(
            id: "delta.revenue", in: Rect(rect.x + 140, rect.y + 86, 110, 18),
            scale: context.presentation.deltaScale, into: &list)
        list.text("Latency", rect.x + cardInset, rect.y + 132, 100, size: 13)
        UIDeltaBadge(context.state.deltaValue, lowerIsBetter: true).draw(
            id: "delta.latency", in: Rect(rect.x + 140, rect.y + 130, 110, 18),
            scale: context.presentation.deltaScale, into: &list)
        list.text(
            "For latency, a lower value is better.", rect.x + cardInset, rect.y + 174,
            rect.width - cardInset * 2, size: 12, ink: .muted)
        UIControls.button(
            "Reverse trend", in: Rect(rect.x + cardInset, rect.y + 218, 152, 32),
            state: interaction("delta.reverse", state: context.state),
            pressProgress: context.presentation.presses["delta.reverse"],
            hoverProgress: context.presentation.hovers["delta.reverse"],
            action: .choose, value: "delta.reverse", into: &list)
    }

    static func renderAnnouncementBanner(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Announcement banner", "Dismiss, restore, or change its content.", in: rect,
            into: &list)
        let height = UIBanner.draw(
            bannerText(long: context.state.bannerLong), id: "banner",
            open: context.state.bannerOpen,
            in: Rect(rect.x + cardInset, rect.y + cardBodyTop, rect.width - cardInset * 2, 0),
            progress: context.presentation.bannerProgress,
            height: context.presentation.bannerHeight,
            focused: context.state.focusedValue, into: &list)
        list.text(
            "Your content follows the banner.", rect.x + cardInset, rect.y + 88 + height,
            rect.width - cardInset * 2, size: 12, ink: .muted)
        UIControls.button(
            "Show banner", in: Rect(rect.x + cardInset, rect.y + 218, 126, 32),
            state: context.state.focusedValue == "banner.restore" ? .focused : .normal,
            action: .choose, value: "banner.restore", into: &list)
        UIControls.button(
            context.state.bannerLong ? "Short text" : "Long text",
            in: Rect(rect.x + 154, rect.y + 218, rect.width - 174, 32),
            state: context.state.focusedValue == "banner.text" ? .focused : .normal,
            action: .choose, value: "banner.text", into: &list)
    }

    static func renderDoughnut(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        let key = ["donut", "gauge", "spark", "heat"][index - 55], id = "compact." + key,
            body = compactBody(index, width: context.width, scroll: context.scroll)
        let
            hovered = context.state.hoveredValue.flatMap {
                $0.hasPrefix(id + ".") ? Int($0.split(separator: ".").last ?? "") : nil
            }, selected = hovered ?? context.state.compactSelection[id],
            focused = context.state.focusedValue?.hasPrefix(id + ".") == true
        let reveal = context.presentation.compactReveal[key] ?? 1
        if index == 55 {
            title(
                "Doughnut", "Explore each share by slice or legend.", in: rect, into: &list)
            let values = context.presentation.compactDonut
            let slices = [
                UIChartSlice("Design", values[0], color: .accent),
                UIChartSlice("Build", values[1], color: .syntaxNumber),
                UIChartSlice("Review", values[2], color: .syntaxString),
            ]
            UIDonutChart.draw(
                slices, id: id, in: body, selected: selected, focused: focused,
                reveal: reveal, into: &list)
        } else if index == 56 {
            title(
                "Gauge", "A live value, with meaningful thresholds.", in: rect, into: &list)
            UIGauge.draw(
                context.state.compactUpdated.contains("gauge") ? 94 : 72, label: "Capacity used",
                id: id, in: body, shown: context.presentation.compactGauge, reveal: reveal,
                into: &list)
        } else if index == 57 {
            title(
                "Sparkline tile", "A trend you can inspect point by point.", in: rect,
                into: &list)
            UISparkline.draw(
                context.presentation.compactSpark.isEmpty
                    ? sparkValues(updated: context.state.compactUpdated.contains("spark"))
                    : context.presentation.compactSpark, label: "Completed work",
                value: context.presentation.compactNumber, id: id, in: body, selected: selected,
                focused: focused, reveal: reveal, into: &list)
        } else {
            title("Heatmap", "Explore the matrix with arrow keys.", in: rect, into: &list)
            UIHeatmap.draw(
                rows: ["Mon", "Tue", "Wed", "Thu", "Fri"],
                columns: ["08", "09", "10", "11", "12", "13", "14", "15"],
                values: context.presentation.compactHeat.isEmpty
                    ? heatValues(updated: context.state.compactUpdated.contains("heat"))
                    : context.presentation.compactHeat, id: id, in: body, selected: selected,
                focused: focused, reveal: reveal, into: &list)
        }
        UIControls.button(
            "Update data", in: Rect(rect.x + cardInset, rect.y + 230, 130, 30),
            state: interaction("compact.update." + key, state: context.state),
            pressProgress: context.presentation.presses["compact.update." + key],
            hoverProgress: context.presentation.hovers["compact.update." + key],
            action: .choose, value: "compact.update." + key, into: &list)
    }

    static func renderStatCards(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title("Stat cards", "Measured values, meaningful changes.", in: rect, into: &list)
        let body = dataBody(index, width: context.width, scroll: context.scroll),
            w = (body.width - 12) / 2,
            progress =
                context.presentation.reduceMotion
                ? 1
                : context.state.statAt.map {
                    min(1, max(0, (context.presentation.time - $0) / 0.8))
                } ?? 1
        let metricValues: [Double] = context.state.statUpdated ? [14_810, 94] : [12_480, 120]
        for metric in metricValues.indices {
            let
                values = metricValues[metric],
                trend =
                    context.presentation.statTrends.indices.contains(metric)
                    ? context.presentation.statTrends[metric]
                    : statTrend(metric, updated: context.state.statUpdated)
            UIStatCard.draw(
                label: metric == 0 ? "Revenue" : "Latency", value: values, trend: trend,
                lowerIsBetter: metric == 1, id: "data.stat.\(metric)",
                in: Rect(body.x + Double(metric) * (w + 12), body.y, w, 142),
                previous: context.state.statPrevious[metric], numberProgress: progress,
                reveal: context.presentation.compactReveal["stats"] ?? 1,
                color: metric == 0 ? .accent : .success, into: &list)
        }
        UIControls.button(
            "Update metrics", in: Rect(rect.x + cardInset, rect.y + 230, 150, 30), action: .choose,
            value: "data.stats.update", into: &list)
    }

    static func renderAvatarsAndPresence(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Avatars and presence", "Fan out with the pointer or keyboard.", in: rect,
            into: &list)
        let body = dataBody(index, width: context.width, scroll: context.scroll)
        for i in 0..<3 {
            let presence = UIPresence.allCases[(i + context.state.presencePhase) % 3],
                person = UIAvatarPerson(avatarPeople[i].name, presence: presence),
                x = body.x + body.width / 2 + Double(i - 1) * 78 - 20
            UIAvatar.draw(
                person, id: "data.person.\(i)", in: Rect(x, body.y, 40, 40), into: &list)
            list.commands.append(
                .centerText(
                    Rect(x - 15, body.y + 44, 70, 18), presence.rawValue, 11, .muted, false)
            )
        }
        UIAvatarStack.draw(
            avatarPeople, limit: 3, caption: "5 people editing", id: "data.avatars",
            in: Rect(body.x, body.y + 80, body.width, 60),
            spread: context.presentation.avatarSpread,
            focused: context.state.focusedValue == "data.avatars", into: &list)
        UIControls.button(
            "Cycle presence", in: Rect(rect.x + cardInset, rect.y + 230, 150, 30), action: .choose,
            value: "data.presence", into: &list)
    }

    static func renderActivityTimeline(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Activity timeline", "Grouped history, with room for context.", in: rect,
            into: &list)
        let body = dataBody(index, width: context.width, scroll: context.scroll)
        UIActivityTimeline.draw(
            context.state.timeline, id: "data.event", in: body,
            scroll: context.state.timelineScroll,
            at: context.presentation.time, reduceMotion: context.presentation.reduceMotion,
            into: &list)
        var history = HitRegion(
            body, .choose, "data.timeline.viewport",
            accessibility: .init(
                label: "Activity timeline, \(context.state.timeline.items.count) events",
                role: .group))
        history.accessibility.help =
            "Use Up, Down, Page Up, Page Down, Home or End to explore history. Tab moves to the next control."
        list.hits.append(history)
        if UIControls.showsFocusOutlines, context.state.focusedValue == history.value {
            list.commands.append(.roundedStroke(body.inset(1), 6, 2, .accent))
        }
        UIControls.scrollIndicator(
            in: body,
            contentHeight: UIActivityTimeline.contentHeight(
                context.state.timeline, width: body.width, at: context.presentation.time,
                reduceMotion: context.presentation.reduceMotion),
            scroll: context.state.timelineScroll,
            into: &list)
        UIControls.button(
            "Add event", in: Rect(rect.x + cardInset, rect.y + 230, 120, 30), action: .choose,
            value: "data.timeline.add", into: &list)
        UIControls.button(
            "Remove latest", in: Rect(rect.x + 148, rect.y + 230, rect.width - 168, 30),
            state: context.state.timeline.items.isEmpty ? .disabled : .normal,
            action: context.state.timeline.items.isEmpty ? nil : .choose,
            value: "data.timeline.remove", into: &list)
    }

    static func renderScatterBubble(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        let key = ["bubble", "bars", "calendar"][index - 62], id = "more." + key,
            body = moreBody(index, width: context.width, scroll: context.scroll),
            focused = context.state.focusedValue == id
        let
            hover = context.state.hoveredValue.flatMap {
                $0.hasPrefix(id + ".") ? Int($0.split(separator: ".").last ?? "") : nil
            },
            selected =
                key == "bubble"
                ? context.state.bubbleHover ?? context.state.moreSelected[id]
                : hover ?? context.state.moreSelected[id],
            reveal = context.presentation.compactReveal[key] ?? 1
        if index == 62 {
            title(
                "Scatter / bubble", "Inspect points, sizes and groups.", in: rect,
                into: &list)
            UIBubbleChart.draw(
                bubblePoints(updated: context.state.moreUpdated.contains(key)), id: id, in: body,
                selected: selected, focused: focused, reveal: reveal,
                emphasis: context.presentation.bubbleEmphasis, xLabel: "Requests", yLabel: "Score",
                into: &list)
        } else if index == 63 {
            title(
                "Bar list", "Ranked values stay visible as bars grow.", in: rect,
                into: &list)
            UIBarList.draw(
                rankedItems(updated: context.state.moreUpdated.contains(key)), id: id, in: body,
                selected: selected, focused: focused, reveal: reveal,
                widths: context.presentation.barWidths.isEmpty
                    ? nil : context.presentation.barWidths,
                into: &list)
        } else {
            title(
                "Calendar heatmap", "A real date behind every contribution.", in: rect,
                into: &list)
            contributionCalendar(updated: context.state.moreUpdated.contains(key)).draw(
                id: id, in: body, selected: selected, focused: focused, reveal: reveal,
                scroll: context.state.calendarScroll, into: &list)
        }
        UIControls.button(
            "Update data", in: Rect(rect.x + cardInset, rect.y + 230, 130, 30), action: .choose,
            value: "more.update." + key, into: &list)
    }

    static func renderAgentCards(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        agentCard(
            index, in: rect, state: context.state, presentation: context.presentation, into: &list)
    }

    static func renderTagsOverTime(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        let firstControl = list.hits.count
        tagsOverTimeExample(
            in: rect, state: context.state, presentation: context.presentation, into: &list)
        for i in firstControl..<list.hits.count
        where list.hits[i].value == "charts.tags.width" {
            list.hits[i].keyboardID = "slider:charts.tags.width"
        }
    }

    static func renderDatePorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.datePorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            nativeEditors: context.options.nativeField, viewport: context.viewport,
            focused: context.state.focusedValue,
            hovered: context.state.hoveredValue, into: &list)
    }

    static func renderDiagramPorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.diagramPorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            nativeSearch: context.options.nativeRowSearch, focused: context.state.focusedValue,
            hovered: context.state.hoveredValue, into: &list)
    }

    static func renderCollaborationPorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.collaborationPorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            nativeInputs: context.options[.collaboration], focused: context.state.focusedValue,
            hovered: context.state.hoveredValue, into: &list)
    }

    static func renderOverlayPorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.overlayPorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            nativeInputs: context.options[.overlays], focused: context.state.focusedValue,
            hovered: context.state.hoveredValue, into: &list)
    }

    static func renderPagePorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.pagePorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            nativeInputs: context.options[.pages], focused: context.state.focusedValue,
            hovered: context.state.hoveredValue, into: &list)
    }

    static func renderMapRunPorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.mapRunPorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            focused: context.state.focusedValue, hovered: context.state.hoveredValue, into: &list)
    }

    static func renderLayoutPorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.layoutPorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            nativeInputs: context.options[.layout], focused: context.state.focusedValue,
            hovered: context.state.hoveredValue, into: &list)
    }

    static func renderMediaPorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.mediaPorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            focused: context.state.focusedValue, hovered: context.state.hoveredValue, into: &list)
    }

    static func renderDataPorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.dataPorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            nativeInputs: context.options[.data], focused: context.state.focusedValue,
            hovered: context.state.hoveredValue, into: &list)
    }

    static func renderShowcasePorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.showcasePorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            focused: context.state.focusedValue, hovered: context.state.hoveredValue, into: &list)
    }

    static func renderContainerPorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.containerPorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            nativeInputs: context.options[.containers], focused: context.state.focusedValue,
            hovered: context.state.hoveredValue, into: &list)
    }

    static func renderFormWorkflows(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.formWorkflows.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            nativeInputs: context.options[.forms], focused: context.state.focusedValue,
            hovered: context.state.hoveredValue, into: &list)
    }

    static func renderCompositePorts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        context.state.compositePorts.draw(
            index,
            in: Rect(rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2), rect.height),
            nativeInputs: context.options[.composite], focused: context.state.focusedValue,
            hovered: context.state.hoveredValue, into: &list)
    }

    static func renderCatalogCharts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        catalogCard(
            index, in: rect, state: context.state, presentation: context.presentation, into: &list)
    }

    static func renderInferenceCharts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        inferenceCard(
            index, in: rect, state: context.state, presentation: context.presentation, into: &list)
    }

    static func renderStatisticsCharts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        statisticsCard(
            index, in: rect, state: context.state, presentation: context.presentation, into: &list)
    }

    static func renderDistributionCharts(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        distributionCard(
            index, in: rect, state: context.state, presentation: context.presentation, into: &list)
    }

    static func renderNetworkGraph(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        let state = context.state
        let body = graphBody(72, width: context.width, scroll: context.scroll)
        title("Network graph",
            state.networkStress == nil ? "Drag a node and inspect its connections." : "Drag a group or node. Click a group to zoom.",
            in: rect, into: &list)
        if let stress = state.networkStress {
            stress.draw(id: "graphs.network", in: body, into: &list)
        } else {
            state.network.draw(id: "graphs.network", in: body,
                focused: state.focusedValue == "graphs.network", into: &list)
        }
        drawNetworkControls(state, in: Rect(rect.x + cardInset, rect.y + 326, rect.width - cardInset * 2, 32),
            poppedOut: false, into: &list)
    }

    public static func drawNetworkControls(_ state: UILibraryState, in rect: Rect, poppedOut: Bool, into list: inout DisplayList) {
        let count = state.networkStress?.count
        let controls: [(String, String, String, Double, Bool)] = [
            ("Shuffle", "shuffle", "Shuffle network graph", 74, true),
            ("−", "smaller", "Fewer graph nodes", 36, count != nil),
            ("+", "larger", "More graph nodes", 36, count != UILibraryNetworkStress.maximum),
            (state.networkStressRunning ? "Stop" : "Stress", "stress", "Run or stop graph stress test", 68, true),
            ("Fit", "fit", "Fit the graph to the viewport", 48, count != nil),
            ("Reset", "reset", "Reset network graph", 62, count != nil),
        ] + (poppedOut ? [] : [("Pop out", "popout", "Open stress graph in a separate window", 76, true)])
        var x = rect.x, y = rect.y
        for (title, suffix, label, width, enabled) in controls {
            if x > rect.x, x + width > rect.x + rect.width { x = rect.x; y += rect.height + 5 }
            let id = "graphs.network." + suffix
            UIControls.button(
                title, in: Rect(x, y, width, rect.height),
                state: enabled ? interaction(id, state: state) : .disabled,
                action: .choose, value: id, accessibilityLabel: label, into: &list)
            x += width + 5
        }
    }

    static func renderProcessFlow(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Process flow", "Run a workflow; move around its canvas.", in: rect, into: &list
        )
        var flow = context.state.processFlow
        let body = graphBody(73, width: context.width, scroll: context.scroll)
        flow.prepare(in: body)
        flow.draw(
            id: "graphs.flow", in: body, at: context.presentation.hintTime,
            reducedMotion: context.presentation.reduceMotion, focused: context.state.focusedValue,
            into: &list)
        if UIControls.showsFocusOutlines, context.state.focusedValue == "graphs.flow.canvas" {
            list.commands.append(
                .roundedStroke(flow.canvasRect(in: body).inset(1), 7, 2, .accent))
        }
        list.text(
            "Drag nodes or canvas. ⌘+scroll / pinch to zoom.", rect.x + cardInset, rect.y + 344,
            rect.width - cardInset * 2, size: 10, ink: .muted)
    }

    static func renderWorkflowQueue(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Workflow queue", "Concurrent jobs, capacity, retries and approvals.", in: rect,
            into: &list)
        let body = graphBody(74, width: context.width, scroll: context.scroll),
            waiting = !context.state.workflow.waiting.isEmpty
        UIWorkflowDiagram.draw(
            context.state.workflow, id: "graphs.workflow", in: body,
            selectedJob: context.state.selectedWorkflowJob,
            reducedMotion: context.presentation.reduceMotion, into: &list)
        if UIControls.showsFocusOutlines, context.state.focusedValue == "graphs.workflow" {
            list.commands.append(.roundedStroke(body.inset(1), 6, 2, .accent))
        }
        UIControls.button(
            "Approve", in: Rect(rect.x + rect.width - 164, rect.y + 18, 72, 30),
            variant: .secondary,
            state: waiting
                ? interaction("graphs.workflow.approve", state: context.state) : .disabled,
            action: .choose, value: "graphs.workflow.approve", into: &list)
        UIControls.button(
            "Reject", in: Rect(rect.x + rect.width - 84, rect.y + 18, 64, 30),
            variant: .secondary,
            state: waiting
                ? interaction("graphs.workflow.reject", state: context.state) : .disabled,
            action: .choose, value: "graphs.workflow.reject", into: &list)
        let
            controls = [
                ("Add job", "enqueue"),
                (context.state.workflow.paused ? "Resume" : "Pause", "pause"), ("Step", "step"),
                ("Reset", "reset"),
            ], w = (rect.width - 64) / 4
        for (i, control) in controls.enumerated() {
            UIControls.button(
                control.0, in: Rect(rect.x + cardInset + Double(i) * (w + 8), rect.y + 344, w, 32),
                variant: .secondary,
                state: interaction("graphs.workflow." + control.1, state: context.state),
                action: .choose, value: "graphs.workflow." + control.1, into: &list)
        }
        list.text(
            "← / → inspect · Space adds · Enter approves", rect.x + cardInset, rect.y + 382,
            rect.width - cardInset * 2, size: 10, ink: .muted)
    }

    static func renderReviewStateMachine(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "State diagram", "Events, guards and remembered history.", in: rect, into: &list
        )
        UIStateDiagram.draw(
            context.state.reviewMachine, id: "state.diagram",
            in: stateDiagramBody(width: context.width, scroll: context.scroll),
            at: context.presentation.hintTime,
            reducedMotion: context.presentation.reduceMotion,
            focused: context.state.focusedValue == "state.diagram", into: &list)
        let events = context.state.reviewMachine.availableEvents + ["Reset"], gap = 8.0,
            w = min(
                120,
                (rect.width - cardInset * 2 - Double(events.count - 1) * gap) / Double(events.count)
            )
        for (i, event) in events.enumerated() {
            let id = "state.event." + event
            UIControls.button(
                event, in: Rect(rect.x + cardInset + Double(i) * (w + gap), rect.y + 292, w, 32),
                variant: event == "Reset" ? .secondary : .primary,
                state: interaction(id, state: context.state), action: .choose, value: id,
                into: &list)
        }
        let
            current =
                context.state.reviewMachine.node(context.state.reviewMachine.current)?.label
                ?? context.state.reviewMachine.current,
            status = current + " · submissions \(context.state.reviewMachine.context.attempts)"
        list.text(status, rect.x + cardInset, rect.y + 340, rect.width - cardInset * 2, size: 11)
        list.hits.append(
            HitRegion(
                Rect(rect.x + cardInset, rect.y + 338, rect.width - cardInset * 2, 18),
                .feedbackStatus,
                status, accessibility: .init(label: "Review state")))
        let trace =
            context.state.reviewMachine.trace.last.map {
                $0.event + " · " + (context.state.reviewMachine.node($0.from)?.label ?? $0.from)
                    + " → " + (context.state.reviewMachine.node($0.to)?.label ?? $0.to)
            } ?? "The first review requests edits; the next can finish."
        list.text(
            trace, rect.x + cardInset, rect.y + 362, rect.width - cardInset * 2, size: 10,
            ink: .muted)
    }

    static func renderWaterfall(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        let chart = ComparisonChart.allCases[index - 67], key = chart.rawValue, id = "more." + key,
            body = comparisonBody(index, width: context.width, scroll: context.scroll),
            updated = context.state.moreUpdated.contains(key),
            focused = context.state.focusedValue == id
        let
            hover = context.state.hoveredValue.flatMap {
                $0.hasPrefix(id + ".") ? Int($0.split(separator: ".").last ?? "") : nil
            },
            selected =
                chart == .radar
                ? context.state.radarHover ?? context.state.moreSelected[id]
                : hover ?? context.state.moreSelected[id]
        let reveal = context.presentation.compactReveal[key] ?? 1,
            shown = context.presentation.comparisonValues[key]
        let visible = chartBodyVisible(body, height: context.height)
        switch chart {
        case .waterfall:
            title("Waterfall", "See how changes build a total.", in: rect, into: &list)
            if visible {
                UIWaterfallChart.draw(
                    waterfallItems(updated: updated), id: id, in: body, selected: selected,
                    focused: focused, reveal: reveal, shown: shown, into: &list)
            }
        case .radar:
            title("Radar", "Compare profiles across the same axes.", in: rect, into: &list)
            if visible {
                UIRadarChart.draw(
                    axes: radarAxes, series: radarSeries(updated: updated), maximum: 100,
                    id: id, in: body, selected: selected, focused: focused, reveal: reveal,
                    shown: shown, into: &list)
            }
        case .funnel:
            title(
                "Funnel", "Follow conversion from one step to the next.", in: rect,
                into: &list)
            if visible {
                let fractions = shown.map { values in
                    values.map { $0 / max(1, values.first ?? 1) }
                }
                UIFunnelChart.draw(
                    funnelSteps(updated: updated), id: id, in: body, selected: selected,
                    focused: focused, reveal: reveal, shown: fractions, into: &list)
            }
        case .bullet:
            title(
                "Bullet", "Compare actual values with their targets.", in: rect, into: &list
            )
            if visible {
                UIBulletChart.draw(
                    bulletRows(updated: updated), id: id, in: body, selected: selected,
                    focused: focused, reveal: reveal, shown: shown, into: &list)
            }
        }
        UIControls.button(
            "Update data", in: Rect(rect.x + cardInset, rect.y + 344, 130, 32), action: .choose,
            value: "more.update." + key, into: &list)
    }

    static func renderFileTree(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        let json = index == 66, model = json ? context.state.jsonTree : context.state.fileTree,
            id = json ? "hierarchy.json" : "hierarchy.files",
            toolbar = hierarchyToolbar(json, width: context.width, scroll: context.scroll),
            viewport = hierarchyViewport(json, width: context.width, scroll: context.scroll)
        title(
            json ? "JSON viewer" : "File tree",
            json
                ? "Typed values, expandable branches and exact paths."
                : "Search, navigate, open and rename.", in: rect, into: &list)
        let search = Rect(
            toolbar.x, toolbar.y, toolbar.width - (json ? 112 : 0), toolbar.height)
        _ = UIControls.search(
            in: search, hasQuery: !model.query.isEmpty,
            focused: context.state.focusedValue == id + ".search", clearValue: id + ".clear",
            into: &list)
        list.hits.append(
            HitRegion(
                Rect(search.x, search.y, max(0, search.width - 36), search.height), .choose,
                id + ".search",
                accessibility: .init(
                    label: json ? "Filter JSON keys" : "Search files",
                    hidden: true)))
        if !context.options.nativeField {
            let searchText =
                if !model.query.isEmpty {
                    model.query
                } else if json {
                    "Filter keys…"
                } else {
                    "Search files…"
                }
            list.text(
                searchText,
                search.x + 36, search.y + 9, max(0, search.width - 76), size: 13,
                ink: model.query.isEmpty ? .muted : .text)
        }
        if json {
            let allClosed = model.expanded.filter { !$0.isEmpty }.isEmpty
            UIControls.button(
                allClosed ? "Expand all" : "Collapse all",
                in: Rect(toolbar.x + toolbar.width - 104, toolbar.y, 104, 36),
                action: .choose, value: "hierarchy.json.all", into: &list)
        }
        UIHierarchyView.draw(
            model, id: id, in: viewport,
            scroll: json ? context.state.jsonTreeScroll : context.state.fileTreeScroll,
            progress: json
                ? context.presentation.jsonTreeProgress : context.presentation.fileTreeProgress,
            json: json, horizontal: json ? context.state.jsonHorizontal : 0,
            focused: context.state.focusedValue == id, guides: true,
            editing: json ? nil : context.state.hierarchyEditing, into: &list)
        UIControls.scrollIndicator(
            in: viewport,
            contentHeight: UIHierarchyView.height(
                model,
                progress: json
                    ? context.presentation.jsonTreeProgress : context.presentation.fileTreeProgress,
                json: json),
            scroll: json ? context.state.jsonTreeScroll : context.state.fileTreeScroll,
            into: &list)
        let status = json ? context.state.jsonPathStatus : context.state.hierarchyStatus
        list.text(
            status, rect.x + cardInset, rect.y + 372, rect.width - cardInset * 2, size: 10,
            ink: .muted)
        list.hits.append(
            HitRegion(
                Rect(rect.x + cardInset, rect.y + 370, rect.width - cardInset * 2, 24),
                .feedbackStatus,
                status, accessibility: .init(label: json ? "JSON path status" : "Tree status")))
    }

    static func renderSectionMenu(
        _ context: GalleryRenderContext, _ index: Int, _ rect: Rect, _ list: inout DisplayList
    ) {
        title(
            "Section menu", "Expand a section and choose a destination.", in: rect,
            into: &list)
        sectionMenuExample(state: context.state, in: rect, into: &list)
    }

}
