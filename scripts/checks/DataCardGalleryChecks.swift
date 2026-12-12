import AppKit
import StingRender
import OneShotUICatalogSupport

@MainActor enum DataCardGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller, width: 920, height: 780)
        }
        func jump(_ card: Int) {
            GalleryCheckSupport.jump(controller, card: card, width: 920, frame: frame)
        }
        func hit(_ id: String) -> HitRegion {
            guard let value = frame().hits.first(where: { $0.value == id }) else {
                preconditionFailure("Missing data-card hit: \(id)")
            }
            return value
        }
        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Data-card transition did not finish")
        }
        controller.showWindow(nil)
        try await wait {
            controller.window?.isVisible == true && controller.window?.alphaValue == 1
        }
        jump(59)
        controller.handle(hit("data.stats.update"))
        precondition(hit("data.stat.0").accessibility.label?.contains("14,810") == true)
        precondition(hit("data.stat.1").accessibility.label?.contains("better") == true)
        jump(60)
        let before = hit("data.avatars").rect.width
        controller.handle(hit("data.avatars"))
        try await wait { hit("data.avatars").rect.width > before + 12 }
        precondition(
            hit("data.avatars").accessibility.role == .group
                && hit("data.avatars").accessibility.label?.contains("Taylor Reed") == true)
        let group = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel()?.contains("Taylor Reed") == true }
        precondition(group?.accessibilityRole() == .group)
        controller.handle(hit("data.presence"))
        precondition(hit("data.person.0").accessibility.label == "Alex Chen, away")
        jump(61)
        controller.handle(hit("data.timeline.add"))
        try await wait {
            frame().hits.contains { $0.accessibility.label?.contains("Sam left a comment") == true }
        }
        controller.handle(hit("data.timeline.remove"))
        precondition(
            !frame().hits.contains { $0.accessibility.label?.contains("Sam left a comment") == true }
        )
        controller.handle(hit("data.timeline.add"))
        try await wait {
            frame().hits.contains { $0.accessibility.label?.contains("Sam left a comment") == true }
        }
        let add = hit("data.timeline.add").rect
        for _ in 0..<100
        where !frame().hits.contains(where: {
            $0.accessibility.label?.contains("Design notes.pdf") == true
        }) {
            precondition(
                controller.surface.acceptsScrollAt?(CGPoint(x: add.x + 100, y: add.y - 100)) == true
            )
            controller.surface.pixelScrollAction?(8)
        }
        try await wait {
            frame().hits.contains { $0.accessibility.label?.contains("Design notes.pdf") == true }
        }
        controller.handle(hit("data.timeline.viewport"))
        func key(_ code: UInt16) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber)
        }
        controller.surface.keyDown(with: key(115))
        try await wait {
            frame().hits.contains { $0.accessibility.label?.contains("Sam left a comment") == true }
        }
        controller.surface.keyDown(with: key(119))
        try await wait {
            frame().hits.contains { $0.accessibility.label?.contains("Design notes.pdf") == true }
        }
        controller.close()
        print(
            "Native data-card checks passed: updated metric summaries, avatar focus fan/group semantics, presence changes, timeline prepend/removal and internal scroll to attachment."
        )
    }
}
