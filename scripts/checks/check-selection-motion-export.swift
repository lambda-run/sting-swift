import Foundation
import CoreGraphics
import ImageIO

let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "dist/input-controls")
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
for name in ["native-selection-light", "native-selection-sting", "native-selection-light-reduced"] {
    let source = CGImageSourceCreateWithURL(
        root.appendingPathComponent("motion/" + name + ".gif") as CFURL, nil)!
    precondition(CGImageSourceGetCount(source) == 96)
    // The target is unchanged during these intervals. Only presentation moves.
    let price = Set(
        (33..<45).map {
            pixels(
                CGImageSourceCreateImageAtIndex(source, $0, nil)!,
                in: CGRect(x: 620, y: 240, width: 250, height: 34))
        }
    ).count
    let tag = Set(
        (18..<24).map {
            pixels(
                CGImageSourceCreateImageAtIndex(source, $0, nil)!,
                in: CGRect(x: 196, y: 536, width: 80, height: 32))
        }
    ).count
    let reduced = name.hasSuffix("reduced")
    precondition(
        reduced ? price == 1 : price > 5, "Range readout must animate and respect Reduce Motion")
    precondition(
        reduced ? tag == 1 : tag > 2, "Inserted chips must reveal and respect Reduce Motion")
    print("\(name): 96 frames; price samples \(price), inserted-chip samples \(tag)")
}
let files = try FileManager.default.contentsOfDirectory(
    at: root.appendingPathComponent("library"), includingPropertiesForKeys: nil
).filter { $0.pathExtension == "png" }
precondition(files.count == 42)
for url in files {
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)!,
        properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
    let width = properties[kCGImagePropertyPixelWidth] as! Int,
        height = properties[kCGImagePropertyPixelHeight] as! Int
    precondition(width > 0 && height > 0 && width <= 16384 && height <= 16384)
}
for theme in ["light", "sting", "paper"] {
    for state in ["default", "inputs-filled"] {
        for page in 1...3 {
            precondition(
                files.contains {
                    $0.lastPathComponent == "ui-library-\(theme)-390-\(state)-page-\(page).png"
                })
        }
    }
}
print("42 gallery exports fit Metal's size limit; all narrow states retain three 2x pages")
