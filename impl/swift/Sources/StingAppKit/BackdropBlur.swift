import AppKit
import Metal
import os
import OneShotUI
import QuartzCore
@preconcurrency import ScreenCaptureKit
import StingRender

private enum BackdropConfiguration {
    package static let queueDepth = 3
    package static let queueLabel = "run.lambda.sting.backdrop"
    package static let screenNumber = NSDeviceDescriptionKey("NSScreenNumber")
    package static let presentationWait = Duration.milliseconds(450)
    package static let readinessInterval = Duration.milliseconds(15)
}

/// The capture callback only retains an immutable frame. One pending frame is
/// allowed; filtering never queues a growing history behind a busy renderer.
private struct BackdropSample: @unchecked Sendable {
    package let pixels: CVPixelBuffer
    let sourceDisplayTime: Double?
}
private final class BackdropOutput: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    package let continuation: AsyncStream<BackdropSample>.Continuation
    package let failed: @Sendable (String) -> Void
    private let counter: BackdropCaptureCounter
    package init(
        _ continuation: AsyncStream<BackdropSample>.Continuation,
        counter: BackdropCaptureCounter,
        failed: @escaping @Sendable (String) -> Void
    ) {
        self.continuation = continuation
        self.counter = counter
        self.failed = failed
    }
    package func stream(_ stream: SCStream, didStopWithError error: any Error) {
        continuation.finish()
        failed(error.localizedDescription)
    }
    package func stream(
        _ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, sample.isValid, let pixels = sample.imageBuffer,
            let attachments = CMSampleBufferGetSampleAttachmentsArray(
                sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
            let info = attachments.first, let rawStatus = info[.status] as? Int,
            let status = SCFrameStatus(rawValue: rawStatus),
            status == .complete || status == .started
        else { return }
        // Measure source frames before the newest-frame buffer or GPU
        // filter can discard them. Idle messages carry no new source pixels.
        let sourceTime = (info[.displayTime] as? NSNumber).flatMap { ticks -> Double? in
            guard ticks.uint64Value > 0 else { return nil }
            return CMClockMakeHostTimeFromSystemUnits(ticks.uint64Value).seconds
        }
        counter.record(at: CACurrentMediaTime())
        continuation.yield(BackdropSample(pixels: pixels, sourceDisplayTime: sourceTime))
    }
}

