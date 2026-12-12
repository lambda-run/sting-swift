import StingAppKit
import AppKit
import Metal
import StingRender
import OneShotUICatalogSupport

@MainActor enum DisclosureGlassGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            var list = DisplayList(width: 920, height: 780)
            controller.render(&list, width: 920, height: 780)
            return list
        }
        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Disclosure/glass fixture timed out")
        }
        func header(_ id: String) -> HitRegion {
            frame().hits.first { $0.action == .disclosureToggle && $0.value == id }!
        }
        func key(_ code: UInt16) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber)
        }
        controller.handle(frame().hits.first { $0.value == "library.catalog" }!)
        let panel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        let canvas = panel.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }.first!
        let search = canvas.subviews.compactMap { $0 as? NSTextField }.first!
        search.stringValue = "accordion"
        search.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: search))
        panel.keyDown(with: key(36))
        precondition(!panel.isVisible)
        precondition(
            header("shared").accessibility.expanded == true
                && header("keyboard").accessibility.expanded == false)
        controller.surface.draw()
        func disclosure(_ name: String) -> NSAccessibilityElement {
            (controller.surface.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }.first {
                $0.accessibilityRole() == .disclosureTriangle && $0.accessibilityLabel() == name
            }!
        }
        let keyboard = disclosure("Keyboard and motion")
        precondition(!keyboard.isAccessibilityExpanded() && keyboard.accessibilityPerformPress())
        try await wait {
            header("keyboard").accessibility.expanded == true
                && header("shared").accessibility.expanded == false
        }
        try await wait {
            frame().hits.contains {
                $0.action == .feedbackStatus && $0.value == UILibrary.accordionItems[1].content
            }
        }
        precondition(keyboard.isAccessibilityExpanded())
        controller.surface.keyDown(with: key(126))
        controller.surface.keyDown(with: key(36))
        try await wait {
            header("shared").accessibility.expanded == true
                && header("keyboard").accessibility.expanded == false
        }
        controller.handle(frame().hits.first { $0.value == "accordion.multiple" }!)
        controller.handle(header("keyboard"))
        precondition(
            header("shared").accessibility.expanded == true
                && header("keyboard").accessibility.expanded == true)
        controller.handle(header("shared"))
        precondition(
            !frame().hits.contains {
                $0.action == .feedbackStatus && $0.value == UILibrary.accordionItems[0].content
            }, "Closed content must leave accessibility immediately")
        controller.surface.keyDown(with: key(119))
        controller.surface.keyDown(with: key(36))
        precondition(header("keyboard").accessibility.expanded == false)
        controller.surface.keyDown(with: key(115))
        controller.surface.keyDown(with: key(49))
        precondition(header("shared").accessibility.expanded == true)
        try await checkGlass()
        print(
            "Disclosure/glass checks passed: searchable catalog, native disclosure AX, single/multiple collapse, keyboard arrows/Home/End/Space, hidden content, popup material, shared palette and tint alpha"
        )
    }

    private static func checkGlass() async throws {
        let previous = DesktopAppearance.shared.value,
            persisted = DesktopSettings.shared.value.appearance
        defer { DesktopAppearance.shared.update(persist: false) { $0 = previous } }
        DesktopAppearance.shared.update(persist: false) {
            $0.glass = true
            $0.glassNativeBlur = true
            $0.glassBlur = true
            $0.textScale = 1
        }
        let popup = try NoticeWindow(
            title: "Remove example?",
            message:
                "Remove the local example from this test bench? You can undo the change afterward.",
            choices: ["Cancel", "Remove example"], destructiveIndex: 1)
        defer { popup.close() }
        popup.showWindow(nil)
        for _ in 0..<200 where popup.window?.isVisible != true || popup.window?.alphaValue != 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(popup.window?.isVisible == true && popup.window?.alphaValue == 1)
        let output = URL(fileURLWithPath: "dist/accordion-glass/material", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        for theme in [ColorTheme.light, .sting, .paper] {
            for opacity in [0.08, 0.28, 0.72, 0.95] {
                DesktopAppearance.shared.update(persist: false) {
                    $0.theme = theme
                    $0.glass = true
                    $0.glassNativeBlur = true
                    $0.glassBlur = true
                    $0.glassOpacity = opacity
                    $0.textScale = 1
                }
                let size = popup.surface.bounds.size, host = popup.window!.contentView as! GlassHost
                let blur = host.subviews.compactMap { $0 as? NSVisualEffectView }.first!
                precondition(blur.material == .popover && blur.state == .active)
                precondition(
                    blur.isHidden == reduced && !popup.window!.isOpaque
                        && popup.surface.clearColor.alpha == 0)
                precondition(popup.window!.appearance?.name == (theme.isLight ? .aqua : .darkAqua))
                let expected = DesktopAppearance.shared.value.resolve(
                    .panel, reduceTransparency: reduced)
                let renderer = popup.surface.delegate as! MetalBackend
                renderer.frame = popup.surface.compose!(size.width, size.height)
                let image = try renderer.image(size: size, scale: 1)
                let (red, alpha) = sample(image)
                precondition(
                    abs(alpha - expected.a) < 0.012 && abs(red - expected.r * expected.a) < 0.012,
                    "Dialog tint must use the current palette and configured opacity")
                let path = output.appendingPathComponent(
                    "dialog-tint-\(theme.rawValue)-\(Int(opacity*100)).png")
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                    .write(to: path)
            }
        }
        DesktopAppearance.shared.update(persist: false) { $0.glassBlur = false }
        let blur = (popup.window!.contentView as! GlassHost).subviews.compactMap {
            $0 as? NSVisualEffectView
        }.first!
        precondition(blur.isHidden)
        DesktopAppearance.shared.update(persist: false) { $0.glass = false }
        let renderer = popup.surface.delegate as! MetalBackend
        renderer.frame = popup.surface.compose!(
            popup.surface.bounds.width, popup.surface.bounds.height)
        let solid = try renderer.image(size: popup.surface.bounds.size, scale: 1)
        precondition(sample(solid).1 == 1)
        precondition(
            DesktopSettings.shared.value.appearance == persisted,
            "QA must not save appearance changes")
    }
    private static func sample(_ image: CGImage) -> (Double, Double) {
        let data = image.dataProvider!.data! as Data
        return data.withUnsafeBytes { bytes in
            let pixels = bytes.bindMemory(to: UInt8.self), offset = 100 * image.bytesPerRow + 8 * 4
            return (Double(pixels[offset + 2]) / 255, Double(pixels[offset + 3]) / 255)
        }
    }
}
