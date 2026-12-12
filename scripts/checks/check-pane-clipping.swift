// Verify rounded pane clipping in the actual Metal shader, without screen-recording access.
import Foundation
import Metal
@testable import OneShotUIMetal

guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
let pipelines = try MetalPipelines.shared(for: device)
struct Vertex {
    var position: SIMD2<Float>
    var uv: SIMD2<Float>
    var color: SIMD4<Float>
}
@MainActor func render(_ clips: [SIMD4<Float>]) -> [UInt8] {
    let td = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
    td.storageMode = .shared
    td.usage = .renderTarget
    let texture = device.makeTexture(descriptor: td)!
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
    let command = pipelines.queue.makeCommandBuffer()!,
        encoder = command.makeRenderCommandEncoder(descriptor: pass)!
    encoder.setRenderPipelineState(pipelines.pipeline)
    let vertices = [(0, 0), (64, 0), (0, 64), (64, 0), (64, 64), (0, 64)].map {
        Vertex(position: SIMD2(Float($0.0), Float($0.1)), uv: .zero, color: SIMD4(repeating: 1))
    }
    var size = SIMD2<Float>(64, 64), count = UInt32(clips.count / 2)
    encoder.setVertexBytes(vertices, length: vertices.count * MemoryLayout<Vertex>.stride, index: 0)
    encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
    encoder.setFragmentBytes(
        clips, length: clips.count * MemoryLayout<SIMD4<Float>>.stride, index: 1)
    encoder.setFragmentBytes(&count, length: MemoryLayout<UInt32>.stride, index: 2)
    encoder.setFragmentTexture(pipelines.white, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    encoder.endEncoding()
    command.commit()
    command.waitUntilCompleted()
    precondition(command.status == .completed, "GPU failed")
    var result = [UInt8](repeating: 0, count: 64 * 64 * 4)
    texture.getBytes(&result, bytesPerRow: 256, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0)
    return result
}
func alpha(_ pixels: [UInt8], _ x: Int, _ y: Int) -> UInt8 { pixels[(y * 64 + x) * 4 + 3] }
let outer: [SIMD4<Float>] = [SIMD4(8, 8, 48, 48), SIMD4(12, 0, 0, 0)]
let a = render(outer)
precondition(alpha(a, 8, 8) == 0 && alpha(a, 55, 55) == 0, "Content escaped rounded corners")
precondition(alpha(a, 32, 32) == 255, "Interior was clipped")
precondition(
    stride(from: 3, to: a.count, by: 4).contains { a[$0] > 0 && a[$0] < 255 },
    "Curved edge lacks antialiasing")
let b = render(outer + [SIMD4(16, 0, 32, 64), SIMD4(0, 0, 0, 0)])
precondition(
    alpha(b, 12, 32) == 0 && alpha(b, 52, 32) == 0 && alpha(b, 32, 32) == 255,
    "Nested clip escaped its parent")
print(
    "Metal pane clipping passed: transparent corners, opaque interior, antialiased curve, nested clips."
)
