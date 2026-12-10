#if os(iOS)
    import UIKit
#else
    import AppKit
#endif
import MetalKit
import MetalPerformanceShaders
import CoreText
import os
import OneShotUI

/// Shared GPU renderer. The host supplies drawing commands and colour resolution.
@MainActor
public final class MetalRenderer: NSObject, MTKViewDelegate {
    /// The renderer and offscreen shader checks compile the same source.
    public nonisolated static let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;
        struct V { float2 position; float2 uv; float4 color; };
        struct O { float4 position [[position]]; float2 uv; float4 color; float2 point; };
        vertex O vertex_main(const device V *v [[buffer(0)]], constant float2 &size [[buffer(1)]], uint id [[vertex_id]]) {
            O o; o.position=float4(v[id].position.x/size.x*2-1,1-v[id].position.y/size.y*2,0,1);
            o.uv=v[id].uv; o.color=v[id].color; o.point=v[id].position; return o;
        }
        float clipCoverage(float2 point, constant float4 *clips, uint count) {
            float coverage=1.0;
            for (uint i=0;i<count;i++) {
                float4 rect=clips[i*2]; float radius=clips[i*2+1].x;
                float2 q=abs(point-(rect.xy+rect.zw*0.5))-rect.zw*0.5+radius;
                float d=length(max(q,0.0))+min(max(q.x,q.y),0.0)-radius;
                float aa=max(fwidth(d),0.35);
                coverage*=1.0-smoothstep(-aa*0.5,aa*0.5,d);
            }
            return coverage;
        }
        float roundedDistance(float2 point,float4 rect,float radius) {
            float2 q=abs(point-(rect.xy+rect.zw*0.5))-rect.zw*0.5+radius;
            return length(max(q,0.0))+min(max(q.x,q.y),0.0)-radius;
        }
        fragment float4 fragment_rounded(O in [[stage_in]], constant float4 &rect [[buffer(0)]],
                                         constant float4 &style [[buffer(3)]], constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            float d=roundedDistance(in.point,rect,style.x), aa=max(fwidth(d),0.35);
            float coverage=1.0-smoothstep(-aa*0.5,aa*0.5,d);
            if (style.y>0.0) {
                float4 inner=float4(rect.xy+style.y, max(float2(0.0),rect.zw-2.0*style.y));
                float innerD=roundedDistance(in.point,inner,max(0.0,style.x-style.y));
                coverage*=smoothstep(-aa*0.5,aa*0.5,innerD);
            }
            return in.color*coverage*clipCoverage(in.point,clips,clipCount);
        }
        fragment float4 fragment_main(O in [[stage_in]], texture2d<float> tex [[texture(0)]],
                                      constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            constexpr sampler s(mag_filter::linear,min_filter::linear,address::clamp_to_edge);
            return tex.sample(s,in.uv)*in.color*clipCoverage(in.point,clips,clipCount);
        }
        fragment float4 fragment_circle(O in [[stage_in]], constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            float d=length((in.uv-0.5)*2.0)-1.0;
            float aa=max(fwidth(d),0.00001);
            return in.color*(1.0-smoothstep(-aa*0.5,aa*0.5,d))*clipCoverage(in.point,clips,clipCount);
        }
        struct GradientStop { float4 position; float4 color; };
        bool radialProgress(float2 point,float4 geometry,thread float &result) {
            float2 delta=geometry.xy;float radius=geometry.z,dr=geometry.w;
            if (all(delta==float2(0.0)) && dr==0.0) return false;
            float scale=max(max(max(abs(point.x),abs(point.y)),max(abs(delta.x),abs(delta.y))),max(abs(radius),abs(dr)));
            if (!(scale>0.0) || !isfinite(scale)) return false;
            float2 p=point/scale,d=delta/scale;float r=radius/scale,rd=dr/scale;
            float distance=dot(d,d),change=rd*rd,a=distance-change,b=-2.0*(dot(p,d)+r*rd),c=dot(p,p)-r*r;
            float aTolerance=0.0000001*max(distance,change),bTolerance=0.0000002*(abs(p.x*d.x)+abs(p.y*d.y)+abs(r*rd));
            if (abs(a)<=aTolerance) {
                if (abs(b)<=bTolerance) return false;
                result=-c/b;return isfinite(result) && r+result*rd>=0.0;
            }
            float discriminant=b*b-4.0*a*c;
            if (!(discriminant>=0.0)) return false;
            float root=sqrt(discriminant),q=-0.5*(b+(b<0.0 ? -root:root));
            float first=q==0.0 ? -b/(2.0*a):q/a,second=q==0.0 ? first:c/q;
            bool firstOK=isfinite(first) && r+first*rd>=0.0,secondOK=isfinite(second) && r+second*rd>=0.0;
            if (!firstOK && !secondOK) return false;
            result=firstOK && secondOK ? max(first,second):(firstOK ? first:second);return true;
        }
        float2 radialLocation(float value) {
            if (value==0.0) return float2(0.0,-2048.0);
            int exponent=0;float significand=frexp(value,exponent);
            return float2(significand*2.0,float(exponent-1));
        }
        bool radialLocationLE(float2 a,float2 b) {
            if (a.x==0.0 || b.x==0.0) return a.x<=b.x;
            if ((a.x<0.0)!=(b.x<0.0)) return a.x<b.x;
            if (a.y!=b.y) return a.x>0.0 ? a.y<b.y:a.y>b.y;
            return a.x<=b.x;
        }
        float radialFraction(float2 value,float2 lower,float2 upper) {
            // Normalize this interval only; distant stops do not affect it.
            float exponent=max(value.y,max(lower.y,upper.y));
            float x=ldexp(value.x,int(value.y-exponent)),a=ldexp(lower.x,int(lower.y-exponent)),b=ldexp(upper.x,int(upper.y-exponent));
            float length=b-a;return length>0.0 ? clamp((x-a)/length,0.0,1.0):1.0;
        }
        fragment float4 fragment_radial(O in [[stage_in]],constant float4 &geometry [[buffer(0)]],
                                        constant float4 *clips [[buffer(1)]],constant uint &clipCount [[buffer(2)]],
                                        const device GradientStop *stops [[buffer(3)]],constant uint &stopCount [[buffer(4)]]) {
            float t=0.0;if (stopCount==0 || !radialProgress(in.uv,geometry,t)) return float4(0.0);
            float2 location=radialLocation(t);
            uint low=0,high=stopCount;
            // Upper bound chooses the last stop at an exact hard-duplicate location.
            while (low<high) { uint mid=low+(high-low)/2;if (radialLocationLE(stops[mid].position.xy,location)) low=mid+1;else high=mid; }
            float4 color;
            if (low==0) color=stops[0].color;
            else if (low==stopCount) color=stops[stopCount-1].color;
            else {
                GradientStop a=stops[low-1],b=stops[low];
                float fraction=radialFraction(location,a.position.xy,b.position.xy);
                color=mix(a.color,b.color,fraction);
            }
            return color*clipCoverage(in.point,clips,clipCount);
        }
        // Replace premultiplied scene RGBA, rather than accumulating it with
        // source-over blending. Physical fragment centers map 1:1 to the crop.
        fragment float4 fragment_backdrop(O in [[stage_in]], texture2d<float> original [[texture(0)]],
                                         texture2d<float> blurred [[texture(1)]],
                                         constant float4 &rect [[buffer(0)]], constant float4 &style [[buffer(3)]],
                                         constant float4 &crop [[buffer(4)]], constant float4 *clips [[buffer(1)]],
                                         constant uint &clipCount [[buffer(2)]]) {
            constexpr sampler s(filter::nearest,address::clamp_to_edge);
            float2 uv=(in.position.xy-crop.xy)/crop.zw;
            float d=roundedDistance(in.point,rect,style.x), aa=max(fwidth(d),0.35);
            float coverage=(1.0-smoothstep(-aa*0.5,aa*0.5,d))*clipCoverage(in.point,clips,clipCount);
            return mix(original.sample(s,uv),blurred.sample(s,uv),coverage*style.y);
        }
        fragment float4 fragment_copy(O in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
            constexpr sampler s(filter::nearest,address::clamp_to_edge);
            return tex.sample(s,in.uv);
        }
        // Blur the transparent image's alpha, never a geometric badge behind it.
        fragment float4 fragment_glow(O in [[stage_in]], texture2d<float> tex [[texture(0)]],
                                      constant float4 &blurSettings [[buffer(0)]],
                                      constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            constexpr sampler s(mag_filter::linear,min_filter::linear,address::clamp_to_zero);
            float2 uv=in.uv*(1.0+2.0*blurSettings.xy)-blurSettings.xy;
            float alpha=0.0,weight=0.0;
            for (int y=-4;y<=4;y++) {
                for (int x=-4;x<=4;x++) {
                    float w=exp(-float(x*x+y*y)/8.0);
                    alpha+=tex.sample(s,uv+float2(x,y)*blurSettings.zw).a*w;
                    weight+=w;
                }
            }
            return in.color*(alpha/weight)*clipCoverage(in.point,clips,clipCount);
        }
        """

    private struct Vertex {
        var position: SIMD2<Float>
        var uv: SIMD2<Float>
        var color: SIMD4<Float>
    }
    private struct Timings: Sendable {
        var cpu = FrameSampleWindow()
        var gpu = FrameSampleWindow()
        var presented = FrameSampleWindow()
        var history: FrameIntervalHistory?
    }
    private var timings: OSAllocatedUnfairLock<Timings>?
    public var measuresFrames: Bool {
        get { timings != nil }
        set {
            guard newValue != measuresFrames else { return }
            timings = newValue ? OSAllocatedUnfairLock(initialState: Timings()) : nil
        }
    }
    public func setGraphEnabled(_ enabled: Bool) {
        timings?.withLock {
            guard enabled != ($0.history != nil) else { return }
            $0.history = enabled ? FrameIntervalHistory() : nil
        }
    }
    public func framePeaks(at time: Double, bins: Int) -> [Double] {
        timings?.withLock { $0.history?.peaks(at: time, bins: bins) } ?? []
    }
    public let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private let glowPipeline: any MTLRenderPipelineState
    private let circlePipeline: any MTLRenderPipelineState
    private let radialPipeline: any MTLRenderPipelineState
    private let roundedPipeline: any MTLRenderPipelineState
    private let backdropPipeline: any MTLRenderPipelineState
    private let copyPipeline: any MTLRenderPipelineState
    private let white: any MTLTexture
    private struct CachedText {
        let texture: any MTLTexture
        var frame: UInt64
        var bytes: Int { texture.width * texture.height * 4 }
    }
    private var textCache: [String: CachedText] = [:]
    private var textCacheBytes = 0
    private var textCacheFrame: UInt64 = 0
    public private(set) var textRasterizationCount = 0
    /// Zero preserves the direct-rendering path. The host owns material policy.
    public var backdropBlurRadius: Double = 0 {
        didSet {
            if !backdropBlurRadius.isFinite || backdropBlurRadius <= 0 {
                releaseBackdropTextures()
                backdropKernels.removeAll()
            }
        }
    }
    public let supportsBackdropBlur: Bool
    /// Successful backdrop composites in the most recent encode.
    public private(set) var backdropPassCount = 0
    /// Cumulative scene and crop texture allocations; cached pixels are never reused.
    public private(set) var backdropTextureAllocationCount = 0
    /// Payload bytes retained by this renderer's scene/crop caches. Submitted
    /// command buffers may retain evicted textures until their GPU work ends.
    public var backdropCachedTextureBytes: Int {
        (backdropScene.map { $0.width * $0.height * 4 } ?? 0)
            + backdropCrops.values.reduce(0) { $0 + $1.bytes }
    }
    private struct BackdropTextureKey: Hashable { let width, height: Int }
    private struct BackdropCrop {
        let original, blurred: any MTLTexture
        var used: UInt64
        var bytes: Int { original.width * original.height * 4 + blurred.width * blurred.height * 4 }
    }
    private var backdropScene: (any MTLTexture)?
    private var backdropCrops: [BackdropTextureKey: BackdropCrop] = [:]
    private var backdropKernels: [Float: MPSImageGaussianBlur] = [:]
    private var backdropUse: UInt64 = 0
    private var preparedPixels: [String: ImagePreviewPixels] = [:]
    private var preparedTextures: [String: any MTLTexture] = [:]
    private var imageCache: [String: any MTLTexture] = [:]
    private struct CachedDrawingLayer {
        let texture: any MTLTexture, bytes: Int
        var used: UInt64
    }
    private final class DrawingLayerStorage {
        var entries: [UIDrawingLayer.CacheKey: CachedDrawingLayer] = [:]
        var pins: [UIDrawingLayer.CacheKey: any MTLTexture] = [:]
        var reservations: [UIDrawingLayer.CacheKey: Int] = [:],
            rendering = Set<UIDrawingLayer.CacheKey>()
        var reservedBytes = 0, use: UInt64 = 0, palette: [UInt64] = []
        var renders = 0, allocations = 0, rejections = 0, textRasterizations = 0
        var cachedBytes: Int { entries.values.reduce(0) { $0 + $1.bytes } }
        func beginFrame() {
            pins.removeAll(keepingCapacity: true)
            reservations.removeAll(keepingCapacity: true)
            rendering.removeAll(keepingCapacity: true)
            reservedBytes = 0
        }
        func endFrame() {
            pins.removeAll(keepingCapacity: true)
            reservations.removeAll(keepingCapacity: true)
            rendering.removeAll(keepingCapacity: true)
            reservedBytes = 0
        }
    }
    private var drawingLayers = DrawingLayerStorage()
    private var drawingLayerDepth = 0
    private var preparedImageGeneration: UInt64 = 0,
        preparedImageGenerations: [String: UInt64] = [:]
    /// Cumulative successful local prepasses / target allocations. Warm layers
    /// perform neither a child encode nor text rasterization.
    public var drawingLayerRenderCount: Int { drawingLayers.renders }
    public var drawingLayerAllocationCount: Int { drawingLayers.allocations }
    public var drawingLayerTextRasterizationCount: Int { drawingLayers.textRasterizations }
    public var drawingLayerRejectedCount: Int { drawingLayers.rejections }
    public var drawingLayerCachedTextureBytes: Int { drawingLayers.cachedBytes }
    public var drawingLayerCachedTextureCount: Int { drawingLayers.entries.count }
    /// Evicted textures may remain retained by submitted Metal work.
    public func releaseDrawingLayerTextures() {
        drawingLayers.entries.removeAll()
        drawingLayers.endFrame()
    }

    private struct SharedResources {
        let queue: any MTLCommandQueue
        let pipeline: any MTLRenderPipelineState
        let glowPipeline: any MTLRenderPipelineState
        let circlePipeline: any MTLRenderPipelineState
        let radialPipeline: any MTLRenderPipelineState
        let roundedPipeline: any MTLRenderPipelineState
        let backdropPipeline: any MTLRenderPipelineState
        let copyPipeline: any MTLRenderPipelineState
        let white: any MTLTexture
    }
    // Immutable GPU resources belong to a device, not to a window. Text and
    // image caches remain per surface because they depend on its content.
    private static var resourcesByDevice: [UInt64: SharedResources] = [:]
    public var commands: [DrawCommand] = []
    public var beforeDraw: (() -> Void)?
    public var onFrameSubmitted: ((_ time: Double, _ cpuDuration: Double) -> Void)?
    public var onFramePresented: (@Sendable (Double) -> Void)?
    public var onFirstFramePresented: (@Sendable () -> Void)?
    private let resolveInk: @MainActor (Ink) -> Ink

    public init(device: any MTLDevice, resolveInk: @escaping @MainActor (Ink) -> Ink = { $0 })
        throws
    {
        self.resolveInk = resolveInk
        self.device = device
        supportsBackdropBlur = MPSSupportsMTLDevice(device)
        if let shared = Self.resourcesByDevice[device.registryID] {
            queue = shared.queue
            pipeline = shared.pipeline
            glowPipeline = shared.glowPipeline
            roundedPipeline = shared.roundedPipeline
            white = shared.white
            circlePipeline = shared.circlePipeline
            radialPipeline = shared.radialPipeline
            backdropPipeline = shared.backdropPipeline
            copyPipeline = shared.copyPipeline
            super.init()
            return
        }
        guard let queue = device.makeCommandQueue() else { throw RenderError.unavailable }
        self.queue = queue

        let library = try device.makeLibrary(source: Self.shaderSource, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "vertex_main")
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_main")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_glow")
        glowPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_rounded")
        roundedPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_circle")
        circlePipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_radial")
        radialPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.colorAttachments[0].isBlendingEnabled = false
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_backdrop")
        backdropPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "fragment_copy")
        copyPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let td = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard let white = device.makeTexture(descriptor: td) else { throw RenderError.unavailable }
        self.white = white
        var pixel: UInt32 = .max
        white.replace(
            region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &pixel, bytesPerRow: 4)
        super.init()
        Self.resourcesByDevice[device.registryID] = SharedResources(
            queue: queue, pipeline: pipeline,
            glowPipeline: glowPipeline, circlePipeline: circlePipeline,
            radialPipeline: radialPipeline, roundedPipeline: roundedPipeline,
            backdropPipeline: backdropPipeline, copyPipeline: copyPipeline, white: white)
    }
    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        #if os(macOS)
            if view.isPaused && view.enableSetNeedsDisplay { view.needsDisplay = true }
        #endif
    }
    public static func updateDrawableSize(for view: MTKView) {
        // GlassHost disables automatic drawable resizing for text scaling.
        // A composer later docked outside that host must still resize its
        // pixel surface; otherwise scissor rectangles cut off growing rows.
        if let window = view.window, view.bounds.width > 0, view.bounds.height > 0 {
            let points = view.convert(view.bounds, to: nil).size
            #if os(iOS)
                let backingScale = window.screen.scale
            #else
                let backingScale = window.backingScaleFactor
            #endif
            let pixels = CGSize(
                width: ceil(points.width * backingScale), height: ceil(points.height * backingScale)
            )
            if view.drawableSize != pixels { view.drawableSize = pixels }
        }
    }

    public func draw(in view: MTKView) {
        let began = ProcessInfo.processInfo.systemUptime
        beforeDraw?()
        let preparationDuration = ProcessInfo.processInfo.systemUptime - began
        Self.updateDrawableSize(for: view)
        guard view.bounds.width > 0, view.bounds.height > 0,
            let descriptor = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
            let command = queue.makeCommandBuffer()
        else { return }
        let encodingBegan = ProcessInfo.processInfo.systemUptime
        guard
            encode(
                descriptor: descriptor, command: command, logicalSize: view.bounds.size,
                pixelSize: CGSize(width: drawable.texture.width, height: drawable.texture.height))
        else { return }
        // The simulator SDK omits drawable presentation handlers. Do not report
        // command completion as actual on-screen presentation timing.
        #if !targetEnvironment(simulator)
            if let onFramePresented {
                // Timestamp delivery on the same clock as other launch stages.
                // GPU presentedTime has a different time base after system sleep.
                drawable.addPresentedHandler { _ in
                    onFramePresented(ProcessInfo.processInfo.systemUptime)
                }
            }
            if let first = onFirstFramePresented {
                onFirstFramePresented = nil
                drawable.addPresentedHandler { _ in first() }
            }
        #endif
        if let timings {
            command.addCompletedHandler { buffer in
                let start = buffer.gpuStartTime, end = buffer.gpuEndTime
                guard buffer.status == .completed, start > 0, end >= start else { return }
                timings.withLock { $0.gpu.record(at: end, duration: end - start) }
            }
            #if !targetEnvironment(simulator)
                drawable.addPresentedHandler { drawable in
                    let time = drawable.presentedTime
                    timings.withLock {
                        $0.presented.record(at: time)
                        $0.history?.record(at: time)
                    }
                }
            #endif
        }
        command.present(drawable)
        command.commit()
        let submitted = ProcessInfo.processInfo.systemUptime
        let cpuDuration = preparationDuration + submitted - encodingBegan
        timings?.withLock { $0.cpu.record(at: CACurrentMediaTime(), duration: cpuDuration) }
        onFrameSubmitted?(submitted, cpuDuration)
    }
    public func counterLabel(at time: Double, surface: String = "UI", compact: Bool = false) -> String {
        let (fps, cpu, gpu) = timings?.withLock {
            ($0.presented.snapshot(at: time).fps, $0.cpu.snapshot(at: time).milliseconds,
             $0.gpu.snapshot(at: time).milliseconds)
        } ?? (0, nil, nil)
        let rate = fps == 0 && cpu == nil && gpu == nil ? "idle" : "\(fps) FPS"
        if compact { return "\(surface) · \(rate)" }
        func duration(_ value: Double?) -> String {
            value.map { String(format: "%.1f ms", $0) } ?? "–"
        }
        return "\(surface) · \(rate) · CPU \(duration(cpu)) · GPU \(duration(gpu))"
    }
    /// Image export uses exactly the same display list and GPU encoder as the window.
    public func image(size: CGSize, scale: Double = 2) throws -> CGImage {
        let pixelWidth = size.width * scale, pixelHeight = size.height * scale
        guard scale.isFinite, scale > 0, pixelWidth.isFinite, pixelHeight.isFinite, pixelWidth >= 1,
            pixelHeight >= 1, pixelWidth <= 16384, pixelHeight <= 16384
        else { throw RenderError.invalidImageSize }
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let td = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        td.storageMode = .shared
        td.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: td),
            let command = queue.makeCommandBuffer()
        else { throw RenderError.unavailable }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard
            encode(
                descriptor: pass, command: command, logicalSize: size,
                pixelSize: CGSize(width: width, height: height))
        else { throw RenderError.unavailable }
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(
            &bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
            let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                        | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent)
        else { throw RenderError.unavailable }
        return image
    }
    private func makeBackdropTexture(width: Int, height: Int, usage: MTLTextureUsage) -> (
        any MTLTexture
    )? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = usage
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        backdropTextureAllocationCount += 1
        return texture
    }
    private func sceneTexture(width: Int, height: Int) -> (any MTLTexture)? {
        if let texture = backdropScene, texture.width == width, texture.height == height {
            return texture
        }
        guard
            let texture = makeBackdropTexture(
                width: width, height: height, usage: [.renderTarget, .shaderRead])
        else { return nil }
        backdropScene = texture
        return texture
    }
    private func releaseBackdropTextures() {
        backdropScene = nil
        backdropCrops.removeAll()
    }
    private func cropTextures(width: Int, height: Int) -> BackdropCrop? {
        let key = BackdropTextureKey(width: width, height: height)
        backdropUse &+= 1
        if var cached = backdropCrops[key] {
            cached.used = backdropUse
            backdropCrops[key] = cached
            return cached
        }
        let budget = 32 * 1024 * 1024, required = width * height * 8
        // Bound both entry count and payload bytes before allocating. One
        // current oversized crop is allowed, with every other crop evicted.
        while !backdropCrops.isEmpty
            && (backdropCrops.count >= 4
                || backdropCrops.values.reduce(0, { $0 + $1.bytes }) + required > budget)
        {
            guard let oldest = backdropCrops.min(by: { $0.value.used < $1.value.used })?.key else {
                break
            }
            backdropCrops.removeValue(forKey: oldest)
        }
        guard let original = makeBackdropTexture(width: width, height: height, usage: .shaderRead),
            let blurred = makeBackdropTexture(
                width: width, height: height, usage: [.shaderRead, .shaderWrite])
        else { return nil }
        // Bounded per-surface allocation cache. Command buffers retain resources
        // evicted while earlier frames are still running on the shared queue.
        let crop = BackdropCrop(original: original, blurred: blurred, used: backdropUse)
        backdropCrops[key] = crop
        return crop
    }
    private func blurKernel(sigma: Float) -> MPSImageGaussianBlur {
        if let kernel = backdropKernels[sigma] { return kernel }
        let kernel = MPSImageGaussianBlur(device: device, sigma: sigma)
        kernel.edgeMode = .clamp
        if backdropKernels.count >= 8, let key = backdropKernels.keys.first {
            backdropKernels.removeValue(forKey: key)
        }
        backdropKernels[sigma] = kernel
        return kernel
    }
    private func encode(
        descriptor: MTLRenderPassDescriptor, command: any MTLCommandBuffer, logicalSize: CGSize,
        pixelSize: CGSize
    ) -> Bool {
        backdropPassCount = 0
        guard logicalSize.width.isFinite, logicalSize.height.isFinite, logicalSize.width > 0,
            logicalSize.height > 0,
            pixelSize.width.isFinite, pixelSize.height.isFinite, pixelSize.width >= 1,
            pixelSize.height >= 1,
            pixelSize.width <= 16384, pixelSize.height <= 16384
        else {
            releaseBackdropTextures()
            return false
        }
        let pixelWidth = Int(pixelSize.width), pixelHeight = Int(pixelSize.height)
        let viewport = Rect(0, 0, Double(logicalSize.width), Double(logicalSize.height))
        let hasDrawingLayers: Bool
        if drawingLayerDepth == 0 {
            drawingLayers.beginFrame()
            guard let inspection = UIDrawingLayer.inspect(commands) else {
                drawingLayers.rejections += 1
                return false
            }
            hasDrawingLayers = inspection.layerCount > 0
            if hasDrawingLayers {
                guard
                    let palette = UIDrawingLayer.paletteFingerprint(resolveInk: {
                        self.resolved($0)
                    })
                else {
                    drawingLayers.rejections += 1
                    return false
                }
                drawingLayers.palette = palette
            }
        } else {
            hasDrawingLayers = commands.contains {
                if case .layer = $0 { return true }
                return false
            }
        }
        defer { if drawingLayerDepth == 0 { drawingLayers.endFrame() } }
        // All child encoders end before the parent encoder starts. The same
        // command buffer orders private target writes before sampled quads.
        let preparedLayers =
            hasDrawingLayers
            ? prepareDrawingLayers(
                command: command, viewport: viewport,
                scaleX: Double(pixelWidth) / Double(logicalSize.width),
                scaleY: Double(pixelHeight) / Double(logicalSize.height))
            : PreparedDrawingLayers()
        // An outer target is reusable only if every visible nested surface was
        // prepared. Root frames may still draw their other independent layers.
        guard preparedLayers.complete || drawingLayerDepth == 0 else { return false }
        var composedLayers = true
        var markerClips = DisplayClipStack(viewport: viewport)
        // A framebuffer-only drawable never becomes a sampled texture. Frames
        // without an enabled, visible marker retain the original single pass.
        let needsScene =
            supportsBackdropBlur && backdropBlurRadius.isFinite && backdropBlurRadius > 0
            && descriptor.colorAttachments[0].loadAction != .load
            && commands.contains { draw in
                markerClips.consume(draw)
                if case .backdrop(let rect, let radius, let opacity) = draw {
                    guard
                        let plan = UIBackdropLayout(
                            rect: rect, cornerRadius: radius, opacity: opacity,
                            blurRadius: backdropBlurRadius,
                            logicalWidth: Double(logicalSize.width),
                            logicalHeight: Double(logicalSize.height), pixelWidth: pixelWidth,
                            pixelHeight: pixelHeight, clip: markerClips.current)
                    else { return false }
                    return [
                        plan.rect.x, plan.rect.y, plan.rect.width, plan.rect.height,
                        plan.cornerRadius,
                    ].allSatisfy({ Float($0).isFinite })
                }
                return false
            }
        if !needsScene { releaseBackdropTextures() }
        let scene = needsScene ? sceneTexture(width: pixelWidth, height: pixelHeight) : nil
        if scene == nil { releaseBackdropTextures() }
        let renderPass: MTLRenderPassDescriptor
        if let scene {
            renderPass = MTLRenderPassDescriptor()
            renderPass.colorAttachments[0].texture = scene
            renderPass.colorAttachments[0].loadAction = descriptor.colorAttachments[0].loadAction
            renderPass.colorAttachments[0].clearColor = descriptor.colorAttachments[0].clearColor
            renderPass.colorAttachments[0].storeAction = .store
        } else {
            renderPass = descriptor
        }
        guard var encoder = command.makeRenderCommandEncoder(descriptor: renderPass) else {
            return false
        }
        textCacheFrame &+= 1
        var size = SIMD2<Float>(Float(logicalSize.width), Float(logicalSize.height))
        let scale = Double(pixelWidth) / Double(logicalSize.width)
        let verticalScale = Double(pixelHeight) / Double(logicalSize.height)
        func textQuad(x: Double, y: Double, ink: Ink, texture: any MTLTexture) {
            // Core Text has already antialiased these pixels. Fractional quad
            // origins filter them a second time; preserve a 1:1 texel mapping,
            // including when drawable rounding makes the axis scales differ.
            let rect = Rect(
                (x * scale).rounded() / scale, (y * verticalScale).rounded() / verticalScale,
                Double(texture.width) / scale, Double(texture.height) / verticalScale)
            quad(rect, ink: ink, texture: texture, encoder: encoder)
        }
        var clips = [Rect(0, 0, Double(logicalSize.width), Double(logicalSize.height))]
        var roundedClips: [(Rect, Double)?] = [nil]
        func updateRoundedClips() {
            let active = roundedClips.compactMap { $0 }
            let values = active.flatMap { rect, radius in
                [
                    SIMD4<Float>(
                        Float(rect.x), Float(rect.y), Float(rect.width), Float(rect.height)),
                    SIMD4<Float>(Float(radius), 0, 0, 0),
                ]
            }
            var count = UInt32(active.count)
            encoder.setFragmentBytes(
                values.isEmpty ? [SIMD4<Float>.zero] : values,
                length: max(1, values.count) * MemoryLayout<SIMD4<Float>>.stride, index: 1)
            encoder.setFragmentBytes(&count, length: MemoryLayout<UInt32>.stride, index: 2)
        }
        func pushClip(_ rect: Rect, radius: Double?) {
            let p = clips.last!, x = max(p.x, rect.x), y = max(p.y, rect.y)
            let clipped = Rect(
                x, y, max(0, min(p.x + p.width, rect.x + rect.width) - x),
                max(0, min(p.y + p.height, rect.y + rect.height) - y))
            clips.append(clipped)
            roundedClips.append(
                radius.map { (rect, min(max(0, $0), min(rect.width, rect.height) / 2)) })
            if radius != nil { updateRoundedClips() }
        }
        func scissor(_ rect: Rect) {
            guard [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite) else {
                encoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: 0, height: 0))
                return
            }
            func edge(_ value: Double, _ scale: Double, _ limit: Int, up: Bool) -> Int {
                let value = min(Double(limit), max(0, value * scale))
                return Int(up ? ceil(value) : floor(value))
            }
            let x = edge(rect.x, scale, pixelWidth, up: false),
                y = edge(rect.y, verticalScale, pixelHeight, up: false)
            let right = edge(rect.x + max(0, rect.width), scale, pixelWidth, up: true),
                bottom = edge(rect.y + max(0, rect.height), verticalScale, pixelHeight, up: true)
            encoder.setScissorRect(
                MTLScissorRect(
                    x: x, y: y, width: rect.width > 0 ? max(0, right - x) : 0,
                    height: rect.height > 0 ? max(0, bottom - y) : 0))
        }
        func restoreState() {
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            updateRoundedClips()
            scissor(clips.last!)
        }
        func resumeSceneEncoding() -> Bool {
            guard let scene else { return false }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = scene
            pass.colorAttachments[0].loadAction = .load
            pass.colorAttachments[0].storeAction = .store
            guard let resumed = command.makeRenderCommandEncoder(descriptor: pass) else {
                return false
            }
            encoder = resumed
            restoreState()
            return true
        }
        restoreState()
        for (commandIndex, draw) in commands.enumerated() {
            switch draw {
            case .clip(let rect):
                pushClip(rect, radius: nil)
                scissor(clips.last!)
            case .clipRounded(let rect, let radius):
                pushClip(rect, radius: radius)
                scissor(clips.last!)
            case .unclip:
                if clips.count > 1 {
                    clips.removeLast()
                    if roundedClips.removeLast() != nil { updateRoundedClips() }
                }
                scissor(clips.last!)
            case .backdrop(let rect, let radius, let opacity):
                guard let scene,
                    let plan = UIBackdropLayout(
                        rect: rect, cornerRadius: radius, opacity: opacity,
                        blurRadius: backdropBlurRadius,
                        logicalWidth: Double(logicalSize.width),
                        logicalHeight: Double(logicalSize.height), pixelWidth: pixelWidth,
                        pixelHeight: pixelHeight, clip: clips.last!),
                    [
                        plan.rect.x, plan.rect.y, plan.rect.width, plan.rect.height,
                        plan.cornerRadius,
                    ].allSatisfy({ Float($0).isFinite }),
                    let crop = cropTextures(width: plan.cropWidth, height: plan.cropHeight)
                else { continue }
                encoder.endEncoding()
                guard let blit = command.makeBlitCommandEncoder() else {
                    guard resumeSceneEncoding() else { return false }
                    continue
                }
                // Copy the entire bucket every frame, including the halo. A
                // later popup snapshots the scene after earlier composites.
                blit.copy(
                    from: scene, sourceSlice: 0, sourceLevel: 0,
                    sourceOrigin: MTLOrigin(x: plan.cropX, y: plan.cropY, z: 0),
                    sourceSize: MTLSize(width: plan.cropWidth, height: plan.cropHeight, depth: 1),
                    to: crop.original, destinationSlice: 0, destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
                blit.endEncoding()
                blurKernel(sigma: Float(plan.sigma)).encode(
                    commandBuffer: command, sourceTexture: crop.original,
                    destinationTexture: crop.blurred)
                guard resumeSceneEncoding() else { return false }
                var bounds = SIMD4<Float>(
                    Float(rect.x), Float(rect.y), Float(rect.width), Float(rect.height))
                var style = SIMD4<Float>(Float(plan.cornerRadius), Float(plan.opacity), 0, 0)
                var cropBounds = SIMD4<Float>(
                    Float(plan.cropX), Float(plan.cropY), Float(plan.cropWidth),
                    Float(plan.cropHeight))
                encoder.setRenderPipelineState(backdropPipeline)
                encoder.setFragmentBytes(
                    &bounds, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.setFragmentBytes(
                    &style, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
                encoder.setFragmentBytes(
                    &cropBounds, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
                encoder.setFragmentTexture(crop.blurred, index: 1)
                rawQuad(rect.clipped(to: clips.last!), texture: crop.original, encoder: encoder)
                encoder.setRenderPipelineState(pipeline)
                backdropPassCount += 1
            case .layer(let layer):
                guard let prepared = preparedLayers.composites[commandIndex] else { continue }
                guard let texture = drawingLayers.pins[prepared.key] else {
                    composedLayers = false
                    continue
                }
                // Local colors/alpha were resolved in the prepass. Composite
                // premultiplied group alpha exactly once, without theme tint.
                rawQuad(
                    layer.destination, texture: texture, encoder: encoder, rotation: layer.rotation,
                    opacity: prepared.opacity)
            case .fill(let rect, let color):
                quad(rect, ink: color, texture: white, encoder: encoder)
            case .linearGradient(let rect, let from, let to, let stops):
                linearGradient(
                    rect, from: from, to: to, stops: stops, clip: clips.last!, encoder: encoder)
            case .radialGradient(let rect, let from, let r0, let to, let r1, let stops):
                radialGradient(
                    rect, from: from, fromRadius: r0, to: to, toRadius: r1, stops: stops,
                    clip: clips.last!, encoder: encoder)
            case .marks(let marks, let shape, let color):
                batchMarks(marks, shape: shape, ink: color, clip: clips.last!, encoder: encoder)
            case .ellipse(let rect, let color): ellipse(rect, ink: color, encoder: encoder)
            case .rounded(let rect, let radius, let color):
                rounded(rect, radius: radius, ink: color, encoder: encoder)
            case .roundedStroke(let rect, let radius, let width, let ink):
                roundedStroke(rect, radius: radius, width: width, ink: ink, encoder: encoder)
            case .arc(let rect, let start, let end, let thickness, let ink):
                arc(rect, start: start, end: end, width: thickness, ink: ink, encoder: encoder)
            case .triangle(let x, let y, let a, let b, let u, let v, let ink):
                triangle(x, y, a, b, u, v, ink: ink, encoder: encoder)
            case .triangleStrip(let points, let ink):
                triangleStrip(points, ink: ink, encoder: encoder)
            case .line(let x1, let y1, let x2, let y2, let thickness, let ink):
                stroke(x1, y1, x2, y2, width: thickness, ink: ink, encoder: encoder)
            case .text(let rect, let text, let size, let color, let mono),
                .rightText(let rect, let text, let size, let color, let mono):
                let saved = clips.last!
                let clip = rect.clipped(to: saved)
                guard clip.width > 0, clip.height > 0, !text.isEmpty,
                    let prepared = plainTextTexture(
                        text, size: size, mono: mono, scale: scale, maxWidth: rect.width, ink: color
                    )
                else { continue }
                let texture = prepared.texture
                scissor(clip)
                let rightAligned: Bool
                if case .rightText = draw { rightAligned = true } else { rightAligned = false }
                let textX =
                    rightAligned ? rect.x + rect.width - Double(texture.width) / scale : rect.x
                textQuad(x: textX, y: rect.y, ink: prepared.ink, texture: texture)
                scissor(saved)
            case .wordmark(let rect, let value, let ink):
                if let texture = textTexture(
                    runs: [StyledTextRun(value, Ink(1, 1, 1))], size: 24, mono: false, scale: scale,
                    maxWidth: rect.width, fontName: "HelveticaNeue-Medium", tracking: 0.2)
                {
                    textQuad(x: rect.x, y: rect.y, ink: ink, texture: texture)
                }
            case .centerText(let rect, let value, let size, let ink, let mono):
                if let prepared = plainTextTexture(
                    value, size: size, mono: mono, scale: scale, maxWidth: rect.width, ink: ink)
                {
                    let texture = prepared.texture
                    let width = Double(texture.width) / scale
                    // Text textures include spare descent space. Centre the font's
                    // actual line metrics, rather than that padded bitmap.
                    let font = TextTypography.font(size: size, mono: mono)
                    let lineHeight = CTFontGetAscent(font) + CTFontGetDescent(font)
                    textQuad(
                        x: rect.x + (rect.width - width) / 2,
                        y: rect.y + (rect.height - lineHeight) / 2 - 2, ink: prepared.ink,
                        texture: texture)
                }
            case .styledText(let rect, let runs, let size, let mono):
                guard rect.width > 0, !runs.isEmpty,
                    let texture = textTexture(runs: runs, size: size, mono: mono, scale: scale)
                else { continue }
                let saved = clips.last!, x = max(saved.x, rect.x), y = max(saved.y, rect.y)
                scissor(
                    Rect(
                        x, y, max(0, min(saved.x + saved.width, rect.x + rect.width) - x),
                        max(0, min(saved.y + saved.height, rect.y + rect.height) - y)))
                textQuad(x: rect.x, y: rect.y, ink: Ink(1, 1, 1), texture: texture)
                scissor(saved)
            case .image(let rect, let path):
                if let texture = imageTexture(path) {
                    let ratio = min(
                        rect.width / Double(texture.width), rect.height / Double(texture.height))
                    let w = Double(texture.width) * ratio, h = Double(texture.height) * ratio
                    quad(
                        Rect(rect.x + (rect.width - w) / 2, rect.y + (rect.height - h) / 2, w, h),
                        ink: Ink(1, 1, 1), texture: texture, encoder: encoder)
                }
            case .preparedImage(let rect, let key, let opacity):
                if let texture = preparedTextures[key] {
                    quad(rect, ink: Ink(1, 1, 1, opacity), texture: texture, encoder: encoder)
                }
            case .imagePreview(let rect, let path, _):
                // Render-only clients (including mobile) retain their existing
                // image behavior. Desktop surfaces resolve these markers into
                // prepared pixels and state controls before encoding.
                if let texture = imageTexture(path) {
                    quad(
                        rect.fitting(aspectRatio: Double(texture.width) / Double(texture.height)),
                        ink: Ink(1, 1, 1), texture: texture, encoder: encoder)
                }
            case .mediaPreview(let rect, _, let kind):
                if kind == .video { rounded(rect, radius: 8, ink: .raised, encoder: encoder) }
            case .tintedImage(let rect, let path, let ink):
                if let texture = imageTexture(path) {
                    quad(
                        rect.fitting(aspectRatio: Double(texture.width) / Double(texture.height)),
                        ink: ink, texture: texture, encoder: encoder)
                }
            case .imageGlow(let rect, let path, let radius, let ink):
                if rect.width > 0, rect.height > 0, radius > 0, let texture = imageTexture(path) {
                    let fitted = rect.fitting(
                        aspectRatio: Double(texture.width) / Double(texture.height))
                    var kernel = SIMD4<Float>(
                        Float(radius / fitted.width), Float(radius / fitted.height),
                        Float(radius / (4 * fitted.width)), Float(radius / (4 * fitted.height)))
                    encoder.setRenderPipelineState(glowPipeline)
                    encoder.setFragmentBytes(
                        &kernel, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    quad(fitted.inset(-radius), ink: ink, texture: texture, encoder: encoder)
                    encoder.setRenderPipelineState(pipeline)
                }
            case .rotatedIcon(let rect, let name, let ink, let angle):
                if let texture = iconTexture(name, size: rect.width, scale: scale) {
                    quad(rect, ink: ink, texture: texture, encoder: encoder, rotation: angle)
                }
            case .icon(let rect, let name, let ink):
                if let texture = iconTexture(name, size: rect.width, scale: scale) {
                    quad(rect, ink: ink, texture: texture, encoder: encoder)
                }
            }
        }
        encoder.endEncoding()
        if let scene {
            guard let output = command.makeRenderCommandEncoder(descriptor: descriptor) else {
                return false
            }
            output.setRenderPipelineState(copyPipeline)
            output.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            output.setScissorRect(
                MTLScissorRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            rawQuad(viewport, texture: scene, encoder: output)
            output.endEncoding()
        }
        trimTextCache()
        return composedLayers || drawingLayerDepth == 0
    }
    private func drawingLayerKey(_ layer: UIDrawingLayer, plan: UIDrawingLayer.RasterPlan)
        -> UIDrawingLayer.CacheKey?
    {
        guard
            let inspection = UIDrawingLayer.inspect(
                layer.commands, startingDepth: drawingLayerDepth + 1)
        else { return nil }
        let stamps = inspection.preparedImageKeys.map {
            UIDrawingLayer.PreparedImageStamp($0, generation: preparedImageGenerations[$0] ?? 0)
        }
        let blur = backdropBlurRadius.isFinite ? min(40, max(0, backdropBlurRadius)) : 0
        return .init(
            layer: layer, plan: plan, palette: drawingLayers.palette, preparedImages: stamps,
            materialPolicy: [blur.bitPattern, supportsBackdropBlur ? 1 : 0])
    }
    private func reserveDrawingLayer(_ key: UIDrawingLayer.CacheKey, bytes: Int) -> Bool {
        if drawingLayers.reservations[key] != nil { return true }
        guard
            drawingLayers.reservations.count < UIDrawingLayer.Limits.maximumPreparedLayersPerFrame,
            bytes <= UIDrawingLayer.Limits.maximumCachedBytes - drawingLayers.reservedBytes
        else { return false }
        drawingLayers.reservations[key] = bytes
        drawingLayers.reservedBytes += bytes
        return true
    }
    private struct PreparedDrawingLayers {
        struct Composite {
            let key: UIDrawingLayer.CacheKey
            let opacity: Double
        }
        var composites: [Int: Composite] = [:]
        var complete = true
    }

    /// Prepare existing frame hits before any misses can change the LRU. A
    /// visible warm target remains pinned for this frame, including admission;
    /// excess misses are transient rather than evicting the next frame's hits.
    private func prepareDrawingLayers(
        command: any MTLCommandBuffer, viewport: Rect, scaleX: Double, scaleY: Double
    ) -> PreparedDrawingLayers {
        var clips = DisplayClipStack(viewport: viewport)
        var prepared = PreparedDrawingLayers()
        var visible: [(UIDrawingLayer, UIDrawingLayer.RasterPlan, UIDrawingLayer.CacheKey)] = []
        for (commandIndex, draw) in commands.enumerated() {
            clips.consume(draw)
            guard case .layer(let layer) = draw else { continue }
            guard let plan = layer.rasterPlan(scaleX: scaleX, scaleY: scaleY) else {
                drawingLayers.rejections += 1
                prepared.complete = false
                continue
            }
            guard plan.isVisible(in: clips.current) else { continue }
            guard drawingLayerDepth < UIDrawingLayer.Limits.maximumDepth,
                let key = drawingLayerKey(layer, plan: plan)
            else {
                drawingLayers.rejections += 1
                prepared.complete = false
                continue
            }
            prepared.composites[commandIndex] = .init(key: key, opacity: plan.opacity)
            visible.append((layer, plan, key))
        }
        // Reserve and pin every existing hit first. Cold surfaces cannot evict
        // a visible cached sibling which occurs later in command order.
        for (_, plan, key) in visible {
            guard drawingLayers.pins[key] == nil, var cached = drawingLayers.entries[key] else {
                continue
            }
            guard !drawingLayers.rendering.contains(key),
                reserveDrawingLayer(key, bytes: plan.bytes)
            else {
                drawingLayers.rejections += 1
                prepared.complete = false
                continue
            }
            drawingLayers.use &+= 1
            cached.used = drawingLayers.use
            drawingLayers.entries[key] = cached
            drawingLayers.pins[key] = cached.texture
        }
        for (layer, plan, key) in visible {
            if drawingLayers.pins[key] != nil { continue }
            guard !drawingLayers.rendering.contains(key),
                reserveDrawingLayer(key, bytes: plan.bytes)
            else {
                drawingLayers.rejections += 1
                prepared.complete = false
                continue
            }
            drawingLayers.use &+= 1
            // A nested prepass may have populated this key in the meantime.
            if var cached = drawingLayers.entries[key] {
                cached.used = drawingLayers.use
                drawingLayers.entries[key] = cached
                drawingLayers.pins[key] = cached.texture
                continue
            }
            guard let texture = renderDrawingLayer(layer, plan: plan, key: key, command: command)
            else {
                drawingLayers.reservedBytes -=
                    drawingLayers.reservations.removeValue(forKey: key) ?? 0
                drawingLayers.rejections += 1
                prepared.complete = false
                continue
            }
            // Never evict a target already required by this frame. If all cache
            // slots/bytes are protected, sample this successful target directly
            // from its frame pin without admitting it to the bounded LRU.
            while drawingLayers.entries.count >= UIDrawingLayer.Limits.maximumCacheEntries
                || drawingLayers.cachedBytes > UIDrawingLayer.Limits.maximumCachedBytes - plan.bytes
            {
                guard
                    let oldest = drawingLayers.entries.filter({ drawingLayers.pins[$0.key] == nil })
                        .min(by: { $0.value.used < $1.value.used })?.key
                else { break }
                drawingLayers.entries.removeValue(forKey: oldest)
            }
            if drawingLayers.entries.count < UIDrawingLayer.Limits.maximumCacheEntries,
                drawingLayers.cachedBytes <= UIDrawingLayer.Limits.maximumCachedBytes - plan.bytes
            {
                drawingLayers.entries[key] = CachedDrawingLayer(
                    texture: texture, bytes: plan.bytes, used: drawingLayers.use)
            }
            drawingLayers.pins[key] = texture
            drawingLayers.renders += 1
        }
        return prepared
    }

    private func renderDrawingLayer(
        _ layer: UIDrawingLayer, plan: UIDrawingLayer.RasterPlan, key: UIDrawingLayer.CacheKey,
        command: any MTLCommandBuffer
    ) -> (any MTLTexture)? {
        drawingLayers.rendering.insert(key)
        defer { drawingLayers.rendering.remove(key) }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: plan.pixelWidth, height: plan.pixelHeight,
            mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        drawingLayers.allocations += 1
        guard let child = try? MetalRenderer(device: device, resolveInk: resolveInk) else {
            return nil
        }
        child.drawingLayers = drawingLayers
        child.drawingLayerDepth = drawingLayerDepth + 1
        child.commands = layer.commands
        child.preparedTextures = preparedTextures
        child.preparedPixels = preparedPixels
        child.preparedImageGenerations = preparedImageGenerations
        child.preparedImageGeneration = preparedImageGeneration
        child.imageCache = imageCache
        child.backdropBlurRadius = backdropBlurRadius
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        let rendered = child.encode(
            descriptor: pass, command: command,
            logicalSize: CGSize(width: layer.width, height: layer.height),
            pixelSize: CGSize(width: plan.pixelWidth, height: plan.pixelHeight))
        drawingLayers.textRasterizations += child.textRasterizationCount
        return rendered ? texture : nil
    }
    private func resolved(_ ink: Ink) -> Ink {
        resolveInk(ink)
    }
    private func linearGradient(
        _ rect: Rect, from: UIChartVertex, to: UIChartVertex, stops: [UIGradientStop], clip: Rect,
        encoder: any MTLRenderCommandEncoder
    ) {
        let mesh = UILinearGradient.mesh(
            in: rect, from: from, to: to, stops: stops, clip: clip,
            resolveInk: { self.resolved($0) })
        guard !mesh.isEmpty,
            mesh.allSatisfy({ Float($0.position.x).isFinite && Float($0.position.y).isFinite })
        else { return }
        encoder.setFragmentTexture(white, index: 0)
        // Vertex is 32 bytes: 126 triangle vertices = 4032 bytes, below Metal's
        // 4096-byte setVertexBytes limit. Chunk only at triangle boundaries.
        var vertices: [Vertex] = []
        vertices.reserveCapacity(126)
        for offset in stride(from: 0, to: mesh.count, by: 126) {
            vertices.removeAll(keepingCapacity: true)
            for item in mesh[offset..<min(mesh.count, offset + 126)] {
                let color = item.ink
                vertices.append(
                    Vertex(
                        position: SIMD2(Float(item.position.x), Float(item.position.y)), uv: .zero,
                        color: SIMD4(Float(color.r), Float(color.g), Float(color.b), Float(color.a))
                    ))
            }
            encoder.setVertexBytes(
                vertices, length: vertices.count * MemoryLayout<Vertex>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        }
    }
    private func batchMarks(
        _ marks: [UIBatchMark], shape: UIBatchMark.Shape, ink: Ink, clip: Rect,
        encoder: any MTLRenderCommandEncoder
    ) {
        let mesh = UIBatchDrawing.vertices(
            marks, ink: ink, clip: clip, resolveInk: { self.resolved($0) })
        guard !mesh.isEmpty, mesh.count <= Int.max / MemoryLayout<Vertex>.stride else { return }
        var vertices: [Vertex] = []
        vertices.reserveCapacity(mesh.count)
        for item in mesh {
            guard Float(item.position.x).isFinite, Float(item.position.y).isFinite else { return }
            let c = item.ink
            vertices.append(
                Vertex(
                    position: SIMD2(Float(item.position.x), Float(item.position.y)),
                    uv: SIMD2(Float(item.uv.x), Float(item.uv.y)),
                    color: SIMD4(Float(c.r), Float(c.g), Float(c.b), Float(c.a))))
        }
        let length = vertices.count * MemoryLayout<Vertex>.stride
        if length <= 4096 {
            encoder.setVertexBytes(vertices, length: length, index: 0)
        } else {
            guard
                let buffer = device.makeBuffer(
                    bytes: vertices, length: length, options: .storageModeShared)
            else { return }
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        }
        encoder.setRenderPipelineState(shape == .circle ? circlePipeline : pipeline)
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        encoder.setRenderPipelineState(pipeline)
    }
    private struct RadialStop {
        var position: SIMD4<Float>
        var color: SIMD4<Float>
    }
    private func radialGradient(
        _ rect: Rect, from: UIChartVertex, fromRadius: Double, to: UIChartVertex, toRadius: Double,
        stops: [UIGradientStop], clip: Rect, encoder: any MTLRenderCommandEncoder
    ) {
        guard
            let geometry = UIRadialGradient.Geometry(
                in: rect, from: from, fromRadius: fromRadius, to: to, toRadius: toRadius),
            let values = UIRadialGradient.resolvedStops(stops, resolveInk: { self.resolved($0) }),
            values.count <= Int(UInt32.max),
            values.count <= Int.max / MemoryLayout<RadialStop>.stride
        else { return }
        let visible = rect.clipped(to: clip)
        guard UIBatchDrawing.valid(visible) else { return }
        let corners = [
            UIChartVertex(visible.x, visible.y), .init(visible.x + visible.width, visible.y),
            .init(visible.x + visible.width, visible.y + visible.height),
            .init(visible.x, visible.y + visible.height),
        ]
        var vertices: [Vertex] = []
        vertices.reserveCapacity(6)
        for i in [0, 1, 2, 0, 2, 3] {
            let p = corners[i]
            guard let uv = geometry.coordinate(p),
                [p.x, p.y, uv.x, uv.y].allSatisfy({ Float($0).isFinite })
            else { return }
            vertices.append(
                Vertex(
                    position: SIMD2(Float(p.x), Float(p.y)), uv: SIMD2(Float(uv.x), Float(uv.y)),
                    color: SIMD4(repeating: 1)))
        }
        let gpuStops = values.map { stop -> RadialStop in
            let c = stop.ink, location = UIRadialGradient.StopLocation(stop.location)!
            return RadialStop(
                position: SIMD4(location.significand, Float(location.exponent), 0, 0),
                color: SIMD4(Float(c.r), Float(c.g), Float(c.b), Float(c.a)))
        }
        guard
            let buffer = device.makeBuffer(
                bytes: gpuStops, length: gpuStops.count * MemoryLayout<RadialStop>.stride,
                options: .storageModeShared)
        else { return }
        var cone = SIMD4<Float>(
            Float(geometry.delta.x), Float(geometry.delta.y), Float(geometry.radius),
            Float(geometry.radiusDelta))
        var count = UInt32(values.count)
        encoder.setRenderPipelineState(radialPipeline)
        encoder.setVertexBytes(
            vertices, length: vertices.count * MemoryLayout<Vertex>.stride, index: 0)
        encoder.setFragmentBytes(&cone, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentBuffer(buffer, offset: 0, index: 3)
        encoder.setFragmentBytes(&count, length: MemoryLayout<UInt32>.stride, index: 4)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        encoder.setRenderPipelineState(pipeline)
    }
    private func triangle(
        _ x: Double, _ y: Double, _ a: Double, _ b: Double, _ u: Double, _ v: Double, ink: Ink,
        encoder: any MTLRenderCommandEncoder
    ) {
        guard
            [x, y, a, b, u, v].allSatisfy({
                $0.isFinite && abs($0) <= Double(Float.greatestFiniteMagnitude)
            })
        else { return }
        let color = resolved(ink),
            c = SIMD4<Float>(
                Float(color.r * color.a), Float(color.g * color.a), Float(color.b * color.a),
                Float(color.a))
        let vertices = [
            Vertex(position: SIMD2(Float(x), Float(y)), uv: .zero, color: c),
            Vertex(position: SIMD2(Float(a), Float(b)), uv: .zero, color: c),
            Vertex(position: SIMD2(Float(u), Float(v)), uv: .zero, color: c),
        ]
        encoder.setVertexBytes(
            vertices, length: vertices.count * MemoryLayout<Vertex>.stride, index: 0)
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }
    private func triangleStrip(
        _ points: [UIChartVertex], ink: Ink, encoder: any MTLRenderCommandEncoder
    ) {
        let limit = Double(Float.greatestFiniteMagnitude)
        guard points.count >= 3,
            points.allSatisfy({
                $0.x.isFinite && $0.y.isFinite && abs($0.x) <= limit && abs($0.y) <= limit
            })
        else { return }
        let color = resolved(ink)
        let rgba = SIMD4<Float>(
            Float(color.r * color.a), Float(color.g * color.a), Float(color.b * color.a),
            Float(color.a))
        let vertices = points.map {
            Vertex(position: SIMD2(Float($0.x), Float($0.y)), uv: .zero, color: rgba)
        }
        let length = vertices.count * MemoryLayout<Vertex>.stride
        if length <= 4096 {
            encoder.setVertexBytes(vertices, length: length, index: 0)
        } else {
            guard
                let buffer = device.makeBuffer(
                    bytes: vertices, length: length, options: .storageModeShared)
            else { return }
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        }
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: vertices.count)
    }
    private func arc(
        _ rect: Rect, start: Double, end: Double, width: Double, ink: Ink,
        encoder: any MTLRenderCommandEncoder
    ) {
        guard [rect.x, rect.y, rect.width, rect.height, start, end, width].allSatisfy(\.isFinite),
            rect.width > 0, rect.height > 0, width > 0, end > start
        else { return }
        let span = min(2 * Double.pi, end - start),
            steps = Int(max(2, min(512, ceil(span * max(rect.width, rect.height) / 2))))
        let color = resolved(ink),
            c = SIMD4<Float>(
                Float(color.r * color.a), Float(color.g * color.a), Float(color.b * color.a),
                Float(color.a))
        let cx = rect.x + rect.width / 2, cy = rect.y + rect.height / 2
        func vertex(_ angle: Double, _ outside: Bool) -> Vertex {
            let inset = outside ? width / 2 : -width / 2, rx = max(0, rect.width / 2 + inset),
                ry = max(0, rect.height / 2 + inset)
            return Vertex(
                position: SIMD2(Float(cx + rx * cos(angle)), Float(cy + ry * sin(angle))),
                uv: .zero, color: c)
        }
        var vertices: [Vertex] = []
        vertices.reserveCapacity(steps * 6)
        for i in 0..<steps {
            let a = start + span * Double(i) / Double(steps),
                b = start + span * Double(i + 1) / Double(steps)
            let outerA = vertex(a, true), outerB = vertex(b, true), innerA = vertex(a, false),
                innerB = vertex(b, false)
            vertices += [outerA, outerB, innerA, outerB, innerB, innerA]
        }
        // Adjacent annular triangles share exact vertices; independent wide lines leave gaps.
        guard
            let buffer = device.makeBuffer(
                bytes: vertices, length: vertices.count * MemoryLayout<Vertex>.stride,
                options: .storageModeShared)
        else { return }
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }
    private func stroke(
        _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, width: Double, ink: Ink,
        encoder: any MTLRenderCommandEncoder
    ) {
        let length = hypot(x2 - x1, y2 - y1)
        guard length > 0 else { return }
        let dx = -(y2 - y1) / length * width / 2, dy = (x2 - x1) / length * width / 2
        let color = resolved(ink),
            c = SIMD4<Float>(
                Float(color.r * color.a), Float(color.g * color.a), Float(color.b * color.a),
                Float(color.a))
        func vertex(_ x: Double, _ y: Double) -> Vertex {
            Vertex(position: SIMD2(Float(x), Float(y)), uv: .zero, color: c)
        }
        let a = vertex(x1 + dx, y1 + dy), b = vertex(x2 + dx, y2 + dy),
            d = vertex(x1 - dx, y1 - dy), e = vertex(x2 - dx, y2 - dy)
        let vertices = [a, b, d, b, e, d]
        encoder.setVertexBytes(
            vertices, length: MemoryLayout<Vertex>.stride * vertices.count, index: 0)
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }
    /// Material composites and the final scene resolve already contain resolved
    /// premultiplied pixels. They must bypass host colour/tint resolution.
    private func rawQuad(
        _ rect: Rect, texture: any MTLTexture, encoder: any MTLRenderCommandEncoder,
        rotation: Double = 0, opacity: Double = 1
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let points = UIDrawingLayer.corners(in: rect, rotation: rotation),
            color = SIMD4<Float>(repeating: Float(opacity)),
            uv: [SIMD2<Float>] = [
                .init(0, 0), .init(1, 0), .init(0, 1), .init(1, 0), .init(1, 1), .init(0, 1),
            ]
        let vertices = points.enumerated().map { index, p in
            Vertex(position: SIMD2(Float(p.x), Float(p.y)), uv: uv[index], color: color)
        }
        encoder.setVertexBytes(
            vertices, length: MemoryLayout<Vertex>.stride * vertices.count, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }
    private func quad(
        _ r: Rect, ink: Ink, texture: any MTLTexture, encoder: any MTLRenderCommandEncoder,
        rotation: Double = 0
    ) {
        guard r.width > 0, r.height > 0 else { return }
        let ink = resolved(ink)
        let c = SIMD4<Float>(
            Float(ink.r * ink.a), Float(ink.g * ink.a), Float(ink.b * ink.a), Float(ink.a))
        let x = Float(r.x), y = Float(r.y), w = Float(r.width), h = Float(r.height)
        var vertices = [
            Vertex(position: SIMD2(x, y), uv: SIMD2(0, 0), color: c),
            Vertex(position: SIMD2(x + w, y), uv: SIMD2(1, 0), color: c),
            Vertex(position: SIMD2(x, y + h), uv: SIMD2(0, 1), color: c),
            Vertex(position: SIMD2(x + w, y), uv: SIMD2(1, 0), color: c),
            Vertex(position: SIMD2(x + w, y + h), uv: SIMD2(1, 1), color: c),
            Vertex(position: SIMD2(x, y + h), uv: SIMD2(0, 1), color: c),
        ]
        if rotation != 0 {
            let center = SIMD2(x + w / 2, y + h / 2), c = Float(cos(rotation)),
                s = Float(sin(rotation))
            for i in vertices.indices {
                let p = vertices[i].position - center
                vertices[i].position = center + SIMD2(p.x * c - p.y * s, p.x * s + p.y * c)
            }
        }
        encoder.setVertexBytes(
            vertices, length: MemoryLayout<Vertex>.stride * vertices.count, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }
    private func rounded(
        _ rect: Rect, radius: Double, ink: Ink, encoder: any MTLRenderCommandEncoder,
        strokeWidth: Double = 0
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        var bounds = SIMD4<Float>(
            Float(rect.x), Float(rect.y), Float(rect.width), Float(rect.height))
        var style = SIMD4<Float>(
            Float(min(radius, min(rect.width, rect.height) / 2)), Float(strokeWidth), 0, 0)
        encoder.setRenderPipelineState(roundedPipeline)
        encoder.setFragmentBytes(&bounds, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentBytes(&style, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
        quad(rect, ink: ink, texture: white, encoder: encoder)
        encoder.setRenderPipelineState(pipeline)
    }
    private func roundedStroke(
        _ rect: Rect, radius: Double, width: Double, ink: Ink, encoder: any MTLRenderCommandEncoder
    ) {
        rounded(rect, radius: radius, ink: ink, encoder: encoder, strokeWidth: width)
    }
    private func ellipse(_ r: Rect, ink: Ink, encoder: any MTLRenderCommandEncoder) {
        let ink = resolved(ink)
        let c = SIMD4<Float>(
            Float(ink.r * ink.a), Float(ink.g * ink.a), Float(ink.b * ink.a), Float(ink.a))
        let center = SIMD2<Float>(Float(r.x + r.width / 2), Float(r.y + r.height / 2))
        var vertices: [Vertex] = []
        for i in 0..<32 {
            let a = Double(i) * 2 * Double.pi / 32, b = Double(i + 1) * 2 * Double.pi / 32
            vertices.append(Vertex(position: center, uv: SIMD2(0.5, 0.5), color: c))
            vertices.append(
                Vertex(
                    position: SIMD2(
                        center.x + Float(cos(a) * r.width / 2),
                        center.y + Float(sin(a) * r.height / 2)), uv: SIMD2(0.5, 0.5), color: c))
            vertices.append(
                Vertex(
                    position: SIMD2(
                        center.x + Float(cos(b) * r.width / 2),
                        center.y + Float(sin(b) * r.height / 2)), uv: SIMD2(0.5, 0.5), color: c))
        }
        encoder.setVertexBytes(
            vertices, length: MemoryLayout<Vertex>.stride * vertices.count, index: 0)
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }
    private func plainTextTexture(
        _ text: String, size: Double, mono: Bool, scale: Double, maxWidth: Double, ink: Ink
    ) -> (texture: any MTLTexture, ink: Ink)? {
        // A white glyph mask can be tinted cheaply for ordinary text, but
        // multiplying an intrinsic-color emoji texture by black destroys its
        // color. Bake the resolved text RGB into emoji-containing runs instead,
        // then apply only opacity to the whole texture. Alpha remains outside
        // the cache key so fades never rasterize a new texture on every frame.
        let containsColorGlyph = text.unicodeScalars.contains {
            $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x20E3
        }
        guard containsColorGlyph else {
            guard
                let texture = textTexture(
                    text, size: size, mono: mono, scale: scale, maxWidth: maxWidth)
            else { return nil }
            return (texture, ink)
        }
        let color = resolved(ink)
        let run = StyledTextRun(text, Ink(color.r, color.g, color.b, 1))
        guard
            let texture = textTexture(
                runs: [run], size: size, mono: mono, scale: scale, maxWidth: maxWidth)
        else { return nil }
        return (texture, Ink(1, 1, 1, color.a))
    }
    private func textTexture(
        _ text: String, size: Double, mono: Bool, scale: Double, maxWidth: Double
    ) -> (any MTLTexture)? {
        textTexture(
            runs: [StyledTextRun(text, Ink(1, 1, 1))], size: size, mono: mono, scale: scale,
            maxWidth: maxWidth)
    }
    private func textTexture(
        runs: [StyledTextRun], size: Double, mono: Bool, scale: Double, maxWidth: Double? = nil,
        fontName: String? = nil, tracking: Double = 0
    ) -> (any MTLTexture)? {
        guard size.isFinite, size > 0, scale.isFinite, scale > 0,
            Self.textureDimension(ceil(size * scale * 1.65)) != nil,
            maxWidth.map({ $0.isFinite && $0 > 0 }) ?? true
        else { return nil }
        let colors = runs.map { resolved($0.ink) }
        let key =
            "\(size)|\(mono)|\(fontName ?? "")|\(tracking)|\(scale)|\(maxWidth ?? 0)|"
            + zip(runs, colors).map { run, ink in
                "\(run.text.utf8.count):\(run.text):\(String(describing:run.style)):\(ink.r),\(ink.g),\(ink.b),\(ink.a)"
            }.joined(separator: "|")
        if let cached = cachedText(key) { return cached }
        let attributed = NSMutableAttributedString(string: "")
        for (run, color) in zip(runs, colors) {
            // Shape at the same logical size used by layout and selection.
            // Recreating system fonts at the pixel size changes optical sizing
            // and advances, moving glyphs away from inline code backgrounds.
            let font =
                fontName.map { CTFontCreateWithName($0 as CFString, size, nil) }
                ?? TextTypography.font(style: run.style, size: size, mono: mono)
            var attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                    red: color.r, green: color.g, blue: color.b, alpha: color.a),
            ]
            if tracking != 0 { attributes[.kern] = tracking }
            attributed.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        var line = CTLineCreateWithAttributedString(attributed)
        if let maxWidth, CTLineGetTypographicBounds(line, nil, nil, nil) > maxWidth {
            let token = CTLineCreateWithAttributedString(
                NSAttributedString(
                    string: "…", attributes: attributed.attributes(at: 0, effectiveRange: nil)))
            line = CTLineCreateTruncatedLine(line, maxWidth, .end, token) ?? token
        }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        guard let width = Self.textureDimension(
            min(8192, ceil(CTLineGetTypographicBounds(line, &ascent, &descent, nil) * scale) + 2)),
            let height = Self.textureDimension(ceil(size * scale * 1.65))
        else { return nil }
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.textPosition = CGPoint(x: 0, y: CGFloat(height) / scale - ascent - 2)
        CTLineDraw(line, context)
        guard let texture = upload(context) else { return nil }
        cacheText(texture, key: key)
        return texture
    }
    private func cachedText(_ key: String) -> (any MTLTexture)? {
        guard let entry = textCache[key] else { return nil }
        textCache[key]?.frame = textCacheFrame
        return entry.texture
    }
    private func cacheText(_ texture: any MTLTexture, key: String) {
        textRasterizationCount += 1
        let entry = CachedText(texture: texture, frame: textCacheFrame)
        let previous = textCache.updateValue(entry, forKey: key)
        textCacheBytes += entry.bytes - (previous?.bytes ?? 0)
    }
    private func trimTextCache() {
        let byteLimit = 64 * 1024 * 1024
        guard textCache.count > 900 || textCacheBytes > byteLimit else { return }
        // Keep the visible frame warm. Clearing the whole cache at the limit
        // repeatedly rasterized all on-screen text during long chat scrolls.
        let stale = textCache.filter { $0.value.frame != textCacheFrame }.sorted {
            $0.value.frame < $1.value.frame
        }
        for (key, entry) in stale {
            guard textCache.count > 900 || textCacheBytes > byteLimit else { break }
            textCache.removeValue(forKey: key)
            textCacheBytes -= entry.bytes
        }
    }
    /// Hosts acknowledge image readiness only after a texture exists. Retained
    /// pixels may be prepared again after an offscreen owner is evicted.
    public func hasPreparedImage(_ key: String) -> Bool { preparedTextures[key] != nil }
    public func prepareImage(_ pixels: ImagePreviewPixels, key: String) {
        guard preparedTextures[key] == nil, pixels.width > 0, pixels.height > 0,
            pixels.width <= 2048, pixels.height <= 2048,
            pixels.bytes.count == pixels.width * pixels.height * 4
        else { return }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: pixels.width, height: pixels.height, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return }
        pixels.bytes.withUnsafeBytes { buffer in
            if let address = buffer.baseAddress {
                texture.replace(
                    region: MTLRegionMake2D(0, 0, pixels.width, pixels.height), mipmapLevel: 0,
                    withBytes: address, bytesPerRow: pixels.width * 4)
            }
        }
        preparedTextures[key] = texture
        preparedPixels[key] = pixels
        preparedImageGeneration &+= 1
        if preparedImageGeneration == 0 { preparedImageGeneration = 1 }
        preparedImageGenerations[key] = preparedImageGeneration
    }
    public func copyPreparedImages(from source: MetalRenderer) {
        for (key, pixels) in source.preparedPixels { prepareImage(pixels, key: key) }
    }
    public func retainPreparedImages(in commands: [DrawCommand]) {
        guard let inspection = UIDrawingLayer.inspect(commands) else { return }
        let keys = Set(inspection.preparedImageKeys)
        preparedTextures = preparedTextures.filter { keys.contains($0.key) }
        preparedPixels = preparedPixels.filter { keys.contains($0.key) }
        preparedImageGenerations = preparedImageGenerations.filter { keys.contains($0.key) }
    }
    private func imageTexture(_ path: String) -> (any MTLTexture)? {
        if let cached = imageCache[path] { return cached }
        #if os(iOS)
            guard let image = UIImage(contentsOfFile: path)?.cgImage else { return nil }
        #else
            guard
                let image = NSImage(contentsOfFile: path)?.cgImage(
                    forProposedRect: nil, context: nil, hints: nil)
            else { return nil }
        #endif
        let ratio = min(1, 2048.0 / Double(max(image.width, image.height)))
        let w = max(1, Int(Double(image.width) * ratio)),
            h = max(1, Int(Double(image.height) * ratio))
        guard
            let context = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let texture = upload(context) else { return nil }
        if imageCache.count > 30 { imageCache.removeAll() }
        imageCache[path] = texture
        return texture
    }
    /// Validate derived pixel sizes before conversion or allocation.
    nonisolated static func textureDimension(_ value: Double) -> Int? {
        guard value.isFinite, value > 0, value <= 8192 else { return nil }
        return max(1, Int(value))
    }
    private func iconTexture(_ id: IconName, size: Double, scale: Double) -> (any MTLTexture)? {
        let key = "icon|\(id)|\(size)|\(scale)"
        if let texture = cachedText(key) { return texture }
        let names: [IconName: String] = [
            .workspace: "square.stack.3d.up", .project: "folder.badge.gearshape",
            .machine: "laptopcomputer", .folder: "folder", .agent: "cpu",
            .conversation: "bubble.left.and.bubble.right", .message: "text.bubble",
            .process: "terminal", .artifact: "doc", .note: "doc.text", .send: "arrow.up",
            .stop: "stop.fill", .play: "play.fill", .pause: "pause.fill", .add: "plus",
            .close: "xmark", .chevronDown: "chevron.down", .chevronRight: "chevron.right",
            .chart: "chart.bar", .shield: "checkmark.shield", .hand: "hand.raised",
            .check: "checkmark", .microphone: "mic", .search: "magnifyingglass",
            .settings: "gearshape", .bell: "bell", .refresh: "arrow.counterclockwise",
        ]
        let extra: [IconName: String] = [
            .star: "star.fill", .heart: "heart", .heartFilled: "heart.fill",
            .information: "info.circle", .question: "questionmark", .warning: "exclamationmark.triangle",
            .arrowDown: "arrow.down", .eye: "eye", .eyeSlash: "eye.slash", .pin: "pin",
            .pinFilled: "pin.fill", .mapPin: "mappin.and.ellipse",
            .openInPane: "rectangle.split.2x1", .code: "chevron.left.forwardslash.chevron.right",
            .image: "photo", .stackedPanes: "rectangle.split.1x2", .copy: "doc.on.doc",
            .calendar: "calendar", .clock: "clock", .globe: "globe",
            .database: "cylinder.split.1x2", .card: "creditcard", .cloud: "cloud",
            .webhook: "arrow.triangle.branch", .stream: "waveform", .warehouse: "building.2",
            .edit: "pencil", .branch: "arrow.triangle.branch", .tag: "tag", .stash: "archivebox",
            .phone: "phone", .person: "person", .chevronLeft: "chevron.left", .sun: "sun.max",
            .moon: "moon", .keyboard: "keyboard", .sliders: "slider.horizontal.3",
            .panel: "sidebar.right", .monitor: "desktopcomputer",
        ]
        let symbol = names[id] ?? extra[id] ?? "square"
        guard size.isFinite, size > 0, scale.isFinite, scale > 0,
            let pixels = Self.textureDimension(ceil(size * scale))
        else { return nil }
        guard
            let context = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                bytesPerRow: pixels * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data
        else { return nil }
        if id == .spinner {
            // A clean, round-capped loading arc with a quiet track. Rasterized
            // once per size/scale; animation only rotates the cached texture.
            context.saveGState()
            context.scaleBy(x: Double(pixels) / 24, y: Double(pixels) / 24)
            context.setLineWidth(2.4)
            context.setLineCap(.round)
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.16))
            context.strokeEllipse(in: CGRect(x: 2.5, y: 2.5, width: 19, height: 19))
            context.setStrokeColor(CGColor(gray: 1, alpha: 1))
            context.addArc(
                center: CGPoint(x: 12, y: 12), radius: 9.5, startAngle: 0,
                endAngle: Double.pi * 1.5, clockwise: false)
            context.strokePath()
            context.restoreGState()
        } else if id == .confetti {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(
                CGRect(
                    x: 0, y: Double(pixels) / 4, width: Double(pixels), height: Double(pixels) / 2))
        } else if id == .rocket {
            drawRocket(into: context, size: Double(pixels))
        } else {
            #if os(iOS)
                guard
                    let image = UIImage(
                        systemName: symbol,
                        withConfiguration: UIImage.SymbolConfiguration(
                            pointSize: size * scale, weight: .regular))?.withTintColor(
                            .white, renderingMode: .alwaysOriginal),
                    let cg = image.cgImage
                else { return nil }
            #else
                guard
                    let image = NSImage(
                        systemSymbolName: symbol, accessibilityDescription: id.rawValue),
                    let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                else { return nil }
            #endif
            let ratio = min(Double(pixels) / Double(cg.width), Double(pixels) / Double(cg.height))
            let w = Double(cg.width) * ratio, h = Double(cg.height) * ratio
            context.draw(
                cg,
                in: CGRect(
                    x: (Double(pixels) - w) / 2, y: (Double(pixels) - h) / 2, width: w, height: h))
        }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        for pixel in 0..<(pixels * pixels) {
            let alpha = bytes[pixel * 4 + 3]
            bytes[pixel * 4] = alpha
            bytes[pixel * 4 + 1] = alpha
            bytes[pixel * 4 + 2] = alpha
        }
        guard let texture = upload(context) else { return nil }
        cacheText(texture, key: key)
        return texture
    }
    /// Small self-contained outline, avoiding a dependency for one endpoint icon.
    private func drawRocket(into context: CGContext, size: Double) {
        context.saveGState()
        context.scaleBy(x: size / 24, y: size / 24)
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(1.6)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: 8, y: 9))
        context.addCurve(
            to: CGPoint(x: 21, y: 21), control1: CGPoint(x: 9, y: 15),
            control2: CGPoint(x: 14, y: 21))
        context.addCurve(
            to: CGPoint(x: 15, y: 8), control1: CGPoint(x: 21, y: 14),
            control2: CGPoint(x: 19, y: 10))
        context.addLine(to: CGPoint(x: 8, y: 9))
        context.strokePath()
        context.strokeEllipse(in: CGRect(x: 13.5, y: 14, width: 3, height: 3))
        context.move(to: CGPoint(x: 9, y: 13))
        context.addLine(to: CGPoint(x: 5, y: 12))
        context.addLine(to: CGPoint(x: 3, y: 7))
        context.addLine(to: CGPoint(x: 8, y: 8))
        context.strokePath()
        context.move(to: CGPoint(x: 13, y: 8))
        context.addLine(to: CGPoint(x: 12, y: 4))
        context.addLine(to: CGPoint(x: 17, y: 3))
        context.addLine(to: CGPoint(x: 16, y: 9))
        context.strokePath()
        context.move(to: CGPoint(x: 7, y: 6))
        context.addLine(to: CGPoint(x: 3, y: 2))
        context.strokePath()
        context.restoreGState()
    }
    private func upload(_ context: CGContext) -> (any MTLTexture)? {
        guard let data = context.data else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: context.width, height: context.height, mipmapped: false
        )
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let row = context.bytesPerRow
        texture.replace(
            region: MTLRegionMake2D(0, 0, context.width, context.height), mipmapLevel: 0,
            withBytes: data, bytesPerRow: row)
        return texture
    }
    public enum RenderError: Error { case unavailable, invalidImageSize }
}
