import AppKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor enum AdditionalChartGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller)
        }
        func jump(_ card: Int) {
            GalleryCheckSupport.jump(
                controller, card: card, width: controller.surface.bounds.width, frame: frame)
        }
        func hit(_ id: String) -> HitRegion {
            guard
                let h = frame().hits.first(where: {
                    $0.value == id && $0.accessibility.hidden != true
                })
            else { preconditionFailure("Missing additional-chart hit: \(id)") }
            return h
        }
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber,
                modifiers: flags)
        }
        controller.showWindow(nil)
        for _ in 0..<200 where controller.window?.alphaValue != 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        jump(62)
        controller.handle(hit("more.bubble"))
        controller.surface.keyDown(with: key(124))
        precondition(hit("more.bubble").accessibility.label?.hasPrefix("Sample 5:") == true)
        controller.surface.keyDown(with: key(124))
        precondition(hit("more.bubble").accessibility.label?.hasPrefix("Sample 2:") == true)
        let body = hit("more.bubble").rect,
            marks = UIBubbleChart.marks(
                UIBubbleChart.points(UILibrary.bubblePoints(updated: false)), in: body),
            point = CGPoint(x: marks[0].x, y: marks[0].y)
        let hover = NSEvent.mouseEvent(
            with: .mouseMoved, location: controller.surface.convert(point, to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: controller.window!.windowNumber,
            context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        controller.surface.mouseMoved(with: hover)
        precondition(hit("more.bubble").accessibility.label?.hasPrefix("Sample 1:") == true)
        controller.surface.mouseExited(with: hover)
        controller.surface.keyDown(with: key(53))
        precondition(hit("more.bubble").accessibility.label?.hasPrefix("Bubble chart") == true)
        controller.handle(hit("more.update.bubble"))
        jump(63)
        controller.handle(hit("more.bars"))
        controller.surface.keyDown(with: key(119))
        precondition(hit("more.bars").accessibility.label?.hasPrefix("Blog: 30") == true)
        controller.handle(hit("more.update.bars"))
        precondition(hit("more.bars").accessibility.label?.hasPrefix("Blog: 38") == true)
        jump(64)
        controller.handle(hit("more.calendar"))
        controller.surface.keyDown(with: key(124))
        precondition(hit("more.calendar").accessibility.label?.contains("Nov 9") == true)
        controller.surface.keyDown(with: key(125))
        precondition(hit("more.calendar").accessibility.label?.contains("Nov 10") == true)
        controller.surface.keyDown(with: key(115))
        precondition(hit("more.calendar").accessibility.label?.contains("May 19") == true)
        controller.surface.keyDown(with: key(119, [.control]))
        precondition(hit("more.calendar").accessibility.label?.contains("Nov 15") == true)
        let calendar = hit("more.calendar").rect
        precondition(
            controller.surface.horizontalScrollAction?(
                -1000, CGPoint(x: calendar.x + 80, y: calendar.y + 40)) == true)
        controller.handle(hit("more.update.calendar"))
        controller.window?.setContentSize(NSSize(width: 390, height: 780))
        for _ in 0..<200 where controller.surface.bounds.width != 390 {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(controller.surface.bounds.width == 390)
        jump(64)
        func firstCell() -> String? {
            frame().hits.first {
                $0.accessibility.hidden == true && $0.value.hasPrefix("more.calendar.")
            }?.value
        }
        let recent = firstCell(), narrow = hit("more.calendar").rect
        precondition(recent != "more.calendar.0")
        precondition(
            controller.surface.horizontalScrollAction?(
                -1000, CGPoint(x: narrow.x + 80, y: narrow.y + 40)) == true)
        precondition(firstCell() == "more.calendar.0")
        precondition(
            controller.surface.acceptsScrollAt?(CGPoint(x: narrow.x + 80, y: narrow.y + 40)) == true
        )
        controller.surface.pixelScrollAction?(
            UILibrary.contributionCalendar(updated: true).maximumScroll(width: narrow.width))
        precondition(firstCell() == recent)
        controller.close()
        print(
            "Native additional-chart checks passed: bubble left-to-right keys/nearest hover/Escape, ranked-bar values/update, calendar date navigation/grid bounds/horizontal route and updates."
        )
    }
}