/// One bounded capture/filter actor per distinct backdrop layer. A window may
/// capture lower windows only, never itself or anything above it. This makes
/// popup composition additive without creating recursive capture feedback.
private actor BackdropSession {
    private var filter: BackdropFilter?
    private var stream: SCStream?
    private var output: BackdropOutput?
    private var consumer: Task<Void, Never>?
    private var radius = 0.0
    private var displaySize = CGSize(width: 1, height: 1)
    private var generation = 0
    private let counter: BackdropCaptureCounter
    private let failed: @Sendable (String) -> Void
    private let deliver: @Sendable (BackdropFrame) async -> Void

    package init(
        counter: BackdropCaptureCounter,
        failed: @escaping @Sendable (String) -> Void,
        deliver: @escaping @Sendable (BackdropFrame) async -> Void
    ) {
        self.counter = counter
        self.failed = failed
        self.deliver = deliver
    }

    package func start(
        displayID: CGDirectDisplayID, size: CGSize, radius: Double, captureRate: BackdropCaptureRate,
        includingWindows: Set<CGWindowID>
    ) async {
        guard !Task.isCancelled else { return }
        generation += 1
        let ticket = generation
        self.radius = radius
        displaySize = size
        do {
            filter = try BackdropFilter()
            let content = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: true)
            guard ticket == generation, !Task.isCancelled,
                let display = content.displays.first(where: { $0.displayID == displayID })
            else { return }
            let ownApps = content.applications.filter {
                $0.processID == ProcessInfo.processInfo.processIdentifier
            }
            let exceptions = content.windows.filter { includingWindows.contains($0.windowID) }
            let filter = SCContentFilter(
                display: display, excludingApplications: ownApps, exceptingWindows: exceptions)
            let config = SCStreamConfiguration()
            let captureSize = BackdropResolution.captureSize(display: size, radius: radius)
            config.width = Int(captureSize.width)
            config.height = Int(captureSize.height)
            config.minimumFrameInterval = captureRate.minimumFrameInterval
            config.queueDepth = BackdropConfiguration.queueDepth
            config.showsCursor = false
            config.capturesAudio = false
            config.pixelFormat = kCVPixelFormatType_32BGRA
            let frames = AsyncStream<BackdropSample>.makeStream(
                bufferingPolicy: .bufferingNewest(1))
            let output = BackdropOutput(frames.continuation, counter: counter, failed: failed)
            let stream = SCStream(filter: filter, configuration: config, delegate: output)
            try stream.addStreamOutput(
                output, type: .screen,
                sampleHandlerQueue: DispatchQueue(label: BackdropConfiguration.queueLabel))
            self.output = output
            self.stream = stream
            consumer = Task { [weak self] in
                for await frame in frames.stream {
                    guard !Task.isCancelled else { break }
                    await self?.render(frame)
                }
            }
            try await stream.startCapture()
            if ticket != generation { try? await stream.stopCapture() }
        } catch {
            // Full-strength native frosting stays visible if capture is denied or lost.
            failed(error.localizedDescription)
            await stop()
        }
    }

    private func render(_ sample: BackdropSample) async {
        let ticket = generation
        let requestedRadius = BackdropResolution.pixelRadius(
            radius, display: displaySize,
            pixels: CGSize(
                width: CVPixelBufferGetWidth(sample.pixels),
                height: CVPixelBufferGetHeight(sample.pixels)))
        guard let filter else { return }
        let image: BackdropFrame
        do {
            image = try await filter.render(
                sample.pixels, radius: requestedRadius, sourceDisplayTime: sample.sourceDisplayTime,
                gpuCompleted: counter.recordFilter(at:gpuDuration:))
        } catch {
            guard ticket == generation else { return }
            failed("Backdrop GPU rendering failed: \(error)")
            await stop()
            return
        }
        guard ticket == generation, !Task.isCancelled else { return }
        await deliver(image)
    }

    package func stop() async {
        generation += 1
        consumer?.cancel()
        consumer = nil
        output?.continuation.finish()
        output = nil
        filter = nil
        let old = stream
        stream = nil
        try? await old?.stopCapture()
    }
}

