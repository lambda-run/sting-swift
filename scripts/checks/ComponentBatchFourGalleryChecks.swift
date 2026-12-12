import AppKit
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

@MainActor private final class BatchFourWheel: NSEvent {
    let owner: NSWindow, point: NSPoint
    let number: Int
    init(_ window: NSWindow, _ point: NSPoint) {
        owner = window
        self.point = point
        number = window.windowNumber
        super.init()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { owner }
    override var windowNumber: Int { number }
    override var locationInWindow: NSPoint { point }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var scrollingDeltaX: CGFloat { -2 }
    override var scrollingDeltaY: CGFloat { -40 }
    override var momentumPhase: NSEvent.Phase { [] }
    override var phase: NSEvent.Phase { [] }
}

@MainActor enum ComponentBatchFourGalleryChecks {
    static func run(_ controller: UILibraryWindow, copied: () -> [String]) async throws {
        controller.showWindow(nil)
        try await wait {
            controller.window?.isVisible == true && controller.window?.alphaValue == 1
        }
        let originalPointer = CGEvent(source: nil)?.location
        defer { if let originalPointer { CGWarpMouseCursorPosition(originalPointer) } }
        try await sources(controller)
        try await motion(controller, copied: copied)
        try await carousel(controller)
        print(
            "Native batch-four checks passed: linked sources/expansion/nearest scroll, motion controls/debounce/copy/finite reduced motion, carousel arrows/dots/keys/snap/page wheel."
        )
    }
    private static func hit(_ id: String, _ controller: UILibraryWindow, line: Int = #line)
        -> HitRegion
    {
        guard
            let region = GalleryCheckSupport.frame(controller).hits.first(where: {
                $0.value == id || $0.keyboardID == id
            })
        else {
            preconditionFailure("Missing batch-four target \(id) at line \(line)")
        }
        return region
    }
    private static func wait(seconds: Double = 3, line: Int = #line, _ condition: () -> Bool)
        async throws
    {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure("Batch-four interaction timed out at line \(line)")
    }
    private static func size(_ width: Double, _ height: Double, _ controller: UILibraryWindow)
        async throws
    {
        controller.window?.setContentSize(NSSize(width: width, height: height))
        try await wait {
            abs(controller.surface.bounds.width - width) < 0.5
                && abs(controller.surface.bounds.height - height) < 0.5
        }
    }
    private static func jump(_ index: Int, _ controller: UILibraryWindow) {
        controller.scroll(-100_000)
        controller.scroll(
            UILibrary.navigationScrollTarget(
                index, width: controller.surface.bounds.width,
                height: controller.surface.bounds.height))
        _ = GalleryCheckSupport.frame(controller)
    }
    private static func key(_ code: UInt16, _ controller: UILibraryWindow) -> NSEvent {
        NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber)
    }
    private static func mouse(
        _ type: NSEvent.EventType, _ point: CGPoint, _ controller: UILibraryWindow
    ) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: controller.surface.convert(point, to: nil), modifierFlags: [],
            timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0,
            clickCount: 1,
            pressure: type == .mouseMoved ? 0 : 1)!
    }
    private static func positionPointer(_ point: CGPoint, _ controller: UILibraryWindow) {
        let screen = controller.window!.convertPoint(
            toScreen: controller.surface.convert(point, to: nil))
        let top = NSScreen.screens.first!.frame.maxY
        precondition(CGWarpMouseCursorPosition(CGPoint(x: screen.x, y: top - screen.y)) == .success)
    }
    private static func hover(_ id: String, _ controller: UILibraryWindow) {
        let rect = hit(id, controller).rect,
            point = CGPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
        positionPointer(point, controller)
        controller.surface.mouseMoved(with: mouse(.mouseMoved, point, controller))
        _ = GalleryCheckSupport.frame(controller)
    }
    private static func leave(_ controller: UILibraryWindow) {
        positionPointer(CGPoint(x: -20, y: -20), controller)
        controller.surface.mouseExited(
            with: mouse(.mouseMoved, CGPoint(x: -20, y: -20), controller))
        _ = GalleryCheckSupport.frame(controller)
    }
    private static func click(_ id: String, _ controller: UILibraryWindow) {
        let rect = hit(id, controller).rect,
            point = CGPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
        controller.surface.mouseDown(with: mouse(.leftMouseDown, point, controller))
        controller.surface.mouseUp(with: mouse(.leftMouseUp, point, controller))
        _ = GalleryCheckSupport.frame(controller)
    }

