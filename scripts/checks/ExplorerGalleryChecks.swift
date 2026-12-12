import OneShotUIAppKit
import StingAppKit
import AppKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor private final class ExplorerWheel: NSEvent {
    let owner: NSWindow, point: NSPoint, movement: CGFloat
    let number: Int
    init(_ owner: NSWindow, point: NSPoint, movement: CGFloat) {
        self.owner = owner
        self.point = point
        self.movement = movement
        number = owner.windowNumber
        super.init()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { owner }
    override var windowNumber: Int { number }
    override var locationInWindow: NSPoint { point }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var scrollingDeltaY: CGFloat { -movement }
    override var scrollingDeltaX: CGFloat { 0 }
    override var momentumPhase: NSEvent.Phase { [] }
    override var phase: NSEvent.Phase { [] }
}

@MainActor enum ExplorerGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller)
        }
        func hit(_ id: String) -> HitRegion {
            guard let h = frame().hits.first(where: { $0.value == id }) else {
                preconditionFailure("Missing explorer control: \(id)")
            }
            return h
        }
        func jump(_ index: Int) {
            GalleryCheckSupport.jump(
                controller, card: index, width: controller.surface.bounds.width, frame: frame)
        }
        func wait(line: Int = #line, _ condition: () -> Bool) async throws {
            for _ in 0..<300 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            let model = controller.thinkingPlayback, window = controller.window!
            preconditionFailure(
                "Explorer check timed out at line \(line), thinking=\(model.current)/\(model.elapsed), windowVisible=\(window.isVisible), occlusion=\(window.occlusionState.rawValue), key=\(window.isKeyWindow), appHidden=\(NSApp.isHidden)"
            )
        }
        controller.showWindow(nil)
        controller.window?.setContentSize(NSSize(width: 1280, height: 840))
        try await wait {
            controller.surface.bounds.width == 1280 && controller.window?.alphaValue == 1
        }
        precondition(hit("library.nav").accessibility.role == .tree)
        // A pending far destination must never override the section at the viewport header.
        let width = 1280.0, height = 840.0
        let jumpOffset = UILibrary.navigationScrollTarget(41, width: width, height: height)
        let destination = UILibrary.card(41, width: width, scroll: jumpOffset).inset(2)
        let adjacent = UILibrary.card(0, width: width, scroll: jumpOffset).inset(2)
        func hasOutline(_ rect: Rect, in list: DisplayList) -> Bool {
            list.commands.contains {
                if case .roundedStroke(let bounds, 12, 2.5, let ink) = $0 {
                    return abs(bounds.y - rect.y) < 0.5 && bounds.x == rect.x
                        && bounds.width == rect.width && ink.role == .accent
                }
                return false
            }
        }
        try await wait { frame().hits.contains { $0.value == "library.nav.item.c41" } }
        controller.handle(hit("library.nav.item.c41"))
        try await wait { hasOutline(destination, in: frame()) }
        precondition(!hasOutline(adjacent, in: frame()))
        controller.scroll(1)
        precondition(!hasOutline(destination, in: frame()))
        jump(91)
        precondition(hit("example.nav").accessibility.role == .tree)
        controller.handle(hit("example.nav.group.settings"))
        controller.handle(hit("example.nav.item.shortcuts"))
        precondition(hit("example.nav.item.shortcuts").accessibility.checked == true)
        precondition(
            frame().hits.contains {
                $0.accessibility.label == "Selected destination" && $0.value == "Shortcuts"
            })
        let searchKey = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil, characters: "k",
            charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40)!
        precondition(controller.window?.performKeyEquivalent(with: searchKey) == true)
        let palette = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        let search = palette.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }.first!
            .subviews
            .compactMap { $0 as? NSTextField }.first!
        search.stringValue = "Thinking steps"
        search.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: search))
        let enter = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: palette.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        palette.keyDown(with: enter)
        precondition(!palette.isVisible && frame().hits.contains { $0.value == "thinking.replay" })
        controller.handle(hit("thinking.replay"))
        precondition(
            frame().hits.contains {
                $0.accessibility.label == "Understanding the request" && $0.value == "In progress"
            })
        precondition(
            frame().hits.contains {
                $0.accessibility.label == "Searching sources" && $0.value == "Upcoming"
            })
        try await wait { frame().hits.contains { $0.value == "thinking.step.0" } }
        controller.handle(hit("thinking.step.0"))
        precondition(hit("thinking.step.0").accessibility.expanded == true)
        jump(94)
        precondition(hit("confidence.field.0.value").accessibility.role == .staticText)
        controller.handle(hit("confidence.field.3"))
        precondition(hit("confidence.field.3").accessibility.expanded == true)
        let confidencePanel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        let lastChoice = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: confidencePanel.windowNumber, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: false, keyCode: 119)!
        confidencePanel.keyDown(with: lastChoice)
        confidencePanel.keyDown(with: enter)
        precondition(!confidencePanel.isVisible)
        precondition(
            hit("confidence.field.3.value").accessibility.label == "Date, 1 Nov 2026, confirmed")
        controller.handle(hit("confidence.reset"))
        precondition(hit("confidence.field.3").accessibility.expanded == false)
        controller.handle(hit("confidence.field.2"))
        let cancelPanel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        cancelPanel.cancelOperation(nil)
        precondition(hit("confidence.field.2").accessibility.expanded == false)
        var pending = UILibraryState()
        pending.navigationSelected = "c88"
        precondition(
            UILibrary.navigationSelection(pending, width: width, height: height, scroll: 0)?.target
                == 0)
        let ordered = UILibrary.navigationGroups.flatMap(\.items).map(\.target),
            manual = UILibraryState()
        precondition(
            Set(ordered) == Set(0..<UILibrary.componentCount)
                && ordered.count == UILibrary.componentCount)
        for viewportWidth in [390.0, width] {
            let frames = ordered.map { UILibrary.card($0, width: viewportWidth) }
            for i in 1..<frames.count {
                precondition(
                    frames[i].y >= frames[i - 1].y, "Menu order must follow physical card rows")
                if abs(frames[i].y - frames[i - 1].y) < 0.5 {
                    precondition(
                        frames[i].x > frames[i - 1].x,
                        "Shared rows must follow menu order left to right")
                }
            }
            for group in UILibrary.navigationGroups {
                precondition(
                    abs(
                        UILibrary.card(group.items.first!.target, width: viewportWidth).x
                            - UILibrary.sidebarWidth(viewportWidth) - UILibrary.inset) < 0.5,
                    "Every category must begin a fresh row")
            }
            let maximum = max(0, UILibrary.contentHeight(width: viewportWidth) - height)
            let offsets = Array(
                Set(frames.map { min(maximum, max(0, $0.y - UILibrary.contentTop + 8)) })
            ).sorted()
            for scroll in offsets + Array(offsets.reversed()) {
                let marker = scroll + UILibrary.contentTop - 8
                let rowTop = frames.filter { $0.y <= marker + 0.5 }.map(\.y).max() ?? frames[0].y
                let expected =
                    scroll >= maximum - 0.5
                    ? ordered.last! : ordered[frames.firstIndex { $0.y == rowTop }!]
                precondition(
                    UILibrary.navigationSelection(
                        manual, width: viewportWidth, height: height, scroll: scroll)?.target
                        == expected,
                    "Scrolling either direction must select the first actual visible card row")
            }
        }
        for target in [1, 23, 90, 88, 90, 23, 1] {
            jump(target)
            let top = UILibrary.card(target, width: width).y,
                first = ordered.first { abs(UILibrary.card($0, width: width).y - top) < 0.5 }!
            try await wait {
                frame().hits.contains {
                    $0.value == "library.nav.item.c\(first)" && $0.accessibility.checked == true
                }
            }
        }
        let middle = UILibrary.navigationScrollTarget(68, width: width, height: height)
        let middleTop = UILibrary.card(68, width: width).y,
            middleFirst = ordered.first {
                abs(UILibrary.card($0, width: width).y - middleTop) < 0.5
            }!
        precondition(
            UILibrary.navigationSelection(pending, width: width, height: height, scroll: middle)?
                .target == middleFirst)
        let longCard = UILibrary.card(88, width: width),
            insideLong = longCard.y - UILibrary.contentTop + 8 + longCard.height / 2
        pending.navigationSelected = "c89"
        precondition(
            UILibrary.navigationSelection(
                pending, width: width, height: height, scroll: insideLong)?.target == 88)
        let rowPair = zip(ordered, ordered.dropFirst()).first {
            abs(UILibrary.card($0.0, width: width).y - UILibrary.card($0.1, width: width).y) < 0.5
        }!
        pending.navigationSelected = "c\(rowPair.1)"
        let pairedOffset = UILibrary.navigationScrollTarget(rowPair.1, width: width, height: height)
        precondition(
            UILibrary.navigationSelection(
                pending, width: width, height: height, scroll: pairedOffset)?.target == rowPair.1,
            "A clicked right-hand specimen stays selected when its row is actually active")
        precondition(
            UILibrary.navigationSelection(
                UILibraryState(), width: width, height: height, scroll: pairedOffset)?.target
                == rowPair.0, "Manual scrolling uses the first card in a shared row")
        let last = ordered.last!, end = max(0, UILibrary.contentHeight(width: width) - height)
        pending.navigationSelected = "c\(last)"
        precondition(
            UILibrary.navigationSelection(pending, width: width, height: height, scroll: end)?
                .target == last)

        // Only the blank tail of OTP remains: the next readable row owns selection.
        jump(30)
        controller.window?.makeFirstResponder(controller.surface)
        let partialWheelWindow = controller.window as! PointerScrollWindow
        let partialWheelPoint = controller.surface.convert(
            NSPoint(x: width - 10, y: height - 20), to: nil)
        let clippedAmount = CGFloat(UILibrary.card(30, width: width).height - 70)
        partialWheelWindow.sendEvent(
            ExplorerWheel(partialWheelWindow, point: partialWheelPoint, movement: clippedAmount))
        try await wait {
            frame().hits.contains {
                $0.value == "library.nav.item.c32" && $0.accessibility.checked == true
            }
                && frame().hits.contains {
                    $0.value == "input.period" && $0.action == .calendarControl
                }
        }
        let codeCells = controller.surface.subviews.compactMap { $0 as? NativeCodeCell }
        precondition(
            codeCells.count == 6 && codeCells.allSatisfy { $0.isHidden },
            "Clipped OTP must give way to the visible date-range field")
        partialWheelWindow.sendEvent(
            ExplorerWheel(partialWheelWindow, point: partialWheelPoint, movement: -clippedAmount))
        try await wait {
            frame().hits.contains {
                $0.value == "library.nav.item.c30" && $0.accessibility.checked == true
            } && frame().hits.filter { $0.action == .editCode }.count == 6
        }
        precondition(
            codeCells.allSatisfy { !$0.isHidden },
            "Reverse wheel input must restore OTP selection and its six native cells")

        // Exercise actual coalesced window events immediately after a long click.
        jump(1)
        controller.window?.makeFirstResponder(controller.surface)
        try await Task.sleep(for: .milliseconds(500))
        let nativeEmail = controller.surface.subviews.compactMap { $0 as? NSTextField }.first {
            $0.accessibilityLabel() == "Email address"
        }!
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "library.nav.item.c88"))
        let beforeWheel = nativeEmail.frame.minY, window = controller.window as! PointerScrollWindow
        let blank = controller.surface.convert(NSPoint(x: width - 10, y: height - 20), to: nil)
        for index in 0..<120 {
            window.sendEvent(ExplorerWheel(window, point: blank, movement: index < 60 ? 4 : -4))
        }
        let stopped = frame()
        precondition(
            abs(nativeEmail.frame.minY - beforeWheel) < 0.01,
            "Manual wheel input must cancel the pending navigation spring and preserve every delta")
        let checked = stopped.hits.first {
            $0.value.hasPrefix("library.nav.item.") && $0.accessibility.checked == true
        }!
        precondition(
            checked.value != "library.nav.item.c88",
            "The checked component must match current visible content, not the cancelled destination"
        )
        let sidebar = UILibrary.sidebarRect(width: width, height: height)
        precondition(
            stopped.commands.contains { command in
                if case .rounded(let r, _, let ink) = command {
                    return ink.role == .selected && abs(r.x - (sidebar.x + 24)) < 0.01
                        && abs(r.width - (sidebar.width - 28)) < 0.01
                        && abs(r.y - checked.rect.y) < 0.01
                }
                return false
            },
            "The active indicator must stay on the checked row instead of lagging on a second spring"
        )
        try await Task.sleep(for: .milliseconds(150))
        _ = frame()
        precondition(
            abs(nativeEmail.frame.minY - beforeWheel) < 0.01,
            "A cancelled navigation spring must not resume on a later frame")
        print(
            "Sidebar synchronization passed: menu/page order, both scroll directions, shared rows, long cards, trailing end and fast wheel cancellation without indicator lag."
        )
        controller.handle(hit("library.nav.group.inputs"))
        try await wait {
            frame().hits.contains {
                $0.value == "library.nav.item.c1" && $0.accessibility.checked == true
            } && frame().hits.contains { $0.value == "email" }
        }
        jump(40)
        try await wait {
            frame().hits.contains {
                $0.value == "library.nav.item.c40" && $0.accessibility.checked == true
            }
        }
        let nav = hit("library.nav").rect
        for _ in 0..<100
        where !frame().hits.contains(where: { $0.value == "library.nav.group.diagrams" }) {
            _ = controller.surface.acceptsScrollAt?(
                CGPoint(x: nav.x + 40, y: nav.y + nav.height / 2))
            controller.surface.pixelScrollAction?(12)
        }
        controller.handle(hit("library.nav.group.diagrams"))
        try await wait {
            frame().hits.contains { $0.value == "subscription.reset" }
                && frame().hits.contains {
                    $0.value == "library.nav.item.c90" && $0.accessibility.checked == true
                }
        }
        controller.handle(hit("library.nav.item.c71"))
        try await wait {
            frame().hits.contains { $0.value == "state.event.Begin" }
                && frame().hits.contains {
                    $0.value == "library.nav.item.c71" && $0.accessibility.checked == true
                }
        }
        func status() -> String {
            frame().hits.first { $0.accessibility.label == "Review state" }!.value
        }
        func send(_ event: String) { controller.handle(hit("state.event." + event)) }
        precondition(status().hasPrefix("Start"))
        send("Begin")
        precondition(status().hasPrefix("Draft"))
        send("Submit")
        precondition(status() == "Review · submissions 1")
        send("Pause")
        precondition(status().hasPrefix("Paused"))
        send("Resume")
        precondition(status().hasPrefix("Review"))
        send("Check")
        precondition(status().hasPrefix("Draft"))
        send("Submit")
        send("Check")
        precondition(status() == "Complete · submissions 2")
        precondition(
            !frame().hits.contains {
                $0.value.hasPrefix("state.event.") && $0.value != "state.event.Reset"
            })
        send("Reset")
        precondition(status().hasPrefix("Start"))
        let outlines = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.filter { $0.accessibilityRole() == .outline }
        precondition(outlines.contains { $0.accessibilityLabel() == "Component navigation" })
        controller.window?.setContentSize(NSSize(width: 390, height: 780))
        try await wait { controller.surface.bounds.width == 390 }
        jump(71)
        precondition(!frame().hits.contains { $0.value == "library.nav" })
        precondition(frame().hits.contains { $0.value == "library.catalog" })
        send("Begin")
        precondition(status().hasPrefix("Draft"))
        print(
            "Native explorer checks passed: animated sidebar links, scroll-derived selection/reveal, independent menu scrolling, native outline, guarded state flow, pause/resume history, final/reset and narrow fallback."
        )
    }
}
