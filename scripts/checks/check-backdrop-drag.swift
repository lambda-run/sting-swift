import StingAppKit
// Interactive regression for the Window Server drag handoff. This deliberately
// uses performDrag, not setFrameOrigin: the latter keeps AppKit's frame current
// and cannot reproduce a stale crop. Drag the top bar manually; each release
// reports measured AppKit, Window Server and backdrop update rates.
import AppKit
import Metal
import QuartzCore

@MainActor final class DragHeader: NSView {
    let probe: DragProbe
    init(frame: NSRect, probe: DragProbe) {
        self.probe = probe
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.75).setFill()
        bounds.fill()
        ("Drag this bar · Sting native drag diagnostic" as NSString).draw(
            at: NSPoint(x: 20, y: 10),
            withAttributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.white])
    }
    override func mouseDown(with event: NSEvent) {
        probe.begin()
        window?.performDrag(with: event)
    }
}
@MainActor final class DragProbe: NSObject {
    var window: NSWindow!
    var backdrop: BackdropBlurView!
    var link: CADisplayLink!
    var active = false
    var started = 0.0
    var released: Double?
    var samples: [[Double]] = []
    func begin() {
        backdrop.beginWindowDragTracking()
        active = true
        started = CACurrentMediaTime()
        released = nil
        samples = []
    }
    @objc func tick() {
        guard active else { return }
        let t = CACurrentMediaTime() - started
        let entries =
            CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber))
            as? [[String: Any]] ?? []
        let rect = entries.first?[kCGWindowBounds as String] as? [String: Any]
        let server = rect.flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
        let layer = backdrop.layer!.sublayers!.first!.frame
        samples.append([
            t, window.frame.minX, window.frame.minY, server.minX, server.minY, layer.minX,
            layer.minY,
        ])
        if NSEvent.pressedMouseButtons & 1 == 0 {
            if released == nil { released = t }
            if t - released! > 0.2 {
                active = false
                let data = try! JSONSerialization.data(withJSONObject: samples)
                try! data.write(to: URL(fileURLWithPath: "/tmp/sting-native-drag.json"))
                report()
                fflush(stdout)
            }
        }
    }
    private func report() {
        var rates: [String: Double] = [:]
        for (name, index) in [("AppKit", 1), ("WindowServer", 3), ("Backdrop", 5)] {
            let changed = samples.indices.dropFirst().filter {
                samples[$0][index] != samples[$0 - 1][index]
                    || samples[$0][index + 1] != samples[$0 - 1][index + 1]
            }.map { samples[$0][0] }
            guard let first = changed.first, let last = changed.last, last > first else { continue }
            let rate = Double(changed.count - 1) / (last - first)
            rates[name] = rate
            print("\(name): \(String(format: "%.1f", rate)) position updates/sec")
        }
        if rates["WindowServer"] == nil {
            print(
                "No native movement recorded. Drag the top bar with the mouse to measure the Window Server handoff."
            )
        }
        print(
            "Trace: /tmp/sting-native-drag.json (time, AppKit x/y, Window Server x/y, backdrop x/y)"
        )
        if let server = rates["WindowServer"], let backdrop = rates["Backdrop"], samples.count > 30
        {
            precondition(
                backdrop >= server * 0.75,
                "Backdrop is following delayed AppKit coordinates instead of the live native drag")
        }
    }
}
@main enum BackdropDragCheck {
    @MainActor static func main() throws {
        guard CommandLine.arguments.contains("--allow-desktop") else {
            FileHandle.standardError.write(
                Data(
                    "Desktop drag checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.\n"
                        .utf8))
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let menu = NSMenu()
        let appItem = NSMenuItem()
        menu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(
            withTitle: "Quit drag check", action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        app.mainMenu = menu
        let probe = DragProbe()
        let screen = NSScreen.main!
        let frame = CGRect(
            x: screen.visibleFrame.midX - 350, y: screen.visibleFrame.midY - 200, width: 700,
            height: 400)
        let window = NSWindow(
            contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.title = "Sting Drag Probe"
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let backdrop = BackdropBlurView(frame: root.bounds)
        root.addSubview(backdrop)
        let header = DragHeader(frame: CGRect(x: 0, y: 360, width: 700, height: 40), probe: probe)
        root.addSubview(header)
        window.contentView = root
        probe.window = window
        probe.backdrop = backdrop
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        let device = MTLCreateSystemDefaultDevice()!
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: 1024, height: 1024, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        let texture = device.makeTexture(descriptor: descriptor)!
        var pixels = [UInt8](repeating: 255, count: 1024 * 1024 * 4)
        for y in 0..<1024 {
            for x in 0..<1024 {
                let i = (y * 1024 + x) * 4
                pixels[i] = UInt8((x / 32 % 2) * 190)
                pixels[i + 1] = UInt8((y / 32 % 2) * 150)
                pixels[i + 2] = 160
            }
        }
        texture.replace(
            region: MTLRegionMake2D(0, 0, 1024, 1024), mipmapLevel: 0, withBytes: pixels,
            bytesPerRow: 1024 * 4)
        backdrop.displayFrame = screen.frame
        backdrop.image = BackdropFrame(texture: texture)
        probe.link = header.displayLink(target: probe, selector: #selector(DragProbe.tick))
        probe.link.add(to: .main, forMode: .common)
        withExtendedLifetime(probe) { app.run() }
    }
}
