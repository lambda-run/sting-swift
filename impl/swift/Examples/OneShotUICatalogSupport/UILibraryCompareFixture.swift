import StingRender
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Native translation of the authored offline showcase artwork.
/// OneShot UI 0.13.0 at 83a885a0c3893547752ca8f33aea8c3add2ede92:
/// - src/examples/media.tsx:12 mediaArt, mountains branch at line22.
/// - src/examples/random.ts:2 seeded (mulberry32).
/// - src/showcase/MediaSection.tsx:117 CompareDemo, grayscale at line121.
/// JPEG encoding is replaced with lossless local PNGs. Source geometry,
/// palette, random sequence and grayscale coefficients are preserved.
@MainActor public enum UILibraryCompareFixture {
    public struct Images {
        public let before, after: String
    }

    enum GenerationError: Error { case bitmap, gradient, image, encoding }
    private static var cachedDirectory: URL?
    private static var cachedImages: Images?

    public static func images(in directory: URL) throws -> Images {
        let directory = directory.standardizedFileURL
        if cachedDirectory == directory, let cachedImages { return cachedImages }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let before = directory.appendingPathComponent("before-after-v013-seed21-before.png")
        let after = directory.appendingPathComponent("before-after-v013-seed21-after.png")
        if !FileManager.default.fileExists(atPath: before.path)
            || !FileManager.default.fileExists(atPath: after.path)
        {
            try generate(before: before, after: after)
        }
        let images = Images(before: before.path, after: after.path)
        cachedDirectory = directory
        cachedImages = images
        return images
    }

    private struct Random {
        var state: UInt32 = 21 * 97 + 13

        mutating func next() -> Double {
            state &+= 0x6d2b79f5
            var value = (state ^ (state >> 15)) &* (1 | state)
            value = (value &+ ((value ^ (value >> 7)) &* (61 | value))) ^ value
            return Double(value ^ (value >> 14)) / 4_294_967_296
        }
    }

    private static func color(_ red: Int, _ green: Int, _ blue: Int, _ alpha: Double = 1) -> CGColor
    {
        CGColor(
            srgbRed: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255,
            alpha: alpha)
    }

    private static func generate(before: URL, after: URL) throws {
        let width = 600, height = 450
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: space,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue),
            let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
        else { throw GenerationError.bitmap }
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: 1, y: -1)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.clip(to: bounds)
        guard
            let sky = CGGradient(
                colorsSpace: space, colors: [color(15, 23, 42), color(249, 115, 22)] as CFArray,
                locations: [0, 1])
        else {
            throw GenerationError.gradient
        }
        context.drawLinearGradient(
            sky, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: height), options: [])
        var random = Random()
        let sunY = Double(height) * (0.25 + random.next() * 0.2)
        let sunX = Double(width) * (0.2 + random.next() * 0.6)
        let sunColors = [238.0, 204, 85, 0].map { color(254, 243, 199, $0 / 255) }
        guard
            let sun = CGGradient(
                colorsSpace: space, colors: sunColors as CFArray, locations: [0, 0.12, 0.13, 1])
        else {
            throw GenerationError.gradient
        }
        context.drawRadialGradient(
            sun, startCenter: CGPoint(x: sunX, y: sunY), startRadius: 0,
            endCenter: CGPoint(x: sunX, y: sunY), endRadius: Double(width) * 0.5, options: [])
        let from = [253.0, 186, 116], to = [30.0, 41, 59]
        for layer in 0..<5 {
            let fraction = Double(layer) / 4
            let rgb = zip(from, to).map { Int(($0 + ($1 - $0) * fraction).rounded()) }
            context.setFillColor(color(rgb[0], rgb[1], rgb[2]))
            context.beginPath()
            context.move(to: CGPoint(x: 0, y: height))
            var y = Double(height) * (0.5 + fraction * 0.28)
            for x in stride(from: 0, through: width, by: 6) {
                y += (random.next() - 0.5) * 22 * (1 - fraction * 0.5)
                y = max(
                    Double(height) * (0.34 + fraction * 0.25),
                    min(Double(height) * (0.66 + fraction * 0.25), y))
                context.addLine(to: CGPoint(x: Double(x), y: y))
            }
            context.addLine(to: CGPoint(x: width, y: height))
            context.closePath()
            context.fillPath()
        }
        guard let colored = context.makeImage() else { throw GenerationError.image }
        try writePNG(colored, to: after)
        for index in stride(from: 0, to: width * height * 4, by: 4) {
            let luminance =
                0.3 * Double(pixels[index]) + 0.59 * Double(pixels[index + 1]) + 0.11
                * Double(pixels[index + 2])
            let gray = UInt8(min(255, max(0, luminance * 0.9 + 10)).rounded(.toNearestOrEven))
            pixels[index] = gray
            pixels[index + 1] = gray
            pixels[index + 2] = gray
        }
        guard let monochrome = context.makeImage() else { throw GenerationError.image }
        try writePNG(monochrome, to: before)
    }

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        let bytes = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                bytes as CFMutableData, UTType.png.identifier as CFString, 1, nil)
        else {
            throw GenerationError.encoding
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw GenerationError.encoding }
        try (bytes as Data).write(to: url, options: .atomic)
    }
}
