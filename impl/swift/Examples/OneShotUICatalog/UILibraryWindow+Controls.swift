import StingAppKit
import AppKit
@testable import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func advanceCatalog(width: Double, height: Double, at now: Double) {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        state.catalog.prepareTree(
            in: UILibrary.catalogBody(84, width: width, scroll: offset), at: now,
            seen: state.compactSeen["treemap"],
            reduced: reduced)
        func visible(_ index: Int) -> Bool {
            let body = UILibrary.catalogBody(index, width: width, scroll: offset)
            return !closed && window?.isVisible == true && window?.isMiniaturized == false
                && !NSApp.isHidden
                && !state.drawerOpen && !drawerPresented
                && body.y + body.height > UILibrary.contentTop - 8
                && body.y < height
        }
        if catalogSchedule.due(
            "treemap", at: now, enabled: state.catalog.treemapAuto, visible: visible(84),
            interval: 2.2)
        {
            state.catalog.autoTree(at: now, seen: state.compactSeen["treemap"], reduced: reduced)
        }
        if catalogSchedule.due(
            "sparks", at: now, enabled: state.catalog.live, visible: visible(87), interval: 1.4)
        {
            state.catalog.tick(at: now, reduced: reduced)
        }
        let deadline = catalogSchedule.next
        guard deadline != catalogWakeDeadline else { return }
        catalogWakeTask?.cancel()
        catalogWakeTask = nil
        catalogWakeDeadline = deadline
        guard let deadline else { return }
        catalogWakeTask = Task { [weak self] in
            do {
                try await Task.sleep(
                    for: .seconds(max(0, deadline - ProcessInfo.processInfo.systemUptime)))
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.catalogWakeDeadline == deadline else { return }
            self.catalogWakeTask = nil
            self.catalogWakeDeadline = nil
            if !self.closed { self.invalidate() }
        }
    }
    func handleCatalog(_ value: String) {
        let parts = value.split(separator: ".").map(String.init)
        guard parts.count >= 2, UILibrary.catalogKeys.contains(parts[1]) else { return }
        let key = parts[1]
        let id = "catalog." + key
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        state.hoveredValue = nil
        if key == "forecast", parts.count == 4, parts[2] == "range", let range = Int(parts[3]) {
            state.catalog.changeRange(range, at: now)
            state.focusedValue = value
        } else if key == "treemap", parts.count == 3,
            ["randomise", "grow", "shuffle"].contains(parts[2])
        {
            state.catalog.mutateTree(
                parts[2], at: now, seen: state.compactSeen[key], reduced: reduced)
            state.focusedValue = value
        } else if value == "catalog.treemap.auto" {
            state.catalog.treemapAuto.toggle()
            if state.catalog.treemapAuto {
                state.catalog.mutateTree(
                    "grow", at: now, seen: state.compactSeen[key], reduced: reduced)
            }
            state.focusedValue = value
        } else if value == "catalog.sparks.live" {
            state.catalog.live.toggle()
            state.focusedValue = value
        } else if parts.last == "replay" {
            state.compactSeen[key] = now
            state.catalog.selected[id] = nil
            state.focusedValue = value
        } else {
            if parts.count == 3, let index = Int(parts[2]) { state.catalog.selected[id] = index }
            state.focusedValue = id
        }
        window?.makeFirstResponder(surface)
        invalidate()
    }
    func navigateCatalog(_ event: NSEvent) -> Bool {
        guard let focus = state.focusedValue, focus.hasPrefix("catalog."),
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        let parts = focus.split(separator: ".").map(String.init)
        if parts.count == 4, parts[1] == "forecast", parts[2] == "range", let range = Int(parts[3]),
            [123, 124, 125, 126, 115, 119].contains(event.keyCode)
        {
            let ranges = [7, 30, 90]
            let index = ranges.firstIndex(of: range) ?? 1
            let next =
                event.keyCode == 115
                ? 0
                : (event.keyCode == 119
                    ? 2 : (index + ([123, 126].contains(event.keyCode) ? 2 : 1)) % 3)
            handleCatalog("catalog.forecast.range.\(ranges[next])")
            return true
        }
        guard parts.count == 2 else { return false }
        if event.keyCode == 53 {
            state.catalog.selected[focus] = nil
            state.hoveredValue = nil
            invalidate()
            return true
        }
        let keys: [UInt16: UIChartKey] = [
            123: .previous, 124: .next, 125: .down, 126: .up, 115: .home, 119: .end,
        ]
        guard let key = keys[event.keyCode] else { return false }
        if parts[1] == "treemap" {
            state.catalog.selected[focus] = UITreemap.navigate(
                state.catalog.selected[focus], in: state.catalog.tree, key: key)
        } else {
            let count =
                parts[1] == "forecast"
                ? (UILibraryCatalogData.forecast[state.catalog.range]?.count ?? 0)
                : (parts[1] == "combo" ? 7 : 9)
            state.catalog.selected[focus] = UIChartNavigation.index(
                state.catalog.selected[focus], count: count, key: key)
        }
        state.hoveredValue = nil
        invalidate()
        return true
    }
    func handleStatistics(_ value: String) {
        let parts = value.split(separator: ".").map(String.init)
        guard parts.count >= 2,
            (UILibrary.statisticsKeys + UILibrary.inferenceKeys).contains(parts[1])
        else { return }
        let key = parts[1]
        let id = "stat." + key
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let seen = state.compactSeen[key]
        state.hoveredValue = nil
        if value == "stat.regression.prediction" {
            state.statistics.prediction.toggle()
            state.focusedValue = value
        } else if value == "stat.polar.replay" {
            state.compactSeen["polar"] = now
            state.statistics.selected[id] = nil
            state.polarHover = nil
            state.focusedValue = value
        } else if parts.count == 4, parts[2] == "mode", let mode = Int(parts[3]),
            (0..<3).contains(mode)
        {
            if key == "errors" {
                state.statistics.changeErrors(
                    mode: [.sd, .se, .confidence95][mode], at: now, seen: seen, reduced: reduced)
            } else if key == "box" {
                state.statistics.boxMode = [.box, .violin, .both][mode]
                state.statistics.selectedOutlier = nil
            }
            state.focusedValue = value
        } else if parts.last == "resample" {
            if key == "errors" {
                state.statistics.changeErrors(resample: true, at: now, seen: seen, reduced: reduced)
            } else if key == "box" {
                state.statistics.resampleBoxes(at: now, seen: seen, reduced: reduced)
                state.statistics.selectedOutlier = nil
            } else if key == "density" {
                state.statistics.changeDensity(
                    resample: true, at: now, seen: seen, reduced: reduced)
            } else if key == "regression" {
                state.statistics.resampleRegression(at: now, seen: seen, reduced: reduced)
            } else if key == "forest" {
                state.statistics.resampleForest(at: now, seen: seen, reduced: reduced)
            }
            state.focusedValue = value
        } else {
            if parts.count == 3, let index = Int(parts[2]) {
                state.statistics.selected[id] = index
                state.statistics.selectedOutlier = nil
            } else if key == "box", parts.count == 5, parts[2] == "outlier",
                let group = Int(parts[3]),
                let outlier = Int(parts[4])
            {
                state.statistics.selected[id] = group
                state.statistics.selectedOutlier = outlier
            }
            state.focusedValue = id
        }
        window?.makeFirstResponder(surface)
        invalidate()
    }
    func navigateStatistics(_ event: NSEvent) -> Bool {
        guard let focus = state.focusedValue, focus.hasPrefix("stat."),
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        let parts = focus.split(separator: ".").map(String.init)
        if parts.count == 4, parts[2] == "mode", let selected = Int(parts[3]),
            [123, 124, 125, 126, 115, 119].contains(event.keyCode)
        {
            let next =
                event.keyCode == 115
                ? 0
                : (event.keyCode == 119
                    ? 2 : (selected + ([123, 126].contains(event.keyCode) ? 2 : 1)) % 3)
            handleStatistics("stat." + parts[1] + ".mode.\(next)")
            return true
        }
        guard parts.count == 2 else { return false }
        if event.keyCode == 53 {
            state.statistics.selected[focus] = nil
            state.statistics.selectedOutlier = nil
            state.hoveredValue = nil
            state.polarHover = nil
            invalidate()
            return true
        }
        let keys: [UInt16: UIChartKey] = [
            123: .previous, 124: .next, 125: .down, 126: .up, 115: .home, 119: .end,
        ]
        guard let key = keys[event.keyCode] else { return false }
        let count =
            parts[1] == "density"
            ? state.statistics.bins
            : (parts[1] == "regression"
                ? 41
                : (parts[1] == "forest"
                    ? state.statistics.forest.rows.count + 1
                    : (parts[1] == "polar" ? UIPolarAreaChart.example.count : 4)))
        if let index = UIChartNavigation.index(
            state.statistics.selected[focus], count: count, key: key,
            start: parts[1] == "regression" ? 20 : 0)
        {
            state.statistics.selected[focus] = index
        }
        state.statistics.selectedOutlier = nil
        state.hoveredValue = nil
        state.polarHover = nil
        invalidate()
        return true
    }
    func sliderValue(_ id: String) -> UISliderValue? {
        switch id {
        case "slider:charts.tags.width":
            UISliderValue(state.tagsOverTime.widthPercent, range: 35...100)
        case "slider:magnet.slider.volume": state.magnetSliders.volume.configuration
        case "slider:magnet.slider.price.lower": state.magnetSliders.price.lower.configuration
        case "slider:magnet.slider.price.upper": state.magnetSliders.price.upper.configuration
        case "slider:agent.transit.speed":
            UISliderValue(state.agents.transit.speed, range: 0.25...3, step: 0.25)
        case "slider:agent.transit.capacity":
            UISliderValue(Double(state.agents.transit.maxJobs), range: 1...6)
        case "slider:stat.density.bins": UISliderValue(Double(state.statistics.bins), range: 6...40)
        case "slider:input.volume": UISliderValue(state.volume)
        case "slider:input.price.lower": state.priceRange.lowerControl
        case "slider:input.price.upper": state.priceRange.upperControl
        case "slider:motion.playground.bounce":
            state.motionPlayground.type == .spring ? state.motionPlayground.bounceControl : nil
        case "slider:motion.playground.duration": state.motionPlayground.durationControl
        case "slider:media.compare": state.imageCompare.sliderValue
        case "slider:input.hue": UISliderValue(state.colorHue, range: 0...360)
        default: nil
        }
    }
    func changeSlider(_ id: String, to value: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if id == "slider:charts.tags.width" {
            state.tagsOverTime.setWidth(value, at: now)
            invalidate()
            return
        }
        if id == "slider:magnet.slider.volume" {
            _ = state.magnetSliders.volume.setValue(value, at: now, reducedMotion: reduced)
            invalidate()
            return
        }
        if id == "slider:magnet.slider.price.lower" || id == "slider:magnet.slider.price.upper" {
            _ = state.magnetSliders.price.setValue(
                value, thumb: id.hasSuffix(".lower") ? .lower : .upper, at: now,
                reducedMotion: reduced)
            invalidate()
            return
        }
        if id == "slider:motion.playground.bounce" {
            _ = state.motionPlayground.setBounce(value, at: ProcessInfo.processInfo.systemUptime)
            invalidate()
            return
        }
        if id == "slider:motion.playground.duration" {
            _ = state.motionPlayground.setDuration(value, at: ProcessInfo.processInfo.systemUptime)
            invalidate()
            return
        }
        if id == "slider:media.compare" {
            _ = state.imageCompare.setPosition(value)
            invalidate()
            return
        }
        if id == "slider:agent.transit.speed" {
            state.agents.transit.speed = value
            invalidate()
            return
        }
        if id == "slider:agent.transit.capacity" {
            state.agents.transit.maxJobs = Int(value.rounded())
            invalidate()
            return
        }
        if id == "slider:stat.density.bins" {
            state.statistics.changeDensity(
                bins: Int(value.rounded()), at: ProcessInfo.processInfo.systemUptime,
                seen: state.compactSeen["density"],
                reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            invalidate()
            return
        }
        var hit = HitRegion(Rect(0, 0, 1, 1), .adjustSlider, String(value))
        hit.keyboardID = id
        state.activate(hit)
        if id == "slider:input.hue" { colorInput.synchronize(state.colorDraft) }
        invalidate()
    }
    func taskLayout() -> UITaskListLayout {
        let card = UILibrary.card(50, width: surface.bounds.width, scroll: offset)
        return UITaskListLayout(in: Rect(card.x + 20, card.y + 76, card.width - 40, 168))
    }
    func sortArea() -> Rect {
        let card = UILibrary.card(51, width: surface.bounds.width, scroll: offset)
        return Rect(card.x + 20, card.y + 76, card.width - 40, 146)
    }
    func addTask() {
        let now = ProcessInfo.processInfo.systemUptime
        guard state.tasks.add(state.taskDraft, at: now) else {
            state.taskErrorAt = now
            taskInput.focus()
            invalidate()
            return
        }
        state.taskDraft = ""
        state.taskErrorAt = nil
        taskInput.synchronize("")
        state.taskScroll = state.tasks.scroll(
            .greatestFiniteMagnitude, height: taskLayout().rows.height)
        state.focusedValue = "tasks.input"
        taskInput.focus()
        invalidate()
    }
    func announceSort(_ id: String) {
        guard let index = state.sortable.items.firstIndex(where: { $0.id == id }) else { return }
        state.sortLifted = id
        state.sortLiftedAt = ProcessInfo.processInfo.systemUptime
        state.sortAnnouncement =
            "\(state.sortable.items[index].title) moved to position \(index+1) of \(state.sortable.items.count)."
    }
    func cancelSort() {
        if let original = sortOriginal { state.sortable = UIListState(original) }
        sortOriginal = nil
        state.sortDragging = nil
        state.sortDragY = nil
    }
}
