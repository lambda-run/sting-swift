import AppKit
import CoreGraphics
import Foundation

// Asset packaging only. The approved artwork remains the source of the silhouette.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let folder = root.appendingPathComponent("assets/brand")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let source = NSImage(
    contentsOf: root.appendingPathComponent("assets/avatar/sting-insignia-v1.png"))!
let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let size = 1024
let space = CGColorSpaceCreateDeviceRGB()
func context(_ size: Int) -> CGContext {
    CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func save(_ cg: CGImage, _ name: String) throws {
    try NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(
        to: folder.appendingPathComponent(name))
}
let input = context(size)
input.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
let data = input.data!.assumingMemoryBound(to: UInt8.self)
var alpha = [UInt8](repeating: 0, count: size * size)
for i in alpha.indices {
    let coverage =
        Int(data[i * 4 + 3]) - (Int(data[i * 4]) + Int(data[i * 4 + 1]) + Int(data[i * 4 + 2])) / 3
    alpha[i] = UInt8(max(0, min(255, (coverage - 16) * 255 / 220)))
}
func mark(_ color: (Double, Double, Double)) -> CGImage {
    let result = context(size), bytes = result.data!.assumingMemoryBound(to: UInt8.self)
    for i in alpha.indices {
        let a = Double(alpha[i])
        bytes[i * 4] = UInt8(a * color.0)
        bytes[i * 4 + 1] = UInt8(a * color.1)
        bytes[i * 4 + 2] = UInt8(a * color.2)
        bytes[i * 4 + 3] = alpha[i]
    }
    return result.makeImage()!
}
let white = mark((1, 1, 1)), black = mark((0, 0, 0)), blue = mark((0.45, 0.8, 1))
try save(white, "sting-mark-white.png")
try save(black, "sting-mark-black.png")
try save(blue, "sting-mark-blue.png")
func icon(_ side: Int, _ attention: Bool) -> CGImage {
    let c = context(side), d = Double(side)
    c.setFillColor(CGColor(red: 0.045, green: 0.065, blue: 0.095, alpha: 1))
    c.addPath(
        CGPath(
            roundedRect: CGRect(x: d * 0.02, y: d * 0.02, width: d * 0.96, height: d * 0.96),
            cornerWidth: d * 0.22, cornerHeight: d * 0.22, transform: nil))
    c.fillPath()
    if attention {
        c.setShadow(
            offset: .zero, blur: d * 0.025,
            color: CGColor(red: 0.25, green: 0.65, blue: 1, alpha: 0.6))
    }
    c.draw(
        attention ? blue : white,
        in: CGRect(x: d * 0.055, y: d * 0.055, width: d * 0.89, height: d * 0.89))
    return c.makeImage()!
}
try save(icon(1024, false), "StingAppIcon.png")
try save(icon(1024, true), "StingAppIconAttention.png")
let iconset = folder.appendingPathComponent("Sting.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for n in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let image = icon(n * scale, false)
        let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(
            to: iconset.appendingPathComponent(name))
    }
}
// Portable binary mask for vector tracing, no image library needed by the tracer.
let small = context(512)
small.draw(cg, in: CGRect(x: 0, y: 0, width: 512, height: 512))
let pixels = small.data!.assumingMemoryBound(to: UInt8.self)
var pgm = Data("P5\n512 512\n255\n".utf8)
for i in 0..<(512 * 512) {
    let coverage =
        Int(pixels[i * 4 + 3])
        - (Int(pixels[i * 4]) + Int(pixels[i * 4 + 1]) + Int(pixels[i * 4 + 2])) / 3
    pgm.append(UInt8(255 - max(0, min(255, (coverage - 16) * 255 / 220))))
}
try pgm.write(to: URL(fileURLWithPath: "/tmp/sting-mark.pgm"))
