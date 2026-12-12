import AppKit
import MetalKit
import OneShotUIMetal
import QuartzCore
import StingRender

@MainActor
private final class SurfaceHostWindow: PointerScrollWindow {
    package override var canBecomeKey: Bool { true }
    package override var canBecomeMain: Bool { true }
    package override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "w" {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    package override func cancelOperation(_ sender: Any?) { close() }
    package override func performClose(_ sender: Any?) { close() }
}

@MainActor
private final class SurfaceAppearancePalette {
    package var value: Appearance?
}

extension NSScrollView {
    /// Size a Metal document in clip-view points. Explicit bounds from a previous
    /// host must track the new frame on both axes, or AppKit scales its contents.
    package func fitSurfaceDocument(minimumHeight: CGFloat) {
        guard let documentView else { return }
        let viewport = contentView.bounds.size
        guard viewport.width > 0, viewport.height > 0 else { return }
        let frame = NSRect(x: 0, y: 0, width: viewport.width, height: max(minimumHeight, viewport.height))
        guard documentView.frame != frame || documentView.bounds.size != frame.size else { return }
        documentView.frame = frame
        documentView.setBoundsSize(frame.size)
        if let metal = documentView as? MTKView { MetalBackend.updateDrawableSize(for: metal) }
        documentView.needsDisplay = true
    }
}

@MainActor
package final class SurfaceCanvas: MTKView {
    private let renderer: MetalBackend
    private let appearancePalette: SurfaceAppearancePalette
    package var localAppearance: Appearance? { appearancePalette.value }
    private let accessibilityHits = HitAccessibility()
    private let imagePreviews = ImagePreviewController()
    private let documentPreviews: DocumentPreviewController
    package var preparedDocuments: [String: MarkdownRenderer.Prepared] { documentPreviews.prepared }
    package var documentPreparationCount: Int { documentPreviews.pendingCount }
    private var chartMotion = UIChartMotion()
    package var chartIsAnimating: Bool { chartMotion.isAnimating }
    package var onFrameSubmitted: ((Double, Double) -> Void)? {
        get { renderer.onFrameSubmitted }
        set { renderer.onFrameSubmitted = newValue }
    }
    package var onFramePresented: (@Sendable (Double) -> Void)? {
        get { renderer.onFramePresented }
        set { renderer.onFramePresented = newValue }
    }
    private let mediaActions: ChatContentActions
    private var imageFrameScheduled = false
    package var focusedImage: String?
    package var showsFocusOutlines = true
    package var compose: ((Double, Double) -> DisplayList)?
    package var layoutChildren: ((NSSize) -> Void)?
    package var action: ((HitRegion) -> Void)?
    package var scrollAction: ((Double) -> Void)?
    package var wheelEventAction: ((NSEvent, CGPoint) -> Bool)?
    /// Share one synchronous layout snapshot across wheel routing and fallback.
    package var wheelEventScope: ((() -> Void) -> Void)?
    package var magnifyAction: ((Double, CGPoint) -> Bool)?
    package var horizontalScrollAction: ((Double, CGPoint) -> Bool)?
    package var pixelScrollAction: ((Double) -> Void)?
    package var acceptsScrollAt: ((CGPoint) -> Bool)?
    package var pointerAction: ((CGPoint) -> Bool)?
    package var pointerDragged: ((CGPoint) -> Void)?
    package var pointerEnded: ((CGPoint) -> Void)?
    package var pointerDraggedEvent: ((NSEvent, CGPoint) -> Void)?
    package var pointerEndedEvent: ((NSEvent, CGPoint) -> Void)?
    package let actionMenu = DesktopActionMenu()
    package var contextMenuAction: ((CGPoint) -> Bool)?
    package var mouseAction: ((NSEvent, HitRegion?) -> Bool)?
    package var selectAllAction: (() -> Void)?
    package var keyEquivalentAction: ((NSEvent) -> Bool)?
    package var headerDragHeight = SurfaceChrome.headerHeight
    package var keyAction: ((NSEvent) -> Bool)?
    package var keyUpAction: ((NSEvent) -> Bool)?
    package var cancelAction: (() -> Bool)?
    package var pointerHover: ((CGPoint?) -> Void)?
    package var hoverAction: ((HitRegion?) -> Void)?
    package var willDragWindow: (() -> Void)?
    package var fileDragAction: ((NSPasteboard, CGPoint, Bool) -> NSDragOperation)?
    package var fileDropAction: ((NSPasteboard, CGPoint) -> Bool)?
    package private(set) var hoveredHit: HitRegion?
    package private(set) var pressedHit: HitRegion?
    private var pointerTracking: NSTrackingArea?
    private var drawing = false
    private var redrawPending = false
    /// Let AppKit merge redraw requests during scrolling, animation, and live resize.
    package var coalescesInteractiveDraws = false {
        didSet {
            guard oldValue != coalescesInteractiveDraws else { return }
            layerContentsRedrawPolicy = coalescesInteractiveDraws ? .onSetNeedsDisplay : .duringViewResize
            if coalescesInteractiveDraws {
                renderer.drawableFrameScheduler = MetalDrawableFrameScheduler(view: self) {
                    [weak self] _, drawable in self?.drawReadyFrame(using: drawable)
                }
            } else {
                stopDrawableFrames()
                renderer.drawableFrameScheduler = nil
            }
            if let pointerTracking { removeTrackingArea(pointerTracking) }
            pointerTracking = nil
            updateTrackingAreas()
        }
    }
    package var coalescesLiveResizeDraws: Bool {
        coalescesInteractiveDraws
            && (inLiveResize || (window as? PointerScrollWindow)?.isDraggingCorner == true)
    }
    private var handlingWheelEvent = false
    private var deferredScrollFrame = false
    private var lastWheelEventTime = -Double.infinity
    private var drawableMotion: (() -> Void)?
    private var deferredHoverPoint: CGPoint?
    package override var isFlipped: Bool { true }
    package override var acceptsFirstResponder: Bool { true }
    package override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        fileDragAction?(
            sender.draggingPasteboard, convert(sender.draggingLocation, from: nil), true) ?? []
    }
    package override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        fileDragAction?(
            sender.draggingPasteboard, convert(sender.draggingLocation, from: nil), true) ?? []
    }
    package override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if let sender {
            _ = fileDragAction?(
                sender.draggingPasteboard, convert(sender.draggingLocation, from: nil), false)
        }
    }
    package override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        fileDropAction?(sender.draggingPasteboard, convert(sender.draggingLocation, from: nil))
            ?? false
    }

    // Interactive controls own their drag; only our explicit header handler moves the window.
    package override var mouseDownCanMoveWindow: Bool { false }
    package init(
        width: Double, height: Double, copyText: ((String) -> Void)? = nil,
        openLink: ((URL) -> Void)? = nil, documentLoader: DocumentPreviewController.Loader? = nil
    ) throws {
        documentPreviews = DocumentPreviewController(loader: documentLoader)
        mediaActions = ChatContentActions(copyText: copyText, openLink: openLink)
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw MetalBackend.RenderError.unavailable
        }
        let palette = SurfaceAppearancePalette()
        appearancePalette = palette
        renderer = try MetalBackend(device: device, appearanceProvider: { palette.value })
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height), device: device)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColorMake(0.085, 0.09, 0.105, 1)
        delegate = renderer
        isPaused = true
        enableSetNeedsDisplay = true
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        renderer.beforeDraw = { [weak self] in
            guard let self, let compose = self.compose else { return }
            self.deferredScrollFrame = false
            let frame = UIControls.$showsFocusOutlines.withValue(self.showsFocusOutlines) {
                compose(self.bounds.width, self.bounds.height)
            }
            self.updateFrame(frame)
            if let point = self.deferredHoverPoint {
                self.deferredHoverPoint = nil
                // The scroll handler may have cleared its hover state even when
                // the pointer lands on the same logical hit in the new frame.
                self.updateHover(at: point, refresh: true)
            }
            self.accessibilityHits.update(view: self, hits: self.renderer.frame.hits) {
                [weak self] hit in
                if hit.action == .windowClose {
                    self?.window?.performClose(nil)
                } else {
                    self?.perform(hit)
                }
            }
        }
    }
    package override func layout() {
        super.layout()
        layoutChildren?(bounds.size)
        if !coalescesInteractiveDraws { MetalBackend.updateDrawableSize(for: self) }
    }

    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        actionMenu.close()
        stopDrawableFrames()
        needsLayout = true
        needsDisplay = true
    }

    package override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
        needsDisplay = true
    }

    private func updateFrame(_ frame: DisplayList) {
        let previous = renderer.frame.csvViewports?.flatMap(\.columnDividers)
        renderer.frame = frame
        if previous != frame.csvViewports?.flatMap(\.columnDividers) {
            window?.invalidateCursorRects(for: self)
        }
    }

    package override func resetCursorRects() {
        super.resetCursorRects()
        for table in renderer.frame.csvViewports ?? [] {
            for divider in table.columnDividers {
                let r = divider.rect
                addCursorRect(NSRect(x: r.x, y: r.y, width: r.width, height: r.height), cursor: .resizeLeftRight)
            }
        }
    }
    /// A local palette is opt-in; ordinary production surfaces continue to use
    /// DesktopAppearance and fixed offscreen renderers keep their supplied value.
    package func setAppearance(_ value: Appearance) {
        guard appearancePalette.value != value else { return }
        appearancePalette.value = value
        needsDisplay = true
    }
    // AppKit focus callbacks can invalidate while compose is moving an editor.
    // Finish that responder transition before servicing the next redraw.
    package override func draw() {
        guard !drawing else {
            redrawPending = true
            return
        }
        if coalescesInteractiveDraws {
            if handlingWheelEvent { deferredScrollFrame = true }
            renderer.drawableFrameScheduler?.requestFrame()
            return
        }
        drawing = true
        defer { finishDraw() }
        MetalBackend.updateDrawableSize(for: self)
        super.draw()
    }
    private func finishDraw() {
        drawing = false
        if redrawPending {
            redrawPending = false
            needsDisplay = true
        }
    }
    private func stopDrawableFrames() {
        renderer.drawableFrameScheduler?.reset()
        drawableMotion = nil
    }
    func startDrawableMotion(_ advance: @escaping () -> Void) {
        guard drawableMotion == nil else { return }
        drawableMotion = advance
        renderer.drawableFrameScheduler?.isAnimating = true
        renderer.drawableFrameScheduler?.requestFrame()
    }
    func stopDrawableMotion() {
        drawableMotion = nil
        renderer.drawableFrameScheduler?.isAnimating = false
    }
    private func drawReadyFrame(using drawable: any CAMetalDrawable) {
        guard !drawing else {
            redrawPending = true
            return
        }
        drawing = true
        defer { finishDraw() }
        drawableMotion?()
        renderer.draw(in: self, using: drawable)
    }
    // Input may arrive before AppKit services the queued display. Update both
    // display-list hits and native child frames before routing that input.
    package func flushDeferredScrollFrame() {
        guard deferredScrollFrame, !drawing else { return }
        drawing = true
        defer { finishDraw() }
        renderer.beforeDraw?()
    }
    @discardableResult package func prepareImage(_ pixels: ImagePreviewPixels, key: String) -> Bool
    {
        renderer.prepareImage(pixels, key: key)
        return renderer.hasPreparedImage(key)
    }
    package func prepareImagePreviews(_ list: inout DisplayList, focused: String? = nil) {
        documentPreviews.update(&list, in: self)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        chartMotion.apply(
            to: &list, at: CACurrentMediaTime(), reduceMotion: reduced,
            active: window?.isVisible == true && window?.occlusionState.contains(.visible) == true)
        mediaActions.update(
            &list, in: self, at: CACurrentMediaTime(), reduceMotion: reduced,
            focused: focused ?? focusedImage)
        imagePreviews.update(
            &list, in: self, at: CACurrentMediaTime(), reduceMotion: reduced,
            focused: focused ?? focusedImage, prepare: renderer.prepareImage)
        renderer.retainPreparedImages(in: list)
        let loading = LoadingIndicatorPainter.apply(
            to: &list, at: CACurrentMediaTime(), reduceMotion: reduced)
        if !reduced,
            (chartMotion.isAnimating || imagePreviews.isAnimating || mediaActions.isAnimating
                || loading)
        {
            requestAnimationFrame()
        }
    }
    package func requestAnimationFrame() {
        if window?.isVisible == true, !imageFrameScheduled {
            imageFrameScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
                self?.imageFrameScheduled = false
                self?.needsDisplay = true
            }
        }
    }
    @discardableResult package func perform(_ hit: HitRegion) -> Bool {
        var hit = hit
        if deferredScrollFrame {
            flushDeferredScrollFrame()
            func source(_ value: String) -> String {
                value.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                    .dropFirst().first.map(String.init) ?? value
            }
            guard
                let current = renderer.frame.hits.first(where: { candidate in
                    guard candidate.action == hit.action else { return false }
                    if let id = hit.keyboardID { return candidate.keyboardID == id }
                    if hit.action == .seekAudio {
                        return source(candidate.value) == source(hit.value)
                    }
                    return candidate.value == hit.value
                })
            else { return true }
            let value = hit.value, slider = hit.slider
            hit = current
            hit.value = value
            if let slider { hit.slider = slider }
        }
        if hit.action == .copyText || hit.action == .openLink {
            guard window?.isVisible == true else { return true }
            if let compose { updateFrame(compose(bounds.width, bounds.height)) }
        }
        if [
            .mediaRetry, .playAudio, .audioPlayback, .seekAudio, .playVideo, .openMedia, .copyText,
            .openLink,
        ].contains(hit.action), mediaActions.perform(hit, in: self, frame: renderer.frame) {
            needsDisplay = true
            return true
        }
        if imagePreviews.perform(hit, in: renderer.frame) {
            needsDisplay = true
            return true
        }
        action?(hit)
        return false
    }
    package func reopenImagePreviews() {
        documentPreviews.reopen()
        imagePreviews.reopen()
        mediaActions.reopen()
    }
    package func closeImagePreviews() {
        actionMenu.close()
        stopDrawableFrames()
        documentPreviews.close()
        chartMotion.reset()
        imagePreviews.close()
        mediaActions.close()
        renderer.discardBackdropCache()
    }
    package func discardBackdropCache() { renderer.discardBackdropCache() }
    package required init(coder: NSCoder) { fatalError() }
    package override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard pointerTracking == nil else { return }
        var options: NSTrackingArea.Options = [
            .mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect,
        ]
        if coalescesInteractiveDraws { options.insert(.cursorUpdate) }
        let tracking = NSTrackingArea(
            rect: .zero, options: options, owner: self, userInfo: nil)
        pointerTracking = tracking
        addTrackingArea(tracking)
    }
    package override func cursorUpdate(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if coalescesInteractiveDraws, !coalescesLiveResizeDraws,
            CACurrentMediaTime() - lastWheelEventTime < 1.0 / 30,
            hitTest(superview?.convert(event.locationInWindow, from: nil) ?? point) === self,
            NSCursor.current === NSCursor.arrow,
            renderer.frame.csvViewports?.contains(where: {
                $0.columnDividers.contains { $0.rect.contains(point.x, point.y) }
            }) != true
        {
            // The scrolling canvas still wants the arrow. Forward transitions
            // to text views, table dividers and the AppKit window frame.
            return
        }
        super.cursorUpdate(with: event)
    }
    package override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if deferredScrollFrame {
            // Tracking is passive. Resolve the latest pointer against the next
            // layout without forcing a separate draw between wheel events.
            deferredHoverPoint = point
            return
        }
        updateHover(at: point)
    }
    /// Resolve passive interaction against the already composed frame. Hover
    /// adapters must not force a full catalog composition for every mouse move.
    package func displayedHit(at point: CGPoint) -> HitRegion? {
        renderer.frame.hit(x: point.x, y: point.y)
    }
    private func updateHover(at point: CGPoint, refresh: Bool = false) {
        pointerHover?(point)
        let hit = renderer.frame.hit(x: point.x, y: point.y)
        guard
            hit?.action != hoveredHit?.action || hit?.value != hoveredHit?.value
                || (refresh && hit != nil)
        else { return }
        hoveredHit = hit
        hoverAction?(hit)
        needsDisplay = true
    }
    package override func mouseExited(with event: NSEvent) {
        deferredHoverPoint = nil
        pointerHover?(nil)
        hoveredHit = nil
        hoverAction?(nil)
        needsDisplay = true
    }
    package override func mouseDown(with event: NSEvent) {
        flushDeferredScrollFrame()
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.control), contextMenuAction?(point) == true { return }
        pressedHit = renderer.frame.hit(x: point.x, y: point.y)
        needsDisplay = true
        if imagePreviews.beginPan(at: point, in: renderer.frame, hit: pressedHit) { return }
        if mouseAction?(event, renderer.frame.hit(x: point.x, y: point.y)) == true { return }
        if pointerAction?(point) == true { return }
        if let hit = renderer.frame.hit(x: point.x, y: point.y) {
            if hit.action == .windowClose { window?.performClose(nil) } else { perform(hit) }
        } else if point.y < headerDragHeight {
            willDragWindow?()
            GlassHost.performWindowDrag(window, with: event)
        }
    }
    package override func rightMouseDown(with event: NSEvent) {
        flushDeferredScrollFrame()
        if contextMenuAction?(convert(event.locationInWindow, from: nil)) != true {
            super.rightMouseDown(with: event)
        }
    }
    package override func otherMouseDown(with event: NSEvent) {
        flushDeferredScrollFrame()
        let point = convert(event.locationInWindow, from: nil)
        if event.buttonNumber == 2,
            mouseAction?(event, renderer.frame.hit(x: point.x, y: point.y)) == true
        {
            return
        }
        super.otherMouseDown(with: event)
    }
    package override func mouseDragged(with event: NSEvent) {
        flushDeferredScrollFrame()
        let point = convert(event.locationInWindow, from: nil)
        if imagePreviews.dragPan(to: point) { return }
        if let pointerDraggedEvent {
            pointerDraggedEvent(event, point)
        } else if let pointerDragged {
            pointerDragged(point)
        } else {
            _ = pointerAction?(point)
        }
    }
    package override func mouseUp(with event: NSEvent) {
        flushDeferredScrollFrame()
        pressedHit = nil
        needsDisplay = true
        let point = convert(event.locationInWindow, from: nil)
        if imagePreviews.endPan(at: point, in: renderer.frame, click: { _ = perform($0) }) { return }
        if let pointerEndedEvent { pointerEndedEvent(event, point) } else { pointerEnded?(point) }
    }
    package override func scrollWheel(with event: NSEvent) {
        if coalescesInteractiveDraws { lastWheelEventTime = CACurrentMediaTime() }
        let previous = handlingWheelEvent
        handlingWheelEvent = true
        defer { handlingWheelEvent = previous }
        if let wheelEventScope { wheelEventScope { routeWheel(event) } } else { routeWheel(event) }
    }
    private func routeWheel(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard acceptsScrollAt?(point) != false else { return }
        if imagePreviews.scroll(event, at: point, in: renderer.frame) { return }
        if wheelEventAction?(event, point) == true { return }
        // Gesture owners above still receive terminal events. A phase-only
        // event must not scroll or invalidate the outer canvas afterwards.
        guard event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else { return }
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY),
            horizontalScrollAction?(
                -Double(event.scrollingDeltaX) * (event.hasPreciseScrollingDeltas ? 1 : 20),
                point) == true
        {
            return
        }
        guard event.scrollingDeltaY != 0 else { return }
        let delta = -Double(event.scrollingDeltaY)
        if let pixelScrollAction {
            pixelScrollAction(delta * (event.hasPreciseScrollingDeltas ? 1 : 20))
        } else {
            scrollAction?(delta)
        }
        if !coalescesInteractiveDraws { needsDisplay = true }
    }
    package override func magnify(with event: NSEvent) {
        flushDeferredScrollFrame()
        let point = convert(event.locationInWindow, from: nil)
        if imagePreviews.magnify(by: 1 + Double(event.magnification), at: point, in: renderer.frame) {
            return
        }
        if magnifyAction?(Double(event.magnification), point) == true
        {
            needsDisplay = true
        } else {
            super.magnify(with: event)
        }
    }
    package override func performKeyEquivalent(with event: NSEvent) -> Bool {
        flushDeferredScrollFrame()
        if keyEquivalentAction?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    package override func keyDown(with event: NSEvent) {
        flushDeferredScrollFrame()
        if event.keyCode == 53, mediaActions.dismissVideo() {
            needsDisplay = true
            return
        }
        if keyAction?(event) == true { return }
        if event.keyCode == 53 { window?.performClose(nil) } else { super.keyDown(with: event) }
    }
    package override func keyUp(with event: NSEvent) {
        flushDeferredScrollFrame()
        if keyUpAction?(event) == true { return }
        super.keyUp(with: event)
    }
    package override func selectAll(_ sender: Any?) { selectAllAction?() }
    package override func cancelOperation(_ sender: Any?) {
        if cancelAction?() != true { window?.performClose(sender) }
    }
}