    private static func sources(_ controller: UILibraryWindow) async throws {
        try await size(1280, 840, controller)
        jump(103, controller)
        leave(controller)
        func target(_ suffix: String) -> HitRegion { hit("sources.panel." + suffix, controller) }
        func linked(_ index: Int) -> Bool {
            let list = GalleryCheckSupport.frame(controller), citation = target("citation.\(index)").rect,
                card = target("card.\(index)").rect
            return list.commands.contains {
                if case .rounded(let rect, _, let ink) = $0 {
                    return rect == citation && ink == .accent
                }
                return false
            }
                && list.commands.contains {
                    if case .roundedStroke(let rect, _, _, let ink) = $0 {
                        return rect == card.inset(0.5) && ink == .accent
                    }
                    return false
                }
        }
        hover("sources.panel.citation.0", controller)
        precondition(
            controller.sourcesPanelPlayback.activeIndex == 0 && linked(0),
            "Citation hover must highlight its source card")
        hover("sources.panel.card.1", controller)
        precondition(
            controller.sourcesPanelPlayback.activeIndex == 1 && linked(1),
            "Card hover must highlight its inline citation")
        leave(controller)
        click("sources.panel.citation.0", controller)
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            return !controller.sourcesPanelPlayback.isAnimating
        }
        precondition(target("card.0").accessibility.expanded == true)
        click("sources.panel.citation.0", controller)
        precondition(
            target("card.0").accessibility.expanded == true,
            "A repeated citation activation must force open, never toggle closed")
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            return !controller.sourcesPanelPlayback.isAnimating
        }
        controller.surface.keyDown(with: key(48, controller))
        _ = GalleryCheckSupport.frame(controller)
        precondition(
            controller.sourcesPanelPlayback.highlightedIndex == 1
                && controller.sourcesPanelPlayback.pinnedIndex == 0)
        controller.scroll(20)
        _ = GalleryCheckSupport.frame(controller)
        precondition(
            controller.sourcesPanelPlayback.activeIndex == 1,
            "Scrolling with the pointer elsewhere must retain the keyboard-focused source pair")
        click("sources.panel.card.1", controller)
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            return !controller.sourcesPanelPlayback.isAnimating
        }
        precondition(
            target("card.0").accessibility.expanded == true
                && target("card.1").accessibility.expanded == true)
        precondition(target("card.1").accessibility.help?.contains("3.4×") == true)
        controller.surface.draw()
        let sourceAX = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        .first {
            $0.accessibilityLabel()?.hasPrefix("Source 2: How annual plans reduce churn.") == true
        }!
        precondition(sourceAX.isAccessibilityExpanded())
        // The click already toggles the card, so close with Space and reopen with Enter.
        controller.surface.keyDown(with: key(49, controller))
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            return !controller.sourcesPanelPlayback.isAnimating
        }
        precondition(target("card.1").accessibility.expanded == false)
        controller.surface.keyDown(with: key(36, controller))
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            return !controller.sourcesPanelPlayback.isAnimating
        }
        precondition(target("card.1").accessibility.expanded == true)

        try await size(420, 560, controller)
        jump(103, controller)
        let body = UILibrary.sourcesPanelBody(width: controller.surface.bounds.width)
        let geometry = controller.sourcesPanelPlayback.layout(in: body, reducedMotion: true)
        precondition(geometry.isStacked)
        let anchor = geometry.citations.first { $0.occurrence == 2 }!
        let scroll = max(0, anchor.bounds.y - (controller.surface.bounds.height - 48))
        controller.scroll(-100_000)
        controller.scroll(scroll)
        _ = GalleryCheckSupport.frame(controller)
        precondition(
            geometry.cards[2].bounds.y - scroll > controller.surface.bounds.height,
            "The narrow fixture must put source3 below its visible citation")
        click("sources.panel.citation.2", controller)
        try await wait {
            let list = GalleryCheckSupport.frame(controller)
            return !controller.sourcesPanelPlayback.isAnimating
                && list.hits.contains {
                    $0.value == "sources.panel.card.2" && $0.accessibility.expanded == true
                        && $0.rect.y >= UILibrary.contentTop - 8
                        && $0.rect.y + $0.rect.height <= controller.surface.bounds.height + 0.5
                }
        }
        precondition(
            controller.sourcesPanelPlayback.openIndices == [0, 1, 2],
            "Nearest scrolling must preserve independent source expansion")
        leave(controller)
    }

    private static func motion(_ controller: UILibraryWindow, copied: () -> [String]) async throws {
        try await size(1280, 840, controller)
        jump(104, controller)
        func target(_ suffix: String) -> HitRegion {
            hit("motion.playground." + suffix, controller)
        }
        precondition(controller.motionPlaygroundPlayback.hasBeenSeen)
        let stage = controller.motionPlaygroundPlayback.layout(
            in: UILibrary.motionPlaygroundBody(width: controller.surface.bounds.width)
        ).stage
        let partialScroll = stage.y + stage.height * 0.8 - (UILibrary.contentTop - 8)
        controller.scroll(-100_000)
        controller.scroll(partialScroll)
        _ = GalleryCheckSupport.frame(controller)
        precondition(
            controller.motionPlaygroundPlayback.isVisible,
            "After its 40% entry threshold, Motion must stay live with only 20% of the stage visible"
        )
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            let m = controller.motionPlaygroundPlayback
            return m.replayCount > 0 && m.nextDeadline == nil && !m.isAnimating
        }
        jump(104, controller)
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            let m = controller.motionPlaygroundPlayback
            return m.hasBeenSeen && m.nextDeadline == nil && !m.isAnimating
        }
        click("motion.playground.type.ease", controller)
        for code in [UInt16(123), 124, 125, 126] {
            let previous = controller.motionPlaygroundPlayback.type
            controller.surface.keyDown(with: key(code, controller))
            _ = GalleryCheckSupport.frame(controller)
            precondition(
                controller.motionPlaygroundPlayback.type != previous,
                "Every arrow direction must wrap between the two transition modes")
        }
        controller.surface.keyDown(with: key(115, controller))
        precondition(target("type.spring").accessibility.checked == true)
        controller.surface.keyDown(with: key(119, controller))
        precondition(target("type.ease").accessibility.checked == true)
        precondition(target("type.ease").accessibility.checked == true)
        precondition(
            !GalleryCheckSupport.frame(controller).hits.contains { $0.keyboardID == "slider:motion.playground.bounce" },
            "Ease disables the bounce control")
        click("motion.playground.preset.2", controller)
        precondition(
            target("type.ease").accessibility.checked == true
                && target("preset.2").accessibility.checked == true)
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            return !controller.motionPlaygroundPlayback.isAnimating
                && controller.motionPlaygroundPlayback.nextDeadline == nil
        }
        click("motion.playground.type.spring", controller)
        let bounce = hit("slider:motion.playground.bounce", controller)
        precondition(bounce.slider?.minimum == 0 && bounce.slider?.maximum == 0.8)
        click("slider:motion.playground.bounce", controller)
        controller.surface.keyDown(with: key(115, controller))
        precondition(hit("slider:motion.playground.bounce", controller).slider?.value == 0)
        controller.surface.keyDown(with: key(119, controller))
        precondition(hit("slider:motion.playground.bounce", controller).slider?.value == 0.8)
        click("slider:motion.playground.duration", controller)
        controller.surface.keyDown(with: key(115, controller))
        precondition(hit("slider:motion.playground.duration", controller).slider?.value == 0.1)
        controller.surface.keyDown(with: key(119, controller))
        precondition(hit("slider:motion.playground.duration", controller).slider?.value == 1.5)
        controller.surface.draw()
        let durationAX = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        .first { $0.accessibilityRole() == .slider && $0.accessibilityLabel() == "Duration" }!
        precondition(durationAX.accessibilityPerformDecrement())
        try await wait {
            abs((hit("slider:motion.playground.duration", controller).slider?.value ?? 0) - 1.45)
                < 1e-8
        }
        precondition(durationAX.accessibilityPerformIncrement())
        try await wait { hit("slider:motion.playground.duration", controller).slider?.value == 1.5 }
        click("motion.playground.preset.0", controller)
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            return !controller.motionPlaygroundPlayback.isAnimating
                && controller.motionPlaygroundPlayback.nextDeadline == nil
        }
        let count = controller.motionPlaygroundPlayback.replayCount
        var adjustment = hit("slider:motion.playground.duration", controller)
        for value in ["0.65", "0.70", "0.75"] {
            adjustment.value = value
            controller.handle(adjustment)
        }
        precondition(
            controller.motionPlaygroundPlayback.replayCount == count
                && controller.motionPlaygroundPlayback.nextDeadline != nil,
            "Rapid slider changes must debounce one replay")
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            return controller.motionPlaygroundPlayback.replayCount == count + 1
        }
        try await wait {
            _ = GalleryCheckSupport.frame(controller)
            return !controller.motionPlaygroundPlayback.isAnimating
        }
        let replayCount = controller.motionPlaygroundPlayback.replayCount
        click("motion.playground.replay", controller)
        precondition(controller.motionPlaygroundPlayback.replayCount == replayCount + 1)
        let expected = controller.motionPlaygroundPlayback.snippet
        controller.handle(target("copy"))
        precondition(
            copied().last == expected && expected.contains("UIMotionPlayground(")
                && !expected.contains("transition={{"))
        precondition(target("copy").accessibility.label == "Copied motion code")
        try await wait {
            target("copy").accessibility.label == "Copy motion code"
                && !controller.motionPlaygroundPlayback.isAnimating
        }

        // Exercise the same component's reduced policy without changing system preferences.
        var reduced = UIMotionPlayground()
        reduced.advance(at: 0, visible: true, reducedMotion: true)
        reduced.advance(at: 0.3, visible: true, reducedMotion: true)
        let changed = reduced.setDuration(1.5, at: 0.4)
        reduced.advance(at: 0.53, visible: true, reducedMotion: true)
        precondition(
            changed && reduced.replayCount == 2 && !reduced.isAnimating
                && reduced.nextDeadline == nil)
        let settled = reduced.presentation
        reduced.advance(at: 100, visible: true, reducedMotion: true)
        precondition(
            reduced.replayCount == 2 && reduced.presentation == settled
                && [
                    settled.box, settled.knob, settled.cardScale, settled.cardOpacity,
                    settled.badgeScale,
                ].allSatisfy(\.isFinite))
    }

    private static func carousel(_ controller: UILibraryWindow) async throws {
        try await size(1280, 840, controller)
        jump(105, controller)
        let surface = controller.surface
        func settled(_ index: Int) async throws {
            try await wait {
                _ = GalleryCheckSupport.frame(controller)
                let model = controller.carouselPlayback
                return model.selectedIndex == index && model.nextDeadline == nil
                    && !model.isAnimating(
                        at: ProcessInfo.processInfo.systemUptime,
                        reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            }
            precondition(
                hit("media.carousel.dot.\(index)", controller).accessibility.checked == true)
            precondition(
                hit("media.carousel.track", controller).accessibility.label?.contains(
                    "Slide \(index+1) of 5") == true)
        }
        try await settled(0)
        func outwardWheel(_ delta: Double, _ index: Int) {
            let rect = hit("media.carousel.track", controller).rect,
                point = CGPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
            precondition(
                surface.horizontalScrollAction?(delta, point) == true,
                "Carousel edges must consume horizontal wheel input so diagonal noise cannot scroll the page"
            )
            precondition(
                controller.carouselPlayback.selectedIndex == index
                    && abs(controller.carouselPlayback.position - Double(index)) < 0.001)
        }
        outwardWheel(-40, 0)
        click("media.carousel.next", controller)
        try await settled(1)
        click("media.carousel.previous", controller)
        try await settled(0)
        click("media.carousel.dot.4", controller)
        try await settled(4)
        outwardWheel(40, 4)
        controller.handle(hit("media.carousel.track", controller))
        surface.keyDown(with: key(124, controller))
        try await settled(0)
        surface.keyDown(with: key(123, controller))
        try await settled(4)
        click("media.carousel.dot.0", controller)
        try await settled(0)
        let track = hit("media.carousel.track", controller).rect,
            point = CGPoint(x: track.x + track.width / 2, y: track.y + track.height / 2)
        let pitch = track.width + 12
        let wheelBegan = ProcessInfo.processInfo.systemUptime
        precondition(surface.horizontalScrollAction?(pitch * 0.65, point) == true)
        let wheelEnded = ProcessInfo.processInfo.systemUptime, wheel = controller.carouselPlayback
        precondition(abs(wheel.position - 0.65) < 0.01)
        precondition(
            wheel.nextDeadline.map {
                $0 >= wheelBegan + 0.12 - 0.0001 && $0 <= wheelEnded + 0.12 + 0.0001
            } == true,
            "Horizontal wheel input must schedule the 120ms idle snap")
        try await settled(1)
        precondition(abs(controller.carouselPlayback.position - 1) < 0.001)
        let before = hit("media.carousel.track", controller).rect.y
        surface.scrollWheel(
            with: BatchFourWheel(controller.window!, surface.convert(point, to: nil)))
        _ = GalleryCheckSupport.frame(controller)
        precondition(
            abs(hit("media.carousel.track", controller).rect.y - (before - 40)) < 0.01,
            "Dominant vertical wheel input with horizontal noise must still scroll the page")
        precondition(
            controller.carouselPlayback.selectedIndex == 1,
            "Vertical page scrolling must retain the selected slide")
    }
}
