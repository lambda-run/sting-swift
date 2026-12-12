import StingAppKit
import AppKit
import Metal
import MetalKit
import QuartzCore
import StingProtocol
import StingRender

/// Exercise the real paused Metal surface: a value mutation alone is not
/// enough; its accessibility tree must change in the same interaction.
@MainActor
private final class PresentationCheckWindow: SurfaceWindowController {
    var primed = false
    override func prepareForPresentation() async {
        precondition(
            window?.isVisible == true, "Prime an ordered window so Metal can acquire a drawable")
        precondition(window?.alphaValue == 0, "Material preparation must stay invisible")
        try? await Task.sleep(for: .milliseconds(30))
        precondition(
            window?.alphaValue == 0, "The popup must stay invisible throughout preparation")
        primed = true
    }
}

@main enum GlassControlsCheck {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.contains("--allow-desktop") else {
            FileHandle.standardError.write(
                Data(
                    "Desktop glass checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.\n"
                        .utf8))
            exit(2)
        }
        _ = NSApplication.shared
        let presentation = try PresentationCheckWindow(
            title: "Presentation check", width: 440, height: 440)
        presentation.showWindow(nil)
        for _ in 0..<100 where !presentation.primed { try await Task.sleep(for: .milliseconds(10)) }
        precondition(
            presentation.primed && presentation.window?.alphaValue == 1,
            "Only reveal the popup after its material preparation finishes")
        presentation.close()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-glass-check-" + UUID().uuidString)
        let domain = "run.lambda.sting.glass-check." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let appearance = DesktopAppearance(settings: settings)
        appearance.update {
            $0.glass = true
            $0.setGlassOpacity(0.65)
            $0.setGlassBlurAmount(0.2)
        }
        precondition(GlassRefreshRate.adaptive.captureLimit(displayMaximum: 60) == 60)
        precondition(GlassRefreshRate.adaptive.captureLimit(displayMaximum: 144) == 120)
        let magnetic = GlassSlider(.blur, width: 440)
        precondition(magnetic.snappedValue(at: magnetic.thumbX(for: 0.5) + 7) == 0.5)
        precondition(magnetic.snappedValue(at: magnetic.thumbX(for: 0.5) + 12) > 0.5)
        var native = Appearance()
        GlassControl.blur.set(0.5, in: &native)
        precondition(native.usesNativeBlur && native.blursBackground)
        let nativeRestored = try JSONDecoder().decode(
            Appearance.self, from: JSONEncoder().encode(native))
        precondition(nativeRestored.usesNativeBlur)
        GlassControl.blur.set(0.6, in: &native)
        precondition(!native.usesNativeBlur && native.blurAmount == 0.6)
        let legacy = try JSONDecoder().decode(Appearance.self, from: Data("{}".utf8))
        precondition(legacy.blurRefreshRate == .smooth)
        let controller = try GlassAppearanceWindow(appearance: appearance)
        controller.surface.draw()
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .backdropRefreshRate, "30"))
        precondition(appearance.value.blurRefreshRate == .economical)
        let savedRate = try JSONDecoder().decode(
            Appearance.self, from: JSONEncoder().encode(appearance.value))
        precondition(
            savedRate.blurRefreshRate == .economical, "Blur refresh rate must survive a restart")
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .backdropRefreshRate, "60"))
        precondition(appearance.value.blurRefreshRate == .smooth)
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .backdropRefreshRate, "30"))

        controller.handle(HitRegion(Rect(0, 0, 1, 1), .backdropRefreshRate, "120"))
        precondition(appearance.value.blurRefreshRate == .adaptive)
        let adaptiveSaved = try JSONDecoder().decode(
            Appearance.self, from: JSONEncoder().encode(appearance.value))
        precondition(adaptiveSaved.blurRefreshRate == .adaptive)
        let refreshGeometry = GlassSlider(.refresh, width: controller.surface.bounds.width)
        precondition(
            controller.surface.pointerAction?(CGPoint(x: refreshGeometry.thumbX(for: 2), y: 345))
                == true)
        controller.surface.pointerEnded?(CGPoint(x: refreshGeometry.thumbX(for: 0), y: 345))
        precondition(appearance.value.blurRefreshRate == .economical)

        func opacity() -> Double {
            let elements =
                controller.surface.accessibilityChildren() as? [NSAccessibilityElement] ?? []
            let slider = elements.first { $0.accessibilityLabel() == "Tint opacity" }!
            precondition(
                slider.isAccessibilityEnabled(),
                "An interactive slider must not be exposed as disabled")
            return (slider.accessibilityValue() as! NSNumber).doubleValue / 100
        }
        precondition(abs(opacity() - 0.65) < 0.001)
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .reset))
        precondition(appearance.value.blurRefreshRate == .smooth, "Reset must restore 60 FPS")
        precondition(
            abs(opacity() - Appearance.defaultGlassOpacity) < 0.001,
            "Reset changed the setting but left the rendered slider stale")
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .opacity, "0.43"))
        precondition(abs(opacity() - 0.43) < 0.001, "Slider action did not repaint immediately")
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .opacity, "0.435"))
        precondition(
            abs(opacity() - 0.435) < 0.000001, "Shared drawing must retain continuous Glass values")
        let ax = (controller.surface.accessibilityChildren() as! [NSAccessibilityElement]).first {
            $0.accessibilityLabel() == "Tint opacity"
        }!
        precondition(ax.accessibilityPerformIncrement())
        for _ in 0..<100 where abs(opacity() - 0.445) > 0.000001 {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(abs(opacity() - 0.445) < 0.000001)
        let geometry = GlassSlider(.opacity, width: controller.surface.bounds.width)
        precondition(
            controller.surface.pointerAction?(CGPoint(x: geometry.thumbX(for: 0.445) + 4, y: 115))
                == true)
        precondition(
            abs(opacity() - 0.445) < 0.000001, "Grabbing a Glass thumb must preserve its offset")
        controller.surface.pointerDragged?(CGPoint(x: -100, y: 115))
        precondition(abs(opacity() - GlassMaterial.opacityRange.lowerBound) < 0.000001)
        controller.surface.pointerEnded?(CGPoint(x: 1000, y: 115))
        precondition(abs(opacity() - GlassMaterial.opacityRange.upperBound) < 0.000001)
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .opacity, "0.43"))
        await settings.flush()
        precondition(
            settings.error == nil && abs(settings.value.appearance.surfaceOpacity - 0.43) < 0.001)

        // Reuse the same controller, as the application does when reopening Glass.
        for _ in 0..<3 {
            controller.showWindow(nil)
            for _ in 0..<100 where controller.window?.isVisible != true {
                try await Task.sleep(for: .milliseconds(10))
            }
            precondition(controller.window?.isVisible == true, "Glass did not reopen")
            let point = CGPoint(x: geometry.thumbX(for: 0.6), y: 115)
            let inWindow = controller.surface.convert(point, to: nil)
            precondition(
                controller.window?.contentView?.hitTest(inWindow) === controller.surface,
                "The reopened Glass canvas must receive pointer events")
            let event = NSEvent.mouseEvent(
                with: .leftMouseDown, location: inWindow,
                modifierFlags: [], timestamp: 0, windowNumber: controller.window!.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            controller.surface.mouseDown(with: event)
            precondition(abs(opacity() - 0.6) < 0.001, "Reopened Glass slider ignored mouse input")
            controller.surface.pointerEnded?(point)
            controller.close()
            controller.handle(HitRegion(Rect(0, 0, 1, 1), .opacity, "0.43"))
        }

        controller.surface.needsDisplay = false
        NotificationCenter.default.post(
            name: NSWindow.didMoveNotification, object: controller.window)
        precondition(
            !controller.surface.needsDisplay,
            "Moving a glass window must not invalidate its Metal content")

        // A new crop must not wait for the next screen-capture frame.
        let backdrop = BackdropBlurView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 150, width: 200, height: 100),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = backdrop
        backdrop.displayFrame = CGRect(x: -300, y: -200, width: 1600, height: 900)
        backdrop.updatePlacement()
        let imageLayer = backdrop.layer!.sublayers!.first!
        let before = imageLayer.frame
        window.setFrameOrigin(NSPoint(x: 180, y: 210))
        backdrop.updatePlacement()
        let after = imageLayer.frame
        precondition(
            after.origin.x == before.origin.x - 80 && after.origin.y == before.origin.y - 60,
            "The retained backdrop must track window movement in both directions")
        precondition(
            after.size == before.size, "Moving a window must preserve the display texture size")
        // The real drag path uses event-tracking mode. A retained GPU frame
        // must follow the window even without a capture or move notification.
        window.orderFront(nil)
        backdrop.displayFrame = window.screen!.frame
        pumpTrackingLoop()
        // Let AppKit commit ordering in the normal loop before measuring a
        // native drag in event-tracking mode.
        for _ in 0..<100 where BackdropWindowGeometry.liveFrame(for: window) == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard let liveFrame = BackdropWindowGeometry.liveFrame(for: window) else {
            fatalError("Visible fixture window must have Window Server metadata")
        }
        print("Window Server frame: \(liveFrame); AppKit frame: \(window.frame)")
        fflush(stdout)
        precondition(
            abs(liveFrame.minX - window.frame.minX) < 1
                && abs(liveFrame.minY - window.frame.minY) < 1,
            "Window Server coordinates must convert to AppKit's bottom-left origin")
        let device = MTLCreateSystemDefaultDevice()!
        // Verify counters belong to a top-level Metal view and remain an
        // overlay, without accumulating draw commands in retained frames.
        let counterRenderer = try MetalBackend(device: device)
        counterRenderer.frame = DisplayList(width: 320, height: 120)
        let counterView = MTKView(
            frame: NSRect(x: 0, y: 0, width: 320, height: 120), device: device)
        counterView.delegate = counterRenderer
        counterView.colorPixelFormat = .bgra8Unorm
        counterView.isPaused = true
        let counterWindow = NSWindow(
            contentRect: counterView.frame, styleMask: [.borderless], backing: .buffered,
            defer: false)
        counterWindow.isReleasedWhenClosed = false
        var hudAppearance = Appearance()
        hudAppearance.showsWindowFPS = true
        counterWindow.contentView = GlassHost(counterView, appearance: hudAppearance)
        counterWindow.orderFront(nil)
        try await Task.sleep(for: .milliseconds(50))
        var counterDraws = 0
        counterRenderer.onFrameSubmitted = { _, _ in counterDraws += 1 }
        counterView.draw()
        counterView.draw()
        precondition(
            counterDraws >= 2 && counterRenderer.frame.commands.isEmpty,
            "FPS overlays must not accumulate")
        counterDraws = 0
        try await Task.sleep(for: .milliseconds(1200))
        precondition(counterDraws == 0, "Updating the FPS HUD must not redraw the content")
        let label = counterWindow.contentView!.subviews.compactMap { $0 as? NSTextField }.first {
            $0.identifier?.rawValue == "Sting.FrameCounter"
        }
        precondition(
            label?.isHidden == false && label?.stringValue.hasPrefix("UI · ") == true,
            "Each window needs its own lightweight FPS label")
        counterRenderer.onFrameSubmitted = nil
        counterWindow.close()

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 8, height: 8, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        let texture = device.makeTexture(descriptor: descriptor)!
        let pixels = [UInt8](repeating: 255, count: 8 * 8 * 4)
        texture.replace(
            region: MTLRegionMake2D(0, 0, 8, 8), mipmapLevel: 0,
            withBytes: pixels, bytesPerRow: 8 * 4)
        let retainedFrame = BackdropFrame(texture: texture)
        window.alphaValue = 0
        backdrop.image = retainedFrame
        precondition(imageLayer is CAMetalLayer, "Backdrop must present GPU textures directly")
        for _ in 0..<100 where !backdrop.hasPresentedImage {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            backdrop.hasPresentedImage,
            "Readiness requires GPU presentation even while the window is transparent")
        window.alphaValue = 1

        for delta in [NSPoint(x: 35, y: 20), NSPoint(x: -60, y: -45), NSPoint(x: 90, y: 15)] {
            let previous = imageLayer.frame
            let origin = window.frame.origin
            window.setFrameOrigin(NSPoint(x: origin.x + delta.x, y: origin.y + delta.y))
            pumpTrackingLoop()
            let current = imageLayer.frame
            precondition(
                abs(current.minX - (previous.minX - delta.x)) < 0.01
                    && abs(current.minY - (previous.minY - delta.y)) < 0.01,
                "Display-link crop must update in event-tracking mode without a new capture")
            precondition(
                backdrop.image === retainedFrame, "Dragging must reuse the completed GPU frame")
        }
        backdrop.image = nil
        window.close()
        controller.close()
        print(
            "Glass controls passed: invisible material priming and GPU readiness, independent FPS HUD without content redraw, magnetic sliders, Native blur, 30/60/120 Adaptive selection and persistence, Reset, immediate slider feedback, enabled accessibility, persistence, and display-linked GPU backdrop movement during event tracking without content redraw"
        )
    }
    @MainActor private static func pumpTrackingLoop() {
        let deadline = Date().addingTimeInterval(0.15)
        while Date() < deadline { RunLoop.main.run(mode: .eventTracking, before: deadline) }
    }
}
