import AppKit
import MetalKit
import OneShotUI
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
    private let graph = FrameTimeGraph()
    private var counterTimer: Timer?
    private let blur: NSVisualEffectView
    private let filteredBackdrop = BackdropBlurView()
    private var windowBlur = WindowServerBlur()
    private var dragProfile: BackdropDragProfile?
    var profileBlurBackend: String {
        if windowBlur.active { return "WindowServer blur" }
        if filteredBackdrop.image != nil { return "captured blur" }
        return blur.isHidden ? "blur off" : "AppKit material"
    }
    private var appearanceOverride: Appearance?
    private let layered: Bool
    private let scalesWindow: Bool
    private var windowScale = 1.0
    private weak var observedWindow: NSWindow?
    private var geometryPassScheduled = false
    private var geometryNeedsRedraw = false
    private static let geometryNotifications = [
        NSWindow.didMoveNotification, NSWindow.didResizeNotification,
        NSWindow.didEndLiveResizeNotification, NSWindow.didChangeScreenNotification,
        NSWindow.didChangeOcclusionStateNotification,
    ]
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
        content.autoresizingMask = []
        addSubview(blur)
        addSubview(filteredBackdrop)
        addSubview(content)
        counter.identifier = NSUserInterfaceItemIdentifier("Sting.FrameCounter")
        counter.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        counter.textColor = .white
        counter.alignment = .left
        counter.maximumNumberOfLines = 0
        counter.cell?.usesSingleLineMode = false
        counter.wantsLayer = true
        counter.layer?.cornerRadius = 4
        counter.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        counter.setAccessibilityLabel("Window UI and blur capture frame rates")
        counter.lineBreakMode = .byTruncatingTail
        addSubview(counter)
        graph.isHidden = true
        graph.identifier = NSUserInterfaceItemIdentifier("Sting.FrameTimeGraph")
        graph.setAccessibilityLabel("Frame intervals over the last five seconds")
        addSubview(graph)

        if appearance == nil {
            NotificationCenter.default.addObserver(
                self, selector: #selector(refresh), name: DesktopAppearance.changed, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refresh),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh), name: BackdropBlur.permissionChanged, object: nil)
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
    package override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            dragProfile?.stop()
            windowBlur.clear()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        if let observedWindow {
            center.removeObserver(self, name: NSWindow.didDeminiaturizeNotification, object: observedWindow)
            for name in Self.geometryNotifications {
                center.removeObserver(self, name: name, object: observedWindow)
            }
        }
        observedWindow = window
        if let window {
            center.addObserver(self, selector: #selector(refresh),
                name: NSWindow.didDeminiaturizeNotification, object: window)
            for name in Self.geometryNotifications {
                center.addObserver(
                    self, selector: #selector(windowGeometryChanged(_:)), name: name, object: window)
            }
        }
        refresh()
    }
    private func startDragProfile() {
        guard BackdropDragProfile.mode == "1" || BackdropDragProfile.forceCapture else { return }
        if dragProfile == nil { dragProfile = BackdropDragProfile() }
        dragProfile?.start(host: self, backdrop: filteredBackdrop)
    }

    @objc private func windowGeometryChanged(_ note: Notification) {
        if note.name == NSWindow.didChangeOcclusionStateNotification {
            if window?.occlusionState.contains(.visible) == true {
                scheduleGeometryPass(redraw: true)
            }
            return
        }
        let moving = note.name == NSWindow.didMoveNotification
        if moving, NSEvent.pressedMouseButtons & 1 != 0 { startDragProfile() }
        BackdropBlur.shared.reposition(filteredBackdrop)
        // resizeSubviews updates layout and invalidates the canvas as AppKit
        // changes the frame. Recheck geometry after tracking ends.
        if (content as? SurfaceCanvas)?.coalescesLiveResizeDraws == true,
            moving || note.name == NSWindow.didResizeNotification
        { return }
        scheduleGeometryPass(redraw: !moving)
    }

    private func scheduleGeometryPass(redraw: Bool) {
        guard window != nil, content.superview === self else { return }
        geometryNeedsRedraw = geometryNeedsRedraw || redraw
        guard !geometryPassScheduled else { return }
        geometryPassScheduled = true
        // Window notifications can arrive before AppKit commits the content
        // geometry. Common modes also service frames during native tracking.
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated { self?.applyWindowGeometry() }
        }
    }

    private func applyWindowGeometry() {
        defer {
            geometryPassScheduled = false
            geometryNeedsRedraw = false
        }
        guard let window, content.superview === self else { return }
        layoutContent()
        layoutSubtreeIfNeeded()
        guard geometryNeedsRedraw, window.isVisible, !window.isMiniaturized else { return }
        redrawPausedSurfaces(in: content)
    }

    private func redrawPausedSurfaces(in view: NSView) {
        guard !view.isHidden, !view.visibleRect.isEmpty else { return }
        if let metal = view as? MTKView, metal.isPaused, metal.enableSetNeedsDisplay {
            if (metal.delegate as? MetalBackend)?.drawableFrameScheduler != nil {
                metal.needsDisplay = true
            } else {
                metal.draw()
            }
        }
        for child in view.subviews { redrawPausedSurfaces(in: child) }
    }
    package static func performWindowDrag(_ window: NSWindow?, with event: NSEvent) {
        if let host = window?.contentView as? GlassHost {
            host.startDragProfile()
            host.filteredBackdrop.beginWindowDragTracking()
        }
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
        scheduleGeometryPass(redraw: true)
    }

    private func layoutContent() {
        blur.frame = bounds
        filteredBackdrop.frame = bounds
        layoutCounter()
        // An embedded surface can outlive its original window and belongs
        // to its new parent for sizing, backing scale, and appearance.
        guard content.superview === self else { return }
        let frameChanged = content.frame != bounds
        if frameChanged { content.frame = bounds }
        let value = appearanceOverride ?? DesktopAppearance.shared.value
        let scale = value.textScale
        let logicalBounds = NSRect(
            x: 0, y: 0, width: bounds.width / scale, height: bounds.height / scale)
        let boundsChanged = content.bounds != logicalBounds
        if boundsChanged {
            // Use one coordinate transform for text, wrapping, native editors,
            // hit testing and accessibility. The window/backdrop stays full size.
            content.bounds = logicalBounds
        }
        var drawableChanged = false
        let coalescesDraws =
            ((content as? MTKView)?.delegate as? MetalBackend)?.drawableFrameScheduler != nil
        if let metal = content as? MTKView, bounds.width > 0, bounds.height > 0 {
            // A smaller logical viewport must not lower the Metal resolution.
            metal.autoResizeDrawable = false
            if !coalescesDraws {
                let previousDrawable = metal.drawableSize
                MetalBackend.updateDrawableSize(for: metal)
                drawableChanged = metal.drawableSize != previousDrawable
            }
        }
        if frameChanged || boundsChanged {
            content.needsLayout = true
            content.needsDisplay = true
        }
        if !coalescesDraws, frameChanged || boundsChanged || drawableChanged {
            scheduleGeometryPass(redraw: true)
        }
    }
    private func layoutCounter() {
        let desiredWidth = max(ceil(counter.intrinsicContentSize.width) + 12, graph.isHidden ? 0 : 310)
        let width = min(desiredWidth, max(0, bounds.width - 16))
        let x = bounds.maxX - 8 - width
        let top = bounds.maxY - 8 - (layered ? SurfaceChrome.headerHeight * windowScale : 0)
        let availableHeight = max(0, top - bounds.minY - 8)
        let labelHeight = min(availableHeight, max(18, ceil(counter.intrinsicContentSize.height) + 4))
        counter.frame = NSRect(x: x, y: top - labelHeight, width: width, height: labelHeight)
        let graphHeight = graph.isHidden ? 0 : min(FrameTimeGraph.height, availableHeight - labelHeight)
        graph.frame = NSRect(x: x, y: counter.frame.minY - graphHeight, width: width, height: graphHeight)
    }

    private func measuredSurfaces(in view: NSView, enabled: Bool, graphEnabled: Bool) -> [MetalBackend] {
        let visible = enabled && !view.isHidden
        var result: [MetalBackend] = []
        if let metal = view as? MTKView, let renderer = metal.delegate as? MetalBackend {
            renderer.measuresFrames = visible
            renderer.setGraphEnabled(visible && graphEnabled)
            if visible { result.append(renderer) }
        }
        for child in view.subviews {
            result += measuredSurfaces(in: child, enabled: visible, graphEnabled: graphEnabled)
        }
        return result
    }

    private func updateCounter() {
        let value = appearanceOverride ?? DesktopAppearance.shared.value
        let mode = value.fpsMode
        // Popovers and auxiliary panels have controls right up to the edge.
        let enabled = !layered && mode != .none
        let compact = mode == .simple
        let graphEnabled = mode == .graph && content.superview === self
        let surfaces = content.superview === self
            ? measuredSurfaces(in: content, enabled: enabled, graphEnabled: graphEnabled) : []
        let showGraph = graphEnabled && !surfaces.isEmpty
        if graph.isHidden == showGraph {
            graph.isHidden = !showGraph
            layoutCounter()
        }
        let recordCrop = showGraph && filteredBackdrop.image != nil
        if recordCrop != (filteredBackdrop.cropHistory != nil) {
            filteredBackdrop.cropHistory = recordCrop ? FrameIntervalHistory() : nil
        }
        guard enabled, !surfaces.isEmpty
        else {
            counter.isHidden = true
            counterTimer?.invalidate()
            counterTimer = nil
            return
        }
        counter.isHidden = false
        if window?.isVisible == true {
            let time = CACurrentMediaTime()
            var lines: [String] = []
            var traces: [FrameTimeGraph.Trace] = []
            for (index, surface) in surfaces.enumerated() {
                let name = index == 0 ? "UI" : (index == 1 ? "Content" : "Content \(index)")
                lines.append(surface.counterLabel(at: time, surface: name, compact: compact))
                if showGraph {
                    traces.append(.init(name: name, peaks: surface.framePeaks(at: time, bins: FrameTimeGraph.bins)))
                }
            }
            if !compact {
                if windowBlur.active { lines.append("Blur · WindowServer") }
                else if let capture = BackdropBlur.shared.captureCounterLabel(for: filteredBackdrop, at: time) {
                    lines.append(capture)
                }
            }
            if showGraph {
                if let history = filteredBackdrop.cropHistory {
                    traces.append(.init(name: "Crop", peaks: history.peaks(at: time, bins: FrameTimeGraph.bins)))
                }
                graph.update(traces)
            }
            let label = lines.joined(separator: "\n")
            if counter.stringValue != label {
                counter.stringValue = label
                layoutCounter()
            }
        }
        let interval = showGraph ? 0.2 : 1.0
        if counterTimer?.timeInterval != interval, window != nil {
            counterTimer?.invalidate()
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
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
        let adjustableRadius = glass && value.blursBackground && !value.usesNativeBlur
            ? value.blurRadius : nil
        let compositorBlur = windowBlur.update(windowNumber: window?.windowNumber, radius: BackdropDragProfile.forceCapture ? nil : adjustableRadius)
        blur.isHidden = !glass || !value.blursBackground || compositorBlur
        // Alpha must stay 1: fading this layer leaks the original sharp backdrop.
        blur.alphaValue = 1
        BackdropBlur.shared.update(
            filteredBackdrop,
            radius: compositorBlur ? nil : adjustableRadius, layered: layered,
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
        guard content.superview === self else { return }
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
