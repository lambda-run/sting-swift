import Foundation
import CoreGraphics
import ImageIO

let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "dist/new-form-inputs")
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
for name in ["native-forms-light", "native-forms-sting", "native-forms-light-reduced"] {
    let source = CGImageSourceCreateWithURL(
        root.appendingPathComponent("motion/" + name + ".gif") as CFURL, nil)!
    precondition(CGImageSourceGetCount(source) == 96)
    let reduced = name.hasSuffix("reduced")
    for (label, frames, rect) in [
        ("password bars", 13..<20, CGRect(x: 48, y: 300, width: 384, height: 5)),
        ("colour preview", 37..<44, CGRect(x: 488, y: 240, width: 40, height: 40)),
        ("skeleton pulse", 4..<11, CGRect(x: 488, y: 532, width: 300, height: 124)),
        ("content reveal", 69..<76, CGRect(x: 488, y: 532, width: 300, height: 124)),
    ] {
        let samples = Set(
            frames.map { pixels(CGImageSourceCreateImageAtIndex(source, $0, nil)!, in: rect) }
        ).count
        precondition(
            reduced ? samples == 1 : samples > 2,
            "\(name): \(label) should move only without Reduce Motion")
        print("\(name): \(label), \(samples) distinct samples")
    }
}
let files = try FileManager.default.contentsOfDirectory(
    at: root.appendingPathComponent("library"), includingPropertiesForKeys: nil
).filter { $0.pathExtension == "png" }
precondition(files.count == 48)
for url in files {
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)!,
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
print("48 gallery exports fit Metal limits; all narrow pages exist")
