import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func scrollGallery(_ delta: Double) {
        guard !containerHost.isModal, !mediaHost.blocksScroll, !overlayHost.isModal,
            !state.drawerOpen, !drawerPresented
        else { return }
        cancelSliderAndSignatureInteractions(closePicker: true)
        state.holdConfirm.cancel(at: ProcessInfo.processInfo.systemUptime)
        holdPointerTracking = false
        state.imageCompare.cancelPointer()
        state.carousel.cancelPointer(at: ProcessInfo.processInfo.systemUptime)
        if state.hoveredValue.flatMap({ state.sourcesPanel.sourceIndex(for: $0) }) != nil {
            state.sourcesPanel.highlight(nil)
        }
        navigationSpring = nil
        navigationCardTarget = nil
        state.navigationSelected = nil
        cancelGraphCapture()
        state.network.hover(nil)
        state.polarHover = nil
        state.sankeyHover = nil
        regressionDragging = false
        cancelSort()
        contextMenu?.close(restoreFocus: false)
        contextMenu = nil
        tooltipIntent.cancel()
        profileIntent.cancel()
        state.hoveredValue = nil
        endSlider()
        offset = min(
            max(0, offset + delta),
            max(0, UILibrary.contentHeight(width: surface.bounds.width) - surface.bounds.height)
        )
        invalidate()
    }
    func scrollContributions(_ delta: Double, chain: Bool = false) {
        let body = UILibrary.moreBody(64, width: surface.bounds.width, scroll: offset)
        let maximum = UILibrary.contributionCalendar(
            updated: state.moreUpdated.contains("calendar")
        ).maximumScroll(
            width: body.width)
        let next = UIScrollTransfer(
            delta: delta, offset: state.calendarScroll ?? maximum, maximum: maximum)
        state.calendarScroll = next.offset
        state.moreSelected["more.calendar"] = nil
        state.hoveredValue = nil
        if chain { scrollRemainder(next.remainder) }
        invalidate()
    }
    enum GalleryKeyScope { case monitor, canvas }
    struct MonitoredHostKey {
        weak var event: NSEvent?
        var editorKeyWasOffered = false
        var containerKeyWasOffered = false
        var rowKeyWasOffered = false
        var modalDeferred = false
    }

    // Native responders may forward the same event to Surface. Keep one weak
    // receipt so that forwarding continues with canvas-only work, not a replay.
    func routeGalleryHostKey(_ event: NSEvent, scope: GalleryKeyScope) -> Bool {
        let canvas = scope == .canvas
        var offered = MonitoredHostKey(event: event)
        var runCommon = true
        if canvas {
            if let previous = monitoredHostKey, previous.event === event {
                offered = previous
                runCommon = false
            }
            monitoredHostKey = nil
        }
        defer { if !canvas { monitoredHostKey = offered } }
        if offered.modalDeferred { return true }
        if runCommon {
            if mediaHost.isModal {
                _ = mediaHost.key(event)
                return true  // Occluded editors never receive viewer keystrokes.
            }
            if containerHost.isModal {
                offered.modalDeferred = true
                let handled = containerHost.key(event)
                return handled || canvas
            }
            if formWorkflowOwnerAvailable {
                offered.editorKeyWasOffered = true
                if containerHost.editorKey(event) { return true }
            }
            if browseShortcut(event) { return true }
            if overlayHost.isModal {
                offered.modalDeferred = true
                let handled = overlayHost.key(
                    event, editable: (window?.firstResponder as? NSTextView)?.isEditable == true)
                // Native palette editors keep caret/edit/IME commands. Canvas
                // navigation remains behind the modal even for an unhandled key.
                return handled || canvas
            }
            if overlayHost.key(
                event, editable: (window?.firstResponder as? NSTextView)?.isEditable == true)
            {
                return true
            }
            if mediaHost.key(event) { return true }
            if formWorkflowOwnerAvailable, formWorkflowHost.key(event) { return true }
            if compositeOwnerAvailable {
                offered.containerKeyWasOffered = true
                if containerHost.key(event, includeEditors: false) { return true }
            }
            if !overlayHost.isModal, dataHost.key(event) { return true }
            if !overlayHost.isModal, compositeHost.key(event) { return true }
            offered.rowKeyWasOffered = state.focusedValue == "graphs.git.search"
            if offered.rowKeyWasOffered, rowHost.key(event) { return true }
            if event.keyCode == 53, diagramHost.dismissTracesOnEscape(event) { return true }
            if dateHost.key(event) { return true }
            if !rowHost.isModal, !state.drawerOpen, !drawerPresented {
                if (window?.firstResponder as? NSTextView)?.isEditable != true,
                    layoutHost.key(event) || mapRunHost.key(event)
                {
                    return true
                }
                if pagesHost.key(event) { return true }
                if collaborationHost.key(event) { return true }
            }
        }
        guard canvas else { return false }
        // A forwarded native event can encounter a newly active modal, too.
        if mediaHost.isModal || containerHost.isModal || overlayHost.isModal { return true }
        // Offer only work omitted from the common/native route.
        if !overlayHost.isModal, showcaseHost.key(event) { return true }
        if !offered.editorKeyWasOffered, containerHost.editorKey(event) { return true }
        if !offered.containerKeyWasOffered, containerHost.key(event, includeEditors: false) {
            return true
        }
        if !offered.rowKeyWasOffered, rowHost.key(event) { return true }
        if rowHost.isModal {
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                return false
            }
            if [36, 76, 49].contains(event.keyCode), let id = state.focusedValue,
                let hit = frame().hits.last(where: { $0.value == id })
            {
                _ = rowHost.activate(hit, shift: event.modifierFlags.contains(.shift))
            }
            return true
        }
        return diagramHost.key(event)
    }

    func navigate(_ event: NSEvent) -> Bool { withGalleryLayout { navigateGallery(event) } }
    func navigateGallery(_ event: NSEvent) -> Bool {
        if routeGalleryHostKey(event, scope: .canvas) { return true }
        if navigateFormPorts(event) { return true }
        if navigateNavigationPorts(event) { return true }
        if navigateTimelineViews(event) { return true }
        if navigateTagsOverTime(event) { return true }
        if navigateSliderAndMonthYearControls(event) { return true }
        if navigateCodeTabs(event) { return true }
        if navigateComponentPorts(event) { return true }
        if !state.drawerOpen, !drawerPresented, navigateGraph(event) { return true }
        if !state.drawerOpen, !drawerPresented, navigateSidebar(event) { return true }
        if state.focusedValue == "state.diagram",
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        {
            if [36, 49].contains(event.keyCode) {
                if let event = state.reviewMachine.availableEvents.first {
                    _ = state.reviewMachine.send(event, at: ProcessInfo.processInfo.systemUptime)
                }
                invalidate()
                return true
            }
            if event.keyCode == 53 { return true }
        }
        if !state.drawerOpen, !drawerPresented, navigateHierarchy(event) { return true }
        if !state.drawerOpen, !drawerPresented, navigateStatistics(event) { return true }
        if !state.drawerOpen, !drawerPresented, navigateCatalog(event) { return true }
        if !state.drawerOpen, !drawerPresented, navigateAgents(event) { return true }
        if event.keyCode == 125,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            let focus = state.focusedValue, focus.hasPrefix("confidence.field.")
        {
            handleConfidence(focus)
            return true
        }
        if let id = state.focusedValue,
            [
                "more.bubble", "more.bars", "more.calendar", "more.waterfall", "more.radar",
                "more.funnel",
                "more.bullet", "more.stacked", "more.histogram", "more.candles",
            ].contains(id), event.modifierFlags.intersection([.command, .option]).isEmpty
        {
            if event.keyCode == 53 {
                state.moreSelected[id] = nil
                state.bubbleHover = nil
                state.radarHover = nil
                state.hoveredValue = nil
                invalidate()
                return true
            }
            let keys: [UInt16: UIChartKey] = [
                123: .previous, 124: .next, 125: .down, 126: .up, 115: .home, 119: .end,
            ]
            if var key = keys[event.keyCode] {
                if event.modifierFlags.contains(.control) {
                    if event.keyCode == 115 {
                        key = .first
                    } else if event.keyCode == 119 {
                        key = .last
                    } else {
                        return false
                    }
                }
                let order: [Int]
                if id == "more.bubble" {
                    order = UIBubbleChart.order(
                        UIBubbleChart.points(
                            UILibrary.bubblePoints(updated: state.moreUpdated.contains("bubble"))))
                } else {
                    guard let count = UILibrary.chartPointCounts[id] else { return false }
                    order = Array(0..<count)
                }
                let position = state.moreSelected[id].flatMap { order.firstIndex(of: $0) }
                if let next = UIChartNavigation.index(
                    position, count: order.count, columns: id == "more.calendar" ? 26 : nil,
                    key: key,
                    start: id == "more.calendar" ? 25 : 0)
                {
                    state.moreSelected[id] = order[next]
                    state.bubbleHover = nil
                    state.radarHover = nil
                    state.hoveredValue = nil
                    invalidate()
                    return true
                }
            }
        }

        if state.focusedValue == "data.timeline.viewport",
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        {
            let body = UILibrary.dataBody(61, width: surface.bounds.width, scroll: offset)
            let height = UIActivityTimeline.contentHeight(
                state.timeline, width: body.width, at: ProcessInfo.processInfo.systemUptime,
                reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            let moves: [UInt16: Double] = [
                125: 36, 126: -36, 121: body.height * 0.9, 116: -body.height * 0.9, 115: -height,
                119: height,
            ]
            if let delta = moves[event.keyCode] {
                state.timelineScroll = min(
                    max(0, height - body.height), max(0, state.timelineScroll + delta))
                invalidate()
                return true
            }
        }

        if let focus = state.focusedValue, focus.hasPrefix("compact."),
            !focus.hasPrefix("compact.update.")
        {
            let parts = focus.split(separator: ".").map(String.init)
            let keys: [UInt16: UIChartKey] = [
                123: .previous, 124: .next, 125: .down, 126: .up, 115: .home, 119: .end,
            ]
            if parts.count == 3, parts[1] != "gauge" {
                let id = "compact." + parts[1]
                let count = parts[1] == "donut" ? 3 : (parts[1] == "spark" ? 12 : 40)
                if event.keyCode == 53 {
                    state.compactSelection[id] = nil
                    state.hoveredValue = nil
                    invalidate()
                    return true
                }
                if var key = keys[event.keyCode] {
                    if event.modifierFlags.contains(.control), event.keyCode == 115 { key = .first }
                    if event.modifierFlags.contains(.control), event.keyCode == 119 { key = .last }
                    if let next = UIChartNavigation.index(
                        state.compactSelection[id] ?? Int(parts[2]), count: count,
                        columns: parts[1] == "heat" ? 8 : nil, key: key)
                    {
                        state.compactSelection[id] = next
                        state.focusedValue = id + ".\(next)"
                        state.hoveredValue = nil
                        invalidate()
                        return true
                    }
                }
            }
        }

        if event.keyCode == 53, state.sortDragging != nil {
            cancelSort()
            invalidate()
            return true
        }
        if event.modifierFlags.contains(.option), [125, 126].contains(event.keyCode),
            let focus = state.focusedValue,
            focus.hasPrefix("sort.")
        {
            let id = String(focus.dropFirst(5))
            if let index = state.sortable.items.firstIndex(where: { $0.id == id }),
                state.sortable.move(id, to: index + (event.keyCode == 125 ? 1 : -1))
            {
                announceSort(id)
            }
            invalidate()
            return true
        }

        if event.keyCode == 109, event.modifierFlags.contains(.shift),
            state.focusedValue == "context.trigger"
        {
            _ = showContextMenu()
            return true
        }
        if event.keyCode == 53, dismissHints() { return true }
        if state.drawerOpen || drawerPresented {
            if event.keyCode == 53 {
                if state.drawerOpen { dismissDrawer() }
                return true
            }
            if !state.drawerOpen { return true }
        }

        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        if event.keyCode == 48 {
            moveFocus(backward: event.modifierFlags.contains(.shift))
            return true
        }
        if let focus = state.focusedValue, focus.hasPrefix("accordion:library.faq:"),
            [125, 126, 115, 119].contains(event.keyCode)
        {
            let current = String(focus.dropFirst("accordion:library.faq:".count))
            let direction: UIAccordionState.Navigation =
                event.keyCode == 115
                ? .first
                : (event.keyCode == 119 ? .last : (event.keyCode == 126 ? .previous : .next))
            if let next = state.accordion.focus(from: current, toward: direction) {
                state.focusedValue = UIAccordion.focusID("library.faq", next)
                invalidate()
            }
            return true
        }
        if let id = state.focusedValue, let configuration = sliderValue(id),
            [123, 124, 125, 126, 115, 119].contains(event.keyCode)
        {
            endSlider()
            let steps =
                ([124, 126].contains(event.keyCode) ? 1.0 : -1)
                * (event.modifierFlags.contains(.shift) ? 10 : 1)
            let value =
                event.keyCode == 115
                ? configuration.minimum
                : (event.keyCode == 119
                    ? configuration.maximum : configuration.adjusting(by: steps).value)
            changeSlider(id, to: value)
            return true
        }
        if state.focusedValue?.hasPrefix("billing.") == true,
            [123, 124, 125, 126].contains(event.keyCode)
        {
            state.billingYearly.toggle()
            state.focusedValue = state.billingYearly ? "billing.yearly" : "billing.monthly"
            invalidate()
            return true
        }
        if state.focusedValue?.hasPrefix("stepper:input.quantity:") == true,
            [123, 124, 125, 126, 115, 119].contains(event.keyCode)
        {
            state.quantity =
                event.keyCode == 115
                ? 0
                : (event.keyCode == 119
                    ? 10
                    : UIStepper.adjusted(
                        state.quantity, by: [124, 126].contains(event.keyCode) ? 1 : -1, in: 0...10))
            state.focusedValue = "stepper:input.quantity:select"
            invalidate()
            return true
        }
        if state.focusedValue?.hasPrefix("input.rating.") == true,
            [123, 124, 125, 126, 115, 119].contains(event.keyCode)
        {
            state.rating =
                event.keyCode == 115
                ? 1
                : (event.keyCode == 119
                    ? 5
                    : min(5, max(1, state.rating + ([124, 126].contains(event.keyCode) ? 1 : -1))))
            state.ratingChosenAt = ProcessInfo.processInfo.systemUptime
            state.focusedValue = "input.rating.\(state.rating)"
            invalidate()
            return true
        }
        if state.focusedValue?.hasPrefix("tab.") == true,
            [123, 124, 115, 119].contains(event.keyCode)
        {
            state.selectedTab =
                event.keyCode == 115
                ? 0
                : (event.keyCode == 119
                    ? 2 : min(2, max(0, state.selectedTab + (event.keyCode == 124 ? 1 : -1))))
            state.focusedValue = "tab.\(state.selectedTab)"
            invalidate()
            return true
        }
        if state.focusedValue?.hasPrefix("table.r") == true, [125, 126].contains(event.keyCode) {
            let rows = UILibrary.tableRows(state)
            let current = rows.firstIndex { "table." + $0.id == state.focusedValue } ?? 0
            let next = min(rows.count - 1, max(0, current + (event.keyCode == 125 ? 1 : -1)))
            state.tableSelection = rows[next].id
            state.focusedValue = "table." + rows[next].id
            invalidate()
            return true
        }
        if let value = state.focusedValue {
            let parts = value.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, Double(parts[0]) != nil,
                [123, 124, 115, 119].contains(event.keyCode),
                let hit = frame().hits.first(where: {
                    $0.action == .seekAudio && $0.value.hasSuffix("\n" + parts[1])
                }),
                let progress = Double(hit.value.split(separator: "\n", maxSplits: 1)[0])
            {
                let next =
                    event.keyCode == 115
                    ? 0
                    : (event.keyCode == 119
                        ? 1 : min(1, max(0, progress + (event.keyCode == 124 ? 0.05 : -0.05))))
                surface.perform(HitRegion(hit.rect, .seekAudio, "\(next)\n\(parts[1])"))
                invalidate()
                return true
            }
        }
        if event.keyCode == 36 || event.keyCode == 49,
            let value = state.focusedValue,
            let hit = frame().hits.first(where: { ($0.keyboardID ?? $0.value) == value })
        {
            switch UILibraryCompositeInputRouting.linkSpace(
                key: event.keyCode == 49 ? " " : "Enter", hit: hit,
                modifiers: navigationModifiers(event.modifierFlags),
                viewportHeight: formViewport(
                    width: surface.bounds.width, height: surface.bounds.height
                ).height)
            {
            case .native: return false
            case .pageScroll(let delta):
                scroll(delta)
                return true
            case .notApplicable: break
            }
            if hit.action == .copyText || hit.action == .openLink {
                surface.perform(hit)
            } else {
                handle(hit)
            }
            return true
        }
        if event.keyCode == 125 || event.keyCode == 126 {
            scroll(event.keyCode == 125 ? 48 : -48)
            return true
        }
        return false
    }
    func frame() -> DisplayList { withGalleryLayout { galleryFrame() } }
    func galleryFrame() -> DisplayList {
        var presentation = UILibraryPresentation()
        presentation.hintTime = galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
        presentation.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let nativeInputs = hostLifecycle.nativeInputs()
        var list = UILibrary.draw(
            state: state, width: surface.bounds.width, height: surface.bounds.height,
            scroll: offset,
            nativeRowSearch: rowHost?.usesNativeSearch ?? false,
            nativeCollaborationInputs: nativeInputs[.collaboration] ?? [],
            nativeOverlayInputs: nativeInputs[.overlay] ?? [],
            nativePageInputs: nativeInputs[.pages] ?? [],
            nativeLayoutInputs: nativeInputs[.layout] ?? [],
            nativeDataInputs: nativeInputs[.data] ?? [],
            nativeCompositeInputs: nativeInputs[.composite] ?? [],
            nativeFormWorkflowInputs: nativeInputs[.formWorkflow] ?? [],
            nativeContainerInputs: nativeInputs[.container] ?? [],
            overlayOwnerAvailable: overlayOwnerAvailable,
            pageOwnerAvailable: pageOwnerAvailable, mapRunOwnerAvailable: mapRunOwnerAvailable,
            layoutOwnerAvailable: layoutOwnerAvailable, mediaOwnerAvailable: mediaOwnerAvailable,
            dataOwnerAvailable: dataOwnerAvailable,
            compositeOwnerAvailable: compositeOwnerAvailable,
            formWorkflowOwnerAvailable: formWorkflowOwnerAvailable, presentation: presentation,
            preparedDocuments: surface.preparedDocuments, defersDocumentPreparation: true)
        if pageOwnerAvailable {
            pagesHost.drawOverlays(
                focused: state.focusedValue, hovered: state.hoveredValue, into: &list)
        }
        surface.prepareImagePreviews(&list, focused: state.focusedValue)
        return list
    }
}
