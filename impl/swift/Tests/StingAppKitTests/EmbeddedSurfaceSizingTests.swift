import AppKit
import MetalKit
import StingAppKit
import StingRender
import Testing

struct EmbeddedSurfaceSizingTests {
    @Test func settingsOpensCenteredAtHalfAreaAndFitsConstrainedDisplays() {
        let large = CGRect(x: -1920, y: 120, width: 1920, height: 1040)
        let normal = SettingsWindowPlacement(visibleFrame: large, textScale: 1)
        #expect(normal.frame.midX == large.midX && normal.frame.midY == large.midY)
        #expect(abs(normal.frame.width * normal.frame.height / (large.width * large.height) - 0.5) < 0.002)

        let small = CGRect(x: 0, y: -780, width: 1024, height: 700)
        let scaled = SettingsWindowPlacement(visibleFrame: small, textScale: 1.5)
        #expect(small.insetBy(dx: 16, dy: 16).contains(scaled.frame))
        #expect(scaled.frame.midX == small.midX && scaled.frame.midY == small.midY)
        #expect(scaled.frame.size == scaled.minimumSize)
    }
    @Test @MainActor func fpsOverlayStaysAtTopRightWhenWindowResizes() throws {
        for layered in [false, true] {
            let host = GlassHost(NSView(), appearance: Appearance(), layered: layered)
            let label = try #require(host.subviews.first { $0.identifier?.rawValue == "Sting.FrameCounter" })
            let graph = try #require(host.subviews.first { $0.identifier?.rawValue == "Sting.FrameTimeGraph" })
            graph.isHidden = false
            for size in [NSSize(width: 650, height: 410), NSSize(width: 200, height: 120)] {
                host.setFrameSize(size)
                host.layout()
                #expect(label.frame.maxX == size.width - 8)
                #expect(label.frame.maxY == size.height - 8 - (layered ? SurfaceChrome.headerHeight : 0))
                #expect(graph.frame.maxX == label.frame.maxX)
                #expect(graph.frame.maxY == label.frame.minY)
                #expect(graph.frame.minY >= 8)
            }
        }
    }
    @Test @MainActor func keyWindowChangeDoesNotInvalidateEveryMetalCanvas() {
        let surface = MTKView(frame: NSRect(x: 0, y: 0, width: 80, height: 60), device: nil)
        var appearance = Appearance()
        appearance.glass = false
        let host = GlassHost(surface, appearance: appearance)
        surface.needsDisplay = false
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: nil)
        #expect(!surface.needsDisplay)
        #expect(surface.superview === host)
    }
    @Test @MainActor func oldHostCannotResizeAReparentedSurface() {
        let surface = NSView(frame: NSRect(x: 0, y: 0, width: 740, height: 780))
        var appearance = Appearance()
        appearance.glass = false
        let oldHost = GlassHost(surface, appearance: appearance)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        surface.removeFromSuperview()
        surface.autoresizingMask = []
        scroll.documentView = surface
        let frame = NSRect(x: 0, y: 0, width: 640, height: 960)
        surface.frame = frame
        surface.setBoundsSize(frame.size)

        appearance.adjustTextScale(by: 0.25)
        oldHost.setAppearance(appearance)
        oldHost.layout()

        #expect(surface.frame == frame)
        #expect(surface.bounds.size == frame.size)
        #expect(surface.superview === scroll.contentView)
    }
    @Test @MainActor func resizeRefitsAFormerlyScaledDocumentWithoutWindowFocus() {
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 740, height: 780))
        document.setBoundsSize(NSSize(width: 592, height: 624))
        let scroll = NSScrollView()
        scroll.documentView = document
        for size in [NSSize(width: 640, height: 480), NSSize(width: 920, height: 600),
                     NSSize(width: 710, height: 1000)] {
            scroll.frame.size = size
            scroll.layoutSubtreeIfNeeded()
            scroll.fitSurfaceDocument(minimumHeight: 850)
            let viewport = scroll.contentView.bounds.size
            #expect(document.frame.width == viewport.width)
            #expect(document.frame.height == max(850, viewport.height))
            #expect(document.bounds.size == document.frame.size)
            let glyph = NSRect(x: 24, y: 10, width: 12, height: 16)
            #expect(document.convert(glyph, to: scroll.contentView).size == glyph.size)
        }
    }

}
