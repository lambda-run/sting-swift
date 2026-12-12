import StingAppKit
import AppKit
@testable import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func configureGhostInput() {
        ghostInput = UILibraryGhostInput(in: surface, value: state.ghostText.value)
        ghostInput.changed = { [weak self] in
            guard let self else { return }
            self.synchronizeGhostDraft()
            self.invalidate()
        }
        ghostInput.focusChanged = { [weak self] focused in
            guard let self else { return }
            if focused {
                self.state.focusedValue = "ghost.text.input"
            } else if self.state.focusedValue == "ghost.text.input" {
                self.state.focusedValue = nil
            }
            self.refreshPlaygroundInputColors()
            self.invalidate()
        }
        ghostInput.geometryChanged = { [weak self] in self?.invalidate() }
        ghostInput.command = { [weak self] selector in
            guard let self else { return false }
            self.synchronizeGhostDraft()
            if selector == #selector(NSResponder.insertTab(_:)),
                self.ghostInput.editor?.hasMarkedText() != true,
                self.acceptGhost()
            {
                return true
            }
            if selector == #selector(NSResponder.insertTab(_:))
                || selector == #selector(NSResponder.insertBacktab(_:))
            {
                if self.ghostInput.editor?.hasMarkedText() == true { return false }
                self.state.focusedValue = "ghost.text.input"
                self.window?.makeFirstResponder(self.surface)
                self.moveFocus(backward: selector == #selector(NSResponder.insertBacktab(_:)))
                return true
            }
            return false
        }
    }
    func synchronizeGhostDraft(at time: Double? = nil) {
        guard ghostInput != nil else { return }
        _ = state.ghostText.update(
            ghostInput.text, isComposing: ghostInput.editor?.hasMarkedText() ?? false,
            at: time ?? ProcessInfo.processInfo.systemUptime)
    }
    @discardableResult func acceptGhost() -> Bool {
        synchronizeGhostDraft()
        guard
            let value = state.ghostText.accept(
                at: ProcessInfo.processInfo.systemUptime,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        else { return false }
        ghostInput.accept(value)
        state.focusedValue = "ghost.text.input"
        refreshPlaygroundInputColors()
        invalidate()
        return true
    }
    func placeGhostInput(width: Double, height: Double) {
        let layout = state.ghostText.layout(
            in: UILibrary.ghostTextBody(width: width, scroll: offset),
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let available =
            !closed && window?.isVisible == true && window?.isMiniaturized == false
            && window?.occlusionState.contains(.visible) == true && !NSApp.isHidden
            && !state.drawerOpen
            && !drawerPresented && monthYearPicker == nil && calendarPicker == nil && choices == nil
            && activeDialog?.window?.isVisible != true
        let hidden =
            !available || layout.field.y < UILibrary.contentTop - 8
            || layout.field.y + layout.field.height > height
        ghostInput.place(layout.editor, font: layout.editorFontSize, hidden: hidden)
        guard !hidden else {
            ghostHorizontalScroll = 0
            return
        }
        let muted = playgroundAppearance.theme.resolve(.muted)
        let placeholderKey = "\(muted.r)/\(muted.g)/\(muted.b)/\(layout.editorFontSize)"
        if ghostPlaceholderKey != placeholderKey {
            ghostPlaceholderKey = placeholderKey
            ghostInput.field.placeholderAttributedString = NSAttributedString(
                string: "Write a message",
                attributes: [
                    .foregroundColor: NSColor(
                        calibratedRed: muted.r, green: muted.g, blue: muted.b, alpha: 1),
                    .font: NSFont.systemFont(ofSize: layout.editorFontSize),
                ])
        }
        ghostHorizontalScroll = ghostInput.horizontalScroll(
            layout: layout, prefixAdvance: state.ghostText.prefixAdvance,
            scale: state.ghostText.scale(
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
    }
    func postAccessibilityAnnouncement(_ text: String) {
        NSAccessibility.post(
            element: surface, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.low.rawValue])
    }
    func handleTextAssistanceAndTags(_ hit: HitRegion) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if hit.value == "ghost.text.input" {
            state.focusedValue = hit.value
            ghostInput.focus()
            refreshPlaygroundInputColors()
            invalidate()
            return true
        }
        if hit.value == "ghost.text.accept" {
            _ = acceptGhost()
            return true
        }
        if hit.value.hasPrefix("suggested.edit.") {
            switch hit.value {
            case "suggested.edit.request", "suggested.edit.retry":
                guard let token = state.suggestedEdit.beginRequest(at: now) else { return true }
                suggestedTask?.cancel()
                suggestedGeneration &+= 1
                let generation = suggestedGeneration
                suggestedTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                    guard let self, !Task.isCancelled, !self.closed,
                        self.suggestedGeneration == generation
                    else {
                        return
                    }
                    _ = self.state.suggestedEdit.resolve(
                        token, outcome: .success(UILibrary.suggestedEditAfter),
                        at: ProcessInfo.processInfo.systemUptime
                    )
                    self.suggestedTask = nil
                    self.invalidate()
                }
            case "suggested.edit.accept": _ = state.suggestedEdit.decide(accept: true, at: now)
            case "suggested.edit.reject": _ = state.suggestedEdit.decide(accept: false, at: now)
            case "suggested.edit.undo": _ = state.suggestedEdit.undo(at: now)
            default: return true
            }
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        if hit.action == .adjustSlider, hit.keyboardID == "slider:charts.tags.width",
            let value = Double(hit.value),
            value.isFinite
        {
            state.focusedValue = "slider:charts.tags.width"
            changeSlider("slider:charts.tags.width", to: value)
            return true
        }
        guard hit.value.hasPrefix("charts.tags.") else { return false }
        let value = String(hit.value.dropFirst("charts.tags.".count))
        let effect = state.tagsOverTime.action(value, at: now, coarse: false)
        if value == "width" {
            state.focusedValue = "slider:charts.tags.width"
        } else if value.hasPrefix("tag.") || value.hasPrefix("chart.tag.")
            || value.hasPrefix("inspect.tag.")
        {
            let lanes = state.tagsOverTime.geometry(in: tagsBody()).lanes
            let isLane = lanes.contains(
                hit.rect.x + hit.rect.width / 2, hit.rect.y + hit.rect.height / 2)
            state.focusedValue =
                state.tagsOverTime.view == .journal
                ? "charts.tags.journal"
                : (state.tagsOverTime.view == .ribbon
                    ? "charts.tags.ribbon"
                    : (isLane ? "charts.tags.lanes.plot" : "charts.tags.tags"))
        } else {
            state.focusedValue = hit.keyboardID ?? hit.value
        }
        handleTagsEffect(effect)
        window?.makeFirstResponder(surface)
        invalidate()
        return true
    }
    func handleTagsEffect(_ effect: UITagsOverTime.Effect) {
        switch effect {
        case .selected:
            if !state.tagsOverTime.announcement.isEmpty {
                tagsAnnouncement = state.tagsOverTime.announcement
                postAccessibilityAnnouncement(tagsAnnouncement)
            }
        case .edit(let id):
            if let tag = state.tagsOverTime.day.tags.first(where: { $0.id == id }) {
                tagsToast = "Edit \(tag.label) · Open your edit form here."
                tagsToastDeadline = ProcessInfo.processInfo.systemUptime + 5
            }
        case .deleted(let id):
            if let tag = state.tagsOverTime.day.tags.first(where: { $0.id == id }) {
                tagsToast = "Deleted \(tag.label) · \(state.tagsOverTime.time(tag.at))"
                tagsToastDeadline = ProcessInfo.processInfo.systemUptime + 5
                postAccessibilityAnnouncement(tagsToast!)
            }
        case .undone:
            tagsToast = nil
            tagsToastDeadline = nil
            postAccessibilityAnnouncement("Deletion undone")
        case .none: break
        }
    }
    func navigateTagsOverTime(_ event: NSEvent) -> Bool {
        guard !state.drawerOpen, !drawerPresented,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            let focus = state.focusedValue,
            focus.hasPrefix("charts.tags.")
        else { return false }
        let keys: [UInt16: UITagsOverTime.Key] = [
            123: .left, 124: .right, 125: .down, 126: .up, 115: .home, 119: .end, 36: .enter,
            49: .enter, 53: .escape,
        ]
        guard let key = keys[event.keyCode] else { return false }
        let value = String(focus.dropFirst("charts.tags.".count))
        let group = value.hasPrefix("view.") ? "views" : value
        guard
            ["views", "series", "tags", "lanes.plot", "ribbon", "ribbon.compact", "journal"]
                .contains(group)
        else {
            return false
        }
        handleTagsEffect(
            state.tagsOverTime.key(
                key, group: group == "lanes.plot" ? "lanes" : group, in: tagsBody()))
        if group == "views" {
            state.focusedValue = "charts.tags.view." + state.tagsOverTime.view.rawValue
        }
        invalidate()
        return true
    }
    func hoverTagsOverTime(_ point: CGPoint?) {
        let old = state.tagsOverTime.active
        let oldCrosshair = state.tagsOverTime.crosshair
        if let point, !state.drawerOpen, !drawerPresented, point.y >= UILibrary.contentTop - 8,
            tagsBody().contains(point.x, point.y)
        {
            state.tagsOverTime.pointerMoved(x: point.x, y: point.y)
            let body = tagsBody()
            let geometry = state.tagsOverTime.geometry(in: body)
            let value = surface.hoveredHit?.value ?? ""
            let prefixes = [
                "charts.tags.chart.tag.", "charts.tags.inspect.tag.", "charts.tags.tag.",
            ]
            if let prefix = prefixes.first(where: { value.hasPrefix($0) }) {
                state.tagsOverTime.hover(String(value.dropFirst(prefix.count)))
            } else if geometry.plot.contains(point.x, point.y) {
                state.tagsOverTime.inspectPoint(x: point.x, in: body)
            } else {
                state.tagsOverTime.pointerLeave()
            }
        } else {
            state.tagsOverTime.pointerLeave()
        }
        if old != state.tagsOverTime.active || oldCrosshair != state.tagsOverTime.crosshair {
            invalidate()
        }
    }
}
