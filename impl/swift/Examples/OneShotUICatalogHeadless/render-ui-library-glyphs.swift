import Foundation
import CryptoKit
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal

extension HeadlessCatalogRenderer {
    private struct GlyphCellEvidence: Codable {
        let command: String
        let emoji, ascii: String
        let emojiLogicalRect, asciiLogicalRect: Rect
        let emojiPixelRect, asciiPixelRect: [Int]
        let emojiColoredPixels, emojiForegroundPixels, asciiColoredPixels,
            asciiForegroundPixels: Int
        let asciiRGBABytes: Int
        let asciiRGBASHA256: String
        let passesEmojiColor: Bool
    }
    private struct GlyphImageEvidence: Codable {
        let file, textInk: String
        let scale: Double
        let logicalWidth, logicalHeight, pixelWidth, pixelHeight: Int
        let sourceAlphaInfo, sourceByteOrder: String
        let sourceBytesPerRow: Int
        let cacheMissesOnRepeat: Int
        let cells: [GlyphCellEvidence]
    }
    private struct GlyphEvidence: Codable {
        let offscreen: Bool
        let emoji, ascii: String
        let fontSize: Double
        let colorChannelSpreadThreshold, alphaThreshold, minimumColoredPixels: Int
        let canonicalFormat, asciiComparison: String
        let images: [GlyphImageEvidence]
        let failures: [String]
    }
    private struct GlyphFixtureFailure: Error, CustomStringConvertible { let description: String }

