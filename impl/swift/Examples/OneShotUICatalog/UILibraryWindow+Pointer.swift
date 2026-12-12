import StingAppKit
import AppKit
@testable import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    var playgroundInkResolver: (Ink) -> Ink {
        { [weak self] ink in
            self?.playgroundAppearance.resolve(
                ink,
                reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            ) ?? ink
        }
    }

    func makeContextMenu(items: [UIMenuItem], label: String) -> NativeContextMenu {
        NativeContextMenu(
            items: items,
            label: label,
            resolveInk: { [weak self] ink in
                (self?.playgroundAppearance ?? Appearance()).resolve(
                    ink,
                    reduceTransparency: NSWorkspace.shared
                        .accessibilityDisplayShouldReduceTransparency
                )
            },
            glass: { [weak self] in
                (self?.playgroundAppearance ?? Appearance()).usesGlass(
                    reduceTransparency: NSWorkspace.shared
                        .accessibilityDisplayShouldReduceTransparency
                )
            },
            blur: { [weak self] in (self?.playgroundAppearance ?? Appearance()).blursBackground },
            dark: { [weak self] in !(self?.playgroundAppearance ?? Appearance()).theme.isLight },
            textScale: { [weak self] in (self?.playgroundAppearance ?? Appearance()).textScale }
        )
    }

    @discardableResult func showContextMenu(at point: CGPoint? = nil) -> Bool {
        cancelSliderAndSignatureInteractions(closePicker: true)
        guard !closed, !state.drawerOpen, !drawerPresented,
            let target = frame().hits.first(where: { $0.value == "context.trigger" })
        else { return false }
        if let point, !target.rect.contains(point.x, point.y) { return false }
        contextMenu?.close(restoreFocus: false)
        tooltipIntent.cancel()
        profileIntent.cancel()
        state.focusedValue = "context.trigger"
        window?.makeFirstResponder(surface)
        let menu = makeContextMenu(
            items: UILibrary.contextItems(state), label: "Planning notes actions")
        contextMenu = menu
        menu.onSelect = { [weak self, weak menu] result in
            guard let self else { return }
            switch result.id {
            case "open":
                self.state.contextResult = "Planning notes · Project workspace · Updated today"
            case "duplicate":
                self.state.contextCopies += 1
                self.state.contextResult =
                    "Created Planning notes copy \(self.state.contextCopies)."
            case "preview":
                if case .checkbox(let on) = menu?.state.items.first(where: { $0.id == "preview" })?
                    .kind
                {
                    self.state.contextPreview = on
                }
                self.state.contextResult =
                    self.state.contextPreview ? "Preview shown." : "Preview hidden."
            case "name", "recent":
                self.state.contextSort = result.id
                self.state.contextResult =
                    result.id == "name" ? "Sorted by name." : "Sorted by recently edited."
            case "reset":
                self.state.contextPreview = true
                self.state.contextSort = "name"
                self.state.contextCopies = 0
                self.state.contextResult = "Example reset."
            default: break
            }
            self.invalidate()
        }
        do {
            try menu.show(
                at: point
                    ?? CGPoint(
                        x: target.rect.x + target.rect.width / 2,
                        y: target.rect.y + target.rect.height / 2),
                in: surface)
        } catch {
            state.contextResult = "Could not open the menu."
            contextMenu = nil
            invalidate()
            return false
        }
        return true
    }
    func updateHints(width: Double, height: Double) {
        func visible(_ index: Int) -> Bool {
            let card = UILibrary.card(index, width: width, scroll: offset)
            return card.y + 94 >= UILibrary.contentTop - 8 && card.y + 136 <= height && !closed
                && !state.drawerOpen
                && !drawerPresented
        }
        let id = [state.hoveredValue, state.focusedValue].compactMap { $0 }.first { id in
            if id.hasPrefix("hint.") { return visible(44) }
            guard id.hasPrefix("confidence.field."), state.confidenceMenu == nil,
                let index = Int(id.dropFirst("confidence.field.".count)),
                state.confidenceFields.indices.contains(index),
                state.confidenceFields[index].needsReview,
                !closed, !state.drawerOpen, !drawerPresented
            else { return false }
            let row = UILibrary.confidenceRow(index, width: width, scroll: offset)
            return row.y >= UILibrary.contentTop - 8 && row.y + row.height <= height
        }
        if id != nil {
            if let id, id != state.tooltipID {
                tooltipIntent.cancel()
                state.tooltipID = id
            }
            tooltipIntent.update(active: id != nil)
        } else {
            tooltipIntent.cancel()
        }
        if visible(45) {
            profileIntent.update(
                active: state.hoveredValue?.hasPrefix("profile.") == true
                    || state.focusedValue?.hasPrefix("profile.") == true)
        } else {
            profileIntent.cancel()
        }
        state.tooltip = tooltipIntent.state
        state.profilePreview = profileIntent.state
    }
    @discardableResult func dismissHints() -> Bool {
        let citationShown = state.citations.items.contains { $0.isOpen || $0.deadline != nil }
        let shown =
            citationShown || tooltipIntent.state.isOpen || profileIntent.state.isOpen
            || tooltipIntent.state.deadline != nil || profileIntent.state.deadline != nil
        guard shown else { return false }
        tooltipIntent.dismiss()
        profileIntent.dismiss()
        for index in state.citations.items.indices {
            state.citations.items[index].dismiss(at: ProcessInfo.processInfo.systemUptime)
        }
        state.tooltip = tooltipIntent.state
        state.profilePreview = profileIntent.state
        invalidate()
        return true
    }
    func dismissDrawer() {
        state.drawerOpen = false
        state.drawerDragging = false
        state.drawerDrag = 0
        drawerDragStart = nil
        drawerDragLast = nil
        state.focusedValue = drawerReturnFocus
        window?.makeFirstResponder(surface)
        invalidate()
    }
    func drawerLayout() -> UISheetLayout {
        UISheetLayout(
            in: Rect(0, 0, surface.bounds.width, surface.bounds.height), side: state.drawerSide)
    }
    func beginPointer(at point: CGPoint) -> Bool {
        regressionDragging = false
        if !state.drawerOpen, !drawerPresented, point.y >= UILibrary.contentTop - 8 {
            let ghost = state.ghostText.layout(
                in: UILibrary.ghostTextBody(width: surface.bounds.width, scroll: offset),
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            if state.ghostText.suggestionAvailable, ghost.hint.contains(point.x, point.y) {
                acceptGhost()
                return true
            }
            if !timelineBody().contains(point.x, point.y) { state.timelineViews.clearOutside() }
            if !tagsBody().contains(point.x, point.y) { state.tagsOverTime.clearOutside() }
        }
        if beginSliderOrSignaturePointer(at: point, event: nil) { return true }
        if !state.drawerOpen, !drawerPresented, point.y >= UILibrary.contentTop - 8,
            state.imageCompare.beginPointer(
                x: point.x, y: point.y,
                in: UILibrary.imageCompareBody(width: surface.bounds.width, scroll: offset))
        {
            state.focusedValue = "slider:media.compare"
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        if !state.drawerOpen, !drawerPresented, point.y >= UILibrary.contentTop - 8,
            UILibrary.holdConfirmButton(width: surface.bounds.width, scroll: offset).contains(
                point.x, point.y)
        {
            state.focusedValue = "hold.confirm"
            window?.makeFirstResponder(surface)
            holdPointerTracking = true
            _ = state.holdConfirm.begin(at: ProcessInfo.processInfo.systemUptime, input: .pointer)
            invalidate()
            return true
        }
        if state.drawerOpen || drawerPresented {
            let layout = drawerLayout()
            if state.drawerOpen, layout.edge == .bottom, layout.header.contains(point.x, point.y),
                !layout.close.contains(point.x, point.y)
            {
                drawerDragStart = point
                drawerDragLast = (point.y, ProcessInfo.processInfo.systemUptime)
                drawerVelocity = 0
                state.drawerDragging = true
                return true
            }
            return false
        }
        for (i, key) in (UILibrary.statisticsKeys + UILibrary.inferenceKeys).enumerated()
        where
            !(i < 3
            ? UILibrary.statisticsBody(78 + i, width: surface.bounds.width, scroll: offset)
            : UILibrary.inferenceBody(78 + i, width: surface.bounds.width, scroll: offset))
            .contains(point.x, point.y)
        {
            state.statistics.selected["stat." + key] = nil
            if key == "box" { state.statistics.selectedOutlier = nil }
            if key == "polar" { state.polarHover = nil }
            if state.hoveredValue?.hasPrefix("stat." + key + ".") == true {
                state.hoveredValue = nil
            }
        }
        for (i, key) in UILibrary.catalogKeys.enumerated()
        where !UILibrary.catalogBody(84 + i, width: surface.bounds.width, scroll: offset).contains(
            point.x, point.y)
        {
            state.catalog.selected["catalog." + key] = nil
            if state.hoveredValue?.hasPrefix("catalog." + key + ".") == true {
                state.hoveredValue = nil
            }
        }
        if beginGraphPointer(at: point) { return true }
        if point.y >= UILibrary.contentTop - 8,
            let index = UIRegressionChart.index(
                x: point.x, y: point.y, snapshot: state.statistics.regression,
                in: UILibrary.inferenceBody(81, width: surface.bounds.width, scroll: offset))
        {
            regressionDragging = true
            state.statistics.selected["stat.regression"] = index
            state.focusedValue = "stat.regression"
            state.hoveredValue = nil
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        if let index = polarIndex(at: point) {
            state.statistics.selected["stat.polar"] = index
            state.focusedValue = "stat.polar"
            state.polarHover = index
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        let bubbleBody = UILibrary.moreBody(62, width: surface.bounds.width, scroll: offset)
        if point.y >= UILibrary.contentTop - 8, bubbleBody.contains(point.x, point.y) {
            let marks = UIBubbleChart.marks(
                UIBubbleChart.points(
                    UILibrary.bubblePoints(updated: state.moreUpdated.contains("bubble"))),
                in: bubbleBody)
            state.moreSelected["more.bubble"] = UIBubbleChart.nearest(
                x: point.x, y: point.y, marks: marks)
            state.focusedValue = "more.bubble"
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        for (key, index) in [
            ("bubble", 62), ("bars", 63), ("calendar", 64), ("waterfall", 67), ("radar", 68),
            ("funnel", 69),
            ("bullet", 70), ("stacked", 75), ("histogram", 76), ("candles", 77),
        ]
        where
            !(index >= 67
            ? UILibrary.comparisonBody(index, width: surface.bounds.width, scroll: offset)
            : UILibrary.moreBody(index, width: surface.bounds.width, scroll: offset)).contains(
                point.x, point.y)
        { state.moreSelected["more." + key] = nil }

        if !bubbleBody.contains(point.x, point.y) { state.bubbleHover = nil }
        let donut = UILibrary.compactBody(55, width: surface.bounds.width, scroll: offset)
        let values = UILibrary.donutValues(updated: state.compactUpdated.contains("donut"))
        let data = values.enumerated().map { UIChartSlice("Slice", $0.element, color: .accent) }
        if point.y >= UILibrary.contentTop - 8,
            let index = UIDonutChart.index(atX: point.x, y: point.y, data: data, in: donut)
        {
            state.compactSelection["compact.donut"] = index
            state.focusedValue = "compact.donut.\(index)"
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        for (index, key) in ["donut", "gauge", "spark", "heat"].enumerated()
        where !UILibrary.compactBody(55 + index, width: surface.bounds.width, scroll: offset)
            .contains(point.x, point.y)
        { state.compactSelection["compact." + key] = nil }
        let area = sortArea()
        if point.x >= area.x, point.x <= area.x + 32, area.contains(point.x, point.y) {
            let candidate = state.sortable.items.indices.first { index in
                let y =
                    area.y + (sortPositions[state.sortable.items[index].id] ?? Double(index) * 38)
                return y >= UILibrary.contentTop - 8 && y + 32 <= surface.bounds.height
                    && point.y >= y
                    && point.y <= y + 32
            }
            if let index = candidate {
                sortOriginal = state.sortable.items
                state.sortDragging = state.sortable.items[index].id
                sortGrab =
                    point.y - area.y
                    - (sortPositions[state.sortable.items[index].id] ?? Double(index) * 38)
                state.sortDragY =
                    sortPositions[state.sortable.items[index].id] ?? Double(index) * 38
                state.focusedValue = "sort." + state.sortDragging!
                window?.makeFirstResponder(surface)
                invalidate()
                return true
            }
        }
        return beginSlider(at: point)
    }
    func dragPointer(to point: CGPoint, event: NSEvent? = nil) {
        if moveSliderOrSignaturePointer(to: point, event: event) { return }
        if state.imageCompare.isDragging {
            _ = state.imageCompare.movePointer(
                x: point.x, y: point.y,
                in: UILibrary.imageCompareBody(width: surface.bounds.width, scroll: offset))
            invalidate()
            return
        }
        if holdPointerTracking {
            if !UILibrary.holdConfirmButton(width: surface.bounds.width, scroll: offset).contains(
                point.x, point.y)
            {
                state.holdConfirm.cancel(at: ProcessInfo.processInfo.systemUptime)
            }
            invalidate()
            return
        }
        if regressionDragging {
            let body = UILibrary.inferenceBody(81, width: surface.bounds.width, scroll: offset)
            let plot = UIRegressionChart.layout(state.statistics.regression, in: body).plot
            let x = min(plot.x + plot.width, max(plot.x, point.x))
            let y = plot.y + plot.height / 2
            if let index = UIRegressionChart.index(
                x: x, y: y, snapshot: state.statistics.regression, in: body)
            {
                state.statistics.selected["stat.regression"] = index
            }
            state.hoveredValue = nil
            invalidate()
            return
        }
        if dragGraphPointer(to: point) { return }
        if let id = state.sortDragging {
            let area = sortArea()
            let y = point.y - area.y - sortGrab
            state.sortDragY = y
            _ = state.sortable.move(id, to: Int((y + 16) / 38))
            invalidate()
            return
        }
        guard let origin = drawerDragStart else {
            dragSlider(to: point)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = drawerDragLast, now - last.time > 0.001 {
            drawerVelocity = (point.y - last.y) / (now - last.time)
        }
        drawerDragLast = (point.y, now)
        state.drawerDrag = max(0, point.y - origin.y)
        invalidate()
    }
    func endPointer(at point: CGPoint, event: NSEvent? = nil) {
        if magnetCapture != nil {
            let now = ProcessInfo.processInfo.systemUptime
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if magnetCapture == .volume {
                state.magnetSliders.volume.endDrag(at: now, reducedMotion: reduced)
            } else {
                state.magnetSliders.price.endDrag(at: now, reducedMotion: reduced)
            }
            magnetCapture = nil
            state.draggedSlider = nil
            invalidate()
            return
        }
        if state.signaturePad.isDrawing {
            state.signaturePad.endPointer()
            invalidate()
            return
        }
        if state.imageCompare.isDragging {
            _ = state.imageCompare.endPointer(
                x: point.x, y: point.y,
                in: UILibrary.imageCompareBody(width: surface.bounds.width, scroll: offset))
            invalidate()
            return
        }
        if holdPointerTracking {
            holdPointerTracking = false
            let now = ProcessInfo.processInfo.systemUptime
            if UILibrary.holdConfirmButton(width: surface.bounds.width, scroll: offset).contains(
                point.x, point.y)
            {
                if state.holdConfirm.release(at: now, input: .pointer) {
                    state.holdConfirmCount += 1
                }
            } else {
                state.holdConfirm.cancel(at: now)
            }
            invalidate()
            return
        }
        if regressionDragging {
            dragPointer(to: point)
            regressionDragging = false
            invalidate()
            return
        }
        if graphCapture != nil {
            _ = dragGraphPointer(to: point)
            endNetworkPointer(at: point)
            cancelGraphCapture()
            invalidate()
            return
        }
        if let id = state.sortDragging {
            dragPointer(to: point)
            state.sortDragging = nil
            state.sortDragY = nil
            sortOriginal = nil
            announceSort(id)
            invalidate()
            return
        }
        guard let origin = drawerDragStart else {
            dragSlider(to: point)
            endSlider()
            return
        }
        let velocity =
            drawerDragLast.map {
                ProcessInfo.processInfo.systemUptime - $0.time < 0.1 ? drawerVelocity : 0
            } ?? 0
        let dismiss = UISheetLayout.dismissesDrag(distance: point.y - origin.y, velocity: velocity)
        drawerDragStart = nil
        drawerDragLast = nil
        state.drawerDragging = false
        state.drawerDrag = 0
        if dismiss { dismissDrawer() } else { invalidate() }
    }
    func polarIndex(at point: CGPoint) -> Int? {
        guard !closed, !state.drawerOpen, !drawerPresented, point.y >= UILibrary.contentTop - 8
        else { return nil }
        let body = UILibrary.inferenceBody(83, width: surface.bounds.width, scroll: offset)
        guard body.contains(point.x, point.y) else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        let reveal = UILibrary.chartReveal(
            since: state.compactSeen["polar"], at: now,
            reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        return UIPolarAreaChart.index(
            atX: point.x, y: point.y, data: UIPolarAreaChart.example, in: body,
            selectedIndex: state.polarHover ?? state.statistics.selected["stat.polar"],
            reveal: reveal)
    }
    func beginSlider(at point: CGPoint) -> Bool {
        let width = surface.bounds.width
        let tagsLayout = tagsWidthSlider()
        if state.tagsOverTime.view == .auto, !state.drawerOpen, !drawerPresented,
            tagsLayout.hitRect.y >= UILibrary.contentTop - 8,
            tagsLayout.hitRect.y + tagsLayout.hitRect.height <= surface.bounds.height,
            tagsLayout.hitRect.contains(point.x, point.y),
            let value = sliderValue("slider:charts.tags.width")
        {
            sliderDrag.begin(
                id: "slider:charts.tags.width", layout: tagsLayout, x: point.x, value: value)
            state.draggedSlider = "slider:charts.tags.width"
            state.focusedValue = "slider:charts.tags.width"
            window?.makeFirstResponder(surface)
            dragSlider(to: point)
            return true
        }
        for part in ["bounce", "duration"] {
            let id = "slider:motion.playground." + part
            let layout = UILibrary.motionPlaygroundSlider(part, width: width, scroll: offset)
            if layout.hitRect.y >= UILibrary.contentTop - 8,
                layout.hitRect.y + layout.hitRect.height <= surface.bounds.height,
                layout.hitRect.contains(point.x, point.y), let value = sliderValue(id)
            {
                sliderDrag.begin(id: id, layout: layout, x: point.x, value: value)
                state.draggedSlider = id
                state.focusedValue = id
                window?.makeFirstResponder(surface)
                dragSlider(to: point)
                return true
            }
        }
        for id in ["slider:agent.transit.speed", "slider:agent.transit.capacity"] {
            let layout = UILibrary.transitSlider(id, width: width, scroll: offset)
            if layout.hitRect.y >= UILibrary.contentTop - 8,
                layout.hitRect.y + layout.hitRect.height <= surface.bounds.height,
                layout.hitRect.contains(point.x, point.y), let value = sliderValue(id)
            {
                sliderDrag.begin(id: id, layout: layout, x: point.x, value: value)
                state.draggedSlider = id
                state.focusedValue = id
                window?.makeFirstResponder(surface)
                dragSlider(to: point)
                return true
            }
        }
        for index in [26, 27, 35, 80] {
            let layout =
                index == 80
                ? UILibrary.densitySlider(width: width, scroll: offset)
                : sliderLayout(index, width: width)
            guard layout.hitRect.y >= UILibrary.contentTop - 8,
                layout.hitRect.y + layout.hitRect.height <= surface.bounds.height,
                layout.hitRect.contains(point.x, point.y)
            else { continue }
            let id: String
            let value: UISliderValue
            if index == 80 {
                id = "slider:stat.density.bins"
                value = UISliderValue(Double(state.statistics.bins), range: 6...40)
            } else if index == 26 {
                id = "slider:input.volume"
                value = UISliderValue(state.volume)
            } else if index == 35 {
                id = "slider:input.hue"
                value = UISliderValue(state.colorHue, range: 0...360)
            } else {
                let lower = state.priceRange.bounds.setting(state.priceRange.lower)
                let upper = state.priceRange.bounds.setting(state.priceRange.upper)
                let a = abs(point.x - layout.x(for: lower.fraction))
                let b = abs(point.x - layout.x(for: upper.fraction))
                let chooseUpper =
                    b < a
                    || (abs(a - b) < 0.001 && state.focusedValue == "slider:input.price.upper")
                id = chooseUpper ? "slider:input.price.upper" : "slider:input.price.lower"
                value = chooseUpper ? upper : lower
            }
            sliderDrag.begin(id: id, layout: layout, x: point.x, value: value)
            state.draggedSlider = id
            state.focusedValue = id
            window?.makeFirstResponder(surface)
            dragSlider(to: point)
            return true
        }
        return false
    }
    func dragSlider(to point: CGPoint) {
        guard let id = sliderDrag.id else { return }
        let layout =
            id == "slider:charts.tags.width"
            ? tagsWidthSlider()
            : (id.hasPrefix("slider:motion.playground.")
                ? UILibrary.motionPlaygroundSlider(
                    String(id.dropFirst("slider:motion.playground.".count)),
                    width: surface.bounds.width, scroll: offset
                )
                : (id.hasPrefix("slider:agent.transit.")
                    ? UILibrary.transitSlider(id, width: surface.bounds.width, scroll: offset)
                    : (id == "slider:stat.density.bins"
                        ? UILibrary.densitySlider(width: surface.bounds.width, scroll: offset)
                        : sliderLayout(
                            id == "slider:input.hue" ? 35 : (id == "slider:input.volume" ? 26 : 27),
                            width: surface.bounds.width))))
        let configuration = sliderValue(id) ?? state.priceRange.bounds
        changeSlider(
            id, to: sliderDrag.value(at: point.x, layout: layout, configuration: configuration))
    }
    func endSlider() {
        sliderDrag.end()
        state.draggedSlider = nil
    }
}
