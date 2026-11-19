import AppKit
import MetalKit
import StingRender

/// Main-actor platform adapter. The persisted value and palette are platform-neutral.
@MainActor
package final class DesktopAppearance {
    package static let workspaceClearColor = MTLClearColorMake(0.085, 0.09, 0.105, 1)
    package static let shared = DesktopAppearance()
    package static let changed = Notification.Name("Sting.AppearanceChanged")
    package private(set) var value: Appearance
    private let settings: DesktopSettings
    private var previewing = false
    package init(settings: DesktopSettings = .shared) {
        self.settings = settings
        value = settings.value.appearance
        settings.observe(self) { [weak self] in
            guard let self, !self.previewing else { return }
            let next = self.settings.value.appearance
            guard next != self.value else { return }
            self.value = next
            NotificationCenter.default.post(name: Self.changed, object: nil)
        }
    }
    package func update(persist: Bool = true, _ body: (inout Appearance) -> Void) {
        let previous = value
        body(&value)
        guard value != previous else {
            if persist && previewing { save() }
            return
        }
        previewing = !persist
        if persist { save() }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
    package func save() {
        previewing = false
        let next = value
        settings.update { $0.appearance = next }
    }
}

@MainActor
private final class FrameCounterLabel: NSTextField {
    package override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
package final class GlassHost: NSView {
    package let content: NSView
    private let counter = FrameCounterLabel(labelWithString: "")
    private var counterTimer: Timer?
    private let blur: NSVisualEffectView
    private let filteredBackdrop = BackdropBlurView()
    private var appearanceOverride: Appearance?
    private let layered: Bool
    private let scalesWindow: Bool
    private var windowScale = 1.0
    private weak var observedWindow: NSWindow?
    package init(
        _ content: NSView, appearance: Appearance? = nil, layered: Bool = false,
        scalesWindow: Bool = false
    ) {
        self.content = content
        appearanceOverride = appearance
        self.layered = layered
        self.scalesWindow = scalesWindow
        // Full-window material must not switch to an opaque inactive style when
        // an auxiliary palette takes key focus. NSGlassEffectView has no public
        // activity override; use the explicitly active native frosted backdrop.
        blur = NSVisualEffectView()
        // Auxiliary windows need the system popup material. Sidebar frosting
        // makes dialogs look like solid navigation panels over a glass owner.
        blur.material = layered ? .popover : .sidebar
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.isEmphasized = false
        super.init(frame: content.frame)
        blur.autoresizingMask = [.width, .height]
        content.autoresizingMask = [.width, .height]
        addSubview(blur)
        addSubview(filteredBackdrop)
        addSubview(content)
        counter.identifier = NSUserInterfaceItemIdentifier("Sting.FrameCounter")
        counter.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        counter.textColor = .white
        counter.alignment = .center
        counter.wantsLayer = true
        counter.layer?.cornerRadius = 4
        counter.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        counter.setAccessibilityLabel("Window UI and blur capture frame rates")
        counter.lineBreakMode = .byTruncatingTail
        addSubview(counter)

        if appearance == nil {
            NotificationCenter.default.addObserver(
                self, selector: #selector(refresh), name: DesktopAppearance.changed, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refresh),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh), name: BackdropBlur.permissionChanged, object: nil)
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didDeminiaturizeNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(refresh), name: name, object: nil)
        }
        refresh()
    }
    package required init?(coder: NSCoder) { fatalError() }
    /// Per-window playground appearance, without touching persisted preferences.
    package func setAppearance(_ value: Appearance) {
        guard appearanceOverride != value else { return }
        appearanceOverride = value
        NotificationCenter.default.removeObserver(
            self, name: DesktopAppearance.changed, object: nil)
        refresh()
    }
    package func prepareForPresentation() async {
        refresh()
        await BackdropBlur.shared.prepareForPresentation(filteredBackdrop)
    }
    package func didPresent() {
        refresh()
        BackdropBlur.shared.presentationChanged()
    }
    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        if let observedWindow {
            for name in [
                NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                NSWindow.didChangeScreenNotification,
            ] {
                center.removeObserver(self, name: name, object: observedWindow)
            }
        }
        observedWindow = window
        if let window {
            for name in [
                NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                NSWindow.didChangeScreenNotification,
            ] {
                center.addObserver(
                    self, selector: #selector(repositionBackdrop), name: name, object: window)
            }
        }
        refresh()
    }
    @objc private func repositionBackdrop() {
        BackdropBlur.shared.reposition(filteredBackdrop)
    }
    package static func performWindowDrag(_ window: NSWindow?, with event: NSEvent) {
        (window?.contentView as? GlassHost)?.filteredBackdrop.beginWindowDragTracking()
        window?.performDrag(with: event)
    }
    /// Content layouts are in logical points; the popup frame is in screen points.
    /// Keep that conversion here so every control uses the same scale exactly once.
    package func setLogicalContentSize(_ size: NSSize) {
        let scale = (appearanceOverride ?? DesktopAppearance.shared.value).textScale
        windowScale = scale
        setWindowContentSize(
            NSSize(width: ceil(size.width * scale), height: ceil(size.height * scale)))
        layoutContent()
    }
    private func setWindowContentSize(_ size: NSSize) {
        guard let window else { return }
        let previous = window.frame
        var fitted = size
        if let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            let available = window.contentRect(forFrameRect: screen.insetBy(dx: 16, dy: 16)).size
            fitted.width = min(fitted.width, available.width)
            fitted.height = min(fitted.height, available.height)
            window.minSize = NSSize(width: min(window.minSize.width, available.width),
                height: min(window.minSize.height, available.height))
        }
        window.setContentSize(fitted)
        var origin = NSPoint(x: previous.midX - window.frame.width / 2, y: previous.minY)
        if let screen = window.screen?.visibleFrame {
            origin.x = max(screen.minX, min(origin.x, screen.maxX - window.frame.width))
            origin.y = max(screen.minY, min(origin.y, screen.maxY - window.frame.height))
        }
        window.setFrameOrigin(origin)
    }
    package override func layout() {
        super.layout()
        layoutContent()
    }
    package override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutContent()
    }
    package override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layoutContent()
    }

    private func layoutContent() {
        blur.frame = bounds
        filteredBackdrop.frame = bounds
        content.frame = bounds
        layoutCounter()
        let value = appearanceOverride ?? DesktopAppearance.shared.value
        let scale = value.textScale
        let logicalBounds = NSRect(
            x: 0, y: 0, width: bounds.width / scale, height: bounds.height / scale)
        if content.bounds != logicalBounds {
            // Use one coordinate transform for text, wrapping, native editors,
            // hit testing and accessibility. The window/backdrop stays full size.
            content.bounds = logicalBounds
            content.needsLayout = true
            content.needsDisplay = true
        }
        if let metal = content as? MTKView, bounds.width > 0, bounds.height > 0 {
            // A smaller logical viewport must not lower the Metal resolution.
            metal.autoResizeDrawable = false
            let backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
            let pixels = NSSize(
                width: bounds.width * backingScale, height: bounds.height * backingScale)
            if metal.drawableSize != pixels { metal.drawableSize = pixels }
        }
    }
    private func layoutCounter() {
        let width = min(ceil(counter.intrinsicContentSize.width) + 12, max(0, bounds.width - 16))
        counter.frame = NSRect(x: 8, y: 8, width: width, height: 18)
    }

    private func updateCounter() {
        let enabled = (appearanceOverride ?? DesktopAppearance.shared.value).displaysFPS
        guard enabled, content.superview === self, let metal = content as? MTKView,
            let renderer = metal.delegate as? MetalBackend
        else {
            counter.isHidden = true
            counterTimer?.invalidate()
            counterTimer = nil
            return
        }
        counter.isHidden = false
        if window?.isVisible == true {
            let time = ProcessInfo.processInfo.systemUptime
            let ui = renderer.counterLabel(at: time)
            let capture = BackdropBlur.shared.captureCounterLabel(for: filteredBackdrop, at: time)
            let label = capture.map { "\(ui)   \($0)" } ?? ui
            if counter.stringValue != label {
                counter.stringValue = label
                layoutCounter()
            }
        }
        if counterTimer == nil, window != nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
                guard let self else {
                    timer.invalidate()
                    return
                }
                MainActor.assumeIsolated { self.updateCounter() }
            }
            counterTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }
    @objc private func refresh() {
        let value = appearanceOverride ?? DesktopAppearance.shared.value
        updateCounter()
        if scalesWindow, let window, value.textScale != windowScale {
            let ratio = value.textScale / windowScale
            windowScale = value.textScale
            if window.styleMask.contains(.resizable) {
                window.minSize = NSSize(
                    width: window.minSize.width * ratio, height: window.minSize.height * ratio)
            }
            setWindowContentSize(NSSize(width: bounds.width * ratio, height: bounds.height * ratio))
        }
        layoutContent()
        let glass = value.usesGlass(
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        blur.isHidden = !glass || !value.blursBackground
        // Alpha must stay 1: fading this layer leaks the original sharp backdrop.
        blur.alphaValue = 1
        BackdropBlur.shared.update(
            filteredBackdrop,
            radius: glass && value.blursBackground && !value.usesNativeBlur
                ? value.blurRadius : nil, layered: layered,
            refreshRate: value.blurRefreshRate)
        let light = value.theme.isLight
        let appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        self.appearance = appearance
        blur.appearance = appearance
        blur.state = .active
        blur.isEmphasized = false
        if let window {
            window.appearance = appearance
            window.isOpaque = !glass && window.styleMask.contains(.titled)
            window.backgroundColor = .clear
        }
        wantsLayer = true
        layer?.cornerRadius = value.rounded ? (light ? 20 : 14) : 0
        layer?.masksToBounds = true
        layer?.borderWidth = glass ? 1 : 0
        layer?.borderColor = NSColor.white.withAlphaComponent(light ? 0.55 : 0.15).cgColor
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        content.wantsLayer = true
        content.layer?.isOpaque = false
        content.layer?.backgroundColor = NSColor.clear.cgColor
        if let metal = content as? MTKView {
            metal.clearColor = MTLClearColorMake(0, 0, 0, 0)
            metal.layer?.cornerRadius = value.rounded ? (light ? 20 : 14) : 0
            // These views are paused. Submit the updated tint now, including
            // during slider tracking, instead of waiting for deferred display.
            if window?.isVisible == true { metal.draw() } else { metal.needsDisplay = true }
        }
    }
}
