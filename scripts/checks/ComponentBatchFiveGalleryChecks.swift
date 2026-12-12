import StingAppKit
import AppKit
import ImageIO
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Native event routing, popup lifetime and PNG output; pure resolver details
/// remain in the package tests. Uses the production catalog and Metal surface.
@MainActor enum ComponentBatchFiveGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        try await size(1280, 840, controller)
        try await monthYear(controller)
        try await magnets(controller)
        try await signature(controller)
        print(
            "Native batch-five checks passed: month/year drilldown/constraints/focus, magnetic pointer/Option/keyboard/AX/range/cancellation, signature strokes/undo/clear/validation/transparent PNG/resize/wheel."
        )
    }
    private static func hit(_ id: String, _ c: UILibraryWindow, line: Int = #line) -> HitRegion {
        guard let hit = GalleryCheckSupport.frame(c).hits.first(where: { $0.value == id || $0.keyboardID == id }) else {
            preconditionFailure("Missing batch-five target \(id), line \(line)")
        }
        return hit
    }
    private static func wait(line: Int = #line, _ condition: () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while ProcessInfo.processInfo.systemUptime < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure("Batch-five timeout at line \(line)")
    }
    private static func size(_ width: Double, _ height: Double, _ c: UILibraryWindow) async throws {
        c.window?.setContentSize(NSSize(width: width, height: height))
        try await wait {
            abs(c.surface.bounds.width - width) < 0.5 && abs(c.surface.bounds.height - height) < 0.5
        }
    }
    private static func jump(_ index: Int, _ c: UILibraryWindow) {
        c.scroll(-100_000)
        c.scroll(
            UILibrary.navigationScrollTarget(
                index, width: c.surface.bounds.width, height: c.surface.bounds.height))
        _ = GalleryCheckSupport.frame(c)
    }
    private static func key(_ code: UInt16, window: NSWindow, flags: NSEvent.ModifierFlags = [])
        -> NSEvent
    {
        NativeCheckSupport.key(code, windowNumber: window.windowNumber, modifiers: flags,
            timestamp: ProcessInfo.processInfo.systemUptime)
    }
    private static func mouse(
        _ type: NSEvent.EventType, _ point: CGPoint, _ c: UILibraryWindow,
        flags: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: c.surface.convert(point, to: nil), modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: c.window!.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
    }
    private static func click(_ id: String, _ c: UILibraryWindow) {
        let r = hit(id, c).rect, p = CGPoint(x: r.x + r.width / 2, y: r.y + r.height / 2)
        c.surface.mouseDown(with: mouse(.leftMouseDown, p, c))
        c.surface.mouseUp(with: mouse(.leftMouseUp, p, c))
        _ = GalleryCheckSupport.frame(c)
    }
    private static func monthYear(_ c: UILibraryWindow) async throws {
        jump(106, c)
        precondition(!GalleryCheckSupport.frame(c).hits.contains { $0.value == "month.year.disabled" })
        func open(_ id: String) async throws -> MonthYearPickerWindow {
            click(id, c)
            try await wait {
                NSApp.windows.contains {
                    $0.isVisible && $0.windowController is MonthYearPickerWindow
                        && $0.alphaValue == 1
                }
            }
            return NSApp.windows.first {
                $0.isVisible && $0.windowController is MonthYearPickerWindow
            }!.windowController as! MonthYearPickerWindow
        }
        var picker = try await open("month.year.month")
        precondition(picker.window?.parent === c.window && picker.state.shownYear == 2026)
        precondition(
            picker.surface.localAppearance?.theme == c.playgroundAppearanceValue.theme
                && picker.surface.localAppearance?.glass == c.playgroundAppearanceValue.glass,
            "Native popup must inherit the catalog's local theme and transparency")
        picker.surface.keyDown(with: key(121, window: picker.window!))
        precondition(picker.state.shownYear == 2027 && !picker.state.canNext)
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "month.year.month.panel.title"))
        precondition(picker.state.view == .years)
        picker.surface.keyDown(with: key(121, window: picker.window!))
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "month.year.month.panel.tile.2028"))
        precondition(
            picker.state.view == .years && picker.window!.isVisible,
            "Unavailable years must reject a press while remaining focusable")
        picker.surface.keyDown(with: key(116, window: picker.window!))
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "month.year.month.panel.tile.2027"))
        precondition(picker.state.view == .months)
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "month.year.month.panel.tile.2"))
        try await wait { picker.window?.isVisible != true }
        precondition(c.monthYearPlayback.pickers[0].serialized == "2027-02")
        precondition(c.window?.firstResponder === c.surface)
        picker = try await open("month.year.month")
        precondition(picker.state.shownYear == 2027 && picker.state.focusedTile == 2)
        picker.surface.keyDown(with: key(53, window: picker.window!))
        try await wait { picker.window?.isVisible != true }
        precondition(c.monthYearPlayback.pickers[0].serialized == "2027-02")
        picker = try await open("month.year.year")
        picker.surface.keyDown(with: key(121, window: picker.window!))
        picker.surface.keyDown(with: key(119, window: picker.window!))
        precondition(picker.state.focusedTile == picker.state.pageEnd)
        picker.surface.keyDown(with: key(36, window: picker.window!))
        precondition(picker.window!.isVisible, "An out-of-bounds End tile must not commit")
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "month.year.year.panel.tile.2030"))
        try await wait { picker.window?.isVisible != true }
        precondition(c.monthYearPlayback.pickers[1].serialized == "2030")
        try await size(420, 620, c)
        jump(106, c)
        picker = try await open("month.year.empty")
        let screen = picker.window!.screen!.visibleFrame
        precondition(
            screen.contains(picker.window!.frame),
            "Anchored popup must fit its screen at narrow widths")
        picker.close()
        try await wait { picker.window?.isVisible != true }
        precondition(c.monthYearPlayback.pickers[3].serialized.isEmpty)
        try await size(1280, 840, c)
    }
    private static func magnets(_ c: UILibraryWindow) async throws {
        jump(107, c)
        let surface = c.surface
        func layout(_ part: String) -> UISliderLayout {
            // Body coordinates come from the visible card, whose top follows
            // the actual outer scroll rather than an assumed scroll target.
            let volume = hit("slider:magnet.slider.volume", c).rect
            let base = UILibrary.magnetSliderLayout("volume", width: surface.bounds.width)
            let offset = base.hitRect.y - volume.y
            return UILibrary.magnetSliderLayout(part, width: surface.bounds.width, scroll: offset)
        }
        func point(_ raw: Double, _ part: String = "volume") -> CGPoint {
            let track = layout(part).track, maximum = part == "volume" ? 150.0 : 1000.0
            return CGPoint(x: track.x + track.width * raw / maximum, y: track.y + track.height / 2)
        }
        var p = point(99)
        surface.mouseDown(with: mouse(.leftMouseDown, p, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(
            c.magnetSliderPlayback.volume.value == 100 && c.magnetSliderPlayback.volume.isDragging)
        precondition(c.magnetSliderPlayback.volume.lastSnap?.value == 100)
        p = point(99)
        surface.mouseDragged(with: mouse(.leftMouseDragged, p, c, flags: [.option]))
        _ = GalleryCheckSupport.frame(c)
        precondition(
            c.magnetSliderPlayback.volume.value == 99
                && c.magnetSliderPlayback.volume.lastSnap == nil,
            "Option on a captured drag must bypass magnets using the actual NSEvent")
        surface.mouseUp(with: mouse(.leftMouseUp, p, c))
        precondition(!c.magnetSliderPlayback.volume.isDragging)
        surface.keyDown(with: key(115, window: c.window!))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.magnetSliderPlayback.volume.value == 0)
        surface.keyDown(with: key(116, window: c.window!))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.magnetSliderPlayback.volume.value == 25)
        surface.keyDown(with: key(124, window: c.window!, flags: [.command]))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.magnetSliderPlayback.volume.value == 40)
        surface.draw()
        let volumeRect = hit("slider:magnet.slider.volume", c).rect
        let volumeFrame = c.window!.convertToScreen(
            surface.convert(
                NSRect(
                    x: volumeRect.x, y: volumeRect.y, width: volumeRect.width,
                    height: volumeRect.height), to: nil))
        let volumeAX = (surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        .first {
            $0.accessibilityRole() == .slider && $0.accessibilityLabel() == "Volume"
                && abs($0.accessibilityFrame().midX - volumeFrame.midX) < 0.5
                && abs($0.accessibilityFrame().midY - volumeFrame.midY) < 0.5
        }!
        precondition(volumeAX.accessibilityPerformIncrement())
        try await wait { c.magnetSliderPlayback.volume.value == 41 }
        click("magnet.slider.pull.inside", c)
        precondition(
            c.magnetSliderPlayback.pull == .inside
                && hit("magnet.slider.pull.inside", c).accessibility.checked == true)
        surface.keyDown(with: key(124, window: c.window!))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.magnetSliderPlayback.pull == .edges)
        p = point(709, "price")
        surface.mouseDown(with: mouse(.leftMouseDown, p, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(
            c.magnetSliderPlayback.price.dragging == .upper,
            "A track click must choose the nearest endpoint")
        surface.mouseUp(with: mouse(.leftMouseUp, p, c))
        let lower = hit("slider:magnet.slider.price.lower", c)
        c.handle(lower)
        surface.keyDown(with: key(119, window: c.window!))
        _ = GalleryCheckSupport.frame(c)
        let price = c.magnetSliderPlayback.price
        precondition(price.upper.value - price.lower.value >= 50)
        p = point(100)
        surface.mouseDown(with: mouse(.leftMouseDown, p, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.magnetSliderPlayback.volume.isDragging)
        c.scroll(12)
        _ = GalleryCheckSupport.frame(c)
        precondition(
            !c.magnetSliderPlayback.volume.isDragging,
            "Outer scrolling must cancel magnetic capture")
        jump(0, c)
        _ = GalleryCheckSupport.frame(c)
        precondition(
            !c.magnetSliderPlayback.isAnimating && c.magnetSliderPlayback.nextDeadline == nil)
    }
    private static func signature(_ c: UILibraryWindow) async throws {
        jump(108, c)
        click("signature.pad.confirm", c)
        precondition(c.signaturePadPlayback.rejectionAt != nil && c.signaturePNGData == nil)
        try await wait {
            _ = GalleryCheckSupport.frame(c)
            return !c.signaturePadPlayback.isAnimating(
                at: ProcessInfo.processInfo.systemUptime,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        func pad() -> Rect { hit("signature.pad.canvas", c).rect }
        func stroke(_ y: Double) {
            let r = pad(), start = CGPoint(x: r.x + 30, y: r.y + y)
            c.surface.mouseDown(with: mouse(.leftMouseDown, start, c))
            for i in 1...14 {
                let point = CGPoint(
                    x: start.x + Double(i) * 8, y: start.y + sin(Double(i) * 0.4) * 15)
                c.surface.mouseDragged(with: mouse(.leftMouseDragged, point, c))
            }
            c.surface.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: start.x + 112, y: start.y), c))
            _ = GalleryCheckSupport.frame(c)
        }
        stroke(70)
        stroke(110)
        precondition(c.signaturePadPlayback.strokeCount == 2 && !c.signaturePadPlayback.isDrawing)
        c.surface.keyDown(with: key(48, window: c.window!))
        _ = GalleryCheckSupport.frame(c)
        precondition(
            c.focusedControl == "signature.pad.undo",
            "Tab after drawing must enter the signature toolbar")
        click("signature.pad.undo", c)
        precondition(c.signaturePadPlayback.strokeCount == 1)
        click("signature.pad.confirm", c)
        precondition(
            c.signaturePadPlayback.confirmed
                && c.signaturePadPlayback.announcement.contains("1 stroke"))
        let data = c.signaturePNGData!, source = CGImageSourceCreateWithData(data as CFData, nil)!
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        precondition(image.width > 0 && image.height > 0 && image.alphaInfo != .none)
        let old = c.signaturePadPlayback.snapshot
        try await size(420, 620, c)
        jump(108, c)
        precondition(
            c.signaturePadPlayback.snapshot == old, "Resize must preserve normalized strokes")
        stroke(60)
        precondition(c.signaturePadPlayback.strokeCount == 2 && !c.signaturePadPlayback.confirmed)
        let r = pad(), p = CGPoint(x: r.x + 50, y: r.y + 50)
        c.surface.mouseDown(with: mouse(.leftMouseDown, p, c))
        _ = GalleryCheckSupport.frame(c)
        precondition(c.signaturePadPlayback.isDrawing)
        c.scroll(12)
        _ = GalleryCheckSupport.frame(c)
        precondition(
            !c.signaturePadPlayback.isDrawing,
            "Page wheel scrolling must cancel a pressed drawing pointer")
        click("signature.pad.clear", c)
        precondition(c.signaturePadPlayback.strokeCount == 0 && !c.signaturePadPlayback.confirmed)
        precondition(
            !GalleryCheckSupport.frame(c).hits.contains {
                $0.value == "signature.pad.undo" || $0.value == "signature.pad.clear"
            })
        stroke(70)
        click("signature.pad.confirm", c)
        precondition(c.signaturePNGData != nil)
        click("reset", c)
        precondition(
            c.signaturePNGData == nil && c.signaturePadPlayback.strokeCount == 0,
            "Reset must discard a previously exported signature as well as its strokes")
    }
}
