import Foundation
import CoreGraphics
import ImageIO

// Pixel evidence from actual Metal exports, independent of spring internals.
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func source(_ name: String) -> CGImageSource {
    CGImageSourceCreateWithURL(directory.appendingPathComponent(name) as CFURL, nil)!
}
func pixels(_ name: String) -> [UInt8] {
    let image = CGImageSourceCreateImageAtIndex(source(name), 0, nil)!
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(
            data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return bytes
}
func differences(_ a: String, _ b: String) -> Int {
    let left = pixels(a), right = pixels(b)
    precondition(left.count == right.count)
    return stride(from: 0, to: left.count, by: 4).filter { index in
        (0..<4).contains { left[index + $0] != right[index + $0] }
    }.count
}
for name in [
    "native-chart-motion-light.gif", "native-chart-motion-sting.gif",
    "native-chart-motion-light-reduced.gif",
] {
    let gif = source(name)
    precondition(CGImageSourceGetCount(gif) == 96)
    for index in 0..<96 {
        let image = CGImageSourceCreateImageAtIndex(gif, index, nil)!
        precondition(image.width == 640 && image.height == 420)
    }
}
let moving = differences("chart-light-9.png", "chart-light-12.png")
precondition(moving > 25, "The same target dataset must have distinct intermediate mark geometry")
precondition(
    differences("chart-light-reduced-9.png", "chart-light-reduced-12.png") == 0,
    "Reduce Motion must show its target immediately without intermediate frames")
precondition(
    differences("chart-light-0.png", "chart-light-reduced-0.png") == 0, "First display is settled")
precondition(
    differences("chart-light-reduced-0.png", "chart-light-reduced-15.png") == 0,
    "Reversing reduced motion immediately restores the original data")
precondition(
    differences("chart-light-15.png", "chart-light-reduced-15.png") > 25,
    "Interrupted normal motion must preserve an intermediate presentation")
precondition(
    differences("chart-light-95.png", "chart-light-reduced-95.png") == 0,
    "Normal motion must settle to exactly the same target pixels")
print(
    "Chart animation pixel checks passed: 3 × 96 actual Metal frames, \(moving) changed pixels within one target state, immediate Reduce Motion, interrupted geometry and exact settled output"
)
