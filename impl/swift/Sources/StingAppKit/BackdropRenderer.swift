import AppKit
import CoreVideo
import Metal
import MetalPerformanceShaders
import QuartzCore

/// The completed texture stays on the GPU from capture through presentation.
/// Each frame owns its texture, so a slow window cannot observe it being reused.
// Metal textures are not declared Sendable; this one is immutable after GPU completion.
package final class BackdropFrame: @unchecked Sendable {
    package let texture: any MTLTexture
    package let sourceDisplayTime: Double?
    package init(texture: any MTLTexture, sourceDisplayTime: Double? = nil) {
        self.texture = texture
        self.sourceDisplayTime = sourceDisplayTime
    }
}

private enum BackdropDevice {
    package static let shared = MTLCreateSystemDefaultDevice()
}

package enum BackdropRenderError: Error {
    case unavailable, invalidRadius, texture, command
}

package enum BackdropResolution {
    package static func captureSize(display: CGSize, radius: Double) -> CGSize {
        // Broad frosting already removes detail well above the half-resolution
        // pixel size. Keep fine blur at full resolution.
        let divisor = radius >= 12 ? 2.0 : 1.0
        return CGSize(
            width: max(1, (display.width / divisor).rounded()),
            height: max(1, (display.height / divisor).rounded()))
    }

    package static func pixelRadius(_ radius: Double, display: CGSize, pixels: CGSize) -> Double {
        radius * min(pixels.width / max(1, display.width), pixels.height / max(1, display.height))
    }
}

/// One instance per capture actor. MPS supplies the optimized Gaussian compute
/// shader; clamped reads preserve opacity right up to the display edges.
package final class BackdropFilter {
    package let device: any MTLDevice
    package let queue: any MTLCommandQueue
    private var cache: CVMetalTextureCache?
    private var gaussian: MPSImageGaussianBlur?

    package init() throws {
        guard let device = BackdropDevice.shared, MPSSupportsMTLDevice(device),
            let queue = device.makeCommandQueue()
        else { throw BackdropRenderError.unavailable }
        self.device = device
        self.queue = queue
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess else {
            throw BackdropRenderError.texture
        }
    }

    package func encode(_ source: any MTLTexture, radius: Double, command: any MTLCommandBuffer, sourceDisplayTime: Double? = nil)
        throws
        -> BackdropFrame
    {
        guard radius.isFinite, radius >= 0, radius <= Double(Float.greatestFiniteMagnitude) else {
            throw BackdropRenderError.invalidRadius
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: source.width, height: source.height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.shaderRead, .shaderWrite]
        guard let destination = device.makeTexture(descriptor: descriptor) else {
            throw BackdropRenderError.texture
        }
        if radius == 0 {
            guard let blit = command.makeBlitCommandEncoder() else {
                throw BackdropRenderError.command
            }
            blit.copy(from: source, to: destination)
            blit.endEncoding()
        } else {
            if gaussian?.sigma != Float(radius) {
                gaussian = MPSImageGaussianBlur(device: device, sigma: Float(radius))
                gaussian?.edgeMode = .clamp
            }
            gaussian!.encode(
                commandBuffer: command, sourceTexture: source, destinationTexture: destination)
        }
        return BackdropFrame(texture: destination, sourceDisplayTime: sourceDisplayTime)
    }

    package func render(
        _ pixels: CVPixelBuffer, radius: Double, sourceDisplayTime: Double? = nil,
        gpuCompleted: (@Sendable (Double, Double?) -> Void)? = nil,
        isolation: isolated (any Actor)? = #isolation
    ) async throws -> BackdropFrame {
        var wrapped: CVMetalTexture?
        guard let cache,
            CVMetalTextureCacheCreateTextureFromImage(
                nil, cache, pixels, nil, .bgra8Unorm,
                CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels), 0, &wrapped)
                == kCVReturnSuccess,
            let wrapped, let source = CVMetalTextureGetTexture(wrapped),
            let command = queue.makeCommandBuffer()
        else { throw BackdropRenderError.texture }
        // The IOSurface backing must outlive every GPU read, including suspension.
        defer { withExtendedLifetime((pixels, wrapped)) {} }
        let frame = try encode(source, radius: radius, command: command, sourceDisplayTime: sourceDisplayTime)
        let succeeded = await withCheckedContinuation { continuation in
            command.addCompletedHandler { buffer in
                let succeeded = buffer.status == .completed
                if succeeded, let gpuCompleted {
                    let start = buffer.gpuStartTime, end = buffer.gpuEndTime
                    let duration = start > 0 && end >= start ? end - start : nil
                    gpuCompleted(end > 0 ? end : CACurrentMediaTime(), duration)
                }
                continuation.resume(returning: succeeded)
            }
            command.commit()
        }
        guard succeeded else { throw BackdropRenderError.command }
        return frame
    }
}

