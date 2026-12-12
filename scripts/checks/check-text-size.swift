import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingRender

@MainActor private final class ShortcutTarget: NSObject {
    var invoked = ""
    @objc func run(_ sender: NSMenuItem) { invoked = sender.title }
}

@main enum TextSizeCheck {
    @MainActor static func main() throws {
        guard CommandLine.arguments.contains("--allow-desktop") else {
            FileHandle.standardError.write(
                Data(
                    "Desktop checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.\n"
                        .utf8))
            exit(2)
        }
        _ = NSApplication.shared
        let target = ShortcutTarget()
        let menu = NSMenu()
        for (title, key) in [
            ("increase", "="), ("increase", "+"), ("decrease", "-"), ("reset", "0"),
        ] {
            let item = NSMenuItem(
                title: title, action: #selector(ShortcutTarget.run(_:)), keyEquivalent: key)
            item.target = target
            item.keyEquivalentModifierMask = .command
            menu.addItem(item)
        }
        for (title, key, modifiers, keyCode) in [
            ("increase", "=", NSEvent.ModifierFlags.command, UInt16(24)),
            ("increase", "+", [.command, .shift], UInt16(24)),
            ("decrease", "-", .command, UInt16(27)),
            ("reset", "0", .command, UInt16(29)),
        ] {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: 0, windowNumber: 0, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode)!
            target.invoked = ""
            precondition(
                menu.performKeyEquivalent(with: event) && target.invoked == title,
                "Native Command shortcut failed for \(key)")
        }
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        for scale in [0.75, 1.0, 1.5, 2.0] {
            var appearance = Appearance()
            appearance.textScale = scale
            let content = MTKView(
                frame: NSRect(x: 0, y: 0, width: 800, height: 600), device: device)
            let field = NSTextField(frame: NSRect(x: 20, y: 20, width: 100, height: 24))
            field.stringValue = "Native editor"
            content.addSubview(field)
            let host = GlassHost(content, appearance: appearance)
            let window = NSWindow(
                contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            verify(content: content, host: host, field: field, scale: scale)
            window.setContentSize(NSSize(width: 960, height: 720))
            host.layoutSubtreeIfNeeded()
            verify(content: content, host: host, field: field, scale: scale)
            window.close()
            let voice = VoiceOverlayState.accessibilityPermission(.accessibilityRequired)
            let popupContent = MTKView(
                frame: NSRect(x: 0, y: 0, width: voice.size.width, height: voice.size.height),
                device: device)
            let popupHost = GlassHost(popupContent, appearance: appearance, scalesWindow: true)
            let popup = NSWindow(
                contentRect: popupHost.frame, styleMask: [.borderless], backing: .buffered,
                defer: false)
            popup.isReleasedWhenClosed = false
            popup.contentView = popupHost
            popupHost.setLogicalContentSize(
                NSSize(width: voice.size.width, height: voice.size.height))
            popupHost.layoutSubtreeIfNeeded()
            precondition(abs(popupContent.bounds.width - voice.size.width) < 0.01)
            precondition(abs(popupContent.bounds.height - voice.size.height) < 0.01)
            precondition(abs(popup.frame.width - voice.size.width * scale) < 0.01)
            for hit in VoiceOverlayLayout().draw(voice).hits {
                let mapped = popupContent.convert(
                    NSRect(
                        x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height
                    ), to: popupHost)
                precondition(
                    popupHost.bounds.contains(mapped), "Voice popup clipped a scaled button")
            }
            if scale == 1.5 {
                let output = URL(fileURLWithPath: "dist/popup-checks", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: output, withIntermediateDirectories: true)
                var previewAppearance = appearance
                previewAppearance.theme = .light
                let renderer = try MetalBackend(device: device, appearance: previewAppearance)
                for (name, state) in [
                    ("typing-permission", voice),
                    ("microphone-permission", VoiceOverlayState.permission),
                    ("listening", .listening([0.2, 0.4, 0.8, 0.3, 0.6])),
                ] {
                    renderer.frame = VoiceOverlayLayout().draw(state)
                    let image = try renderer.image(
                        size: CGSize(width: state.size.width, height: state.size.height),
                        scale: 2 * scale)
                    try NSBitmapImageRep(cgImage: image).representation(
                        using: .png, properties: [:])!.write(
                            to: output.appendingPathComponent(name + "-150.png"))
                }
            }
            popupHost.setLogicalContentSize(NSSize(width: 400, height: 154))
            precondition(
                popupContent.bounds.height >= 154
                    && popupContent.bounds.height < 154 + 1 / scale + 0.01,
                "Popup state resize must contain its content after pixel rounding")
            popup.close()
        }
        print(
            "Text size passed: native Command +/=/-/0, scaled text/editor coordinates, resize, and full-resolution Metal drawables"
        )
    }

    @MainActor private static func verify(
        content: MTKView, host: GlassHost, field: NSTextField, scale: Double
    ) {
        precondition(abs(content.bounds.width * scale - host.bounds.width) < 0.01)
        precondition(abs(content.bounds.height * scale - host.bounds.height) < 0.01)
        let mapped = field.convert(field.bounds, to: host)
        precondition(
            abs(mapped.width - field.bounds.width * scale) < 0.01,
            "Native input fields must scale with the rendered text")
        let point = NSPoint(x: 60, y: 60)
        let mappedPoint = content.convert(point, to: host)
        let restored = content.convert(mappedPoint, from: host)
        precondition(abs(restored.x - point.x) < 0.01 && abs(restored.y - point.y) < 0.01)
        precondition(!content.autoResizeDrawable)
        let backingScale = host.window?.backingScaleFactor ?? 1
        precondition(
            abs(content.drawableSize.width - host.bounds.width * backingScale) < 0.01,
            "Zoom must keep rendering at the full display resolution")
    }
}
