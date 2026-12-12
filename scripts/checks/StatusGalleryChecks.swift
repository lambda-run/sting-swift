import AppKit
import StingRender
import OneShotUICatalogSupport

@MainActor enum StatusGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller, width: 920, height: 780)
        }
        func jump(_ card: Int) {
            GalleryCheckSupport.jump(controller, card: card, width: 920, frame: frame)
        }
        func hit(_ id: String) -> HitRegion {
            guard let value = frame().hits.first(where: { $0.value == id }) else {
                preconditionFailure("Missing status hit: \(id)")
            }
            return value
        }
        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Status transition did not settle")
        }
        func key(_ code: UInt16) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber,
                characters: " ", ignoringModifiers: " ")
        }
        controller.showWindow(nil)
        try await wait {
            controller.window?.isVisible == true && controller.window?.alphaValue == 1
        }
        jump(52)
        precondition(
            hit("badge.current").accessibility.label == "Queued"
                && hit("badge.current").accessibility.role == .staticText)
        controller.handle(hit("badge.next"))
        precondition(hit("badge.current").accessibility.label == "Building")
        controller.surface.keyDown(with: key(49))
        precondition(hit("badge.current").accessibility.label == "Ready")
        precondition(hit("delta.revenue").accessibility.label?.hasSuffix(", better") == true)
        precondition(hit("delta.latency").accessibility.label?.hasSuffix(", worse") == true)
        controller.handle(hit("delta.reverse"))
        precondition(
            hit("delta.revenue").accessibility.label?.hasSuffix(", worse") == true
                && hit("delta.latency").accessibility.label?.hasSuffix(", better") == true)
        jump(54)
        let dismiss = hit("banner.dismiss")
        controller.handle(dismiss)
        precondition(!frame().hits.contains { $0.value == "banner.dismiss" })
        // Dismissal returns keyboard focus to the visible restore action.
        controller.surface.keyDown(with: key(49))
        try await wait { frame().hits.contains { $0.value == "banner.dismiss" } }
        let initial = hit("banner.status").rect.height
        controller.handle(hit("banner.text"))
        try await wait {
            frame().hits.first { $0.value == "banner.status" }?.rect.height ?? 0 > initial
        }
        controller.handle(hit("banner.dismiss"))
        controller.handle(dismiss)
        precondition(!frame().hits.contains { $0.value == "banner.dismiss" })
        controller.surface.keyDown(with: key(49))
        try await wait { frame().hits.contains { $0.value == "banner.dismiss" } }
        controller.close()
        print(
            "Native status checks passed: badge state/keyboard/static semantics, inverse delta meanings, banner dismissal, focus restoration, interrupted reopen, content height and stale dismissal."
        )
    }
}