/// Copies a completed GPU texture into a retained display-sized drawable. The
/// compositor can then move/crop that layer without rendering the app content.
package final class BackdropPresenter: Sendable {
    @MainActor package static let shared = try? BackdropPresenter()
    package let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private let workers = DispatchQueue(
        label: "run.lambda.sting.backdrop.present", qos: .userInteractive, attributes: .concurrent)

    // The view mutates layer properties on the main actor and allows one
    // outstanding drawable request per layer on the presentation queue.
    private struct DrawableTarget: @unchecked Sendable {
        let layer: CAMetalLayer
    }

    private init() throws {
        guard let device = BackdropDevice.shared, let queue = device.makeCommandQueue() else {
            throw BackdropRenderError.unavailable
        }
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(
            source: """
                #include <metal_stdlib>
                using namespace metal;
                struct Vertex { float4 position [[position]]; float2 uv; };
                vertex Vertex backdrop_vertex(uint id [[vertex_id]]) {
                    float2 uv = float2((id << 1) & 2, id & 2);
                    return { float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1), uv };
                }
                fragment float4 backdrop_fragment(Vertex in [[stage_in]], texture2d<float> image [[texture(0)]]) {
                    constexpr sampler s(filter::linear, address::clamp_to_edge);
                    return image.sample(s, in.uv);
                }
                """, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "backdrop_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "backdrop_fragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    @MainActor
    package func present(
        size: CGSize, on layer: CAMetalLayer,
        latest: @escaping @Sendable () -> BackdropFrame?,
        presented: @escaping @Sendable (Double, Double?) -> Void,
        completion: @escaping @Sendable (BackdropFrame?) -> Void
    ) {
        if layer.drawableSize != size { layer.drawableSize = size }
        let target = DrawableTarget(layer: layer)
        workers.async {
            autoreleasepool { self.submit(to: target.layer, latest: latest, presented: presented, completion: completion) }
        }
    }

    private func submit(
        to layer: CAMetalLayer, latest: @Sendable () -> BackdropFrame?,
        presented: @escaping @Sendable (Double, Double?) -> Void,
        completion: @escaping @Sendable (BackdropFrame?) -> Void
    ) {
        // Acquiring a drawable can block until vsync. Pick the newest filtered
        // image after that wait, while preserving the layer's texture dimensions.
        guard let drawable = layer.nextDrawable(), let frame = latest(),
            drawable.texture.width == frame.texture.width,
            drawable.texture.height == frame.texture.height,
            let command = queue.makeCommandBuffer() else {
            completion(nil)
            return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            completion(nil)
            return
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(frame.texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        let sourceTime = frame.sourceDisplayTime
        drawable.addPresentedHandler { result in
            guard result.presentedTime > 0 else { return }
            presented(result.presentedTime, sourceTime)
        }
        command.addCompletedHandler { completion($0.status == .completed ? frame : nil) }
        command.present(drawable)
        command.commit()
    }
}
