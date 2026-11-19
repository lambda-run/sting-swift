import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func synchronizeSourcesFocus() {
        guard state.focusedValue != sourcesFocusLast else { return }
        sourcesFocusLast = state.focusedValue
        state.sourcesPanel.highlight(
            state.focusedValue.flatMap { state.sourcesPanel.sourceIndex(for: $0) })
    }
    func handleSourcesPanel(_ value: String) {
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let body = UILibrary.sourcesPanelBody(width: surface.bounds.width, scroll: offset)
        state.sourcesPanel.prepare(width: body.width)
        var reveal: Int?
        if value.hasPrefix("sources.panel.citation."),
            let occurrence = Int(value.dropFirst("sources.panel.citation.".count))
        {
            reveal = state.sourcesPanel.activateCitation(
                occurrence, at: now, reducedMotion: reduced)
        } else if value.hasPrefix("sources.panel.card."),
            let index = Int(value.dropFirst("sources.panel.card.".count))
        {
            _ = state.sourcesPanel.toggleSource(index, at: now, reducedMotion: reduced)
        } else {
            return
        }
        state.focusedValue = value
        synchronizeSourcesFocus()
        window?.makeFirstResponder(surface)
        if let reveal,
            let card = state.sourcesPanel.layout(in: body, at: now, reducedMotion: true).cards
                .first(where: {
                    $0.index == reveal
                })
        {
            let top = UILibrary.contentTop - 8
            let bottom = surface.bounds.height - 12
            let delta =
                card.bounds.height > bottom - top
                ? card.bounds.y - top
                : (card.bounds.y < top
                    ? card.bounds.y - top : max(0, card.bounds.y + card.bounds.height - bottom))
            if abs(delta) > 0.5 {
                navigationCardTarget = nil
                let target = min(
                    max(0, offset + delta),
                    max(
                        0,
                        UILibrary.contentHeight(width: surface.bounds.width) - surface.bounds.height
                    ))
                if reduced {
                    navigationSpring = nil
                    offset = target
                } else {
                    var spring = ControlSpring(offset, time: now, style: .gentle)
                    spring.retarget(target, at: now)
                    navigationSpring = spring
                }
            }
        }
        invalidate()
    }
    func handleMotionPlayground(_ value: String) {
        let now = ProcessInfo.processInfo.systemUptime
        if value.hasPrefix("motion.playground.type."),
            let type = UIMotionPlayground.TransitionType(
                rawValue: String(value.dropFirst("motion.playground.type.".count)))
        {
            _ = state.motionPlayground.setType(type, at: now)
        } else if value.hasPrefix("motion.playground.preset."),
            let index = Int(value.dropFirst("motion.playground.preset.".count))
        {
            _ = state.motionPlayground.selectPreset(index, at: now)
        } else if value == "motion.playground.replay" || value == "motion.playground.switch" {
            _ = state.motionPlayground.replay(
                at: now, reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        } else if value == "motion.playground.copy" {
            _ = state.motionPlayground.copy(at: now, using: hierarchyCopy)
        }
        state.focusedValue = value
        window?.makeFirstResponder(surface)
        invalidate()
    }
    func closeMonthYearPicker() {
        let picker = monthYearPicker
        monthYearPicker = nil
        monthYearTrigger = nil
        monthYearSession &+= 1
        for index in state.monthYear.pickers.indices { state.monthYear.pickers[index].close() }
        picker?.close()
        if picker != nil { surface.needsDisplay = true }
    }
    func cancelSliderAndSignatureInteractions(closePicker: Bool, at time: Double? = nil) {
        let now = time ?? ProcessInfo.processInfo.systemUptime
        state.magnetSliders.cancel(at: now)
        magnetCapture = nil
        if state.draggedSlider?.hasPrefix("slider:magnet.slider.") == true {
            state.draggedSlider = nil
        }
        state.signaturePad.cancelPointer()
        if closePicker { closeMonthYearPicker() }
    }
    func openMonthYear(_ index: Int, at rect: Rect) {
        guard state.monthYear.pickers.indices.contains(index) else { return }
        let trigger = UILibraryMonthYearState.ids[index]
        state.focusedValue = trigger
        if monthYearPicker != nil, monthYearTrigger == trigger {
            closeMonthYearPicker()
            invalidate()
            return
        }
        guard !state.monthYear.pickers[index].disabled, !state.monthYear.pickers[index].readOnly
        else {
            invalidate()
            return
        }
        cancelSliderAndSignatureInteractions(closePicker: true)
        choices?.close()
        calendarPicker?.close()
        _ = state.monthYear.pickers[index].open()
        monthYearSession &+= 1
        let session = monthYearSession
        do {
            let picker = try MonthYearPickerWindow(
                state: state.monthYear.pickers[index], prefix: trigger + ".panel",
                chosen: { [weak self] model in
                    guard let self, self.monthYearSession == session else { return }
                    self.state.monthYear.pickers[index] = model
                    self.state.focusedValue = trigger
                    self.invalidate()
                })
            picker.dismissed = { [weak self, weak picker] in
                guard let self, self.monthYearPicker === picker else { return }
                self.monthYearPicker = nil
                self.monthYearTrigger = nil
                self.state.monthYear.pickers[index].close()
                self.state.focusedValue = trigger
                if !self.closed, self.window?.isVisible == true {
                    self.window?.makeFirstResponder(self.surface)
                }
                self.invalidate()
            }
            monthYearPicker = picker
            monthYearTrigger = trigger
            picker.surface.setAppearance(playgroundAppearance)
            (picker.window?.contentView as? GlassHost)?.setAppearance(playgroundAppearance)
            picker.show(
                above: NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
                in: surface)
        } catch {
            state.monthYear.pickers[index].close()
            state.pickerStatus = error.localizedDescription
        }
        invalidate()
    }
    func beginSliderOrSignaturePointer(at point: CGPoint, event: NSEvent?) -> Bool {
        guard !closed, !state.drawerOpen, !drawerPresented, monthYearPicker == nil,
            point.y >= UILibrary.contentTop - 8, point.y <= surface.bounds.height
        else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for part in ["volume", "price"] {
            let layout = UILibrary.magnetSliderLayout(
                part, width: surface.bounds.width, scroll: offset)
            guard layout.track.width > 0, layout.hitRect.contains(point.x, point.y) else {
                continue
            }
            let fraction = (point.x - layout.track.x) / layout.track.width
            let option = event?.modifierFlags.contains(.option) == true
            let raw = (part == "volume" ? min(1, max(0, fraction)) * 150 : fraction * 1000)
            if part == "volume" {
                guard
                    state.magnetSliders.volume.beginDrag(
                        rawValue: raw, pixels: layout.track.width, at: now, option: option,
                        reducedMotion: reduced)
                else { continue }
                magnetCapture = .volume
                state.focusedValue = "slider:magnet.slider.volume"
            } else {
                let thumb = state.magnetSliders.price.nearest(to: raw)
                guard
                    state.magnetSliders.price.beginDrag(
                        thumb, rawValue: raw, pixels: layout.track.width, at: now, option: option,
                        reducedMotion: reduced)
                else { continue }
                magnetCapture = thumb == .lower ? .lower : .upper
                state.focusedValue =
                    thumb == .lower
                    ? "slider:magnet.slider.price.lower" : "slider:magnet.slider.price.upper"
            }
            state.draggedSlider = state.focusedValue
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        let body = UILibrary.signaturePadBody(width: surface.bounds.width, scroll: offset)
        let pad = state.signaturePad.layout(in: body).pad
        if state.signaturePad.beginPointer(x: point.x, y: point.y, in: pad, at: now) {
            lastSignaturePNG = nil
            state.focusedValue = "signature.pad.canvas"
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        return false
    }
    func moveSliderOrSignaturePointer(to point: CGPoint, event: NSEvent?) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let capture = magnetCapture {
            let part = capture == .volume ? "volume" : "price"
            let layout = UILibrary.magnetSliderLayout(
                part, width: surface.bounds.width, scroll: offset)
            guard layout.track.width > 0 else {
                cancelSliderAndSignatureInteractions(closePicker: false, at: now)
                return true
            }
            let fraction = (point.x - layout.track.x) / layout.track.width
            let option = event?.modifierFlags.contains(.option) == true
            if capture == .volume {
                _ = state.magnetSliders.volume.drag(
                    rawValue: min(1, max(0, fraction)) * 150, pixels: layout.track.width, at: now,
                    option: option,
                    reducedMotion: reduced)
            } else {
                _ = state.magnetSliders.price.drag(
                    rawValue: fraction * 1000, pixels: layout.track.width, at: now, option: option,
                    reducedMotion: reduced)
            }
            invalidate()
            return true
        }
        if state.signaturePad.isDrawing {
            let pad = state.signaturePad.layout(
                in: UILibrary.signaturePadBody(width: surface.bounds.width, scroll: offset)
            ).pad
            let pen = event.map { $0.type == .tabletPoint || $0.subtype == .tabletPoint } ?? false
            _ = state.signaturePad.movePointer(
                x: point.x, y: point.y, in: pad, at: now, kind: pen ? .pen : .mouse,
                pressure: Double(event?.pressure ?? 0))
            invalidate()
            return true
        }
        return false
    }
    func handleSignaturePad(_ value: String) {
        let now = ProcessInfo.processInfo.systemUptime
        if value == "signature.pad.undo" {
            _ = state.signaturePad.undo(at: now)
            lastSignaturePNG = nil
        } else if value == "signature.pad.clear" {
            _ = state.signaturePad.clear(at: now)
            lastSignaturePNG = nil
        } else if value == "signature.pad.confirm" {
            let pad = state.signaturePad.layout(
                in: UILibrary.signaturePadBody(width: surface.bounds.width, scroll: offset)
            ).pad
            let ink = playgroundAppearance.theme.resolve(.text)
            let scale = window?.backingScaleFactor ?? 1
            var encoded: Data?
            lastSignaturePNG = nil
            _ = state.signaturePad.confirm(
                at: now,
                using: { snapshot in
                    do {
                        encoded = try UISignaturePNG.data(
                            snapshot, width: pad.width, height: pad.height, scale: scale, ink: ink)
                        return true
                    } catch { return false }
                })
            lastSignaturePNG = encoded
            if !state.signaturePad.announcement.isEmpty {
                NSAccessibility.post(
                    element: surface, notification: .announcementRequested,
                    userInfo: [
                        .announcement: state.signaturePad.announcement,
                        .priority: NSAccessibilityPriorityLevel.low.rawValue,
                    ])
            }
        } else {
            return
        }
        state.focusedValue = value
        window?.makeFirstResponder(surface)
        invalidate()
    }
    func navigateSliderAndMonthYearControls(_ event: NSEvent) -> Bool {
        guard !state.drawerOpen, !drawerPresented, monthYearPicker == nil else { return false }
        if [48, 53].contains(event.keyCode), magnetCapture != nil || state.signaturePad.isDrawing {
            cancelSliderAndSignatureInteractions(closePicker: false)
            invalidate()
            if event.keyCode == 53 { return true }
        }
        guard let focus = state.focusedValue else { return false }
        if focus.hasPrefix("slider:magnet.slider.") {
            let keys: [UInt16: UIMagnetSlider.Key] = [
                123: .left, 124: .right, 125: .down, 126: .up, 116: .pageUp, 121: .pageDown,
                115: .home, 119: .end,
            ]
            guard let key = keys[event.keyCode] else { return false }
            let now = ProcessInfo.processInfo.systemUptime
            let flags = event.modifierFlags
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if magnetCapture != nil {
                cancelSliderAndSignatureInteractions(closePicker: false, at: now)
            }
            if focus == "slider:magnet.slider.volume" {
                _ = state.magnetSliders.volume.key(
                    key, at: now, command: flags.contains(.command),
                    control: flags.contains(.control),
                    option: flags.contains(.option), reducedMotion: reduced)
            } else {
                _ = state.magnetSliders.price.key(
                    key, thumb: focus.hasSuffix(".lower") ? .lower : .upper, at: now,
                    command: flags.contains(.command),
                    control: flags.contains(.control), option: flags.contains(.option),
                    reducedMotion: reduced)
            }
            invalidate()
            return true
        }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        if focus.hasPrefix("magnet.slider.pull."),
            [123, 124, 125, 126, 115, 119].contains(event.keyCode)
        {
            let values = UIMagnet.Pull.allCases
            let index = values.firstIndex(of: state.magnetSliders.pull) ?? 0
            let next =
                event.keyCode == 115
                ? 0
                : (event.keyCode == 119
                    ? values.count - 1
                    : (index + ([123, 126].contains(event.keyCode) ? values.count - 1 : 1))
                        % values.count)
            _ = state.magnetSliders.setPull(values[next])
            state.focusedValue = "magnet.slider.pull." + values[next].rawValue
            invalidate()
            return true
        }
        if event.keyCode == 125, let index = UILibraryMonthYearState.index(for: focus),
            let hit = frame().hits.first(where: { $0.value == focus })
        {
            openMonthYear(index, at: hit.rect)
            return true
        }
        return false
    }
    func handleCarousel(_ value: String) {
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if value == "media.carousel.previous" {
            _ = state.carousel.key(.left, at: now, reducedMotion: reduced)
        } else if value == "media.carousel.next" {
            _ = state.carousel.key(.right, at: now, reducedMotion: reduced)
        } else if value.hasPrefix("media.carousel.dot."),
            let index = Int(value.dropFirst("media.carousel.dot.".count))
        {
            _ = state.carousel.select(index, at: now, reducedMotion: reduced)
        }
        state.focusedValue = value
        window?.makeFirstResponder(surface)
        invalidate()
    }
}
