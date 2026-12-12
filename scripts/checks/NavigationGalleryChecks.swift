import AppKit
import StingRender
import OneShotUICatalogSupport

@MainActor enum NavigationGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller, width: 920, height: 780)
        }
        func jump(_ card: Int) {
            GalleryCheckSupport.jump(controller, card: card, width: 920, frame: frame)
        }
        func hit(_ id: String) -> HitRegion { frame().hits.first { $0.value == id }! }
        func text(_ value: String) -> Bool {
            frame().commands.contains {
                if case .text(_, let text, _, _, _) = $0 { return text == value }
                return false
            }
        }
        controller.showWindow(nil)
        for _ in 0..<200
        where controller.window?.isVisible != true || controller.window?.alphaValue != 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        jump(47)
        precondition(hit("nav.breadcrumb.2").accessibility.role == .staticText)
        controller.handle(hit("nav.breadcrumb.1"))
        precondition(!frame().hits.contains { $0.value == "nav.breadcrumb.2" })
        controller.handle(hit("nav.breadcrumb.open"))
        precondition(frame().hits.contains { $0.value == "nav.breadcrumb.2" })
        jump(48)
        controller.handle(hit("nav.page.next"))
        precondition(text("Page 6 of 20"))
        controller.handle(hit("nav.page.20"))
        precondition(
            text("Page 20 of 20") && !frame().hits.contains { $0.value == "nav.page.next" })
        controller.handle(hit("nav.page.1"))
        precondition(
            text("Page 1 of 20") && !frame().hits.contains { $0.value == "nav.page.previous" })
        controller.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: controller.window!.windowNumber, context: nil, characters: " ",
                charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!)
        precondition(text("Page 1 of 20"))
        precondition(!frame().hits.contains { $0.value == "nav.wizard.back" })
        controller.handle(hit("nav.wizard.next"))
        precondition(frame().hits.contains { $0.value == "nav.wizard.back" })
        controller.handle(hit("nav.wizard.back"))
        precondition(!frame().hits.contains { $0.value == "nav.wizard.back" })
        controller.handle(hit("nav.wizard.next"))
        controller.handle(hit("nav.wizard.next"))
        precondition(
            text("Your project is ready.")
                && !frame().hits.contains { $0.value == "nav.wizard.back" })
        controller.handle(hit("nav.wizard.next"))
        precondition(text("Add the details for your project."))
        print(
            "Navigation native checks passed: breadcrumb ancestry/current location, page changes/limits/keyboard activation, wizard back/finish/restart and static step semantics."
        )
    }
}
