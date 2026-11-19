import Foundation
import CoreGraphics
import ImageIO

// Verify actual Metal pixels: a spinner moves, Reduce Motion holds its arc
// still, and the finite preview changes to a completion check.
let root = URL(
    fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "dist/input-components/motion")
func pixels(_ image: CGImage, in rect: CGRect) -> Data {
    let crop = image.cropping(to: rect)!, width = crop.width, height = crop.height
    var data = Data(count: width * height * 4)
    data.withUnsafeMutableBytes { bytes in
        let context = CGContext(
            data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return data
}
for name in ["native-inputs-light", "native-inputs-sting", "native-inputs-light-reduced"] {
    let source = CGImageSourceCreateWithURL(
        root.appendingPathComponent(name + ".gif") as CFURL, nil)!
    precondition(CGImageSourceGetCount(source) == 96)
    let arc = CGRect(x: 304, y: 222, width: 32, height: 32)
    let frames = (0..<9).map { pixels(CGImageSourceCreateImageAtIndex(source, $0, nil)!, in: arc) }
    let distinct = Set(frames).count
    precondition(
        name.hasSuffix("reduced") ? distinct == 1 : distinct > 4,
        "Spinner motion must follow Reduce Motion")
    let done = pixels(CGImageSourceCreateImageAtIndex(source, 95, nil)!, in: arc)
    precondition(
        done != frames[0], "The loading preview must finish with different completion pixels")
    print("\(name): 96 frames; \(distinct) distinct early spinner frames; completion changed")
}
