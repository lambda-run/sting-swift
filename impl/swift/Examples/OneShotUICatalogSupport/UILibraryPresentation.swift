import StingRender
@testable import OneShotUI
import Foundation
import StingProtocol

/// Presentation is separate from semantic state. Screenshots can sample the
/// exact native transitions at a deterministic time without running a timer.
public struct UILibraryPresentation: Sendable {
    public var notifications: Double?
    public var autosave: Double?
    public var selection: Double?
    /// Retain outgoing controls until their springs settle, independently for each surface.
    public struct Interactions: Sendable {
        fileprivate var presses: [String: Double] = [:]
        fileprivate var hovers: [String: Double] = [:]
        public init() {}
    }
    public private(set) var interactions = Interactions()
    public var presses: [String: Double] { interactions.presses }
    public var hovers: [String: Double] { interactions.hovers }
    public var success = 1.0
    public var time = 0.0
    public var reduceMotion = false
    public var hintTime = 0.0
    public var fileTreeProgress: [String: Double] = [:]
    public var jsonTreeProgress: [String: Double] = [:]
    public var navigationProgress: [String: Double] = [:]
    public var navigationSelectionY: Double?
    public var traceCollapse: [String: Double] = [:]
    public var comparisonValues: [String: [Double]] = [:]
    public var bubbleEmphasis: [Double] = []
    public var barWidths: [Double] = []
    public var avatarSpread = 0.0
    public var statTrends: [[Double]] = []
    public var compactReveal: [String: Double] = [:]
    public var sankeyLinkOpacities: [Double] = []
    public var confidenceProgress: [Double] = []
    public var installManagerPosition = 0.0
    public var thinkingOpen: Double?
    public var agentPlanProgress: Double?
    public var permissionHeight: Double?
    public var permissionAlwaysPosition: Double?
    public var predictionPosition = 1.0
    public var forecastRangePosition = 1.0
    public var treemapAutoPosition = 0.0
    public var sparkLivePosition = 1.0
    public var compactDonut: [Double] = [48, 32, 20]
    public var compactGauge = 72.0
    public var compactSpark: [Double] = []
    public var compactNumber = 450.0
    public var compactHeat: [[Double]] = []
    public var bannerHeight: Double?
    public var bannerProgress: Double?
    public var deltaScale = 1.0
    public var taskPositions: [String: Double] = [:]
    public var taskChecks: [String: Double] = [:]
    public var sortPositions: [String: Double] = [:]
    public var paginationX: Double?
    public var wizardReveal = 1.0
    public var wizardLines: [Int: Double] = [:]
    public var drawerProgress: Double?
    public var drawerDrag = 0.0
    public var checks: [String: Double] = [:]
    public var tableRows: [String: Double] = [:]
    public var tabSelection: Double?
    public var hexSuccess = 1.0
    public var editorSuccess = 1.0
    public var quantity: Double?
    public var ratingFill: [Int: Double] = [:]
    public var sliderPress: [String: Double] = [:]
    public var priceLower: Double?
    public var priceUpper: Double?
    public var tagReveals: [String: Double] = [:]
    public var labelReveals: [String: Double] = [:]
    public var codeOffsets: [Int: Double] = [:]
    public var codeErrorOffset = 0.0
    public var codeErrorEntrance = 1.0
    public var passwordChecks: [Int: Double] = [:]
    public var colorPop = 1.0
    public var skeletonReveal = 1.0
    public var accordionPositions: [String: Double] = [:]
    public var phonePop = 1.0
    public var currencyPop = 1.0
    public init() {}
    public init(
        state: UILibraryState, pressed: String? = nil, hovered: String? = nil, at time: Double,
        motion: inout ControlMotion, reduceMotion: Bool = false,
        visibleComponents: Set<Int>? = nil, previous: Interactions = .init()
    ) {
        self.time = time
        self.hintTime = time
        self.reduceMotion = reduceMotion
        func visible(_ ids: Int...) -> Bool {
            guard let visibleComponents else { return true }
            return ids.contains { visibleComponents.contains($0) }
        }
        if visible(65) {
            for entry in state.fileTree.document.entries where entry.folder {
                fileTreeProgress[entry.id] = motion.value(
                    state.fileTree.expanded.contains(entry.id) ? 1 : 0,
                    for: "hierarchy.file." + entry.id, style: .init(response: 0.4, damping: 0.9))
            }
        }
        if visible(66) {
            for entry in state.jsonTree.document.entries where entry.folder {
                jsonTreeProgress[entry.id] = motion.value(
                    state.jsonTree.expanded.contains(entry.id) ? 1 : 0,
                    for: "hierarchy.json." + entry.id, style: .init(response: 0.32, damping: 0.9))
            }
        }
        for chart in UILibrary.ComparisonChart.allCases {
            let key = chart.rawValue
            if let id = UILibrary.chartComponentIDs[key], !visible(id) { continue }
            comparisonValues[key] = UILibrary.comparisonTargets(
                chart, updated: state.moreUpdated.contains(key)
            ).enumerated().map {
                motion.value($0.element, for: "comparison." + key + ".\($0.offset)", style: .gentle)
            }
        }
        if visible(62) {
            let bubbleSelected = state.bubbleHover ?? state.moreSelected["more.bubble"]
            for i in 0..<12 {
                bubbleEmphasis.append(
                    motion.value(
                        bubbleSelected == i ? 1 : 0, for: "more.bubble.emphasis.\(i)",
                        style: .init(response: 0.3, damping: 0.7)))
            }
        }
        if visible(63) {
            for (i, fraction) in UIBarList.fractions(
                UILibrary.rankedItems(updated: state.moreUpdated.contains("bars"))
            ).enumerated() {
                barWidths.append(motion.value(fraction, for: "more.bar.width.\(i)", style: .gentle))
            }
        }
        if visible(60) {
            avatarSpread = motion.value(
                hovered == "data.avatars" || state.focusedValue == "data.avatars" ? 1 : 0,
                for: "data.avatar.fan", style: .init(response: 0.35, damping: 0.7))
        }
        if visible(59) {
            for metric in 0..<2 {
                var values: [Double] = []
                for (index, target) in UILibrary.statTrend(metric, updated: state.statUpdated)
                    .enumerated()
                {
                    values.append(
                        motion.value(target, for: "data.stat.\(metric).\(index)", style: .gentle))
                }
                statTrends.append(values)
            }
        }
        if visible(85) {
            forecastRangePosition = motion.value(
                Double([7, 30, 90].firstIndex(of: state.catalog.range) ?? 1),
                for: "catalog.forecast.range", style: .gentle)
        }
        if visible(84) {
            treemapAutoPosition = motion.value(
                state.catalog.treemapAuto ? 1 : 0, for: "catalog.treemap.auto", style: .gentle)
        }
        if visible(87) {
            sparkLivePosition = motion.value(
                state.catalog.live ? 1 : 0, for: "catalog.sparks.live", style: .gentle)
        }
        if visible(81) {
            predictionPosition = motion.value(
                state.statistics.prediction ? 1 : 0, for: "regression.prediction", style: .gentle)
        }
        for id in [
            "donut", "gauge", "spark", "heat", "stats", "bubble", "bars", "calendar", "sankey",
        ] + UILibrary.comparisonKeys + UILibrary.distributionKeys + UILibrary.inferenceKeys
            + UILibrary.catalogKeys
        {
            if let component = UILibrary.chartComponentIDs[id], !visible(component) { continue }
            compactReveal[id] = UILibrary.chartReveal(
                since: state.compactSeen[id], at: time, reduced: reduceMotion)
        }
        if visible(93) {
            let sankeySelection = state.sankeyHover ?? state.sankeySelection
            sankeyLinkOpacities = UILibrary.sankey.links.indices.map {
                motion.value(
                    UILibrary.sankey.opacity(of: $0, selection: sankeySelection),
                    for: "sankey.opacity.\($0)", style: .init(response: 0.22, damping: 1))
            }
        }
        if visible(94) {
            confidenceProgress = state.confidenceFields.enumerated().map {
                motion.value(
                    $0.element.chosen == nil ? 0 : 1, for: "confidence.confirm.\($0.offset)",
                    style: .init(response: 0.3, damping: 0.8))
            }
        }
        if visible(96) {
            installManagerPosition = motion.value(
                Double(state.installCommand.manager.index), for: "install.manager", style: .gentle)
        }
        if visible(100) {
            permissionAlwaysPosition = motion.value(
                state.permissionRequest.always ? 1 : 0, for: "permission.always", style: .gentle)
        }
        if visible(97) {
            agentPlanProgress = motion.value(
                state.agentPlan.plan.progress, for: "agent.plan.progress", style: .gentle)
        }
        if visible(92) {
            thinkingOpen = motion.value(
                state.thinking.isOpen ? 1 : 0, for: "thinking.open", style: .gentle)
        }
        if visible(55) {
            compactDonut = UILibrary.donutValues(updated: state.compactUpdated.contains("donut"))
                .enumerated().map {
                    motion.value($0.element, for: "compact.donut.\($0.offset)", style: .gentle)
                }
        }
        if visible(56) {
            compactGauge = motion.value(
                state.compactUpdated.contains("gauge") ? 94 : 72, for: "compact.gauge.value",
                style: .gentle)
        }
        if visible(57) {
            compactSpark = UILibrary.sparkValues(updated: state.compactUpdated.contains("spark"))
                .enumerated().map {
                    motion.value($0.element, for: "compact.spark.\($0.offset)", style: .gentle)
                }
            compactNumber = motion.value(
                state.compactUpdated.contains("spark") ? 620 : 450, for: "compact.spark.number",
                style: .gentle)
        }
        if visible(58) {
            let heatTargets = UILibrary.heatValues(updated: state.compactUpdated.contains("heat"))
            compactHeat = heatTargets.enumerated().map { row, values in
                values.enumerated().map { column, target in
                    motion.value(target, for: "compact.heat.\(row).\(column)", style: .gentle)
                }
            }
        }
        if visible(54) {
            bannerProgress = motion.value(
                state.bannerOpen ? 1 : 0, for: "banner.open", style: UIBanner.motionStyle)
        }
        if visible(53) {
            deltaScale = min(
                1.15,
                max(
                    0.85,
                    1 - 0.15
                        * (Double(state.deltaRevision)
                            - motion.value(
                                Double(state.deltaRevision), for: "delta.pop",
                                style: .init(response: 0.35, damping: 0.5)))))
        }
        if visible(50) {
            for (index, item) in state.tasks.items.enumerated() {
                taskPositions[item.id] = motion.value(
                    Double(index) * 38, for: "task.position." + item.id, style: .gentle)
                taskChecks[item.id] = motion.value(
                    item.done ? 1 : 0, for: "task.check." + item.id, style: .press)
            }
        }
        if visible(51) {
            for (index, item) in state.sortable.items.enumerated() {
                sortPositions[item.id] = motion.value(
                    state.sortDragging == item.id
                        ? state.sortDragY ?? Double(index) * 38 : Double(index) * 38,
                    for: "sort.position." + item.id, style: .gentle,
                    snap: state.sortDragging == item.id
                )
            }
        }
        if visible(49) {
            wizardReveal = min(
                1,
                max(
                    0,
                    1
                        - abs(
                            Double(state.wizard.revision)
                                - motion.value(
                                    Double(state.wizard.revision), for: "wizard.description",
                                    style: .gentle))))
            for index in 0..<2 {
                wizardLines[index] = motion.value(
                    index < state.wizard.current ? 1 : 0, for: "wizard.line.\(index)",
                    style: .gentle)
            }
        }
        drawerProgress = motion.value(
            state.drawerOpen ? 1 : 0, for: "drawer.open", style: UISheet.motionStyle)
        drawerDrag = motion.value(
            state.drawerDrag, for: "drawer.drag", style: .press, snap: state.drawerDragging)
        if visible(39) {
            phonePop =
                1 - 0.15
                * min(
                    1,
                    abs(
                        Double(state.phone.revision)
                            - motion.value(
                                Double(state.phone.revision), for: "phone.country.pop",
                                style: .press)))
        }
        if visible(40) {
            currencyPop =
                1 - 0.15
                * min(
                    1,
                    abs(
                        Double(state.currency.revision)
                            - motion.value(
                                Double(state.currency.revision), for: "currency.code.pop",
                                style: .press
                            )))
        }
        if visible(38) {
            for item in state.accordion.items {
                accordionPositions[item.id] = motion.value(
                    state.accordion.open.contains(item.id) ? 1 : 0,
                    for: UIAccordion.focusID("library.faq", item.id), style: UIAccordion.motionStyle
                )
            }
        }
        if visible(37) {
            skeletonReveal = min(
                1,
                max(
                    0,
                    motion.value(
                        state.skeletonReady ? 1 : 0, for: "skeleton.reveal", style: .gentle)
                ))
        }
        if visible(34) {
            let count = UIPasswordChecks(state.password).count
            for index in 0..<4 {
                passwordChecks[index] = motion.value(
                    index < count ? 1 : 0, for: "password.check.\(index)", style: .gentle)
            }
        }
        if visible(35) {
            colorPop =
                1 - 0.15
                * min(
                    1,
                    abs(
                        Double(state.colorRevision)
                            - motion.value(
                                Double(state.colorRevision), for: "color.pop", style: .press)
                    ))
        }
        if visible(30) {
            codeOffsets = UIOneTimeCodeField.celebration(
                at: time, completedAt: state.codeSuccessBegan, reduceMotion: reduceMotion)
            codeErrorOffset = UIOneTimeCodeField.rejectionOffset(
                at: time, began: state.codeFailureBegan, reduceMotion: reduceMotion)
            codeErrorEntrance = UIOneTimeCodeField.errorEntrance(
                at: time, began: state.codeFailureBegan, reduceMotion: reduceMotion)
        }
        if visible(28) {
            for tag in state.tags.values {
                tagReveals[tag] = motion.value(
                    1, for: "tag.reveal:" + tag, style: .gentle, initial: 0)
            }
        }
        if visible(29) {
            for option in state.labels.selectedOptions {
                labelReveals[option.id] = motion.value(
                    1, for: "label.reveal:" + option.id, style: .gentle, initial: 0)
            }
        }
        if visible(27) {
            priceLower = motion.value(
                state.priceRange.lower, for: "price.lower", style: .gentle,
                snap: state.draggedSlider != nil)
            priceUpper = motion.value(
                state.priceRange.upper, for: "price.upper", style: .gentle,
                snap: state.draggedSlider != nil)
        }
        for id in ["slider:input.volume", "slider:input.price.lower", "slider:input.price.upper"] {
            guard visible(id == "slider:input.volume" ? 26 : 27) else { continue }
            sliderPress[id] = motion.value(
                state.draggedSlider == id ? 1 : 0, for: id + ".press", style: .press)
        }
        if visible(24) {
            quantity = min(
                10,
                max(0, motion.value(Double(state.quantity), for: "input.quantity", style: .gentle)))
        }
        if visible(25) {
            for index in 1...5 {
                ratingFill[index] = motion.value(
                    state.rating >= index ? 1 : 0, for: "input.rating.\(index)", style: .press)
            }
        }
        if visible(2) {
            notifications = motion.value(state.notifications ? 1 : 0, for: "notifications")
            autosave = motion.value(state.autosave ? 1 : 0, for: "autosave")
            selection = motion.value(Double(state.selectedView), for: "selection")
        }
        if visible(0) {
            success = motion.value(state.saved ? 1 : 0, for: "save.success", style: .press)
        }
        if visible(19) {
            hexSuccess = motion.value(
                state.hexStatus == .saved ? 1 : 0, for: "hex.saved", style: .gentle)
        }
        if visible(18) {
            editorSuccess = motion.value(
                state.editorStatus == .saved ? 1 : 0, for: "editor.saved", style: .gentle)
        }
        if visible(14) {
            tabSelection = motion.value(
                Double(state.selectedTab) * 114, for: "tabs.selection", style: .gentle)
        }
        if visible(12) {
            for (i, row) in UILibrary.tableRows(state).enumerated() {
                tableRows[row.id] = motion.value(
                    Double(i) * 32, for: "table.row." + row.id, style: .gentle)
            }
        }
        for (id, on) in [
            ("check.email", state.emailUpdates), ("check.digest", state.weeklyDigest),
            ("billing.monthly", !state.billingYearly), ("billing.yearly", state.billingYearly),
            ("offline.indicator.connected", state.offlineIndicator.indicator.online),
        ] {
            guard visible(id == "offline.indicator.connected" ? 114 : 9) else { continue }
            checks[id] = motion.value(on ? 1 : 0, for: id, style: .press)
        }
        func sample(
            _ prior: [String: Double], active: String?, prefix: String, style: ControlSpring.Style
        ) -> [String: Double] {
            var values = prior
            if let active { values[active] = 0 }
            for id in values.keys {
                let value = motion.value(
                    id == active ? 1 : 0, for: prefix + id, style: style, initial: 0)
                values[id] = id == active || value != 0 ? value : nil
            }
            return values
        }
        interactions.presses = sample(
            previous.presses, active: pressed, prefix: "library.press.", style: .press)
        interactions.hovers = sample(
            previous.hovers, active: hovered, prefix: "library.hover.", style: .gentle)
    }
}
