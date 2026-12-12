import Foundation
import CoreGraphics
import ImageIO

let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "dist/accordion-glass")
func pixels(_ image: CGImage, in rect: CGRect) -> Data {
    let crop = image.cropping(to: rect)!, width = crop.width, height = crop.height
    var data = Data(count: width * height * 4)
    data.withUnsafeMutableBytes { bytes in
        let context = CGContext(
            data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return data
}
for name in ["native-accordion-light", "native-accordion-sting", "native-accordion-light-reduced"] {
    let source = CGImageSourceCreateWithURL(
        root.appendingPathComponent("motion/" + name + ".gif") as CFURL, nil)!
    precondition(CGImageSourceGetCount(source) == 96)
    let samples = Set(
        (13..<20).map {
            pixels(
                CGImageSourceCreateImageAtIndex(source, $0, nil)!,
                in: CGRect(x: 40, y: 104, width: 380, height: 180))
        }
    ).count
    precondition(name.hasSuffix("reduced") ? samples == 1 : samples > 3)
    print("\(name): 96 frames, \(samples) distinct transition samples")
}
let files = try FileManager.default.contentsOfDirectory(
    at: root.appendingPathComponent("library"), includingPropertiesForKeys: nil
).filter { $0.pathExtension == "png" }
precondition(files.count == 48)
for file in files {
    let source = CGImageSourceCreateWithURL(file as CFURL, nil)!,
        properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
    precondition(
        (properties[kCGImagePropertyPixelHeight] as! Int) <= 16384
            && (properties[kCGImagePropertyPixelWidth] as! Int) <= 16384)
}
for theme in ["light", "sting", "paper"] {
    for state in ["default", "inputs-filled"] {
        for page in 1...4 {
            precondition(
                files.contains {
                    $0.lastPathComponent == "ui-library-\(theme)-390-\(state)-page-\(page).png"
                })
        }
    }
}
var opaque = true
for theme in ["light", "sting", "paper"] {
    for opacity in [8, 28, 72, 95] {
        let url = root.appendingPathComponent("material/dialog-tint-\(theme)-\(opacity).png")
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)!,
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        let alpha = Double(pixels(image, in: CGRect(x: 8, y: 100, width: 1, height: 1))[3]) / 255
        opaque = opaque && alpha == 1
        precondition(alpha == 1 || abs(alpha - Double(opacity) / 100) < 0.012)
        print("\(theme) tint \(opacity)%: rendered alpha \(alpha)")
    }
}
print(
    "48 paginated gallery exports fit Metal limits; \(opaque ? "Reduce Transparency is active":"popup tint alpha follows opacity")"
)
