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
    package init(texture: any MTLTexture) { self.texture = texture }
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

    package func encode(_ source: any MTLTexture, radius: Double, command: any MTLCommandBuffer)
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
        return BackdropFrame(texture: destination)
    }

    package func render(
        _ pixels: CVPixelBuffer, radius: Double, isolation: isolated (any Actor)? = #isolation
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
        let frame = try encode(source, radius: radius, command: command)
        let succeeded = await withCheckedContinuation { continuation in
            command.addCompletedHandler { buffer in
                continuation.resume(returning: buffer.status == .completed)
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
        _ frame: BackdropFrame, on layer: CAMetalLayer,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        let size = CGSize(width: frame.texture.width, height: frame.texture.height)
        if layer.drawableSize != size { layer.drawableSize = size }
        let target = DrawableTarget(layer: layer)
        workers.async {
            autoreleasepool { self.submit(frame, to: target.layer, completion: completion) }
        }
    }

    private func submit(
        _ frame: BackdropFrame, to layer: CAMetalLayer,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        guard let drawable = layer.nextDrawable(), let command = queue.makeCommandBuffer() else {
            completion(false)
            return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            completion(false)
            return
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(frame.texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.addCompletedHandler { completion($0.status == .completed) }
        command.present(drawable)
        command.commit()
    }
}