@MainActor
package final class BackdropBlurView: NSView {
    private let imageLayer = CAMetalLayer()
    private var movementLink: CADisplayLink?
    private let latestImage = OSAllocatedUnfairLock<BackdropFrame?>(initialState: nil)
    private var presentationSamples = OSAllocatedUnfairLock(initialState: FrameSampleWindow())

    fileprivate func presentationLabel(at time: Double) -> String {
        let sample = presentationSamples.withLock { $0.snapshot(at: time) }
        let delay = sample.milliseconds.map { String(format: " · %.1f ms lag", $0) } ?? ""
        let placements = cropChanges.snapshot(at: time).fps
        return "Blur · \(sample.fps) FPS\(delay)   Crop · \(placements)/s"
    }

    var cropHistory: FrameIntervalHistory?
    fileprivate var imageDisplay: CGDirectDisplayID?
    private var cropChanges = FrameSampleWindow()
    private var needsPresentation = false
    private var presentationInFlight = false
    private var presentationGeneration = 0
    package private(set) var hasPresentedImage = false
    var profileCropOrigin: CGPoint? { image == nil ? nil : imageLayer.frame.origin }
    private var tracksLiveWindowPosition = false
    private weak var observedWindow: NSWindow?
    package var image: BackdropFrame? {
        didSet {
            latestImage.withLock { [image] in $0 = image }
            if image == nil {
                imageDisplay = nil
                presentationSamples = OSAllocatedUnfairLock(initialState: FrameSampleWindow())
                presentationGeneration += 1
                hasPresentedImage = false
            }
            needsPresentation = image != nil
            if oldValue == nil || image == nil {
                updateMovementLink()
                updatePlacement()
            }
            presentIfNeeded()
        }
    }

    package var displayFrame: CGRect = .zero {
        didSet { if displayFrame != oldValue { updatePlacement() } }
    }
    fileprivate var backdropScreen: NSScreen? {
        guard let window else { return nil }
        if let thumbnail = BackdropBlur.shared.overviewFrame(for: window),
            let screen = NSScreen.screens.first(where: {
                $0.frame.contains(CGPoint(x: thumbnail.midX, y: thumbnail.midY))
            })
        {
            return screen
        }
        return window.screen
    }

    package override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        imageLayer.pixelFormat = .bgra8Unorm
        imageLayer.framebufferOnly = true
        imageLayer.isOpaque = true
        imageLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        imageLayer.maximumDrawableCount = 2
        imageLayer.allowsNextDrawableTimeout = true
        layer?.addSublayer(imageLayer)
    }
    package required init?(coder: NSCoder) { fatalError() }
    package override func hitTest(_ point: NSPoint) -> NSView? { nil }
    package override func layout() {
        super.layout()
        updatePlacement()
    }
    package override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window, image != nil {
            image = nil
            isHidden = true
        }
        super.viewWillMove(toWindow: newWindow)
    }
    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        if let observedWindow {
            for name in [NSWindow.willMoveNotification, NSWindow.didMoveNotification] {
                center.removeObserver(self, name: name, object: observedWindow)
            }
        }
        observedWindow = window
        if let window {
            for name in [NSWindow.willMoveNotification, NSWindow.didMoveNotification] {
                center.addObserver(self, selector: #selector(windowMoved), name: name, object: window)
            }
        }
        tracksLiveWindowPosition = false
        updateMovementLink()
        presentIfNeeded()
    }

    // Explicit header drags already carry a mouse-down event. Arm live geometry
    // before AppKit hands the drag to Window Server.
    package func beginWindowDragTracking() {
        tracksLiveWindowPosition = true
    }

    @objc private func windowMoved() {
        if NSEvent.pressedMouseButtons & 1 != 0 { beginWindowDragTracking() }
    }

    private func updateMovementLink() {
        guard image != nil, window != nil else {
            movementLink?.invalidate()
            movementLink = nil
            return
        }
        guard movementLink == nil else { return }
        // A weak target avoids a view -> display link -> view retain cycle.
        let link = displayLink(
            target: MovementTarget(self), selector: #selector(MovementTarget.tick(_:)))
        let refresh = Float(window?.screen?.maximumFramesPerSecond ?? 60)
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: 30, maximum: refresh, preferred: refresh)
        link.add(to: .main, forMode: .common)
        movementLink = link
    }

    @MainActor
    private final class MovementTarget: NSObject {
        weak var view: BackdropBlurView?
        init(_ view: BackdropBlurView) { self.view = view }
        @objc func tick(_ link: CADisplayLink) {
            guard let view else {
                link.invalidate()
                return
            }
            BackdropBlur.shared.reposition(view)
            view.presentIfNeeded()
        }
    }

    private func presentIfNeeded() {
        guard needsPresentation, !presentationInFlight, let image, window != nil,
            let presenter = BackdropPresenter.shared
        else { return }
        if imageLayer.device == nil { imageLayer.device = presenter.device }
        let generation = presentationGeneration
        presentationInFlight = true
        needsPresentation = false
        let size = CGSize(width: image.texture.width, height: image.texture.height)
        let pending = latestImage, samples = presentationSamples
        presenter.present(size: size, on: imageLayer, latest: { pending.withLock { $0 } },
            presented: { time, source in
                samples.withLock { $0.record(at: time, duration: source.map { time - $0 }) }
            }
        ) { [weak self] submitted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.presentationInFlight = false
                if self.presentationGeneration == generation, self.image != nil {
                    if submitted != nil { self.hasPresentedImage = true }
                    self.needsPresentation = self.image !== submitted
                }
                if submitted != nil || self.presentationGeneration != generation {
                    self.presentIfNeeded()
                }
            }
        }
    }

    /// Reuse the captured display texture when the window moves. Redrawing it
    /// through NSView tied the crop to AppKit's deferred drawing and capture FPS.
    package func updatePlacement() {
        guard let window else { return }
        var rect = window.convertToScreen(convert(bounds, to: nil))
        if let thumbnail = BackdropBlur.shared.overviewFrame(for: window),
            let placement = BackdropOverview.texturePlacement(
                display: displayFrame, view: rect, window: window.frame, thumbnail: thumbnail)
        {
            tracksLiveWindowPosition = false
            setImagePlacement(placement)
            return
        }
        if tracksLiveWindowPosition {
            let mouseDown = NSEvent.pressedMouseButtons & 1 != 0
            // performDrag hands movement to Window Server. AppKit's frame can
            // lag behind until the drag ends. Preserve the view's inset.
            if let liveFrame = BackdropWindowGeometry.liveFrame(for: window) {
                let dx = liveFrame.minX - window.frame.minX
                let dy = liveFrame.minY - window.frame.minY
                rect.origin.x += dx
                rect.origin.y += dy
                if !mouseDown && abs(dx) < 0.5 && abs(dy) < 0.5 {
                    tracksLiveWindowPosition = false
                }
            } else if !mouseDown {
                tracksLiveWindowPosition = false
            }
        }
        setImagePlacement(
            CGRect(
                x: displayFrame.minX - rect.minX, y: displayFrame.minY - rect.minY,
                width: displayFrame.width, height: displayFrame.height))
    }

    private func setImagePlacement(_ placement: CGRect) {
        guard imageLayer.frame != placement else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = placement
        CATransaction.commit()
        // Commit the crop now, including between AppKit's coalesced native
        // window-move notifications.
        CATransaction.flush()
        let time = CACurrentMediaTime()
        cropChanges.record(at: time)
        cropHistory?.record(at: time)
    }
}

