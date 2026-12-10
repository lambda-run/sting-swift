import Foundation
import StingRender
import OneShotUI
import StingProtocol

extension UILibrary {
    // IDs remain stable for existing navigation, fixtures and native input routing.
    private static let catalogSections: [GallerySection] = [
        .init(
            id: "buttons", title: "Buttons",
            components: [
                .init(
                    0, "Buttons",
                    render: { context, index, rect, list in
                        buttons(
                            context.state, presentation: context.presentation, in: rect, into: &list
                        )
                    }),
                .init(41, "Like with burst", render: renderLikeWithBurst),
            ]),
        .init(
            id: "motion", title: "Motion",
            components: [
                .init(
                    104, "Motion playground", .motion, .full,
                    render: { context, index, rect, list in
                        motionPlaygroundExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    })
            ]),
        .init(
            id: "foundations", title: "Foundations",
            components: [
                .init(4, "Foundations", render: renderFoundations)
            ]),
        .init(
            id: "inputs", title: "Inputs",
            components: [
                .init(
                    1, "Validation", label: "Text field with validation", render: renderValidation),
                .init(2, "Selection", label: "Switch and segments", render: renderSelection),
                .init(8, "Model picker", label: "Combobox", render: renderModelPicker),
                .init(9, "Checkbox and radio", render: renderCheckboxAndRadio),
                .init(24, "Number stepper", render: renderNumberStepper),
                .init(25, "Rating", render: renderRating),
                .init(26, "Slider", render: renderSlider),
                .init(
                    107, "Slider with magnets", .fixed(360),
                    render: { context, index, rect, list in
                        magnetSliderExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(27, "Range slider", render: renderRangeSlider),
                .init(28, "Tag input", render: renderTagInput),
                .init(29, "Multi-select", render: renderMultiSelect),
                .init(30, "One-time code", render: renderOneTimeCode),
                .init(31, "Date picker", render: renderDatePicker),
                .init(32, "Date range picker", render: renderDateRangePicker),
                .init(121, "Calendar constraints", .component, render: renderDatePorts),
                .init(122, "Typed dates", .component, .full, render: renderDatePorts),
                .init(
                    123, "Date and time with a time zone", .component, .full,
                    render: renderDatePorts),
                .init(
                    106, "Month and year", .fixed(416),
                    render: { context, index, rect, list in
                        monthYearExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(33, "Time picker", render: renderTimePicker),
                .init(34, "Password input", label: "Password", render: renderPasswordInput),
                .init(35, "Colour picker", render: renderColourPicker),
                .init(36, "File input", label: "File upload", render: renderFileInput),
                .init(39, "Phone input", label: "Phone number", render: renderPhoneInput),
                .init(40, "Currency input", render: renderCurrencyInput),
                .init(
                    6, "Textarea",
                    render: { context, index, rect, list in
                        textArea(
                            context.state, presentation: context.presentation, in: rect,
                            nativeField: context.options.nativeField,
                            into: &list)
                    }),
            ]),
        .init(
            id: "forms", title: "Forms",
            components: [
                .init(
                    7, "Inline feedback",
                    render: { context, index, rect, list in
                        inlineFeedback(
                            context.state, presentation: context.presentation, in: rect, into: &list
                        )
                    }),
                .init(168, "Rich text editor", .component, .full, render: renderContainerPorts),
                .init(
                    108, "Signature pad", .fixed(signaturePadCardHeight),
                    render: { context, index, rect, list in
                        signaturePadExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }
                ),
                .init(169, "Mentions and commands", .component, render: renderContainerPorts),
                .init(151, "Address autocomplete", .component, render: renderCompositePorts),
                .init(
                    120, "Emoji picker", .component,
                    render: { context, index, rect, list in
                        emojiPickerExample(
                            in: rect, model: context.state.emojiPicker,
                            nativeEditor: context.options.nativeField,
                            focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    }),
                .init(162, "Form submission", .component, .full, render: renderFormWorkflows),
                .init(
                    118, "Async combobox", .component, .full,
                    render: { context, index, rect, list in
                        context.state.asyncOptions.drawCombo(
                            in: rect, focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue,
                            nativeInputs: context.options.nativeField ? [.city, .product] : [],
                            into: &list)
                    }),
                .init(
                    119, "Async multi-select", .component, .full,
                    render: { context, index, rect, list in
                        context.state.asyncOptions.drawMultiple(
                            in: rect, focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue,
                            nativeInputs: context.options.nativeField ? [.reviewers] : [],
                            into: &list)
                    }),
                .init(
                    163, "Form with unsaved changes", .component, .full,
                    render: renderFormWorkflows),
            ]),
        .init(
            id: "navigation", title: "Navigation",
            components: [
                .init(91, "Section menu", render: renderSectionMenu),
                .init(14, "Tabs", render: renderTabs),
                .init(
                    115, "Tabs · vertical and overflow", .navigation,
                    render: { context, index, rect, list in
                        advancedTabsExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(
                    116, "Toolbar and toggle group", .navigation,
                    render: { context, index, rect, list in
                        toolbarExample(
                            in: rect, model: context.state.toolbar,
                            focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    }),
                .init(
                    117, "Links as buttons (asChild)", .navigation,
                    render: { context, index, rect, list in
                        linksAsButtonsExample(
                            in: rect, model: context.state.linksAsButtons,
                            focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, viewport: context.viewport,
                            presses: context.presentation.presses,
                            hovers: context.presentation.hovers, into: &list)
                    }),
                .init(18, "Editor toolbar", render: renderEditorToolbar),
                .init(49, "Wizard stepper", render: renderWizardStepper),
                .init(47, "Breadcrumbs", render: renderBreadcrumbs),
                .init(48, "Pagination", render: renderPagination),
                .init(165, "Collapsible sidebar", .component, .full, render: renderContainerPorts),
                .init(166, "Mobile tab bar", .component, render: renderContainerPorts),
                .init(152, "Mega menu", .component, .full, render: renderCompositePorts),
                .init(46, "Context menu", render: renderContextMenu),
            ]),
        .init(
            id: "feedback", title: "Feedback",
            components: [
                .init(3, "Feedback", render: renderFeedback),
                .init(13, "Empty state", render: renderEmptyState),
                .init(15, "Content states", render: renderContentStates),
                .init(37, "Skeleton loading", render: renderSkeletonLoading),
                .init(42, "Celebration", render: renderCelebration),
                .init(52, "Badges and status", render: renderBadgesAndStatus),
                .init(54, "Announcement banner", render: renderAnnouncementBanner),
                .init(
                    112, "Upgrade prompt", .upgrade,
                    render: { context, index, rect, list in
                        upgradePromptExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(
                    114, "Offline indicator", .fixed(340),
                    render: { context, index, rect, list in
                        offlineIndicatorExample(
                            in: rect, indicator: context.state.offlineIndicator.indicator,
                            focused: context.state.focusedValue,
                            connectedPosition: context.presentation.checks[
                                "offline.indicator.connected"],
                            into: &list)
                    }),
                .init(
                    113, "Cookie consent", .fixed(cookieConsentCardHeight), .full,
                    render: { context, index, rect, list in
                        cookieConsentExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
            ]),
        .init(
            id: "overlays", title: "Overlays",
            components: [
                .init(10, "Dialogs", render: renderDialogs),
                .init(11, "Confirmation", render: renderConfirmation),
                .init(43, "Sheet / drawer", render: renderSheetDrawer),
                .init(44, "Tooltip", render: renderTooltip),
                .init(45, "Hover card", render: renderHoverCard),
                .init(
                    95, "Hold to confirm",
                    render: { context, index, rect, list in
                        holdConfirmExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(131, "Onboarding tour", .component, render: renderOverlayPorts),
                .init(132, "Command palette", .component, render: renderOverlayPorts),
                .init(
                    133, "Command palette · pages and async", .component,
                    render: renderOverlayPorts),
                .init(
                    134, "Alert dialog · async confirm", .component, render: renderOverlayPorts),
                .init(130, "Notification centre", .component, render: renderCollaborationPorts),
                .init(167, "Composable overlays", .component, render: renderOverlayPorts),
                .init(
                    98, "Inline edit",
                    render: { context, index, rect, list in
                        inlineEditExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
            ]),
        .init(
            id: "data", title: "Data display",
            components: [
                .init(59, "Stat cards", motionKey: "stats", render: renderStatCards),
                .init(12, "Sortable table", render: renderSortableTable),
                .init(38, "Accordion", render: renderAccordion),
                .init(161, "Accordion · composable", .component, render: renderContainerPorts),
                .init(50, "Animated list", render: renderAnimatedList),
                .init(60, "Avatars and presence", render: renderAvatarsAndPresence),
                .init(164, "Data grid", .component, .full, render: renderDataPorts),
                .init(
                    148, "Data grid · 50k rows", .component, .full, render: renderDataPorts),
                .init(
                    149, "Data grid · server mode", .component, .full, render: renderDataPorts
                ),
                .init(155, "Date picker · inline", .component, render: renderDatePorts),
                .init(66, "JSON viewer", .fixed(400), render: renderFileTree),
                .init(171, "Keyboard shortcuts", .component, render: renderContainerPorts),
                .init(53, "Delta badges", render: renderDeltaBadges),
            ]),
        .init(
            id: "layout", title: "Layout",
            components: [
                .init(142, "Kanban board", .component, .full, render: renderLayoutPorts),
                .init(51, "Sortable list", render: renderSortableList),
                .init(65, "File tree", .fixed(400), render: renderFileTree),
                .init(160, "Tree view · 10k nodes", .component, render: renderContainerPorts),
                .init(61, "Activity timeline", render: renderActivityTimeline),
                .init(159, "Split panes", .component, .full, render: renderContainerPorts),
                .init(143, "Calendar scheduler", .component, .full, render: renderLayoutPorts),
                .init(144, "Org chart", .component, .full, render: renderLayoutPorts),
            ]),
        .init(
            id: "collaboration", title: "Collaboration",
            components: [
                .init(
                    127, "Comments and threads", .component, .full, render: renderCollaborationPorts
                ),
                .init(128, "Live presence", .component, render: renderCollaborationPorts),
                .init(129, "Chat inbox", .component, .full, render: renderCollaborationPorts),
            ]),
        .init(
            id: "pages", title: "Pages",
            components: [
                .init(22, "Document preview", render: renderDocumentPreview),
                .init(135, "Pricing table", .component, .full, render: renderPagePorts),
                .init(172, "Settings page", .component, .full, render: renderContainerPorts),
                .init(136, "Checkout", .component, .full, render: renderPagePorts),
                .init(137, "Profile", .component, .full, render: renderPagePorts),
                .init(138, "Onboarding checklist", .component, render: renderPagePorts),
            ]),
        .init(
            id: "charts", title: "Charts",
            components: [
                .init(23, "Charts", render: renderCharts),
                .init(55, "Doughnut", motionKey: "donut", render: renderDoughnut),
                .init(56, "Gauge", motionKey: "gauge", render: renderDoughnut),
                .init(57, "Sparkline tile", motionKey: "spark", render: renderDoughnut),
                .init(58, "Heatmap", motionKey: "heat", render: renderDoughnut),
                .init(62, "Scatter / bubble", motionKey: "bubble", render: renderScatterBubble),
                .init(63, "Bar list", motionKey: "bars", render: renderScatterBubble),
                .init(64, "Calendar heatmap", motionKey: "calendar", render: renderScatterBubble),
                .init(
                    67, "Waterfall", .fixed(400), motionKey: "waterfall", render: renderWaterfall),
                .init(68, "Radar", .fixed(400), motionKey: "radar", render: renderWaterfall),
                .init(69, "Funnel", .fixed(400), motionKey: "funnel", render: renderWaterfall),
                .init(70, "Bullet", .fixed(400), motionKey: "bullet", render: renderWaterfall),
                .init(
                    75, "Stacked area", .fixed(400), motionKey: "stacked",
                    render: renderDistributionCharts),
                .init(
                    76, "Histogram", .fixed(400), motionKey: "histogram",
                    render: renderDistributionCharts),
                .init(
                    77, "Candlestick", .fixed(400), motionKey: "candles",
                    render: renderDistributionCharts),
                .init(
                    78, "Error bars", .fixed(400), motionKey: "errors",
                    render: renderStatisticsCharts),
                .init(
                    79, "Box and violin", .fixed(400), motionKey: "box",
                    render: renderStatisticsCharts),
                .init(
                    80, "Histogram and density", .fixed(400), motionKey: "density",
                    render: renderStatisticsCharts),
                .init(
                    81, "Regression with confidence band", .fixed(400),
                    motionKey: "regression", render: renderInferenceCharts),
                .init(
                    82, "Forest plot", .fixed(400), motionKey: "forest",
                    render: renderInferenceCharts),
                .init(
                    83, "Polar area", .fixed(400), motionKey: "polar", render: renderInferenceCharts
                ),
                .init(
                    84, "Treemap", .fixed(400), motionKey: "treemap", render: renderCatalogCharts),
                .init(
                    85, "Line with forecast band", .fixed(400), motionKey: "forecast",
                    render: renderCatalogCharts),
                .init(
                    86, "Combo bar + line", .fixed(400), motionKey: "combo",
                    render: renderCatalogCharts),
                .init(
                    87, "Sparklines", .fixed(560), motionKey: "sparks", render: renderCatalogCharts),
                .init(109, "Tags over time", .tags, .full, render: renderTagsOverTime),
            ]),
        .init(
            id: "diagrams", title: "Diagrams & maps",
            components: [
                .init(124, "Gantt", .component, .full, render: renderDiagramPorts),
                .init(
                    90, "State diagram", .fixed(700), .full,
                    render: { context, index, rect, list in
                        subscriptionCard(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(71, "Review state machine", .fixed(400), render: renderReviewStateMachine),
                .init(170, "State machine", .component, .full, render: renderContainerPorts),
                .init(
                    89, "Trace waterfall", .fixed(traceCardHeight), .full,
                    render: renderAgentCards),
                .init(
                    93, "Sankey", .fixed(456),
                    motionKey: "sankey",
                    render: { context, index, rect, list in
                        sankeyCard(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(72, "Network graph", .fixed(400), render: renderNetworkGraph),
                .init(73, "Process flow", .fixed(400), render: renderProcessFlow),
                .init(125, "Data flow", .component, .full, render: renderDiagramPorts),
                .init(74, "Workflow queue", .fixed(400), render: renderWorkflowQueue),
                .init(139, "Map", .component, .full, render: renderMapRunPorts),
                .init(140, "Globe", .component, .full, render: renderMapRunPorts),
                .init(
                    177, "Timeline views", .timeline, .full,
                    render: { context, index, rect, list in
                        timelineViewsExample(
                            in: rect, owner: context.state.timelineViews,
                            focused: context.state.focusedValue,
                            into: &list)
                    }),
            ]),
        .init(
            id: "code", title: "Code",
            components: [
                .init(21, "Source preview", render: renderSourcePreview),
                .init(156, "Terminal", .component, render: renderShowcasePorts),
                .init(
                    154, "Tabbed example", .component, .full,
                    render: { context, index, rect, list in
                        context.state.codeTabs.draw(
                            in: Rect(
                                rect.x + cardInset, rect.y, max(0, rect.width - cardInset * 2),
                                rect.height),
                            focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    }),
                .init(
                    96, "Install command",
                    render: { context, index, rect, list in
                        installCommandExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            managerPosition: context.presentation.installManagerPosition,
                            into: &list)
                    }),
                .init(
                    102, "Diff", .fixed(diffCardHeight), .full,
                    render: { context, index, rect, list in
                        diffExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(126, "Graphs as rows", .component, .full, render: renderDiagramPorts),
                .init(150, "Binary explorer", .component, .full, render: renderDataPorts),
                .init(19, "Hex editor", render: renderHexEditor),
            ]),
        .init(
            id: "media", title: "Media",
            components: [
                .init(17, "Media player", render: renderMediaPlayer),
                .init(
                    105, "Carousel", .carousel, .full,
                    render: { context, index, rect, list in
                        carouselExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(
                    99, "Before / after", .fixed(400),
                    render: { context, index, rect, list in
                        imageCompareExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(145, "Masonry gallery", .component, .full, render: renderMediaPorts),
                .init(146, "Media cards", .component, .full, render: renderMediaPorts),
                .init(
                    16, "Image preview",
                    render: { context, index, rect, list in
                        imagePreview(context.state, in: rect, into: &list)
                    }),
                .init(158, "Compact audio", .component, render: renderShowcasePorts),
                .init(147, "Avatar upload", .component, render: renderMediaPorts),
            ]),
        .init(
            id: "ai", title: "AI",
            components: [
                .init(
                    173, "Live chat (real stream)", .component, .full, render: renderContainerPorts),
                .init(174, "Chat", .component, .full, render: renderContainerPorts),
                .init(175, "Chat composer", .component, .full, render: renderContainerPorts),
                .init(
                    92, "Thinking steps", .fixed(thinkingSpecimenHeight),
                    render: { context, index, rect, list in
                        thinkingExample(
                            state: context.state, presentation: context.presentation, in: rect,
                            into: &list)
                    }),
                .init(
                    97, "Agent plan", .fixed(320),
                    render: { context, index, rect, list in
                        agentPlanExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(
                    101, "Citations", .fixed(citationsSpecimenHeight),
                    render: { context, index, rect, list in
                        citationsExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(
                    100, "Permission request", .permission, .full,
                    render: { context, index, rect, list in
                        permissionRequestExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            nativeEditors: context.options.nativeField,
                            into: &list)
                    }),
                .init(
                    110, "Ghost text", .fixed(166),
                    render: { context, index, rect, list in
                        ghostTextExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            horizontalScroll: context.options.ghostHorizontalScroll,
                            nativeEditor: context.options.nativeField,
                            into: &list)
                    }),
                .init(
                    111, "Suggested edit", .suggested, .full,
                    render: { context, index, rect, list in
                        suggestedEditExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(
                    94, "Confidence flags", .fixed(320),
                    render: { context, index, rect, list in
                        confidenceExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(176, "Voice input", .component, render: renderContainerPorts),
                .init(
                    103, "Sources panel", .sources, .full,
                    render: { context, index, rect, list in
                        sourcesPanelExample(
                            in: rect, state: context.state, presentation: context.presentation,
                            into: &list)
                    }),
                .init(157, "Model comparison", .component, .full, render: renderShowcasePorts),
                .init(153, "AI canvas", .component, .full, render: renderCompositePorts),
                .init(88, "Agent transit map", .transit, .full, render: renderAgentCards),
                .init(141, "Live agent run", .component, .full, render: renderMapRunPorts),
                .init(5, "Activity", render: renderActivity),
                .init(20, "Assistant responses", render: renderAssistantResponses),
            ]),
    ]
    public static let componentTitles = catalogSections.flatMap(\.components)
        .sorted { $0.id < $1.id }.map(\.title)
    public static let componentCount = componentTitles.count
    public static let chartComponentIDs: [String: Int] = Dictionary(
        uniqueKeysWithValues: catalogSections.flatMap(\.components).compactMap { component in
            component.motionKey.map { ($0, component.id) }
        })
    public static let componentOrder = catalogSections.flatMap(\.components).map(\.id)
    public static let navigationGroups = catalogSections.map { section in
        UIScrollNavigationGroup(
            section.id, section.title,
            items: section.components.map {
                .init("c\($0.id)", $0.label, target: $0.id)
            })
    }

    static let cardInset = 20.0, cardBodyTop = 76.0
    private static let measurementViewportHeight = 800.0
    static let tabExtent = 114.0
    @TaskLocal public static var galleryTagsHeight: Double?
    @TaskLocal public static var galleryUpgradeHeight: Double?
    @TaskLocal public static var galleryNavigationHeights: [Int: Double]?
    @TaskLocal public static var galleryComponentHeights: [Int: Double]?
    @TaskLocal private static var galleryGeometryCache: GalleryGeometryCache?

    /// Height overrides distinguish windows and nested TaskLocal scopes, so
    /// equal widths alone cannot cause geometry to leak between them.
    struct GalleryGeometryKey: Equatable, Sendable {
        let width: Double
        let tags, upgrade: Double?
        let navigation, components: [Int: Double]?
    }
    struct GalleryPlacement: Sendable {
        let component: GalleryComponent
        let frame: Rect
    }
    struct GalleryRow: Sendable {
        let top, bottom: Double
        let placements: Range<Int>
    }
    /// Immutable layout shared by placement, rendering and navigation for one frame.
    public struct GalleryGeometry: Sendable {
        let width: Double
        let placements: [GalleryPlacement]
        let rows: [GalleryRow]
        let positionByID: [Int: Int]
        public let contentHeight: Double

        public func card(_ id: Int, scroll: Double = 0) -> Rect {
            guard let position = positionByID[id] else { return Rect(0, 0, 0, 0) }
            var rect = placements[position].frame
            rect.y -= scroll
            return rect
        }

        public func visibleComponents(height: Double, scroll: Double = 0) -> Set<Int> {
            var visible: Set<Int> = []
            for placement in nearbyPlacements(height: height, scroll: scroll) {
                let rect = placement.frame
                if rect.y + rect.height - scroll >= contentTop - 8, rect.y - scroll < height {
                    visible.insert(placement.component.id)
                }
            }
            return visible
        }

        /// Skip the preceding rows in document order. Individual cards still
        /// need a visibility check because a row can contain unequal heights.
        func nearbyPlacements(height: Double, scroll: Double) -> ArraySlice<GalleryPlacement> {
            guard scroll.isFinite else { return [] }
            let firstRow = firstRowIndex { $0.bottom - scroll < contentTop - 8 }
            guard rows.indices.contains(firstRow) else { return [] }
            var end = firstRow
            while end < rows.count, rows[end].top - scroll < height { end += 1 }
            let lower = rows[firstRow].placements.lowerBound
            let upper = end == rows.count ? placements.count : rows[end].placements.lowerBound
            return placements[lower..<upper]
        }

        func rowIndex(at position: Double) -> Int {
            max(0, firstRowIndex { $0.top.isFinite && $0.top <= position } - 1)
        }

        /// Find the first row outside a prefix that satisfies the predicate.
        private func firstRowIndex(after matches: (GalleryRow) -> Bool) -> Int {
            var start = 0, end = rows.count
            while start < end {
                let middle = start + (end - start) / 2
                if matches(rows[middle]) {
                    start = middle + 1
                } else {
                    end = middle
                }
            }
            return start
        }
    }
    // Compatibility for standalone body-rect helpers; rendering owns an explicit snapshot.
    @TaskLocal static var frameGeometry: GalleryGeometry?
    package final class GalleryGeometryCache: @unchecked Sendable {
        package init() {}
        private let lock = NSLock()
        private var entries: [(GalleryGeometryKey, GalleryGeometry)] = []
        private var resolutions = 0
        func resolve(_ key: GalleryGeometryKey) -> GalleryGeometry {
            lock.lock()
            defer { lock.unlock() }
            if let entry = entries.last(where: { $0.0 == key }) { return entry.1 }
            let geometry = makeGalleryGeometry(key: key)
            resolutions += 1
            // Bound snapshots retained by nested overrides or an animation.
            if entries.count == 8 { entries.removeFirst() }
            entries.append((key, geometry))
            return geometry
        }
        var resolutionCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return resolutions
        }
    }
    package static func withGalleryGeometryCache<T>(
        _ cache: @autoclosure () -> GalleryGeometryCache = GalleryGeometryCache(),
        perform: () throws -> T
    ) rethrows -> T {
        if galleryGeometryCache != nil { return try perform() }
        return try $galleryGeometryCache.withValue(cache(), operation: perform)
    }
    /// Share resolved card bounds between placement, drawing and navigation.
    /// Scroll is applied after lookup and does not invalidate this snapshot.
    public static func withGalleryGeometry<T>(width: Double, perform: () throws -> T) rethrows -> T
    {
        try withGalleryGeometryCache {
            _ = resolvedGalleryGeometry(width: width)
            return try perform()
        }
    }
    /// Reuse one resolved layout after the native frame has fixed its height overrides.
    package static func withFrozenGalleryGeometry<T>(
        width: Double, perform: () throws -> T
    ) rethrows -> T {
        try $frameGeometry.withValue(resolvedGalleryGeometry(width: width), operation: perform)
    }
    // Deterministic work accounting for headless regression tests.
    static var galleryGeometryResolutionCount: Int {
        galleryGeometryCache?.resolutionCount ?? 0
    }
    private static let fallbackGeometryCache = GalleryGeometryCache()
    static func resolvedGalleryGeometry(width: Double) -> GalleryGeometry {
        if let geometry = frameGeometry, geometry.width == width { return geometry }
        return (galleryGeometryCache ?? fallbackGeometryCache).resolve(
            GalleryGeometryKey(
                width: width, tags: galleryTagsHeight,
                upgrade: galleryUpgradeHeight, navigation: galleryNavigationHeights,
                components: galleryComponentHeights))
    }
    public static func componentCardHeights(state: UILibraryState) -> [Int: Double] {
        var heights = [
            154: state.codeTabs.height, 118: state.asyncOptions.comboHeight,
            119: state.asyncOptions.multipleHeight, 120: 96 + state.emojiPicker.contentHeight,
        ]
        for owner in preparationOwners {
            heights.merge(owner.heights(state)) { current, new in new > 0 ? new : current }
        }
        return heights.filter { $0.value > 0 }
    }
    /// Sample after preparation, including retained chip-motion extents, and
    /// share this scope between native placement, row planning and drawing.
    public static func withComponentHeights<T>(state: UILibraryState, perform: () throws -> T)
        rethrows -> T
    {
        try $galleryComponentHeights.withValue(componentCardHeights(state: state)) {
            try withGalleryGeometryCache(perform: perform)
        }
    }
    /// Sample all three navigation specimens together before host placement or
    /// drawing, so a panel switch and its following rows share one frame extent.
    public static func navigationCardHeights(state: UILibraryState) -> [Int: Double] {
        [
            115: state.advancedTabs.contentHeight, 116: 96 + state.toolbar.contentHeight,
            117: 96 + state.linksAsButtons.contentHeight,
        ]
    }
    public static func withNavigationHeights<T>(state: UILibraryState, perform: () throws -> T)
        rethrows -> T
    {
        try $galleryNavigationHeights.withValue(navigationCardHeights(state: state)) {
            try withGalleryGeometryCache(perform: perform)
        }
    }
    public static func withUpgradeHeight<T>(_ height: Double, perform: () throws -> T) rethrows -> T
    {
        try $galleryUpgradeHeight.withValue(height) {
            try withGalleryGeometryCache(perform: perform)
        }
    }
    /// A value-scoped geometry snapshot keeps concurrent windows independent.
    public static func withTagsHeight<T>(_ height: Double, perform: () throws -> T) rethrows -> T {
        try $galleryTagsHeight.withValue(height) { try withGalleryGeometryCache(perform: perform) }
    }
    private final class BatchSixMeasurements: @unchecked Sendable {
        let tags = IntrinsicMeasurements<Double>(), suggested = IntrinsicMeasurements<Double>(),
            upgrade = IntrinsicMeasurements<Double>()
        func tagHeight(_ width: Double) -> Double {
            tags.value(for: width) {
                var model = tagsOverTimeFixture()
                model.prepare(
                    width: componentFullBodyWidth(width: width), at: 0,
                    visible: false,
                    reducedMotion: true, coarse: false)
                let value = 104 + model.height(at: 0)
                return value
            }
        }
        func upgradeHeight(_ width: Double) -> Double {
            upgrade.value(for: width) {
                var model = upgradePromptFixture()
                model.prepare(
                    width: max(
                        0,
                        (contentWidth(width) - inset * 2 - Double(columns(width: width) - 1)
                            * cardGap)
                            / Double(columns(width: width)) - 40), coarse: false)
                let value = 96 + model.contentHeight
                return value
            }
        }
        func suggestedHeight(_ width: Double) -> Double {
            suggested.value(for: width) {
                suggestedEditHeight(width: componentFullBodyWidth(width: width))
            }
        }
    }
    private static let batchSixMeasurements = BatchSixMeasurements()
    private final class NavigationMeasurements: @unchecked Sendable {
        let heights = IntrinsicMeasurements<[Int: Double]>()
        func measured(_ width: Double) -> [Int: Double] {
            heights.value(for: width) {
                let bodyWidth = navigationSpecimenWidth(width: width)
                var advanced = UILibraryAdvancedTabsState(), toolbar = toolbarFixture(),
                    links = linksAsButtonsFixture()
                advanced.prepare(
                    width: bodyWidth, viewportWidth: width, at: 0, visible: false,
                    reducedMotion: true)
                toolbar.prepare(width: bodyWidth)
                links.prepare(width: bodyWidth)
                let result = [
                    115: advanced.contentHeight, 116: 96 + toolbar.contentHeight,
                    117: 96 + links.contentHeight,
                ]
                return result
            }
        }
    }
    private static let navigationMeasurements = NavigationMeasurements()
    private final class ComponentMeasurements: @unchecked Sendable {
        let heights = IntrinsicMeasurements<[Int: Double]>()
        func measured(_ width: Double) -> [Int: Double] {
            heights.value(for: width) {
                var options = UILibraryAsyncOptionsState(), emoji = emojiPickerFixture()
                options.prepare(
                    width: componentFullBodyWidth(width: width), viewportWidth: width,
                    viewportHeight: measurementViewportHeight, at: 0, comboVisible: false,
                    multipleVisible: false,
                    reducedMotion: true)
                emoji.prepare(
                    width: navigationSpecimenWidth(width: width),
                    viewportHeight: measurementViewportHeight)
                var state = UILibraryState()
                let context = GalleryFrameContext(
                    measurement: .init(
                        fullWidth: componentFullBodyWidth(width: width),
                        columnWidth: navigationSpecimenWidth(width: width),
                        viewport: Rect(0, 0, width, measurementViewportHeight), at: 0,
                        reducedMotion: true),
                    canvas: Rect(0, 0, width, measurementViewportHeight), scroll: 0,
                    availability: [:])
                for owner in preparationOwners { owner.measure(&state, frame: context) }
                state.asyncOptions = options
                state.emojiPicker = emoji
                state.codeTabs.measure(
                    width: componentFullBodyWidth(width: width), viewportWidth: width, at: 0)
                let result = componentCardHeights(state: state)
                return result
            }
        }
    }
    private static let componentMeasurements = ComponentMeasurements()
    static func componentFullBodyWidth(width: Double) -> Double {
        max(0, contentWidth(width) - inset * 2 - cardInset * 2)
    }
    static func navigationSpecimenWidth(width: Double) -> Double {
        let count = columns(width: width)
        return max(
            0, (contentWidth(width) - inset * 2 - Double(count - 1) * cardGap) / Double(count) - 40)
    }
    private static func tagsGalleryHeight(width: Double) -> Double {
        galleryTagsHeight ?? batchSixMeasurements.tagHeight(width)
    }
    private static func suggestedGalleryHeight(width: Double) -> Double {
        batchSixMeasurements.suggestedHeight(width)
    }

    struct GalleryRenderContext {
        let geometry: GalleryGeometry
        let state: UILibraryState
        let width, height, scroll: Double
        let options: GalleryRenderOptions
        let presentation: UILibraryPresentation
        var canvas: Rect { Rect(0, 0, width, height) }
        var viewport: Rect { Rect(0, contentTop - 8, width, max(0, height - contentTop + 8)) }
    }
    struct GalleryComponent: Sendable {
        enum Span: Sendable { case column, full }
        enum Height: Sendable {
            case fixed(Double)
            case component, navigation, transit, permission
            case sources, motion, carousel, tags, suggested, upgrade, timeline
        }
        let id: Int, title: String, label: String, height: Height, span: Span
        let motionKey: String?
        let render: @Sendable (GalleryRenderContext, Int, Rect, inout DisplayList) -> Void
        init(
            _ id: Int, _ title: String, _ height: Height = .fixed(cardHeight),
            _ span: Span = .column, label: String? = nil, motionKey: String? = nil,
            render: @escaping @Sendable (GalleryRenderContext, Int, Rect, inout DisplayList) -> Void
        ) {
            self.id = id
            self.motionKey = motionKey
            self.title = title
            self.label = label ?? title
            self.height = height
            self.span = span
            self.render = render
        }
        func measure(key: GalleryGeometryKey) -> Double {
            let width = key.width
            return switch height {
            case .fixed(let value): value
            case .component:
                key.components?[id] ?? componentMeasurements.measured(width)[id]
                    ?? cardHeight
            case .navigation:
                key.navigation?[id] ?? navigationMeasurements.measured(width)[id]
                    ?? cardHeight
            case .transit: transitCardHeight(width: width)
            case .permission: permissionRequestCardHeight(width: width)
            case .sources: sourcesPanelCardHeight(width: width)
            case .motion: motionPlaygroundCardHeight(width: width)
            case .carousel: carouselCardHeight(width: width)
            case .tags: key.tags ?? batchSixMeasurements.tagHeight(width)
            case .suggested: suggestedGalleryHeight(width: width)
            case .upgrade: key.upgrade ?? batchSixMeasurements.upgradeHeight(width)
            case .timeline: timelineViewsCardHeight(width: width)
            }
        }
    }
    private struct GallerySection: Sendable {
        let id: String, title: String, components: [GalleryComponent]
    }
    public static func contentHeight(width: Double) -> Double {
        resolvedGalleryGeometry(width: width).contentHeight
    }
    public static func card(_ index: Int, width: Double, scroll: Double = 0) -> Rect {
        resolvedGalleryGeometry(width: width).card(index, scroll: scroll)
    }
    public static func geometry(width: Double) -> GalleryGeometry {
        resolvedGalleryGeometry(width: width)
    }
    static func sampledGeometry(state: UILibraryState, width: Double, at time: Double)
        -> GalleryGeometry
    {
        let key = GalleryGeometryKey(
            width: width,
            tags: galleryTagsHeight ?? (104 + state.tagsOverTime.height(at: time)),
            upgrade: galleryUpgradeHeight ?? upgradePromptCardHeight(state: state),
            navigation: galleryNavigationHeights ?? navigationCardHeights(state: state),
            components: galleryComponentHeights ?? componentCardHeights(state: state))
        return (galleryGeometryCache ?? fallbackGeometryCache).resolve(key)
    }
    private static func makeGalleryGeometry(key: GalleryGeometryKey) -> GalleryGeometry {
        let width = key.width
        let count = columns(width: width), availableWidth = max(0, contentWidth(width) - inset * 2),
            columnWidth = max(0, (availableWidth - Double(count - 1) * cardGap) / Double(count))
        var placements: [GalleryPlacement] = [], rows: [GalleryRow] = []
        placements.reserveCapacity(componentCount)
        var row: [GalleryComponent] = [], top = contentTop
        func finishRow() {
            guard !row.isEmpty else { return }
            let heights = row.map { $0.measure(key: key) }
            let start = placements.count
            for (column, component) in row.enumerated() {
                let cardWidth = component.span == .full ? availableWidth : columnWidth
                placements.append(
                    .init(
                        component: component,
                        frame: Rect(
                            sidebarWidth(width) + inset + Double(column) * (columnWidth + cardGap),
                            top, cardWidth, heights[column])))
            }
            let height = max(0, heights.max() ?? 0)
            rows.append(.init(top: top, bottom: top + height, placements: start..<placements.count))
            top += height + cardGap
            row.removeAll(keepingCapacity: true)
        }
        for section in catalogSections {
            for component in section.components {
                if component.span == .full { finishRow() }
                row.append(component)
                if component.span == .full || row.count == count { finishRow() }
            }
            finishRow()
        }
        return GalleryGeometry(
            width: width, placements: placements, rows: rows,
            positionByID: Dictionary(
                uniqueKeysWithValues: placements.enumerated().map {
                    ($0.element.component.id, $0.offset)
                }),
            contentHeight: top + 20)
    }
    static func drawGalleryComponents(
        _ context: GalleryRenderContext, into list: inout DisplayList,
        specimenCommands: ((Int, Range<Int>) -> Void)?
    ) {
        let state = context.state, viewport = context.viewport
        let nearby = context.geometry.nearbyPlacements(
            height: context.height, scroll: context.scroll)
        for placement in nearby {
            let component = placement.component, index = component.id
            var rect = placement.frame
            rect.y -= context.scroll
            guard rect.y + rect.height >= viewport.y, rect.y < context.height else { continue }
            let firstControl = list.hits.count
            list.commands.append(.rounded(rect, 14, .panel))
            list.commands.append(.roundedStroke(rect, 14, 1, .line))
            list.commands.append(.clipRounded(rect.inset(1), 13))
            let specimenStart = list.commands.count
            component.render(context, index, rect, &list)
            specimenCommands?(index, specimenStart..<list.commands.count)
            if let focused = state.focusedValue {
                for hit in list.hits.dropFirst(firstControl)
                where hit.keyboardID == focused && UIDocumentControls.isNavigable(hit) {
                    UIDocumentControls.focus(
                        hit, among: Array(list.hits.dropFirst(firstControl)), into: &list)
                }
            }
            list.commands.append(.unclip)
            if state.navigationSelected == "c\(index)" {
                list.commands.append(.roundedStroke(rect.inset(2), 12, 2.5, .accent))
            }
        }
    }
}