    /// A small pixel regression for preserving intrinsic Apple Color Emoji
    /// color through the three plain-text renderer paths. Writes every image
    /// and its evidence before reporting an emoji threshold regression.
    @MainActor static func renderGlyphs(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let logicalWidth = 600, logicalHeight = 264, fontSize = 24.0, emoji = "👍2",
            ascii = "Text123"
        let renderer = try MetalRenderer(device: device, resolveInk: { $0 })
        renderer.backdropBlurRadius = 0
        var reports: [GlyphImageEvidence] = [], failures: [String] = []
        for whiteInk in [true, false] {
            for scale in [1.0, 2.0] {
                let value = whiteInk ? 1.0 : 0.0, background = whiteInk ? 0.0 : 1.0
                // Literal RGB is intentional: no theme roles, CSS, or palette
                // resolver can influence this color-glyph regression.
                let ink = Ink(value, value, value, 1),
                    paper = Ink(background, background, background, 1)
                var commands: [DrawCommand] = [
                    .fill(Rect(0, 0, Double(logicalWidth), Double(logicalHeight)), paper)
                ]
                let rows = [("text", 20.0), ("centerText", 100.0), ("rightText", 180.0)]
                for (kind, y) in rows {
                    let e = Rect(20, y, 240, 64), a = Rect(320, y, 240, 64)
                    switch kind {
                    case "text":
                        commands.append(.text(e, emoji, fontSize, ink, false))
                        commands.append(.text(a, ascii, fontSize, ink, false))
                    case "centerText":
                        commands.append(.centerText(e, emoji, fontSize, ink, false))
                        commands.append(.centerText(a, ascii, fontSize, ink, false))
                    default:
                        commands.append(.rightText(e, emoji, fontSize, ink, false))
                        commands.append(.rightText(a, ascii, fontSize, ink, false))
                    }
                }
                renderer.commands = commands
                let image = try renderer.image(
                    size: CGSize(width: Double(logicalWidth), height: Double(logicalHeight)),
                    scale: scale)
                let rasterizations = renderer.textRasterizationCount
                _ = try renderer.image(
                    size: CGSize(width: Double(logicalWidth), height: Double(logicalHeight)),
                    scale: scale)
                let cacheMisses = renderer.textRasterizationCount - rasterizations
                if cacheMisses != 0 {
                    failures.append("Unchanged glyph frame rasterized \(cacheMisses) textures")
                }
                let pixels = try GlyphPixels(image)
                let name = "glyphs-\(whiteInk ? "white":"black")-\(Int(scale))x.png"
                guard
                    let destination = CGImageDestinationCreateWithURL(
                        output.appendingPathComponent(name) as CFURL,
                        UTType.png.identifier as CFString, 1, nil)
                else {
                    throw GlyphFixtureFailure(description: "Cannot create glyph PNG destination")
                }
                CGImageDestinationAddImage(destination, image, nil)
                guard CGImageDestinationFinalize(destination) else {
                    throw GlyphFixtureFailure(description: "Cannot write glyph PNG")
                }
                var cells: [GlyphCellEvidence] = []
                for (kind, y) in rows {
                    let e = Rect(20, y, 240, 64), a = Rect(320, y, 240, 64)
                    let emojiCrop = pixels.crop(e, scale: scale),
                        asciiCrop = pixels.crop(a, scale: scale)
                    let emojiCounts = GlyphPixels.count(emojiCrop.bytes, background: background),
                        asciiCounts = GlyphPixels.count(asciiCrop.bytes, background: background)
                    let passed = emojiCounts.colored >= 3
                    if !passed {
                        failures.append(
                            "\(name): \(kind) emoji has \(emojiCounts.colored) colored pixels (expected >=3)"
                        )
                    }
                    cells.append(
                        .init(
                            command: kind, emoji: emoji, ascii: ascii, emojiLogicalRect: e,
                            asciiLogicalRect: a, emojiPixelRect: emojiCrop.bounds,
                            asciiPixelRect: asciiCrop.bounds,
                            emojiColoredPixels: emojiCounts.colored,
                            emojiForegroundPixels: emojiCounts.foreground,
                            asciiColoredPixels: asciiCounts.colored,
                            asciiForegroundPixels: asciiCounts.foreground,
                            asciiRGBABytes: asciiCrop.bytes.count,
                            asciiRGBASHA256: SHA256.hash(data: Data(asciiCrop.bytes)).map {
                                String(format: "%02x", $0)
                            }.joined(), passesEmojiColor: passed))
                }
                reports.append(
                    .init(
                        file: name,
                        textInk: whiteInk
                            ? "literal white on literal black" : "literal black on literal white",
                        scale: scale, logicalWidth: logicalWidth, logicalHeight: logicalHeight,
                        pixelWidth: image.width, pixelHeight: image.height,
                        sourceAlphaInfo: pixels.alphaDescription,
                        sourceByteOrder: pixels.byteOrderDescription,
                        sourceBytesPerRow: image.bytesPerRow, cacheMissesOnRepeat: cacheMisses,
                        cells: cells))
            }
        }
        let viewport = CGSize(width: Double(logicalWidth), height: Double(logicalHeight))
        let left = DrawCommand.text(
            Rect(20, 20, 240, 64), "Clipped left glyphs", fontSize, Ink(1, 1, 1), false)
        let right = DrawCommand.rightText(
            Rect(320, 20, 240, 64), "Clipped right glyphs", fontSize, Ink(1, 1, 1), false)
        let rasterizations = renderer.textRasterizationCount
        renderer.commands = [
            .clipRounded(Rect(0, 0, Double(logicalWidth), Double(logicalHeight)), 20),
            .clip(Rect(0, 120, Double(logicalWidth), 64)), left, right, .unclip, .unclip,
        ]
        _ = try renderer.image(size: viewport, scale: 2)
        if renderer.textRasterizationCount != rasterizations {
            failures.append("Fully clipped text rasterized glyphs")
        }
        renderer.commands = [left, right]
        _ = try renderer.image(size: viewport, scale: 2)
        if renderer.textRasterizationCount != rasterizations + 2 {
            failures.append("Newly visible text did not rasterize both glyph textures")
        }
        let report = GlyphEvidence(
            offscreen: true, emoji: emoji, ascii: ascii, fontSize: fontSize,
            colorChannelSpreadThreshold: 40, alphaThreshold: 200, minimumColoredPixels: 3,
            canonicalFormat:
                "Top-to-bottom tightly packed RGBA8 premultiplied, decoded from CGImage bitmapInfo/alphaInfo and source row stride",
            asciiComparison:
                "Compare asciiRGBASHA256 and asciiRGBABytes for each matching file/command before and after the renderer change; crop bounds are in PNG pixels.",
            images: reports, failures: failures)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(report).write(
            to: output.appendingPathComponent("glyphs-fixtures.json"), options: .atomic)
        guard failures.isEmpty else {
            throw GlyphFixtureFailure(
                description: "Color glyph regression; all4 PNGs and JSON evidence were written. "
                    + failures.joined(separator: "; "))
        }
        print(
            "Passed intrinsic-color glyph checks in text/centerText/rightText at1x/2x with literal white/black ink; wrote4 offscreen PNGs and JSON."
        )
    }

