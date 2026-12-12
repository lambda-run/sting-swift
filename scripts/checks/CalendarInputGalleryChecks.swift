import OneShotUIAppKit
import StingAppKit
import AppKit
import Metal
import StingRender
import OneShotUICatalogSupport

@MainActor enum CalendarInputGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        let output = URL(fileURLWithPath: "dist/calendar-inputs/native", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        func frame() -> DisplayList {
            var list = DisplayList(width: 920, height: 780)
            controller.render(&list, width: 920, height: 780)
            return list
        }
        func hit(_ value: String) -> HitRegion { frame().hits.first { $0.value == value }! }
        func event(_ code: UInt16, window: NSWindow, shift: Bool = false) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil,
                characters: code == 48 ? "\t" : "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code)!
        }
        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Native date/code condition did not complete")
        }
        func open(_ value: String) async throws -> CalendarPickerWindow {
            controller.handle(hit(value))
            try await wait {
                NSApp.windows.contains {
                    $0.isVisible && $0.windowController is CalendarPickerWindow
                }
            }
            return NSApp.windows.first {
                $0.isVisible && $0.windowController is CalendarPickerWindow
            }!.windowController as! CalendarPickerWindow
        }
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(30, width: 920).y - UILibrary.contentTop + 8)
        _ = frame()
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .editCode, "0"))
        let cells = controller.surface.subviews.compactMap { $0 as? NativeCodeCell }
        precondition(cells.count == 6 && cells.allSatisfy { !$0.isHidden })
        precondition(controller.window?.firstResponder === cells[0])
        cells[0].insertText("1", replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(controller.window?.firstResponder === cells[1])
        cells[1].insertText("2", replacementRange: NSRange(location: NSNotFound, length: 0))
        cells[2].setMarkedText(
            "３", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(cells[2].hasMarkedText())
        cells[2].insertText("３", replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(!cells[2].hasMarkedText() && cells.prefix(3).map(\.string) == ["1", "2", "3"])
        precondition(controller.window?.firstResponder === cells[3])
        cells[5].readPasteboard = { "６５４３２１" }
        cells[5].paste(nil)
        precondition(
            cells.map(\.string).joined() == "654321"
                && frame().hits.contains { $0.value.contains("That code didn’t match") })
        try export(
            controller.surface.compose!(920, 780), from: controller.surface, name: "code-invalid",
            output: output)
        cells[2].readPasteboard = { "123 456" }
        cells[2].paste(nil)
        precondition(
            cells.map(\.string).joined() == "123456"
                && frame().hits.contains { $0.value == "Verified" })
        try await Task.sleep(for: .milliseconds(700))
        try export(
            controller.surface.compose!(920, 780), from: controller.surface, name: "code-verified",
            output: output)
        cells[5].string = ""
        cells[5].didChangeText()
        precondition(
            !frame().hits.contains { $0.value == "Verified" },
            "Native text-service deletes must update verification state")
        cells[5].insertText("6", replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(frame().hits.contains { $0.value == "Verified" })
        cells[5].keyDown(with: event(51, window: controller.window!))
        precondition(cells[5].string.isEmpty && controller.window?.firstResponder === cells[5])
        cells[5].keyDown(with: event(51, window: controller.window!))
        precondition(cells[4].string == "5" && controller.window?.firstResponder === cells[4])
        cells[4].keyDown(with: event(48, window: controller.window!))
        precondition(controller.window?.firstResponder === cells[5])
        cells[5].keyDown(with: event(48, window: controller.window!))
        precondition(
            controller.window?.firstResponder === controller.surface,
            "Tab must leave the final code cell")

        var picker = try await open("input.date")
        precondition(picker.state.focused == UICivilDate("2026-11-09"))
        picker.surface.keyDown(with: event(124, window: picker.window!))
        precondition(picker.state.focused == UICivilDate("2026-11-10"))
        picker.surface.keyDown(with: event(121, window: picker.window!))
        precondition(picker.state.focused == UICivilDate("2026-12-10"))
        picker.surface.keyDown(with: event(116, window: picker.window!))
        precondition(picker.state.focused == UICivilDate("2026-11-10"))
        picker.surface.keyDown(with: event(121, window: picker.window!, shift: true))
        precondition(picker.state.focused == UICivilDate("2027-11-10"))
        picker.surface.keyDown(with: event(116, window: picker.window!, shift: true))
        precondition(picker.state.focused == UICivilDate("2026-11-10"))
        picker.motion.reset()
        picker.surface.draw()
        try export(
            picker.surface.compose!(picker.surface.bounds.width, picker.surface.bounds.height),
            from: picker.surface, name: "calendar-single", output: output)
        let day = (picker.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "November 12, 2026" }!
        precondition(day.accessibilityPerformPress())
        try await wait { picker.window?.isVisible != true }
        picker = try await open("input.date")
        precondition(picker.state.start == UICivilDate("2026-11-12"))
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .calendarControl, "calendar.today"))
        picker = try await open("input.date")
        precondition(picker.state.start == UICivilDate("2026-11-09"))
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .calendarControl, "calendar.clear"))
        precondition(frame().hits.contains { $0.accessibility.label == "Due date, Choose a date" })

        picker = try await open("input.period")
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .calendarDay, "2026-11-20"))
        precondition(picker.state.pickingEnd && picker.window!.isVisible)
        picker.surface.hoverAction?(HitRegion(Rect(0, 0, 1, 1), .calendarDay, "2026-11-10"))
        try export(
            picker.surface.compose!(picker.surface.bounds.width, picker.surface.bounds.height),
            from: picker.surface, name: "calendar-range-draft", output: output)
        picker.surface.keyDown(with: event(53, window: picker.window!))
        picker = try await open("input.period")
        precondition(
            picker.state.start == UICivilDate("2026-11-01")
                && picker.state.end == UICivilDate("2026-11-07"),
            "Cancelling a draft must retain the saved range")
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .calendarDay, "2026-11-20"))
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .calendarDay, "2026-11-10"))
        picker = try await open("input.period")
        precondition(
            picker.state.start == UICivilDate("2026-11-10")
                && picker.state.end == UICivilDate("2026-11-20"))
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .calendarControl, "calendar.preset.7"))
        picker = try await open("input.period")
        precondition(
            picker.state.start == UICivilDate("2026-11-03")
                && picker.state.end == UICivilDate("2026-11-09"))
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .calendarControl, "calendar.preset.month"))
        picker = try await open("input.period")
        precondition(
            picker.state.start == UICivilDate("2026-11-01")
                && picker.state.end == UICivilDate("2026-11-30"))
        picker.handle(HitRegion(Rect(0, 0, 1, 1), .calendarControl, "calendar.clear"))
        precondition(frame().hits.contains { $0.accessibility.label == "Period, Choose a period" })

        controller.handle(hit("input.time"))
        let panel = NSApp.windows.first { $0.isVisible && $0 is NSPanel }!
        let canvas = panel.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }.first!
        precondition(
            canvas.compose!(canvas.bounds.width, canvas.bounds.height).hits.contains {
                $0.accessibility.label == "09:30, selected"
            }, "The selected slot must be revealed in a 96-option list")
        let field = canvas.subviews.compactMap { $0 as? NSTextField }.first!
        field.stringValue = "23:45"
        field.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: field))
        panel.keyDown(with: event(36, window: panel))
        precondition(
            !panel.isVisible
                && frame().hits.contains { $0.accessibility.label == "Start time, 23:45" })
        controller.handle(hit("input.time"))
        let reopened = NSApp.windows.first { $0.isVisible && $0 is NSPanel }!
        let timeCanvas = reopened.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }.first!
        precondition(
            timeCanvas.compose!(timeCanvas.bounds.width, timeCanvas.bounds.height).hits.contains {
                $0.accessibility.label == "23:45, selected"
            })
        try export(
            timeCanvas.compose!(timeCanvas.bounds.width, timeCanvas.bounds.height),
            from: timeCanvas, name: "time-selected", output: output)
        reopened.keyDown(with: event(53, window: reopened))

        let original = DesktopAppearance.shared.value,
            persisted = DesktopSettings.shared.value.appearance
        DesktopAppearance.shared.update(persist: false) { $0.textScale = 2 }
        do {
            let large = try CalendarPickerWindow(
                mode: .range, start: UICivilDate("2026-11-01"), end: UICivilDate("2026-11-07"),
                today: UICivilDate("2026-11-09")!, chosen: { _, _ in })
            defer { large.close() }
            large.show(above: NSRect(x: 30, y: 200, width: 200, height: 40), in: controller.surface)
            try await wait { large.window!.isVisible }
            let screen = large.window!.screen!.visibleFrame
            precondition(
                screen.contains(large.window!.frame), "The calendar must fit at 200% text scale")
            (large.window!.contentView as! GlassHost).setLogicalContentSize(
                NSSize(width: 352, height: 240))
            large.surface.keyDown(with: event(48, window: large.window!))
            var list = large.surface.compose!(352, 240)
            precondition(
                list.hits.contains {
                    $0.value == "calendar.today" && $0.rect.y >= 44
                        && $0.rect.y + $0.rect.height <= 240
                })
            large.surface.keyDown(with: event(48, window: large.window!, shift: true))
            list = large.surface.compose!(352, 240)
            precondition(
                list.hits.contains { $0.value == large.state.focused.id },
                "Keyboard focus must reveal clipped calendar rows")
            try export(list, from: large.surface, name: "calendar-small-scrolled", output: output)
        }
        DesktopAppearance.shared.update(persist: false) { $0 = original }
        precondition(
            DesktopSettings.shared.value.appearance == persisted,
            "The scale fixture must not save user preferences")
        let host = try SurfaceWindowController(
            title: "Calendar owner fixture", width: 400, height: 300)
        host.showWindow(nil)
        try await wait { host.window!.isVisible }
        var closes = 0, selections = 0
        let owned = try CalendarPickerWindow(
            mode: .single, start: nil, today: UICivilDate("2026-11-09")!,
            chosen: { _, _ in selections += 1 })
        owned.dismissed = { closes += 1 }
        owned.show(above: NSRect(x: 20, y: 70, width: 180, height: 40), in: host.surface)
        try await wait { owned.window!.isVisible }
        host.close()
        try await wait { closes == 1 }
        owned.close()
        owned.handle(HitRegion(Rect(0, 0, 1, 1), .calendarControl, "calendar.today"))
        precondition(closes == 1 && selections == 0 && !owned.window!.isVisible)
        print(
            "Calendar/code native checks passed: typing/paste/IME, auto-advance, Backspace/Tab, error/verified state, native day AX, month keys, Today/Clear, draft cancellation/reversed ranges, presets, 96 time slots, 200% fit, clipped focus reveal, owner close and stale-action rejection"
        )
    }

    private static func export(_ list: DisplayList, from view: NSView, name: String, output: URL)
        throws
    {
        for theme in [ColorTheme.light, .sting] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(
                device: MTLCreateSystemDefaultDevice()!, appearance: appearance)
            renderer.frame = list
            let size = CGSize(width: list.width, height: list.height),
                image = try renderer.image(size: size, scale: 2)
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x: 0, y: size.height * 2)
            context.scaleBy(x: 2, y: -2)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            NSImage(cgImage: image, size: size).draw(in: NSRect(origin: .zero, size: size))
            let ink = theme.resolve(.text),
                color = NSColor(calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: 1)
            for cell in view.subviews.compactMap({ $0 as? NativeCodeCell }) where !cell.isHidden {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = cell.alignment
                let origin = cell.convert(cell.textContainerOrigin, to: view)
                NSAttributedString(
                    string: cell.string,
                    attributes: [
                        .font: cell.font!, .foregroundColor: color, .paragraphStyle: paragraph,
                    ]
                )
                .draw(
                    in: NSRect(
                        x: origin.x, y: origin.y, width: cell.bounds.width,
                        height: cell.bounds.height - cell.textContainerInset.height))
            }
            for field in view.subviews.compactMap({ $0 as? NSTextField }) where !field.isHidden {
                NSAttributedString(
                    string: field.stringValue.isEmpty
                        ? (field.placeholderString ?? "") : field.stringValue,
                    attributes: [.font: field.font!, .foregroundColor: color]
                )
                .draw(in: field.convert(field.bounds, to: view))
            }
            NSGraphicsContext.restoreGraphicsState()
            try NSBitmapImageRep(cgImage: context.makeImage()!).representation(
                using: .png, properties: [:])!.write(
                    to: output.appendingPathComponent(name + "-" + theme.rawValue + ".png"))
        }
    }
}
