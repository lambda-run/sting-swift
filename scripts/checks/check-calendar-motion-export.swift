import Foundation
import CoreGraphics
import ImageIO

let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "dist/calendar-inputs")
func pixels(_ image: CGImage, in rect: CGRect) -> Data {
    let image = image.cropping(to: rect)!, width = image.width, height = image.height
    var data = Data(count: width * height * 4)
    data.withUnsafeMutableBytes { bytes in
        let context = CGContext(
            data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return data
}
for name in ["native-calendar-light", "native-calendar-sting", "native-calendar-light-reduced"] {
    let source = CGImageSourceCreateWithURL(
        root.appendingPathComponent("motion/" + name + ".gif") as CFURL, nil)!
    precondition(CGImageSourceGetCount(source) == 96)
    let month = Set(
        (13..<19).map {
            pixels(
                CGImageSourceCreateImageAtIndex(source, $0, nil)!,
                in: CGRect(x: 32, y: 104, width: 320, height: 242))
        }
    ).count
    let code = Set(
        (31..<36).map {
            pixels(
                CGImageSourceCreateImageAtIndex(source, $0, nil)!,
                in: CGRect(x: 400, y: 92, width: 330, height: 68))
        }
    ).count
    let reduced = name.hasSuffix("reduced")
    precondition(
        reduced ? month == 1 : month > 4,
        "Month layers must move together and respect Reduce Motion")
    precondition(
        reduced ? code == 1 : code > 3,
        "Verified code feedback must be finite and respect Reduce Motion")
    print("\(name): 96 frames; month samples \(month), code samples \(code)")
}
let files = try FileManager.default.contentsOfDirectory(
    at: root.appendingPathComponent("library"), includingPropertiesForKeys: nil
).filter { $0.pathExtension == "png" }
precondition(files.count == 42)
for url in files {
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)!,
        properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
    precondition(
        (properties[kCGImagePropertyPixelHeight] as! Int) <= 16384
            && (properties[kCGImagePropertyPixelWidth] as! Int) <= 16384)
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
print("42 gallery images fit Metal limits; all narrow default/error pages exist")
