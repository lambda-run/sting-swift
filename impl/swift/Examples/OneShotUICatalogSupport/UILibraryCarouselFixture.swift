import StingRender
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Native, offline source fixtures. OneShotUI0.13.0 commit83a885a:
/// src/showcase/MediaSection.tsx SLIDES/slideItems, src/examples/media.tsx
/// mediaArt branches and MEDIA_PALETTES, src/examples/random.ts seeded.
/// Source900×450 canvas geometry/seeds are preserved; local lossless PNG replaces JPEG0.85.
@MainActor public enum UILibraryCarouselFixture {
    public struct Specimen: Sendable {
        public let kind, title, caption: String
        public let seed, palette: Int
        public var filename: String { "carousel-v013-\(kind)-seed\(seed)-pal\(palette).png" }
    }
    public nonisolated static let specimens: [Specimen] = [
        .init(
            kind: "mountains", title: "Swiss Alps", caption: "Hiking guide · 6 routes", seed: 11,
            palette: 0),
        .init(
            kind: "sea", title: "Atlantic coast", caption: "Road trip · 9 days", seed: 4, palette: 1
        ),
        .init(
            kind: "city", title: "Tokyo at night", caption: "Photo walk · 12 spots", seed: 8,
            palette: 4),
        .init(
            kind: "dunes", title: "Wadi Rum", caption: "Desert camp · 3 nights", seed: 6, palette: 5
        ),
        .init(
            kind: "abstract", title: "Colour study", caption: "Gallery · 24 works", seed: 9,
            palette: 2),
    ]
    public enum GenerationError: Error { case bitmap, gradient, image, encoding }
    private static let palettes: [Int: [Int]] = [
        0: [0x0F172A, 0xF97316, 0xFDBA74, 0x7C2D12, 0x1E293B, 0xFEF3C7],
        1: [0xE0F2FE, 0xBAE6FD, 0x0EA5E9, 0x075985, 0x0C4A6E, 0xFFFFFF],
        2: [0xFDF2F8, 0xFBCFE8, 0xF472B6, 0x9D174D, 0x500724, 0xFFF7ED],
        4: [0x1E1B4B, 0x3B82F6, 0x93C5FD, 0x1E3A8A, 0x0F172A, 0xE0E7FF],
        5: [0xFEF3C7, 0xFCD34D, 0xD97706, 0x78350F, 0x451A03, 0xFFFBEB],
    ]
    private struct Random {
        var state: UInt32
        init(_ seed: Int) { state = UInt32(truncatingIfNeeded: seed * 97 + 13) }
        mutating func next() -> Double {
            state &+= 0x6d2b79f5
            var value = (state ^ (state >> 15)) &* (1 | state)
            value = (value &+ ((value ^ (value >> 7)) &* (61 | value))) ^ value
            return Double(value ^ (value >> 14)) / 4_294_967_296
        }
    }
    private static func color(_ value: Int, _ alpha: Double = 1) -> CGColor {
        CGColor(
            srgbRed: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255, alpha: alpha)
    }
    private static func mix(_ a: Int, _ b: Int, _ t: Double) -> Int {
        [16, 8, 0].reduce(0) { value, shift in
            let from = Double((a >> shift) & 255), to = Double((b >> shift) & 255)
            return value | (Int((from + (to - from) * t).rounded()) << shift)
        }
    }
    /// Call during packaging or once before opening the gallery, never in draw.
    /// Existing authored files are reused; no network or JavaScript runtime.
    public static func images(in directory: URL) throws -> [String] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try specimens.map { specimen in
            let destination = directory.appendingPathComponent(specimen.filename)
            if !FileManager.default.fileExists(atPath: destination.path) {
                try generate(specimen, to: destination)
            }
            return destination.path
        }
    }
    private static func generate(_ specimen: Specimen, to destination: URL) throws {
        let w = 900.0, h = 450.0
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard
            let context = CGContext(
                data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8,
                bytesPerRow: Int(w) * 4,
                space: space,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue),
            let palette = palettes[specimen.palette]
        else { throw GenerationError.bitmap }
        context.translateBy(x: 0, y: h)
        context.scaleBy(x: 1, y: -1)
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        context.clip(to: bounds)
        func linear(_ colors: [CGColor], from: CGPoint, to: CGPoint, in frame: CGRect) throws {
            guard
                let gradient = CGGradient(
                    colorsSpace: space, colors: colors as CFArray, locations: nil)
            else { throw GenerationError.gradient }
            context.saveGState()
            context.clip(to: frame)
            context.drawLinearGradient(gradient, start: from, end: to, options: [])
            context.restoreGState()
        }
        func radial(_ colors: [CGColor], locations: [CGFloat], center: CGPoint, radius: Double)
            throws
        {
            guard
                let gradient = CGGradient(
                    colorsSpace: space, colors: colors as CFArray, locations: locations)
            else { throw GenerationError.gradient }
            context.drawRadialGradient(
                gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius,
                options: [])
        }
        try linear(
            [color(palette[0]), color(palette[1])], from: .zero, to: CGPoint(x: 0, y: h), in: bounds
        )
        var random = Random(specimen.seed)
        if specimen.kind == "abstract" {
            for i in 0..<6 {
                let x = random.next() * w, y = random.next() * h,
                    radius = (0.25 + random.next() * 0.45) * max(w, h)
                let value = palette[2 + (i % 4)]
                try radial(
                    [color(value, 221.0 / 255), color(value, 0)], locations: [0, 1],
                    center: CGPoint(x: x, y: y), radius: radius)
            }
        } else {
            let sunY = h * (0.25 + random.next() * 0.2), sunX = w * (0.2 + random.next() * 0.6)
            try radial(
                [238.0, 204, 85, 0].map { color(palette[5], $0 / 255) },
                locations: [0, 0.12, 0.13, 1], center: CGPoint(x: sunX, y: sunY), radius: w * 0.5)
            switch specimen.kind {
            case "mountains":
                for layer in 0..<5 {
                    let t = Double(layer) / 4
                    context.setFillColor(color(mix(palette[2], palette[4], t)))
                    context.beginPath()
                    context.move(to: CGPoint(x: 0, y: h))
                    var y = h * (0.5 + t * 0.28)
                    for px in stride(from: 0.0, through: w, by: 6) {
                        y += (random.next() - 0.5) * 22 * (1 - t * 0.5)
                        y = max(h * (0.34 + t * 0.25), min(h * (0.66 + t * 0.25), y))
                        context.addLine(to: CGPoint(x: px, y: y))
                    }
                    context.addLine(to: CGPoint(x: w, y: h))
                    context.closePath()
                    context.fillPath()
                }
            case "dunes":
                for layer in 0..<5 {
                    let t = Double(layer) / 4
                    context.setFillColor(color(mix(palette[2], palette[4], t)))
                    context.beginPath()
                    context.move(to: CGPoint(x: 0, y: h))
                    let frequency = 0.004 + random.next() * 0.006, phase = random.next() * 6,
                        base = h * (0.55 + t * 0.1)
                    for px in stride(from: 0.0, through: w, by: 4) {
                        context.addLine(
                            to: CGPoint(
                                x: px,
                                y: base + sin(px * frequency + phase) * h * 0.05 + Double(layer) * h
                                    * 0.06))
                    }
                    context.addLine(to: CGPoint(x: w, y: h))
                    context.closePath()
                    context.fillPath()
                }
            case "sea":
                let horizon = h * 0.6
                try linear(
                    [color(palette[3]), color(palette[4])], from: CGPoint(x: 0, y: horizon),
                    to: CGPoint(x: 0, y: h),
                    in: CGRect(x: 0, y: horizon, width: w, height: h - horizon))
                context.setFillColor(color(palette[5], 102.0 / 255))
                for i in 0..<26 {
                    let y = horizon + pow(Double(i) / 26, 1.5) * (h - horizon)
                    let width = (1 - Double(i) / 30) * w * 0.25 * (0.5 + random.next())
                    let x = sunX - width / 2 + (random.next() - 0.5) * 20
                    context.fill(CGRect(x: x, y: y, width: width, height: 1.5 + Double(i) * 0.12))
                }
            case "city":
                var x = 0.0
                while x < w {
                    let width = 14 + random.next() * 36, height = h * (0.18 + random.next() * 0.45)
                    context.setFillColor(color(mix(palette[3], palette[4], random.next() * 0.6)))
                    context.fill(CGRect(x: x, y: h - height, width: width, height: height))
                    context.setFillColor(color(palette[5], 170.0 / 255))
                    var y = h - height + 6
                    while y < h - 6 {
                        var windowX = x + 4
                        while windowX < x + width - 4 {
                            if random.next() < 0.35 {
                                context.fill(CGRect(x: windowX, y: y, width: 3, height: 4))
                            }
                            windowX += 7
                        }
                        y += 9
                    }
                    x += width + 2
                }
            default: break
            }
        }
        guard let image = context.makeImage() else { throw GenerationError.image }
        let bytes = NSMutableData()
        guard
            let encoder = CGImageDestinationCreateWithData(
                bytes as CFMutableData, UTType.png.identifier as CFString, 1, nil)
        else { throw GenerationError.encoding }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else { throw GenerationError.encoding }
        try (bytes as Data).write(to: destination, options: .atomic)
    }
}
