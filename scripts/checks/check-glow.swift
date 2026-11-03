// Run with `zsh scripts/dev.sh check glow` on a Mac with Metal.
// Uses the actual desktop shader source and checks its offscreen alpha output.
import Foundation
import Metal

let backend = try String(contentsOfFile: "impl/swift/Sources/StingDesktop/MetalBackend.swift", encoding: .utf8)
let source = backend.components(separatedBy: "let source=\"\"\"")[1].components(separatedBy: "\"\"\"")[0]
guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
    fatalError("Metal is unavailable")
}
let library = try device.makeLibrary(source: source, options: nil)
let pipeline = MTLRenderPipelineDescriptor()
pipeline.vertexFunction = library.makeFunction(name: "vertex_main")
pipeline.fragmentFunction = library.makeFunction(name: "fragment_glow")
pipeline.colorAttachments[0].pixelFormat = .rgba8Unorm
let compiled = try device.makeRenderPipelineState(descriptor: pipeline)

let inputDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 32, height: 32, mipmapped: false)
inputDescriptor.storageMode = .shared
let input = device.makeTexture(descriptor: inputDescriptor)!
var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
for y in 8..<24 { for x in 15...16 { for channel in 0..<4 { pixels[(y * 32 + x) * 4 + channel] = 255 } } }
input.replace(region: MTLRegionMake2D(0, 0, 32, 32), mipmapLevel: 0, withBytes: &pixels, bytesPerRow: 128)
let outputDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 64, height: 64, mipmapped: false)
outputDescriptor.storageMode = .shared
outputDescriptor.usage = [.renderTarget]
let output = device.makeTexture(descriptor: outputDescriptor)!
let pass = MTLRenderPassDescriptor()
pass.colorAttachments[0].texture = output
pass.colorAttachments[0].loadAction = .clear
pass.colorAttachments[0].storeAction = .store
pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
let command = queue.makeCommandBuffer()!
let encoder = command.makeRenderCommandEncoder(descriptor: pass)!
encoder.setRenderPipelineState(compiled)
struct Vertex { var position: SIMD2<Float>; var uv: SIMD2<Float>; var color: SIMD4<Float> }
let color = SIMD4<Float>(0.12, 0.39, 0.6, 0.6)
let vertices = [(6,6,0,0),(58,6,1,0),(6,58,0,1),(58,6,1,0),(58,58,1,1),(6,58,0,1)].map {
    Vertex(position: SIMD2(Float($0.0),Float($0.1)), uv: SIMD2(Float($0.2),Float($0.3)), color: color)
}
var size = SIMD2<Float>(64, 64)
var kernel = SIMD4<Float>(6/40, 6/40, 6/160, 6/160)
encoder.setVertexBytes(vertices, length: vertices.count * MemoryLayout<Vertex>.stride, index: 0)
encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
encoder.setFragmentBytes(&kernel, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
var emptyClip=SIMD4<Float>.zero
var clipCount:UInt32=0
encoder.setFragmentBytes(&emptyClip,length:MemoryLayout<SIMD4<Float>>.stride,index:1)
encoder.setFragmentBytes(&clipCount,length:MemoryLayout<UInt32>.stride,index:2)
encoder.setFragmentTexture(input, index: 0)
encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
encoder.endEncoding()
command.commit(); command.waitUntilCompleted()
if let error = command.error { throw error }
var result = [UInt8](repeating: 0, count: 64 * 64 * 4)
output.getBytes(&result, bytesPerRow: 256, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0)
func alpha(_ x: Int, _ y: Int) -> UInt8 { result[(y * 64 + x) * 4 + 3] }
precondition(alpha(32,32) > 0, "The insignia must emit light")
precondition(alpha(28,32) > 0 && alpha(28,32) < alpha(32,32), "Light must fade beyond the insignia outline")
precondition(alpha(12,12) == 0 && alpha(8,32) == 0, "Transparent background must remain transparent")
print("Metal glow passed: luminous outline, fading halo, transparent background.")