    private struct GlyphPixels {
        let bytes: [UInt8], width, height: Int
        let alphaDescription, byteOrderDescription: String
        init(_ image: CGImage) throws {
            guard image.bitsPerComponent == 8, image.bitsPerPixel == 32,
                image.bytesPerRow >= image.width * 4, let provider = image.dataProvider?.data
            else { throw GlyphFixtureFailure(description: "Unexpected glyph image pixel storage") }
            let raw = Array(provider as Data), rowBytes = image.bytesPerRow
            guard raw.count >= rowBytes * image.height else {
                throw GlyphFixtureFailure(description: "Truncated glyph image pixel storage")
            }
            let order = image.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue
            let little = order == CGBitmapInfo.byteOrder32Little.rawValue,
                big = order == CGBitmapInfo.byteOrder32Big.rawValue
            guard little || big else {
                throw GlyphFixtureFailure(
                    description: "Glyph image must declare explicit32-bit pixel byte order")
            }
            let offsets: [Int]
            switch image.alphaInfo {
            case .premultipliedFirst:
                // Logical ARGB -> little-endian memory BGRA, big-endian ARGB.
                offsets = little ? [2, 1, 0, 3] : [1, 2, 3, 0]
                alphaDescription = "premultipliedFirst"
            case .premultipliedLast:
                // Logical RGBA -> little-endian memory ABGR, big-endian RGBA.
                offsets = little ? [3, 2, 1, 0] : [0, 1, 2, 3]
                alphaDescription = "premultipliedLast"
            default:
                throw GlyphFixtureFailure(
                    description: "Glyph image requires known premultiplied alpha")
            }
            byteOrderDescription = little ? "byteOrder32Little" : "byteOrder32Big"
            let w = image.width, h = image.height
            width = w
            height = h
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            // Preserve provider scanline order, exactly as CGImage/PNG encode
            // it, without a Quartz coordinate flip or implicit color conversion.
            for y in 0..<h {
                for x in 0..<w {
                    let source = y * rowBytes + x * 4, target = (y * w + x) * 4
                    for channel in 0..<4 { rgba[target + channel] = raw[source + offsets[channel]] }
                }
            }
            bytes = rgba
        }
        func crop(_ rect: Rect, scale: Double) -> (bytes: [UInt8], bounds: [Int]) {
            let left = max(0, min(width, Int(floor(rect.x * scale)))),
                top = max(0, min(height, Int(floor(rect.y * scale))))
            let right = max(left, min(width, Int(ceil((rect.x + rect.width) * scale)))),
                bottom = max(top, min(height, Int(ceil((rect.y + rect.height) * scale))))
            var result: [UInt8] = []
            result.reserveCapacity((right - left) * (bottom - top) * 4)
            for y in top..<bottom {
                let start = (y * width + left) * 4
                result.append(contentsOf: bytes[start..<(start + (right - left) * 4)])
            }
            return (result, [left, top, right - left, bottom - top])
        }
        static func count(_ rgba: [UInt8], background: Double) -> (colored: Int, foreground: Int) {
            var colored = 0, foreground = 0
            let paper = Int((background * 255).rounded())
            for i in stride(from: 0, to: rgba.count, by: 4) {
                let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2]),
                    a = Int(rgba[i + 3])
                if a > 200, max(r, max(g, b)) - min(r, min(g, b)) > 40 { colored += 1 }
                if a > 200, max(abs(r - paper), max(abs(g - paper), abs(b - paper))) > 20 {
                    foreground += 1
                }
            }
            return (colored, foreground)
        }
    }
}