/// Public Window Server metadata for our own window only. Core Graphics uses
/// a top-left origin; AppKit uses the primary screen's bottom-left origin.
@MainActor
package enum BackdropWindowGeometry {
    package static func liveFrame(for window: NSWindow) -> CGRect? {
        guard window.windowNumber > 0, let primary = NSScreen.screens.first,
            let entries = CGWindowListCopyWindowInfo(
                .optionIncludingWindow, CGWindowID(window.windowNumber)) as? [[String: Any]],
            let bounds = entries.first?[kCGWindowBounds as String] as? [String: Any],
            let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
        else { return nil }
        return appKitFrame(frame, primaryTop: primary.frame.maxY)
    }

    static func appKitFrame(_ frame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(
            x: frame.minX, y: primaryTop - frame.maxY, width: frame.width,
            height: frame.height)
    }
}

@MainActor
package final class BackdropBlur {
    package static let shared = BackdropBlur()
    private static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
    package static let permissionChanged = Notification.Name("Sting.BackdropPermissionChanged")
    private struct Subscriber {
        weak var view: BackdropBlurView?
        let radius: Double
        let layered: Bool
        let refreshRate: GlassRefreshRate
    }
    private struct LayerKey: Hashable {
        let display: CGDirectDisplayID
        let includedWindows: Set<CGWindowID>
        let radius: Double
        let captureRate: BackdropCaptureRate
    }
    private struct DisplaySession {
        let token: UUID
        let session: BackdropSession
        let startTask: Task<Void, Never>
        let counter: BackdropCaptureCounter
        var image: BackdropFrame?
        var failed = false
    }
    private var subscribers: [ObjectIdentifier: Subscriber] = [:]
    private var routes: [ObjectIdentifier: LayerKey] = [:]
    private var preparing: Set<ObjectIdentifier> = []
    private var sessions: [LayerKey: DisplaySession] = [:]
    private var timer: Timer?
    private var overview = BackdropOverview()
    private var overviewObserver: Task<Void, Never>?
    private var overviewFrames: [CGWindowID: CGRect] = [:]
    private var lastCaptureAccess: Bool?
    private init() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(windowOrderChanged),
            name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(checkCaptureAccess),
            name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func windowOrderChanged() {
        guard subscribers.values.contains(where: { $0.layered && $0.view != nil }) else { return }
        updateSessions()
    }

    @objc private func checkCaptureAccess() {
        guard let previous = lastCaptureAccess, previous != hasAccess else { return }
        NotificationCenter.default.post(name: Self.permissionChanged, object: nil)
    }
    /// For the isolated visual fixture only; never set by the application.
    package var includingWindow: CGWindowID?
    package private(set) var failure: String?
    package var capturedDisplayCount: Int { sessions.values.filter { $0.image != nil }.count }
    package var hasAccess: Bool {
        let access = CGPreflightScreenCaptureAccess()
        lastCaptureAccess = access
        return access
    }
    package var adjustable: Bool { (!BackdropDragProfile.forceCapture && WindowServerBlur.available) || (hasAccess && failure == nil) }

    package func captureCounterLabel(for view: BackdropBlurView, at time: Double) -> String? {
        guard let key = routes[ObjectIdentifier(view)], let display = sessions[key], !display.failed
        else { return nil }
        return display.counter.label(at: time, limit: key.captureRate.limit)
            + "   " + display.counter.filterLabel(at: time)
            + "\n" + view.presentationLabel(at: time)
    }

    /// Start a popup's distinct lower-window layer before exposing its first
    /// frame. Otherwise a newly ordered window waits for the one-second
    /// housekeeping timer and visibly changes material after appearing.
    package func prepareForPresentation(_ view: BackdropBlurView) async {
        let id = ObjectIdentifier(view)
        guard subscribers[id] != nil, hasAccess else { return }
        preparing.insert(id)
        defer { preparing.remove(id) }
        updateSessions()
        let deadline = ContinuousClock.now + BackdropConfiguration.presentationWait
        while !view.hasPresentedImage, failure == nil, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: BackdropConfiguration.readinessInterval) } catch {
                return
            }
        }
    }

    package func presentationChanged() { updateSessions() }

    package func requestAccess() {
        failure = nil
        let old = Array(sessions.values)
        sessions.removeAll()
        for session in old { stop(session) }
        if !CGRequestScreenCaptureAccess() {
            NSWorkspace.shared.open(Self.settingsURL)
        }
        NotificationCenter.default.post(name: Self.permissionChanged, object: nil)
        updateSessions()
    }

    package func update(
        _ view: BackdropBlurView, radius: Double?, layered: Bool = false,
        refreshRate: GlassRefreshRate = .smooth
    ) {
        let id = ObjectIdentifier(view)
        guard let radius, radius.isFinite, hasAccess else {
            let removed = subscribers.removeValue(forKey: id)
            if view.image != nil { view.image = nil }
            view.isHidden = true
            if removed != nil { updateSessions() }
            return
        }
        subscribers[id] = Subscriber(
            view: view, radius: radius, layered: layered, refreshRate: refreshRate)
        if timer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateSessions() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
            observeOverview()
        }
        updateSessions()
    }

    package func reposition(_ view: BackdropBlurView) {
        guard let screen = view.backdropScreen else { return }
        if view.displayFrame != screen.frame {
            updateSessions()
        } else {
            view.updatePlacement()
        }
    }

    fileprivate func overviewFrame(for window: NSWindow) -> CGRect? {
        guard overview.isVisible, window.windowNumber > 0,
            let frame = overviewFrames[CGWindowID(window.windowNumber)],
            let primary = NSScreen.screens.first
        else { return nil }
        return BackdropWindowGeometry.appKitFrame(frame, primaryTop: primary.frame.maxY)
    }

    private func observeOverview() {
        overviewObserver = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                let snapshot = BackdropOverview.readSnapshot()
                guard let self else { return }
                await self.updateOverview(snapshot)
                try? await Task.sleep(for: .milliseconds(snapshot?.isVisible == true ? 16 : 100))
            }
        }
    }

    private func updateOverview(_ snapshot: BackdropOverview.Snapshot?) {
        guard !Task.isCancelled, let snapshot else { return }
        overviewFrames = snapshot.windowFrames
        if overview.update(snapshot.isVisible) { updateSessions() }
    }

    private func stop(_ display: DisplaySession) {
        display.startTask.cancel()
        Task { await display.session.stop() }
    }

    private func updateSessions() {
        subscribers = subscribers.filter { $0.value.view != nil }
        var wanted: [LayerKey: NSScreen] = [:]
        routes.removeAll(keepingCapacity: true)
        let captureEnabled = hasAccess
        for subscriber in subscribers.values {
            guard let view = subscriber.view else { continue }
            guard captureEnabled else {
                view.isHidden = true
                if view.image != nil { view.image = nil }
                continue
            }
            guard let window = view.window,
                (window.isVisible || preparing.contains(ObjectIdentifier(view))
                    || overviewFrame(for: window) != nil),
                !window.isMiniaturized,
                let screen = view.backdropScreen,
                let number = screen.deviceDescription[BackdropConfiguration.screenNumber]
                    as? NSNumber
            else { continue }
            let id = layerKey(
                for: window, display: number.uint32Value, screen: screen, subscriber: subscriber)
            routes[ObjectIdentifier(view)] = id
            wanted[id] = screen
            view.displayFrame = screen.frame
            // A focus change can reorder the windows below a popup. Keep its last
            // same-display frame visible until the replacement stream delivers.
            if let next = sessions[id]?.image {
                view.imageDisplay = id.display
                if view.image !== next { view.image = next }
            } else if view.image != nil && (view.imageDisplay != id.display || sessions[id]?.failed == true) {
                view.image = nil
            }
            view.isHidden = view.image == nil
            view.updatePlacement()
        }
        for id in Array(sessions.keys) where wanted[id] == nil {
            if let old = sessions.removeValue(forKey: id) { stop(old) }
        }
        for (id, screen) in wanted {
            guard sessions[id] == nil else { continue }
            let token = UUID()
            let counter = BackdropCaptureCounter()
            let session = BackdropSession(counter: counter, failed: { [weak self] message in
                Task { @MainActor in self?.sessionFailed(message, key: id, token: token) }
            }) { [weak self] image in
                await self?.receive(image, key: id, token: token)
            }
            let startTask = Task {
                await session.start(
                    displayID: id.display, size: screen.frame.size, radius: id.radius,
                    captureRate: id.captureRate, includingWindows: id.includedWindows)
            }
            sessions[id] = DisplaySession(
                token: token, session: session, startTask: startTask, counter: counter)
        }
        if subscribers.isEmpty {
            timer?.invalidate()
            timer = nil
            overviewObserver?.cancel()
            overviewObserver = nil
            overview = BackdropOverview()
            overviewFrames.removeAll()
        }
    }

    private func layerKey(
        for window: NSWindow, display: CGDirectDisplayID, screen: NSScreen, subscriber: Subscriber
    ) -> LayerKey {
        var included = Set<CGWindowID>()
        if let includingWindow { included.insert(includingWindow) }
        if subscriber.layered {
            let ordered = NSApp.orderedWindows
            // A hidden popup is about to order to the front. Its stale place in
            // orderedWindows does not describe that upcoming presentation.
            let index = window.isVisible ? ordered.firstIndex(where: { $0 === window }) : nil
            let lowerWindows = index.map { Array(ordered.dropFirst($0 + 1)) } ?? ordered
            for lower in lowerWindows where lower.isVisible && !lower.isMiniaturized {
                // Never capture a higher-level floating surface, even if
                // AppKit's ordering across window levels changes.
                guard lower.level.rawValue <= window.level.rawValue else { continue }
                included.insert(CGWindowID(lower.windowNumber))
            }
        }
        included.remove(CGWindowID(window.windowNumber))
        return LayerKey(
            display: display, includedWindows: included, radius: subscriber.radius,
            captureRate: BackdropCaptureRate(
                subscriber.refreshRate, displayMaximum: screen.maximumFramesPerSecond))
    }

    private func sessionFailed(_ message: String, key: LayerKey, token: UUID) {
        guard sessions[key]?.token == token else { return }
        failure = message
        sessions[key]?.image = nil
        sessions[key]?.failed = true
        for (id, route) in routes where route == key {
            guard let view = subscribers[id]?.view else { continue }
            view.image = nil
            view.isHidden = true
        }
        NotificationCenter.default.post(name: Self.permissionChanged, object: nil)
    }

    private func receive(_ image: BackdropFrame, key: LayerKey, token: UUID) {
        guard sessions[key]?.token == token, sessions[key]?.failed == false else { return }
        sessions[key]?.image = image
        for (id, route) in routes where route == key {
            guard let view = subscribers[id]?.view else { continue }
            view.imageDisplay = key.display
            view.image = image
            if view.isHidden { view.isHidden = false }
        }
    }
}
