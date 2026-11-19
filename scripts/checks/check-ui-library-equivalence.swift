import Foundation
import CoreGraphics
import ImageIO

let args = Array(CommandLine.arguments.dropFirst())
precondition(
    args.count == 2,
    "Usage: check-ui-library-equivalence.swift <before-directory> <after-directory>")
let before = URL(fileURLWithPath: args[0], isDirectory: true),
    after = URL(fileURLWithPath: args[1], isDirectory: true)
func files(_ root: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".png") }
        .sorted()
}
func image(_ url: URL) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { preconditionFailure("Cannot decode " + url.path) }
    return image
}
func pixels(_ image: CGImage) -> Data {
    var result = Data(count: image.width * image.height * 4)
    result.withUnsafeMutableBytes { buffer in
        let context = CGContext(
            data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return result
}
let names = try files(before)
let afterNames = try files(after)
precondition(
    !names.isEmpty && names == afterNames, "Both exports must contain the same gallery pages")
var differences: [String] = []
for name in names {
    let a = image(before.appendingPathComponent(name)),
        b = image(after.appendingPathComponent(name))
    if a.width != b.width || a.height != b.height || pixels(a) != pixels(b) {
        differences.append(name)
    }
}
precondition(differences.isEmpty, "Gallery pixels changed: " + differences.joined(separator: ", "))
print(
    "Native gallery equivalence: \(names.count) PNG pages have identical dimensions and decoded RGBA pixels."
)