@MainActor
open class SurfaceWindowController: NSWindowController, NSWindowDelegate {
    package let surface: SurfaceCanvas
    private let surfaceTitle: String
    private var presentationTask: Task<Void, Never>?
    private var motionDisplayLink: CADisplayLink?
    private var continuousMotion = false
    private var presentationSpring: ControlSpring?
    private var presentationOrigin: NSPoint?
    private weak var previousDialogWindow: NSWindow?
    open var isDialog: Bool { false }
    package func useDirectCornerResize() {
        (window as? PointerScrollWindow)?.usesDirectCornerResize = true
    }
    package var motion = ControlMotion()
    package var didClose: (() -> Void)?
    public init(
        title: String, width: Double, height: Double, showsHeader: Bool = true,
        copyText: ((String) -> Void)? = nil,
        openLink: ((URL) -> Void)? = nil, documentLoader: (@Sendable (String, Double) async -> MarkdownRenderer.Prepared?)? = nil
    ) throws {
        surface = try SurfaceCanvas(
            width: width, height: height, copyText: copyText, openLink: openLink,
            documentLoader: documentLoader)
        surfaceTitle = title
        let window = SurfaceHostWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.scrollBoundary = surface
        window.title = title
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: width, height: height)
        window.contentView = GlassHost(surface, layered: true, scalesWindow: true)
        super.init(window: window)
        window.delegate = self
        window.beforeNonScrollEvent = { [weak surface = self.surface] in
            surface?.flushDeferredScrollFrame()
        }
        surface.compose = { [weak self] width, height in
            guard let self else { return DisplayList(width: width, height: height) }
            self.motion.beginFrame(
                at: CACurrentMediaTime(),
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            self.continuousMotion = false
            var list = DisplayList(width: width, height: height)
            WorkspaceSurface.window(Rect(0, 0, width, height), into: &list)
            if showsHeader {
                let closeTarget = SurfaceChrome.closeTarget(width: width)
                list.text(
                    self.surfaceTitle, SurfaceChrome.contentInset, 14,
                    max(0, closeTarget.x - SurfaceChrome.contentInset - SurfaceChrome.selectionInset),
                    size: 13)
                list.commands.append(.icon(SurfaceChrome.closeIcon(width: width), .close, .text))
                list.hits.append(HitRegion(closeTarget, .windowClose))
            }
            self.render(&list, width: width, height: height)
            self.surface.prepareImagePreviews(&list)
            self.motion.endFrame()
            if self.motion.isAnimating || self.continuousMotion || self.presentationSpring != nil {
                self.startMotion()
            } else if self.surface.coalescesInteractiveDraws {
                self.surface.stopDrawableMotion()
            }
            return list
        }
        surface.action = { [weak self] hit in self?.handle(hit) }
        surface.scrollAction = { [weak self] delta in self?.scroll(delta) }
        surface.willDragWindow = { [weak self] in self?.finishPresentation(restoreOrigin: false) }
        window.center()
    }
    public required init?(coder: NSCoder) { fatalError() }
    open func render(_ list: inout DisplayList, width: Double, height: Double) {}
    open func handle(_ hit: HitRegion) {}
    open func scroll(_ delta: Double) {}
    open func invalidate() {
        if surface.coalescesLiveResizeDraws {
            surface.needsDisplay = true
        } else {
            surface.draw()
        }
    }
    package func animateContinuously() {
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { continuousMotion = true }
    }
    /// The view's display link follows its screen, including when a window is
    /// dragged between displays. Common mode keeps native pointer tracking live.
    private func startMotion() {
        if surface.coalescesInteractiveDraws {
            surface.startDrawableMotion { [weak self] in self?.advancePresentation() }
            return
        }
        guard motionDisplayLink == nil else { return }
        let link = surface.displayLink(
            target: MotionTarget(self), selector: #selector(MotionTarget.tick(_:)))
        motionDisplayLink = link
        link.add(to: .main, forMode: .common)
    }
    @MainActor
    private final class MotionTarget: NSObject {
        private weak var controller: SurfaceWindowController?
        init(_ controller: SurfaceWindowController) { self.controller = controller }
        @objc func tick(_ link: CADisplayLink) {
            guard let controller else {
                link.invalidate()
                return
            }
            controller.advanceMotion()
        }
    }
    private func advanceMotion() {
        guard window?.isVisible == true else {
            stopMotion()
            return
        }
        advancePresentation()
        surface.draw()
        if !motion.isAnimating && !continuousMotion && presentationSpring == nil { stopMotion() }
    }
    private func advancePresentation() {
        guard let window else { return }
        if var spring = presentationSpring, let origin = presentationOrigin {
            spring.retarget(
                1, at: CACurrentMediaTime(),
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            window.alphaValue = min(1, max(0, spring.value))
            window.setFrameOrigin(
                NSPoint(x: origin.x, y: origin.y - 8 * (1 - spring.value)))
            presentationSpring = spring.isAnimating ? spring : nil
            if !spring.isAnimating { presentationOrigin = nil }
        }
    }
    private func stopMotion() {
        motionDisplayLink?.invalidate()
        motionDisplayLink = nil
        surface.stopDrawableMotion()
    }
    private func finishPresentation(restoreOrigin: Bool) {
        if restoreOrigin, let origin = presentationOrigin { window?.setFrameOrigin(origin) }
        window?.alphaValue = 1
        presentationSpring = nil
        presentationOrigin = nil
    }
    open func windowWillClose(_ notification: Notification) {
        surface.closeImagePreviews()
        let wasKey = NSApp.keyWindow === window
        finishPresentation(restoreOrigin: true)
        stopMotion()
        motion.reset()
        presentationTask?.cancel()
        presentationTask = nil
        BackdropBlur.shared.presentationChanged()
        didClose?()
        if isDialog, wasKey {
            Task { @MainActor [weak previousDialogWindow, weak window] in
                await Task.yield()
                if NSApp.isActive, let parent = previousDialogWindow, parent.isVisible,
                    (NSApp.keyWindow == nil || NSApp.keyWindow === window)
                {
                    parent.makeKeyAndOrderFront(nil)
                }
            }
        }
    }
    open func prepareForPresentation() async {
        await (window?.contentView as? GlassHost)?.prepareForPresentation()
    }
    open override func showWindow(_ sender: Any?) {
        surface.reopenImagePreviews()
        presentationTask?.cancel()
        guard let window else { return }
        if isDialog, let previous = NSApp.keyWindow, previous !== window {
            previousDialogWindow = previous
        }
        let host = window.contentView as? GlassHost
        // Lay out and paint before preparing the first visible frame.
        window.contentView?.layoutSubtreeIfNeeded()
        surface.draw()
        // An ordered, transparent window can acquire and submit its first
        // Metal drawable. A fully hidden window may only capture the backdrop,
        // leaving native material visible until the first display-link tick.
        if !window.isVisible {
            window.alphaValue = 0
            window.orderFront(nil)
            CATransaction.flush()
        }
        let opening = window.alphaValue == 0
        presentationTask = Task { [weak self, weak window] in
            await self?.prepareForPresentation()
            guard !Task.isCancelled, let self, let window else { return }
            if self.isDialog, opening, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let origin = window.frame.origin, now = CACurrentMediaTime()
                self.presentationOrigin = origin
                self.presentationSpring = ControlSpring(0, time: now, style: .gentle)
                self.presentationSpring?.retarget(1, at: now)
                window.animationBehavior = .none
                window.alphaValue = 0
                window.setFrameOrigin(NSPoint(x: origin.x, y: origin.y - 8))
            } else {
                self.finishPresentation(restoreOrigin: true)
            }
            window.makeKeyAndOrderFront(nil)
            host?.didPresent()
            self.invalidate()
            if self.presentationSpring != nil { self.startMotion() }
            self.presentationTask = nil
        }
    }
    open override func close() {
        surface.closeImagePreviews()
        finishPresentation(restoreOrigin: true)
        stopMotion()
        motion.reset()
        presentationTask?.cancel()
        presentationTask = nil
        super.close()
    }
    package func button(
        _ list: inout DisplayList, _ rect: Rect, _ title: String, _ action: HitAction,
        value: String = "", primary: Bool = false, enabled: Bool = true,
        accessibilityLabel: String? = nil, loading: Bool = false, icon: IconName? = nil,
        variant: UIControls.Variant? = nil, focused: Bool = false, shortcut: String? = nil
    ) {
        let pressed = surface.pressedHit?.action == action && surface.pressedHit?.value == value
        let hovered = surface.hoveredHit?.action == action && surface.hoveredHit?.value == value
        let key = "button:\(action.rawValue):\(value)"
        let press = motion.value(
            pressed && enabled && !loading ? 1 : 0, for: key + ":press", style: .press)
        let hover = motion.value(
            hovered && enabled && !loading ? 1 : 0, for: key + ":hover", style: .gentle)
        let animate = loading && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate { continuousMotion = true }
        UIControls.button(
            title, in: rect, variant: variant ?? (primary ? .primary : .secondary),
            state: !enabled
                ? .disabled
                : (pressed ? .pressed : (focused ? .focused : (hovered ? .hovered : .normal))),
            icon: loading ? .spinner : icon, pressProgress: press, hoverProgress: hover,
            iconRotation: animate ? CACurrentMediaTime() * Double.pi * 3 : 0, loading: loading,
            action: action, value: value, accessibilityLabel: accessibilityLabel,
            shortcut: shortcut, into: &list)
    }
    package func textInput(_ field: NSTextField, placeholder: String = "") {
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = .labelColor
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = placeholder
        surface.addSubview(field)
    }
}
