import OneShotUIAppKit
import StingAppKit
import AppKit
import StingRender
import OneShotUICatalogSupport
import Metal
import QuartzCore
import OneShotUI

/// Native adapter check: real fields, accessibility press dispatch, keyboard focus,
/// scrolling, completion and reopening; synthetic data and no workspace client.
@main enum UILibraryCheck {
    @MainActor static func main() {
        guard CommandLine.arguments.contains("--allow-desktop") else {
            FileHandle.standardError.write(
                Data(
                    "Desktop gallery checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.\n"
                        .utf8))
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task { @MainActor in
            do {
                try await run()
                app.terminate(nil)
            } catch {
                FileHandle.standardError.write(
                    Data(("Native gallery check failed: " + String(describing: error) + "\n").utf8))
                exit(1)
            }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        _ = NSApplication.shared
        let exportRenderer = try MetalBackend(device: MTLCreateSystemDefaultDevice()!)
        for (size, scale) in [
            (CGSize(width: 390, height: 8832), 2.0),
            (CGSize(width: Double.infinity, height: 20), 1),
            (CGSize(width: 20, height: 20), Double.nan), (CGSize(width: 0, height: 20), 1),
        ] {
            do {
                _ = try exportRenderer.image(size: size, scale: scale)
                preconditionFailure("Oversized/invalid exports must fail before entering Metal")
            } catch MetalBackend.RenderError.invalidImageSize {}
        }
        var copies: [String] = []
        var opened: [String] = []
        let controller = try UILibraryWindow(
            copyText: { copies.append($0) }, openLink: { opened.append($0.absoluteString) },
            calendarToday: UICivilDate("2026-11-09")!, calendarLocale: Locale(identifier: "en_US"),
            initialWidth: 920, initialHeight: 780)
        defer { controller.close() }
        // CLI activation can be declined by macOS. Keep this test window visible
        // across Spaces so visible-only clocks are exercised on an actual window.
        controller.window?.level = .floating
        controller.window?.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        controller.showWindow(nil)
        for _ in 0..<200 where controller.window?.alphaValue != 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        NSApp.activate(ignoringOtherApps: true)
        controller.window?.makeKeyAndOrderFront(nil)
        controller.window?.orderFrontRegardless()
        let activationDeadline = ProcessInfo.processInfo.systemUptime + 3
        while (!NSApp.isActive || controller.window?.isKeyWindow != true),
            ProcessInfo.processInfo.systemUptime < activationDeadline
        {
            try await Task.sleep(for: .milliseconds(10))
        }
        if CommandLine.arguments.contains("--component-batch-six") {
            try await ComponentBatchSixGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--component-batch-five") {
            try await ComponentBatchFiveGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--component-batch-four") {
            try await ComponentBatchFourGalleryChecks.run(controller, copied: { copies })
            return
        }
        if CommandLine.arguments.contains("--component-batch-three") {
            try await ComponentBatchThreeGalleryChecks.run(controller, copied: { copies })
            return
        }
        if CommandLine.arguments.contains("--component-batch-two") {
            try await ComponentBatchTwoGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--component-ports") {
            try await ComponentPortGalleryChecks.run(controller, copied: { copies })
            return
        }
        if CommandLine.arguments.contains("--mixed-scroll-performance") {
            try await ScrollChainingGalleryChecks.mixedWheelAndPointer(
                controller, expectCoalesced: CommandLine.arguments.contains("--expect-coalesced"),
                trace: CommandLine.arguments.contains("--trace-waterfall"))
            return
        }
        if CommandLine.arguments.contains("--scroll-performance") {
            let chart =
                CommandLine.arguments.contains("--tags-over-time")
                ? 109
                : (CommandLine.arguments.contains("--histogram")
                    ? 76 : (CommandLine.arguments.contains("--density") ? 80 : 81))
            try await ScrollChainingGalleryChecks.profile(
                controller, expectCoalesced: CommandLine.arguments.contains("--expect-coalesced"),
                chart: chart)
            return
        }
        if CommandLine.arguments.contains("--agents") {
            try await AgentGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--catalog-charts") {
            try await CatalogChartGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--inference-charts") {
            try await InferenceChartGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--statistical-charts") {
            try await StatisticalChartGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--distribution-charts") {
            try await DistributionChartGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--graphs") {
            try await GraphGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--explorer") {
            try await ExplorerGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--comparison-charts") {
            try await ComparisonChartGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--scroll-chaining") {
            try await ScrollChainingGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--hierarchy") {
            try await HierarchyGalleryChecks.run(controller, copied: { copies.last })
            return
        }
        if CommandLine.arguments.contains("--additional-charts") {
            try await AdditionalChartGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--data-cards") {
            try await DataCardGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--compact-charts") {
            try await CompactChartGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--status") {
            try await StatusGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--lists") {
            try await ListGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--navigation") {
            try await NavigationGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--context-menu") {
            try await ContextMenuGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--hover") {
            try await HoverGalleryChecks.run(controller)
            return
        }
        if CommandLine.arguments.contains("--otp-feedback") {
            controller.showWindow(nil)
            for _ in 0..<200 where controller.window?.alphaValue != 1 {
                try await Task.sleep(for: .milliseconds(10))
            }
            controller.scroll(-100_000)
            controller.scroll(
                UILibrary.card(30, width: controller.surface.bounds.width).y - UILibrary.contentTop
                    + 8)
            let cells = controller.surface.subviews.compactMap { $0 as? NativeCodeCell }
            precondition(cells.count == 6)
            let compose = controller.surface.compose!
            var painted: [HitRegion] = []
            controller.surface.compose = { width, height in
                let list = compose(width, height)
                painted = list.hits.filter { $0.action == .editCode }
                return list
            }
            func checkAlignment() {
                controller.surface.draw()
                precondition(painted.count == 6)
                for (index, cell) in cells.enumerated() {
                    let hit = painted.first { $0.value == String(index) }!
                    precondition(
                        abs(cell.frame.minX - hit.rect.x) < 0.0001
                            && abs(cell.frame.minY - hit.rect.y) < 0.0001,
                        "Native code cells and painted borders must share the same animated layout")
                }
                precondition(
                    controller.window?.firstResponder === cells[5],
                    "Rejection must preserve native input focus")
            }
            let base = UILibrary.codeRect(width: controller.surface.bounds.width).x
            func waitForShake() async throws {
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    checkAlignment()
                    precondition(abs(cells[0].frame.minX - base) < 0.0001)
                    return
                }
                for _ in 0..<40 {
                    try await Task.sleep(for: .milliseconds(5))
                    checkAlignment()
                    if abs(cells[0].frame.minX - base) > 0.5 { return }
                }
                preconditionFailure("Completed invalid code must visibly shake")
            }
            cells[0].insertText(
                "123453", replacementRange: NSRange(location: NSNotFound, length: 0))
            try await waitForShake()
            cells[5].insertText("", replacementRange: NSRange(location: NSNotFound, length: 0))
            checkAlignment()
            precondition(
                abs(cells[0].frame.minX - base) < 0.0001,
                "Editing must immediately clear rejection motion")
            cells[5].insertText("3", replacementRange: NSRange(location: NSNotFound, length: 0))
            try await waitForShake()
            try await Task.sleep(for: .milliseconds(400))
            checkAlignment()
            precondition(abs(cells[0].frame.minX - base) < 0.0001)
            cells[0].insertText(
                "123453", replacementRange: NSRange(location: NSNotFound, length: 0))
            try await waitForShake()
            cells[5].insertText("6", replacementRange: NSRange(location: NSNotFound, length: 0))
            checkAlignment()
            precondition(
                abs(cells[0].frame.minX - base) < 0.0001 && cells.map(\.string).joined() == "123456"
            )
            controller.close()
            print(
                "OTP feedback checks passed: invalid completion shake, identical-attempt replay, editing cancellation, native/painted alignment, preserved focus, correct-code recovery and Reduce Motion policy."
            )
            return
        }
        if CommandLine.arguments.contains("--focus-scroll") {
            let compose = controller.surface.compose!
            var depth = 0, maximumDepth = 0, frames = 0
            controller.surface.compose = { width, height in
                depth += 1
                maximumDepth = max(maximumDepth, depth)
                frames += 1
                precondition(
                    depth == 1, "Focus callbacks must never recursively compose a Metal surface")
                defer { depth -= 1 }
                return compose(width, height)
            }
            controller.showWindow(nil)
            for _ in 0..<200 where controller.window?.alphaValue != 1 {
                try await Task.sleep(for: .milliseconds(10))
            }
            let cells = controller.surface.subviews.compactMap { $0 as? NativeCodeCell }
            precondition(cells.count == 6)
            for pass in 0..<18 {
                controller.scroll(-100_000)
                controller.scroll(
                    UILibrary.card(30, width: controller.surface.bounds.width).y
                        - UILibrary.contentTop + 8)
                controller.surface.draw()
                let cell = cells[pass % 6]
                precondition(!cell.isHidden)
                controller.window?.makeFirstResponder(cell)
                precondition(controller.window?.firstResponder === cell)
                if pass == 0 {
                    cell.setMarkedText(
                        "３", selectedRange: NSRange(location: 1, length: 0),
                        replacementRange: NSRange(location: NSNotFound, length: 0))
                }
                let before = frames
                let wheel = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                    wheel1: pass % 2 == 0 ? -600 : 600, wheel2: 0, wheel3: 0)!
                controller.surface.scrollWheel(with: NSEvent(cgEvent: wheel)!)
                precondition(frames > before && cells.allSatisfy(\.isHidden))
                precondition(controller.window?.firstResponder === controller.surface)
                controller.surface.draw()
                precondition(maximumDepth == 1)
            }
            controller.scroll(-100_000)
            controller.scroll(
                UILibrary.card(30, width: controller.surface.bounds.width).y - UILibrary.contentTop
                    + 8)
            controller.surface.draw()
            controller.window?.makeFirstResponder(cells[0])
            cells[0].insertText("7", replacementRange: NSRange(location: NSNotFound, length: 0))
            precondition(
                cells[0].string == "7" && controller.window?.firstResponder === cells[1],
                "Editing must still work after repeated focus/scroll transitions")
            controller.close()
            precondition(controller.window?.isVisible != true && maximumDepth == 1)
            print(
                "Focus/scroll crash regression passed: 18 real wheel events across all six focused code cells, both directions, marked text, focus transfer, redraw depth 1, subsequent typing and close."
            )
            return
        }
        if CommandLine.arguments.contains("--drawer") {
            func sample() -> DisplayList {
                controller.motion.beginFrame(at: CACurrentMediaTime(), reducedMotion: true)
                var list = DisplayList(width: 920, height: 780)
                controller.render(&list, width: 920, height: 780)
                controller.motion.endFrame()
                return list
            }
            func key(_ code: UInt16, _ shift: Bool = false) -> NSEvent {
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [],
                    timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil,
                    characters: code == 48 ? "\t" : "\u{1b}", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: code)!
            }
            func focused(_ value: String) -> Bool {
                let list = sample(), rect = list.hits.first { $0.value == value }!.rect
                return list.commands.contains {
                    if case .roundedStroke(let box, _, 2, _) = $0 { return box.contains(rect) }
                    return false
                }
            }
            controller.showWindow(nil)
            for _ in 0..<200 where controller.window?.alphaValue != 1 {
                try await Task.sleep(for: .milliseconds(10))
            }
            controller.scroll(100_000)
            _ = sample()
            controller.handle(sample().hits.first { $0.value == "drawer.open.end" }!)
            precondition(sample().hits.allSatisfy { $0.value.hasPrefix("drawer.") })
            precondition(controller.surface.subviews.allSatisfy(\.isHidden))
            precondition(
                controller.window?.isAccessibilityModal() == true
                    && controller.window?.accessibilitySubrole() == .dialog)
            precondition(focused("drawer.close"))
            controller.surface.keyDown(with: key(48, true))
            precondition(focused("drawer.apply"))
            controller.surface.keyDown(with: key(48))
            precondition(focused("drawer.close"))
            let toggle = sample().hits.first { $0.value == "drawer.notifications" }!
            controller.handle(toggle)
            precondition(
                sample().hits.first { $0.value == toggle.value }?.accessibility.checked == false)
            controller.handle(HitRegion(Rect(0, 0, 100, 40), .reset, "reset"))
            precondition(
                sample().hits.contains { $0.value == "drawer.close" },
                "A stale background action must be blocked")
            controller.surface.keyDown(with: key(53))
            _ = sample()
            precondition(
                controller.window?.isVisible == true
                    && controller.window?.isAccessibilityModal() == false
                    && focused("drawer.open.end"))
            controller.handle(HitRegion(Rect(0, 0, 10, 10), .toggle, "drawer.notifications"))
            controller.handle(sample().hits.first { $0.value == "drawer.open.bottom" }!)
            _ = sample()
            precondition(
                sample().hits.first { $0.value == "drawer.notifications" }?.accessibility.checked
                    == false, "Stale closed drawer actions must be ignored")
            func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(
                    with: type, location: controller.surface.convert(point, to: nil),
                    modifierFlags: [], timestamp: CACurrentMediaTime(),
                    windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1)!
            }
            let header = UISheetLayout(in: Rect(0, 0, 920, 780), side: .bottom).header
            let grab = CGPoint(x: header.x + 160, y: header.y + 24)
            controller.surface.mouseDown(with: mouse(.leftMouseDown, grab))
            controller.surface.mouseDragged(
                with: mouse(.leftMouseDragged, CGPoint(x: grab.x, y: grab.y + 30)))
            try await Task.sleep(for: .milliseconds(150))
            controller.surface.mouseUp(
                with: mouse(.leftMouseUp, CGPoint(x: grab.x, y: grab.y + 30)))
            _ = sample()
            precondition(
                sample().hits.contains { $0.value == "drawer.close" },
                "A small slow drag must spring back")
            controller.surface.mouseDown(with: mouse(.leftMouseDown, grab))
            controller.surface.mouseDragged(
                with: mouse(.leftMouseDragged, CGPoint(x: grab.x, y: grab.y + 110)))
            controller.surface.mouseUp(
                with: mouse(.leftMouseUp, CGPoint(x: grab.x, y: grab.y + 110)))
            _ = sample()
            precondition(
                focused("drawer.open.bottom"),
                "Dragging the bottom header down must dismiss and restore focus")
            controller.handle(sample().hits.first { $0.value == "drawer.open.bottom" }!)
            _ = sample()
            controller.motion.beginFrame(at: CACurrentMediaTime(), reducedMotion: true)
            var small = DisplayList(width: 420, height: 280)
            controller.render(&small, width: 420, height: 280)
            controller.motion.endFrame()
            let rows = small.hits.filter {
                ["drawer.notifications", "drawer.autosave", "drawer.apply"].contains($0.value)
            }.sorted { $0.rect.y < $1.rect.y }
            precondition(
                rows.count == 3
                    && zip(rows, rows.dropFirst()).allSatisfy {
                        $0.rect.y + $0.rect.height <= $1.rect.y
                    }, "Compact layout must keep toggles and footer separate")
            _ = sample()
            controller.handle(sample().hits.first { $0.value == "drawer.dismiss" }!)
            _ = sample()
            precondition(focused("drawer.open.bottom"))
            controller.handle(sample().hits.first { $0.value == "drawer.open.start" }!)
            _ = sample()
            controller.handle(sample().hits.first { $0.value == "drawer.apply" }!)
            _ = sample()
            precondition(focused("drawer.open.start"))
            controller.handle(sample().hits.first { $0.value == "drawer.open.end" }!)
            _ = sample()
            let previousAppearance = DesktopAppearance.shared.value
            for theme in [ColorTheme.light, .sting] {
                for opacity in [0.08, 0.95] {
                    DesktopAppearance.shared.update(persist: false) {
                        $0.selectTheme(theme)
                        $0.glass = true
                        $0.setGlassOpacity(opacity)
                    }
                    let list = sample()
                    let panel = list.commands.compactMap {
                        if case .rounded(let rect, _, let ink) = $0, rect.width == 380,
                            rect.height == 780
                        {
                            return ink
                        }
                        return nil
                    }.last!
                    let resolved = DesktopAppearance.shared.value.resolve(
                        panel, reduceTransparency: false)
                    precondition(
                        abs(resolved.a - opacity) < 0.001 && controller.window?.isOpaque == false)
                }
            }
            DesktopAppearance.shared.update(persist: false) { $0 = previousAppearance }
            controller.surface.cancelOperation(nil)
            _ = sample()
            precondition(
                controller.window?.isVisible == true
                    && controller.window?.isAccessibilityModal() == false
                    && focused("drawer.open.end"))
            controller.close()
            precondition(controller.window?.isVisible != true)
            print(
                "Native drawer: modal targets, native editor hiding, forward/backward focus wrapping, Escape, outside dismissal, focus restoration, stale-action rejection, drag dismissal/spring-back, compact fit, glass alpha, apply and owner close passed."
            )
            return
        }
        if CommandLine.arguments.contains("--reactions") {
            func sample() -> DisplayList {
                var list = DisplayList(width: 920, height: 780)
                controller.render(&list, width: 920, height: 780)
                return list
            }
            func jump(_ index: Int) {
                controller.scroll(-100_000)
                controller.scroll(UILibrary.card(index, width: 920).y - UILibrary.contentTop + 8)
            }
            jump(25)
            let star = sample().hits.first { $0.value == "input.rating.5" }!
            controller.handle(star)
            let selected = sample().hits.filter {
                $0.accessibility.checked == true && $0.value.hasPrefix("input.rating.")
            }
            precondition(selected.map(\.value) == ["input.rating.5"])
            jump(41)
            let like = sample().hits.first { $0.value == "feedback.like" }!
            controller.handle(like)
            precondition(
                sample().hits.first { $0.value == "feedback.like" }?.accessibility.label
                    == "Unlike, 148 likes")
            controller.handle(like)
            precondition(
                sample().hits.first { $0.value == "feedback.like" }?.accessibility.label
                    == "Like, 147 likes")
            jump(42)
            controller.handle(sample().hits.first { $0.value == "feedback.celebrate" }!)
            let burst = sample().commands.filter {
                if case .rotatedIcon(_, .confetti, _, _) = $0 { return true }
                return false
            }
            precondition(
                NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || burst.count == 120)
            controller.scroll(-100_000)
            precondition(
                !sample().commands.contains {
                    if case .rotatedIcon(_, .confetti, _, _) = $0 { return true }
                    return false
                })
            print(
                "Native reactions: rating selection, like/unlike totals, 120 confetti pieces and offscreen suspension passed."
            )
            return
        }
        if CommandLine.arguments.contains("--formatted") {
            controller.showWindow(nil)
            for _ in 0..<200
            where controller.window?.isVisible != true || controller.window?.alphaValue != 1 {
                try await Task.sleep(for: .milliseconds(10))
            }
            try await FormattedInputGalleryChecks.run(controller)
            return
        }
        func frame() -> DisplayList {
            var list = DisplayList(width: 920, height: 780)
            controller.render(&list, width: 920, height: 780)
            controller.surface.prepareImagePreviews(&list)
            return list
        }
        func text(_ value: String, in list: DisplayList) -> Bool {
            list.commands.contains { command in
                switch command {
                case .text(_, let text, _, _, _), .centerText(_, let text, _, _, _):
                    return text == value
                default: return false
                }
            }
        }
        func hit(_ value: String) -> HitRegion { frame().hits.first { $0.value == value }! }
        func jumpTo(_ index: Int) {
            controller.scroll(-100_000)
            controller.scroll(
                UILibrary.card(index, width: controller.surface.bounds.width).y
                    - UILibrary.contentTop + 8)
            _ = frame()
        }
        controller.surface.draw()
        let elements = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        let save = elements.first { $0.accessibilityLabel() == "Save changes" }!
        precondition(save.accessibilityPerformPress())
        for _ in 0..<100 where !text("Saved", in: frame()) {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            text("Saved", in: frame()), "Native accessibility press must update the drawn button")

        jumpTo(2)
        controller.handle(hit("notifications"))
        precondition(frame().hits.contains { $0.accessibility.label == "Notifications, Off" })
        let tab = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil,
            characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
        controller.surface.keyDown(with: tab)
        precondition(
            frame().commands.contains {
                if case .roundedStroke(_, _, 2, let ink) = $0 { return ink.role == .accent }
                return false
            },
            "Keyboard navigation must show its focus")

        jumpTo(1)
        let field = controller.surface.subviews.compactMap { $0 as? NSTextField }.first {
            $0.accessibilityLabel() == "Email address"
        }!
        field.stringValue = "alex@"
        controller.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
        controller.handle(hit("validate"))
        precondition(text("Enter an address like alex@workspace.dev.", in: frame()))
        field.stringValue = "alex@workspace.dev"
        controller.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
        controller.handle(hit("validate"))
        precondition(text("Email address looks good.", in: frame()))

        jumpTo(5)
        var scrolled = frame()
        precondition(
            field.isHidden && !scrolled.hits.contains { $0.value == "email" },
            "Clipped fields must not retain input targets")
        controller.handle(scrolled.hits.first { $0.value == "run" }!)
        try await Task.sleep(for: .milliseconds(2600))
        scrolled = frame()
        precondition(text("Run again", in: scrolled), "Progress must finish in an actionable state")
        controller.handle(scrolled.hits.first { $0.value == "run" }!)
        controller.close()
        controller.showWindow(nil)
        for _ in 0..<200 {
            if controller.window?.isVisible == true { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            controller.window?.isVisible == true, "Reopening must restore the real gallery window")
        precondition(
            frame().hits.contains { $0.value == "run" },
            "Closing mid-run must leave the reopened demo usable")
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(6, width: 920).y - UILibrary.contentTop + 8)
        _ = frame()
        let area = controller.surface.subviews.compactMap {
            ($0 as? NSScrollView)?.documentView as? NSTextView
        }.first { $0.accessibilityLabel() == "Objective" }!
        area.string = ""
        area.delegate?.textDidChange?(
            Notification(name: NSText.didChangeNotification, object: area))
        let validate = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        precondition(area.performKeyEquivalent(with: validate))
        precondition(
            text("Enter 1–512 bytes.", in: frame()),
            "The native textarea must validate the state used by the gallery")
        jumpTo(7)
        controller.handle(hit("feedback.next"))
        precondition(text("Task started. Your draft is ready for a follow-up.", in: frame()))
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(8, width: 920).y - UILibrary.contentTop + 8)
        controller.surface.draw()
        let selectionElements = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        let checkbox = selectionElements.first { $0.accessibilityLabel() == "Email updates" }!
        precondition(
            checkbox.accessibilityRole() == .checkBox
                && (checkbox.accessibilityValue() as? NSNumber)?.boolValue == true)
        precondition(checkbox.accessibilityPerformPress())
        for _ in 0..<100
        where frame().hits.first(where: { $0.value == "check.email" })?.accessibility.checked
            != false
        { try await Task.sleep(for: .milliseconds(10)) }
        precondition(
            frame().hits.first(where: { $0.value == "check.email" })?.accessibility.checked == false)
        controller.handle(hit("billing.yearly"))
        precondition(
            frame().hits.first(where: { $0.value == "billing.yearly" })?.accessibility.checked
                == true)
        let left = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: controller.window!.windowNumber,
            context: nil, characters: "\u{f702}", charactersIgnoringModifiers: "\u{f702}",
            isARepeat: false, keyCode: 123)!
        controller.surface.keyDown(with: left)
        precondition(
            frame().hits.first(where: { $0.value == "billing.monthly" })?.accessibility.checked
                == true)
        controller.handle(hit("picker.model"))
        let panel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        let canvas = panel.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }.first!
        let search = canvas.subviews.compactMap { $0 as? NSTextField }.first!
        let picker = search.delegate as! ChoicePopover
        search.stringValue = "model 12"
        picker.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: search))
        precondition(
            picker.control(
                search, textView: (search.currentEditor() as? NSTextView) ?? NSTextView(),
                doCommandBy: #selector(NSResponder.insertNewline(_:))))
        precondition(
            text("Model 12", in: frame()),
            "The gallery select must use the production native searchable picker")
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(10, width: 920).y - UILibrary.contentTop + 8)
        controller.handle(hit("dialog.rename"))
        for _ in 0..<100
        where !NSApp.windows.contains(where: { $0.title == "Rename example" && $0.isVisible }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let rename =
            NSApp.windows.first { $0.title == "Rename example" && $0.isVisible }!.windowController
            as! TextPromptWindow
        let name = rename.surface.subviews.compactMap { $0 as? NSTextField }.first!
        name.stringValue = "Updated example"
        rename.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: name))
        _ = rename.control(
            name, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        precondition(text("Updated example", in: frame()))
        controller.handle(hit("dialog.remove"))
        for _ in 0..<100
        where !NSApp.windows.contains(where: { $0.title == "Remove example?" && $0.isVisible }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let confirmation =
            NSApp.windows.first { $0.title == "Remove example?" && $0.isVisible }!.windowController
            as! NoticeWindow
        confirmation.handle(HitRegion(Rect(0, 0, 1, 1), .choice, "1"))
        precondition(text("Example removed", in: frame()))
        controller.handle(hit("dialog.undo"))
        precondition(text("Remove this example?", in: frame()))
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(12, width: 920).y - UILibrary.contentTop + 8)
        controller.handle(hit("table.score"))
        precondition(
            frame().hits.first(where: { $0.value == "table.score" })?.accessibility.label
                == "Sort by Score, ascending")
        controller.handle(hit("table.r3"))
        precondition(
            frame().hits.first(where: { $0.value == "table.r3" })?.accessibility.label?.hasSuffix(
                ", selected") == true)
        let down = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: controller.window!.windowNumber,
            context: nil, characters: "\u{f701}", charactersIgnoringModifiers: "\u{f701}",
            isARepeat: false, keyCode: 125)!
        controller.surface.keyDown(with: down)
        precondition(
            frame().hits.first(where: { $0.value == "table.r3" })?.accessibility.label?.hasSuffix(
                ", selected") == true, "The last sorted row stays selected at the lower boundary")
        controller.handle(hit("table.r1"))
        controller.surface.keyDown(with: down)
        precondition(
            frame().hits.first(where: { $0.value == "table.r0" })?.accessibility.label?.hasSuffix(
                ", selected") == true, "Arrow navigation must follow the numeric sort order")
        controller.handle(hit("table.score"))
        precondition(
            frame().hits.first(where: { $0.value == "table.score" })?.accessibility.label
                == "Sort by Score, descending")
        jumpTo(13)
        let empty = hit("empty.clear")
        precondition(
            frame().hit(x: empty.rect.x + 2, y: empty.rect.y + 2)?.value == "empty.clear",
            "Empty-state accessibility text cannot mask its button")
        controller.handle(empty)
        precondition(
            frame().hits.contains {
                $0.value.contains("Property: Search") && $0.value.contains("Value: Cleared")
            })
        jumpTo(14)
        controller.handle(hit("tab.1"))
        precondition(frame().hits.first { $0.value == "tab.1" }?.accessibility.checked == true)
        let right = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: controller.window!.windowNumber,
            context: nil, characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}",
            isARepeat: false, keyCode: 124)!
        controller.surface.keyDown(with: right)
        precondition(frame().hits.first { $0.value == "tab.2" }?.accessibility.checked == true)
        controller.surface.draw()
        let tabs = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        precondition(
            tabs.contains {
                $0.accessibilitySubrole() == .tabButtonSubrole
                    && ($0.accessibilityValue() as? NSNumber)?.boolValue == true
            })
        jumpTo(15)
        controller.handle(hit("content.retry"))
        precondition(text("Loading bytes…", in: frame()))
        controller.handle(hit("content.next"))
        precondition(text("Empty file", in: frame()))
        controller.handle(hit("content.next"))
        precondition(text("Start a conversation", in: frame()))
        controller.handle(hit("content.next"))
        precondition(text("Session ready", in: frame()))
        controller.handle(hit("content.next"))
        precondition(text("Preview ready", in: frame()))
        controller.handle(hit("content.next"))
        precondition(text("Couldn’t open bytes", in: frame()))
        controller.handle(hit("content.retry"))
        for _ in 0..<200 {
            if text("Preview ready", in: frame()) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            text("Preview ready", in: frame()),
            "The loading example must finish rather than spin indefinitely")
        let contentCard = UILibrary.card(
            15, width: 920, scroll: UILibrary.navigationScrollTarget(15, width: 920, height: 780))
        precondition(
            !frame().commands.contains {
                if case .rotatedIcon(let rect, .spinner, _, _) = $0 {
                    contentCard.contains(rect)
                } else {
                    false
                }
            })
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(16, width: 920).y - UILibrary.contentTop + 8)
        for _ in 0..<200 {
            if frame().commands.contains(where: {
                if case .preparedImage = $0 { return true }
                return false
            }) {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            frame().hits.contains { $0.action == .openMedia && $0.value == UILibrary.exampleImage })
        controller.handle(hit("image.example"))
        for _ in 0..<200 {
            if text("Couldn’t display image", in: frame()) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(text("Couldn’t display image", in: frame()))
        controller.handle(hit("image.example"))
        for _ in 0..<200 {
            if frame().hits.contains(where: { $0.action == .openMedia }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            frame().hits.contains { $0.action == .imageRetry && $0.value == UILibrary.exampleImage }
        )
        for _ in 0..<200 {
            if frame().hits.contains(where: {
                $0.action == .playAudio && $0.value == UILibrary.exampleAudio
            }) {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            frame().hits.contains { $0.action == .playAudio && $0.value == UILibrary.exampleAudio })
        controller.handle(hit("audio.example"))
        for _ in 0..<200 {
            if text("Audio unavailable", in: frame()) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(text("Audio unavailable", in: frame()))
        controller.handle(hit("audio.example"))
        controller.handle(hit("media.example.type"))
        for _ in 0..<200 {
            if frame().hits.contains(where: { $0.action == .playVideo }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            frame().hits.contains { $0.action == .playVideo && $0.value == "library.video" })
        controller.handle(hit("media.example.type"))
        jumpTo(18)
        controller.handle(hit("editor.example.save"))
        precondition(
            text("Saving…", in: frame())
                && !frame().hits.contains { $0.value == "editor.example.save" })
        for _ in 0..<200 where !text("Saved", in: frame()) {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(text("Saved", in: frame()))
        controller.handle(hit("editor.next"))
        precondition(text("Couldn’t save", in: frame()))
        controller.handle(hit("editor.example.done"))
        precondition(text("Editing finished", in: frame()))
        controller.handle(hit("editor.next"))
        precondition(text("Unsaved changes", in: frame()))
        jumpTo(19)
        let byteSave = UIHexEditor.controlValue(.editorSave, owner: UILibrary.hexOwner)
        let byteDone = UIHexEditor.controlValue(.editorDone, owner: UILibrary.hexOwner)
        precondition(!frame().hits.contains { $0.value == byteSave })
        let selectedByte = frame().hits.first {
            $0.action == .hexSelect && HexByteTarget.decode($0.value)?.offset == 2
        }!
        controller.handle(selectedByte)
        controller.handle(hit("hex.flip"))
        precondition(hit(byteSave).accessibility.label == "Save byte edits")
        controller.surface.draw()
        let byteAX = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Save byte edits" }!
        precondition(byteAX.accessibilityPerformPress())
        for _ in 0..<200 where !text("Saved", in: frame()) {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(text("Saved", in: frame()) && !frame().hits.contains { $0.value == byteSave })
        controller.handle(HitRegion(selectedByte.rect, .editorSave, byteSave))
        precondition(
            !text("Saving…", in: frame()),
            "An obsolete gallery Save action cannot start a disabled save")
        controller.handle(hit("hex.next"))
        precondition(hit(byteSave).accessibility.label == "Retry saving byte edits")
        controller.handle(hit(byteSave))
        controller.handle(hit("hex.flip"))
        try await Task.sleep(for: .milliseconds(750))
        precondition(
            frame().hits.contains { $0.value == byteSave },
            "Editing during the demo write cancels its stale success feedback")
        controller.handle(hit(byteSave))
        controller.handle(hit(byteDone))
        try await Task.sleep(for: .milliseconds(750))
        precondition(!frame().hits.contains { $0.action == .hexSelect })
        controller.handle(hit("hex.next"))
        precondition(
            frame().hits.contains { $0.action == .hexSelect }
                && !frame().hits.contains { $0.value == byteSave })
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(20, width: 920).y - UILibrary.contentTop + 8)
        let phases: [ResponseStatus.Phase] = [
            .thinking, .writing, .failed, .stopped, .empty, .complete, .waiting,
        ]
        for (index, phase) in phases.enumerated() {
            let example = UILibrary.responseExample(index),
                status = ResponseStatus(example.snapshot.node("response.reply")!)
            precondition(status.phase == phase)
            if phase != .complete {
                precondition(
                    frame().hits.contains {
                        $0.accessibility.label == status.label && $0.value == status.detail
                            && $0.action == .feedbackStatus
                    })
            } else {
                precondition(
                    !frame().hits.contains {
                        $0.action == .feedbackStatus && $0.value == status.detail
                    }, "Completed responses use the transcript without a redundant status header")
            }
            controller.handle(hit("response.next"))
        }
        jumpTo(21)
        controller.surface.draw()
        let sourceCopy = frame().hits.first { $0.accessibility.label == "Copy source" }!
        let sourceAX = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Copy source" }!
        precondition(sourceAX.accessibilityPerformPress())
        for _ in 0..<100 where copies.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        precondition(copies == [UILibrary.sourceExample])
        func sourceFocused() -> Bool {
            frame().commands.contains {
                if case .roundedStroke(let rect, _, 2, let ink) = $0 {
                    rect == sourceCopy.rect.inset(-3) && ink.role == .accent
                } else {
                    false
                }
            }
        }
        for _ in 0..<80 where !sourceFocused() {
            controller.surface.keyDown(
                with: NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: controller.window!.windowNumber,
                    context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
                    isARepeat: false, keyCode: 48)!)
        }
        precondition(sourceFocused())
        controller.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window!.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
                keyCode: 36)!)
        precondition(copies == [UILibrary.sourceExample, UILibrary.sourceExample])
        controller.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window!.windowNumber,
                context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false,
                keyCode: 48)!)
        jumpTo(22)
        let documentCopy = frame().hits.first {
            $0.keyboardID?.hasPrefix("document.code:") == true
        }!
        func documentCopyFocused() -> Bool {
            frame().commands.contains {
                if case .roundedStroke(let rect, _, 2, let ink) = $0 {
                    rect == documentCopy.rect.inset(-3) && ink.role == .accent
                } else {
                    false
                }
            }
        }
        for _ in 0..<100 where !documentCopyFocused() { controller.surface.keyDown(with: tab) }
        precondition(documentCopyFocused())
        controller.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window!.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
                keyCode: 36)!)
        precondition(copies.count == 3 && copies.last == "let value = 42\n")
        controller.handle(hit("document.next"))
        precondition(frame().hits.contains { $0.accessibility.label == "Empty document" })
        controller.handle(hit("document.next"))
        precondition(
            frame().hits.contains {
                $0.action == .feedbackStatus && $0.value.contains("Partial file preview")
            })
        controller.handle(hit("document.next"))
        controller.surface.draw()
        let tableCopy = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Copy table as tab-separated text" }!
        precondition(tableCopy.accessibilityPerformPress())
        for _ in 0..<100 where copies.count < 4 { try await Task.sleep(for: .milliseconds(10)) }
        precondition(
            copies.count == 4 && copies.last == "Name\tState\tOwner\nPreview\tReady\tDesign\n")
        controller.handle(hit("document.next"))
        controller.surface.draw()
        let link = frame().hits.first(where: UIDocumentControls.isLink)!
        let links = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.filter { $0.accessibilityRole() == .link }
        precondition(
            links.count == 1
                && (links[0].accessibilityValue() as? String) == "https://example.invalid/guide")
        precondition(links[0].accessibilityPerformPress())
        for _ in 0..<100 where opened.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        precondition(opened == ["https://example.invalid/guide"])
        func linkFocused() -> Bool {
            let list = frame(),
                parts = list.hits.filter {
                    $0.action == .openLink && $0.keyboardID == link.keyboardID
                }
            let left = parts.map(\.rect.x).min()!, top = parts.map(\.rect.y).min()!
            let right = parts.map { $0.rect.x + $0.rect.width }.max()!,
                bottom = parts.map { $0.rect.y + $0.rect.height }.max()!
            return list.commands.contains {
                if case .roundedStroke(let rect, 4, 2, let ink) = $0 {
                    rect == Rect(left, top, right - left, bottom - top).inset(-2)
                        && ink.role == .accent
                } else {
                    false
                }
            }
        }
        for _ in 0..<100 where !linkFocused() {
            controller.surface.keyDown(
                with: NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: controller.window!.windowNumber,
                    context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
                    isARepeat: false, keyCode: 48)!)
        }
        precondition(linkFocused())
        controller.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window!.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
                keyCode: 36)!)
        precondition(
            opened == ["https://example.invalid/guide", "https://example.invalid/guide"]
                && copies.count == 4)
        jumpTo(23)
        let chartCopy = frame().hits.first { $0.accessibility.label == "Copy chart data" }!
        func chartFocused() -> Bool {
            frame().commands.contains {
                if case .roundedStroke(let rect, _, 2, let ink) = $0 {
                    rect == chartCopy.rect.inset(-3) && ink.role == .accent
                } else {
                    false
                }
            }
        }
        for _ in 0..<100 where !chartFocused() {
            controller.surface.keyDown(
                with: NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: controller.window!.windowNumber,
                    context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
                    isARepeat: false, keyCode: 48)!)
        }
        precondition(chartFocused())
        controller.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window!.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
                keyCode: 36)!)
        precondition(copies.count == 5 && copies.last == UIChart.data(UILibrary.chartExample(0)))
        controller.handle(hit("chart.update"))
        controller.surface.draw()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            controller.window!.occlusionState.contains(.visible)
        {
            precondition(controller.surface.chartIsAnimating)
        }
        precondition(
            frame().hits.first { $0.accessibility.label == "Copy chart data" }?.value
                == UIChart.data(UILibrary.chartExample(0, updated: true)))
        try await Task.sleep(for: .milliseconds(50))
        controller.handle(hit("chart.update"))
        controller.surface.draw()
        for _ in 0..<200 {
            controller.surface.draw()
            if !controller.surface.chartIsAnimating { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(!controller.surface.chartIsAnimating)
        controller.handle(hit("chart.next"))
        controller.surface.draw()
        let chartAX = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Copy chart data" }!
        precondition(chartAX.accessibilityPerformPress())
        for _ in 0..<100 where copies.count < 6 { try await Task.sleep(for: .milliseconds(10)) }
        precondition(copies.count == 6 && copies.last == UIChart.data(UILibrary.chartExample(1)))
        controller.handle(hit("chart.next"))
        precondition(frame().hits.contains { $0.accessibility.label == "First measurement" })
        controller.handle(hit("chart.next"))
        precondition(frame().hits.contains { $0.accessibility.label == "No measurements yet" })
        jumpTo(22)
        controller.handle(hit("document.next"))
        for _ in 0..<300 {
            controller.surface.draw()
            if frame().textDocuments.contains(where: { $0.text.hasPrefix("A longer document") })
                && controller.surface.documentPreparationCount == 0
            {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            frame().textDocuments.contains {
                $0.text.hasPrefix("A longer document") && $0.text.contains("café 👩🏽‍💻")
            })
        precondition(controller.surface.documentPreparationCount == 0)
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(24, width: 920).y - UILibrary.contentTop + 8)
        controller.handle(
            frame().hits.first { $0.value == "input.quantity" && $0.action == .select }!)
        precondition(frame().hits.contains { $0.accessibility.label == "Quantity, 3" })
        controller.surface.keyDown(with: right)
        precondition(frame().hits.contains { $0.accessibility.label == "Quantity, 4" })
        controller.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window!.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        precondition(frame().hits.contains { $0.accessibility.label == "Quantity, 3" })
        controller.handle(hit("input.rating.4"))
        controller.surface.keyDown(with: left)
        precondition(
            frame().hits.first { $0.value == "input.rating.3" }?.accessibility.checked == true)
        controller.surface.draw()
        let ratingAX = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        precondition(
            ratingAX.contains {
                $0.accessibilityLabel() == "3 of 5 stars" && $0.accessibilityRole() == .radioButton
                    && ($0.accessibilityValue() as? NSNumber)?.boolValue == true
            })
        controller.handle(hit("rating.clear"))
        controller.surface.keyDown(with: right)
        precondition(
            frame().hits.first { $0.value == "input.rating.1" }?.accessibility.checked == true)
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(26, width: 920).y - UILibrary.contentTop + 8)
        var volumeFocus = frame().hits.first { $0.keyboardID == "slider:input.volume" }!
        volumeFocus.value = "62"
        controller.handle(volumeFocus)
        func slider(_ id: String) -> HitRegion { frame().hits.first { $0.keyboardID == id }! }
        controller.surface.draw()
        let volume = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Volume" }!
        precondition(
            volume.accessibilityRole() == .slider
                && (volume.accessibilityValue() as? NSNumber)?.intValue == 62)
        precondition(volume.accessibilityPerformIncrement())
        for _ in 0..<100 where slider("slider:input.volume").slider?.value != 63 {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(slider("slider:input.volume").slider?.value == 63)
        controller.surface.draw()
        precondition(
            (controller.surface.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }.first { $0.accessibilityLabel() == "Volume" } === volume,
            "Slider AX identity must survive changing values")
        for _ in 0..<3 { precondition(volume.accessibilityPerformIncrement()) }
        for _ in 0..<100 where slider("slider:input.volume").slider?.value != 66 {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            slider("slider:input.volume").slider?.value == 66,
            "Rapid AX steps must accumulate rather than overwrite each other")
        for _ in 0..<3 { precondition(volume.accessibilityPerformDecrement()) }
        for _ in 0..<100 where slider("slider:input.volume").slider?.value != 63 {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(slider("slider:input.volume").slider?.value == 63)
        controller.surface.keyDown(with: left)
        precondition(slider("slider:input.volume").slider?.value == 62)
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: controller.surface.convert(point, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let volumeRect = slider("slider:input.volume").rect
        let grab = CGPoint(
            x: volumeRect.x + 9 + (volumeRect.width - 18) * 0.62 + 4, y: volumeRect.y + 22)
        controller.surface.mouseDown(with: mouse(.leftMouseDown, grab))
        precondition(
            slider("slider:input.volume").slider?.value == 62,
            "Grabbing the edge of the thumb must not jump its value")
        controller.surface.mouseDragged(
            with: mouse(.leftMouseDragged, CGPoint(x: volumeRect.x - 200, y: grab.y + 300)))
        precondition(slider("slider:input.volume").slider?.value == 0)
        controller.surface.mouseUp(
            with: mouse(
                .leftMouseUp, CGPoint(x: volumeRect.x + volumeRect.width + 200, y: grab.y + 300)))
        precondition(
            slider("slider:input.volume").slider?.value == 100,
            "The captured slider must clamp even outside its track")
        let lower = slider("slider:input.price.lower"), upper = slider("slider:input.price.upper")
        controller.surface.mouseDown(
            with: mouse(.leftMouseDown, CGPoint(x: lower.rect.x + 16, y: lower.rect.y + 22)))
        controller.surface.mouseDragged(
            with: mouse(.leftMouseDragged, CGPoint(x: upper.rect.x + 600, y: upper.rect.y + 150)))
        controller.surface.mouseUp(
            with: mouse(.leftMouseUp, CGPoint(x: upper.rect.x + 600, y: upper.rect.y + 150)))
        precondition(
            slider("slider:input.price.lower").slider?.value == 750
                && slider("slider:input.price.upper").slider?.minimum == 750)
        controller.surface.keyDown(with: tab)
        let end = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil, characters: "\u{f72b}",
            charactersIgnoringModifiers: "\u{f72b}", isARepeat: false, keyCode: 119)!
        controller.surface.keyDown(with: end)
        precondition(
            slider("slider:input.price.upper").slider?.value == 1000,
            "Coincident handles must keep separate keyboard stops")
        jumpTo(28)
        controller.handle(hit("input.tags"))
        let tagField = controller.surface.subviews.compactMap { $0 as? NSTextField }.first {
            $0.accessibilityLabel() == "Add tag"
        }!
        let tagEditor = tagField.currentEditor() as! NSTextView
        func tagText(_ text: String) {
            tagField.stringValue = text
            tagField.delegate?.controlTextDidChange?(
                Notification(name: NSControl.textDidChangeNotification, object: tagField))
        }
        func tagCommand(_ selector: Selector) -> Bool {
            tagField.delegate?.control?(tagField, textView: tagEditor, doCommandBy: selector)
                ?? false
        }
        tagText(" Café 👩🏽‍💻 ")
        precondition(tagCommand(#selector(NSResponder.insertNewline(_:))))
        precondition(frame().hits.contains { $0.action == .removeTag && $0.value == "Café 👩🏽‍💻" })
        tagText("CAFÉ 👩🏽‍💻")
        precondition(tagCommand(#selector(NSResponder.insertNewline(_:))))
        precondition(frame().hits.contains { $0.value == "That tag is already added." })
        tagText("draft")
        precondition(!tagCommand(#selector(NSResponder.deleteBackward(_:))))
        precondition(frame().hits.contains { $0.action == .removeTag && $0.value == "Café 👩🏽‍💻" })
        tagText("")
        precondition(tagCommand(#selector(NSResponder.deleteBackward(_:))))
        precondition(!frame().hits.contains { $0.action == .removeTag && $0.value == "Café 👩🏽‍💻" })
        tagEditor.setMarkedText(
            "候補", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(
            !tagCommand(#selector(NSResponder.insertNewline(_:))),
            "IME confirmation belongs to the native text editor")
        tagEditor.unmarkText()
        tagText("")
        jumpTo(29)
        controller.handle(hit("input.labels"))
        let multiPanel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        let multiCanvas = multiPanel.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }
            .first!
        func option(_ title: String) -> NSAccessibilityElement {
            multiCanvas.draw()
            return (multiCanvas.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }.first {
                $0.accessibilityLabel()?.hasPrefix(title) == true
                    && $0.accessibilityRole() == .checkBox
            }!
        }
        precondition(option("Engineering").accessibilityPerformPress())
        for _ in 0..<100
        where (option("Engineering").accessibilityValue() as? NSNumber)?.boolValue != true {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            multiPanel.isVisible
                && (option("Engineering").accessibilityValue() as? NSNumber)?.boolValue == true)
        precondition(option("Research").accessibilityPerformPress())
        for _ in 0..<100
        where (option("Research").accessibilityValue() as? NSNumber)?.boolValue != true {
            try await Task.sleep(for: .milliseconds(10))
        }
        let multiSearch = multiCanvas.subviews.compactMap { $0 as? NSTextField }.first!
        multiSearch.stringValue = "engineer"
        multiSearch.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: multiSearch))
        precondition(option("Engineering").accessibilityPerformPress())
        for _ in 0..<100
        where (option("Engineering").accessibilityValue() as? NSNumber)?.boolValue != false {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            multiSearch.stringValue == "engineer" && multiPanel.isVisible,
            "Toggling a filtered choice must keep the query and list open")
        multiPanel.cancelOperation(nil)
        precondition(
            !multiPanel.isVisible
                && frame().hits.contains { $0.action == .removeSelection && $0.value == "research" }
        )
        controller.handle(
            frame().hits.first { $0.action == .removeSelection && $0.value == "research" }!)
        controller.handle(
            frame().hits.first { $0.action == .removeSelection && $0.value == "design" }!)
        precondition(frame().hits.contains { $0.accessibility.label == "Labels, None selected" })
        try await CalendarInputGalleryChecks.run(controller)
        try await NewFormInputGalleryChecks.run(controller)
        try await DisclosureGlassGalleryChecks.run(controller)
        try await FormattedInputGalleryChecks.run(controller)
        controller.handle(hit("reset"))
        controller.scroll(-100_000)
        precondition(text("Save changes", in: frame()) && field.stringValue == "alex@workspace.dev")
        print(
            "UI library native checks passed: accessibility, keyboard focus, select/checkbox/radio, field/textarea validation, dialogs, sortable tables, empty recovery, clipping, progress, editor/byte lifecycle, response states, source/document/table/chart copy, wrapped links, partial/empty documents, charts, close/reopen and reset"
        )
    }
}
