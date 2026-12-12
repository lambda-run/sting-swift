import AppKit
import QuartzCore

/// Independent display-link observations. Rates count distinct positions sampled
/// during the drag, so a busy main thread can undersample WindowServer itself.
struct BackdropDragSamples {
    private var start: Double?, lastTime: Double?
    private var lastServer: CGPoint?, lastApp: CGPoint?, lastCrop: CGPoint?
    private var ticks = 0, serverChanges = 0, appChanges = 0, cropChanges = 0
    private var gaps: [Double] = [], errors: [Double] = []

    mutating func record(at time: Double, server: CGPoint, app: CGPoint, crop: CGPoint?, expected: CGPoint?) {
        if let lastTime { gaps.append(1000 * (time - lastTime)) }
        if let lastServer, lastServer != server { serverChanges += 1 }
        if let lastApp, lastApp != app { appChanges += 1 }
        if let lastCrop, let crop, lastCrop != crop { cropChanges += 1 }
        if let expected, let crop { errors.append(hypot(expected.x - crop.x, expected.y - crop.y)) }
        if start == nil { start = time }
        ticks += 1
        lastTime = time
        lastServer = server
        lastApp = app
        lastCrop = crop
    }

    var summary: String {
        guard let start, let lastTime, lastTime > start else { return "insufficient samples" }
        let seconds = lastTime - start
        func p95(_ values: [Double]) -> Double {
            values.sorted()[Int(ceil(Double(values.count) * 0.95)) - 1]
        }
        let movement = String(format: "%.2f s · display link %.1f/s (p95 gap %.1f ms) · WindowServer %.1f/s · AppKit %.1f/s",
            seconds, Double(ticks - 1) / seconds, p95(gaps), Double(serverChanges) / seconds,
            Double(appChanges) / seconds)
        guard !errors.isEmpty else { return movement }
        return movement + String(format: " · crop %.1f/s (p95 origin error %.1f pt)",
            Double(cropChanges) / seconds, p95(errors))
    }
}

@MainActor
final class BackdropDragProfile: NSObject {
    static let mode = ProcessInfo.processInfo.environment["STING_PROFILE_BLUR_DRAG"]
    static var forceCapture: Bool { mode == "capture" }
    private weak var host: GlassHost?
    private weak var backdrop: BackdropBlurView?
    private var link: CADisplayLink?
    private var samples = BackdropDragSamples()

    func start(host: GlassHost, backdrop: BackdropBlurView) {
        guard link == nil, Self.mode == "1" || Self.forceCapture, let window = host.window else { return }
        self.host = host
        self.backdrop = backdrop
        samples = BackdropDragSamples()
        let link = host.displayLink(target: self, selector: #selector(sample))
        let maximum = Float(max(1, window.screen?.maximumFramesPerSecond ?? 60))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, maximum), maximum: maximum, preferred: maximum)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func sample() {
        guard let window = host?.window, window.isVisible, let backdrop,
            NSEvent.pressedMouseButtons & 1 != 0 else {
            stop()
            return
        }
        guard let server = BackdropWindowGeometry.liveFrame(for: window) else { return }
        let frame = window.frame
        let crop = backdrop.profileCropOrigin
        var expected: CGPoint?
        if crop != nil {
            let view = window.convertToScreen(backdrop.convert(backdrop.bounds, to: nil))
            expected = CGPoint(x: backdrop.displayFrame.minX - server.minX - (view.minX - frame.minX),
                               y: backdrop.displayFrame.minY - server.minY - (view.minY - frame.minY))
        }
        samples.record(at: CACurrentMediaTime(), server: server.origin, app: frame.origin, crop: crop, expected: expected)
    }

    func stop() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        let route = host?.profileBlurBackend ?? "detached"
        let pipeline = backdrop.flatMap { BackdropBlur.shared.captureCounterLabel(for: $0, at: CACurrentMediaTime()) }
        let detail = pipeline.map { " · " + $0.replacingOccurrences(of: "\n", with: " · ") } ?? ""
        FileHandle.standardError.write(Data("[Sting drag] \(route) · \(samples.summary)\(detail)\n".utf8))
    }
}
