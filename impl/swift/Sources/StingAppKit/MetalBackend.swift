#if os(iOS)
    import UIKit
#else
    import AppKit
#endif
import MetalKit
import StingRender
import OneShotUIMetal

@MainActor private final class MetalPalette {
    private var appearance: Appearance?
    private var reduceTransparency = false
    private var colors: [ColorRole: Ink] = [:]
    public var backdropBlurRadius: Double {
        appearance?.inlineBackdropBlurRadius(reduceTransparency: reduceTransparency) ?? 0
    }

    public func update(_ appearance: Appearance, reduceTransparency: Bool) {
        guard self.appearance != appearance || self.reduceTransparency != reduceTransparency else {
            return
        }
        self.appearance = appearance
        self.reduceTransparency = reduceTransparency
        colors = Dictionary(
            uniqueKeysWithValues: ColorRole.allCases.map { role in
                (
                    role,
                    appearance.resolve(
                        Ink(0, 0, 0, role: role), reduceTransparency: reduceTransparency)
                )
            })
    }

    public func resolve(_ ink: Ink) -> Ink {
        guard let role = ink.role, var color = colors[role] else { return ink }
        color.a *= ink.a
        return color
    }
}

/// App composition and appearance stay here; the package owns GPU drawing and caches.
@MainActor public final class MetalBackend: NSObject, MTKViewDelegate {
    private let renderer: MetalRenderer
    private let updatePalette: () -> Double
    public var frame = DisplayList(width: 1, height: 1)
    public var beforeDraw: (() -> Void)?
    #if os(macOS)
        package var drawableFrameScheduler: MetalDrawableFrameScheduler? {
            didSet { oldValue?.reset() }
        }
    #endif
    public var device: any MTLDevice { renderer.device }
    public var textRasterizationCount: Int { renderer.textRasterizationCount }
    public var onFrameSubmitted: ((Double, Double) -> Void)? {
        get { renderer.onFrameSubmitted }
        set { renderer.onFrameSubmitted = newValue }
    }
    public var onFramePresented: (@Sendable (Double) -> Void)? {
        get { renderer.onFramePresented }
        set { renderer.onFramePresented = newValue }
    }
    public var onFirstFramePresented: (@Sendable () -> Void)? {
        get { renderer.onFirstFramePresented }
        set { renderer.onFirstFramePresented = newValue }
    }
    public init(
        device: any MTLDevice, appearance: Appearance? = nil,
        appearanceProvider: (@MainActor () -> Appearance?)? = nil
    ) throws {
        let palette = MetalPalette()
        updatePalette = {
            let selected = appearanceProvider?() ?? appearance
            #if os(iOS)
                palette.update(
                    selected ?? Appearance(),
                    reduceTransparency: UIAccessibility.isReduceTransparencyEnabled)
            #elseif STING_RENDER_PREVIEW
                palette.update(
                    selected ?? Appearance(),
                    reduceTransparency: appearanceProvider != nil
                        && NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
            #else
                palette.update(
                    selected ?? DesktopAppearance.shared.value,
                    reduceTransparency: appearance == nil
                        && NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
            #endif
            return palette.backdropBlurRadius
        }
        renderer = try MetalRenderer(device: device, resolveInk: { palette.resolve($0) })
        // Only collect frame statistics when Sting’s counter is visible.
        renderer.measuresFrames = false
        super.init()
        renderer.beforeDraw = { [weak self] in
            guard let self else { return }
            self.beforeDraw?()
            self.renderer.backdropBlurRadius = self.updatePalette()
            self.renderer.commands = self.frame.commands
        }
    }
    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        #if os(macOS)
            if drawableFrameScheduler != nil { return }
        #endif
        renderer.mtkView(view, drawableSizeWillChange: size)
    }
    public static func updateDrawableSize(for view: MTKView) {
        MetalRenderer.updateDrawableSize(for: view)
    }
    public func draw(in view: MTKView) {
        #if os(macOS)
            if let drawableFrameScheduler {
                drawableFrameScheduler.requestFrame()
                return
            }
        #endif
        renderer.draw(in: view)
    }
    #if os(macOS)
        package func draw(in view: MTKView, using drawable: any CAMetalDrawable) {
            renderer.draw(in: view, using: drawable)
        }
    #endif
    public var measuresFrames: Bool {
        get { renderer.measuresFrames }
        set { renderer.measuresFrames = newValue }
    }
    public func setGraphEnabled(_ enabled: Bool) { renderer.setGraphEnabled(enabled) }
    public func framePeaks(at time: Double, bins: Int) -> [Double] { renderer.framePeaks(at: time, bins: bins) }
    public func counterLabel(at time: Double, surface: String = "UI", compact: Bool = false) -> String {
        renderer.counterLabel(at: time, surface: surface, compact: compact)
    }
    /// Hidden or closing owners need not wait for another draw to free material
    /// textures. The next frame restores the current appearance policy.
    public func discardBackdropCache() { renderer.backdropBlurRadius = 0 }
    public func image(size: CGSize, scale: Double = 2) throws -> CGImage {
        renderer.backdropBlurRadius = updatePalette()
        renderer.commands = frame.commands
        return try renderer.image(size: size, scale: scale)
    }
    public func prepareImage(_ pixels: ImagePreviewPixels, key: String) {
        renderer.prepareImage(pixels, key: key)
    }
    public func hasPreparedImage(_ key: String) -> Bool { renderer.hasPreparedImage(key) }
    public func copyPreparedImages(from source: MetalBackend) {
        renderer.copyPreparedImages(from: source.renderer)
    }
    public func retainPreparedImages(in list: DisplayList) {
        renderer.retainPreparedImages(in: list.commands)
    }
    public typealias RenderError = MetalRenderer.RenderError
}
