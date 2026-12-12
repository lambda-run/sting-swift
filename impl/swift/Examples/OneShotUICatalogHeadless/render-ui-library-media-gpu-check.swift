import Foundation
import CoreGraphics
import Metal
import ImageIO
@testable import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private struct MediaGPUFailure: Error, CustomStringConvertible { let description: String }
    private struct MediaGPUSample: Codable {
        let name: String, x, y: Int, expected, actual: [Int], maximumByteError: Int
    }
    private struct MediaGPUCounters: Codable, Equatable {
        let renders, allocations, layerGlyphs, rootGlyphs: Int
        @MainActor init(_ renderer: MetalRenderer) {
            renders = renderer.drawingLayerRenderCount
            allocations = renderer.drawingLayerAllocationCount
            layerGlyphs = renderer.drawingLayerTextRasterizationCount
            rootGlyphs = renderer.textRasterizationCount
        }
    }
    private struct MediaGPUProof: Codable {
        let sourceCommit, scope: String
        let readinessBefore, readinessAfter, warmPreviewReused, transparentCrop, cropPNGReadable,
            passed: Bool
        let samples: [MediaGPUSample], cold, warm: MediaGPUCounters, entranceScales: [Double],
            cropPixels: Int, cropPNGBytes: Int
    }
    private struct MediaRGBA {
        static let bitmapInfo =
            CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let flip: Bool
        init() throws {
            let known: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 0, 255]
            guard let provider = CGDataProvider(data: Data(known) as CFData),
                let image = CGImage(
                    width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo(rawValue: Self.bitmapInfo), provider: provider,
                    decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            else { throw MediaGPUFailure(description: "Media RGBA calibration image") }
            let actual = try Self.bytes(image)
            if actual == known {
                flip = false
            } else if actual == Array(known[8..<16]) + Array(known[0..<8]) {
                flip = true
            } else {
                throw MediaGPUFailure(
                    description: "Unexpected RGBA calibration channels/orientation")
            }
        }
        func normalize(_ image: CGImage) throws -> [UInt8] {
            let bytes = try Self.bytes(image)
            guard flip else { return bytes }
            let stride = image.width * 4
            var result = [UInt8](repeating: 0, count: bytes.count)
            for y in 0..<image.height {
                let from = (image.height - 1 - y) * stride, to = y * stride
                result.replaceSubrange(to..<(to + stride), with: bytes[from..<(from + stride)])
            }
            return result
        }
        private static func bytes(_ image: CGImage) throws -> [UInt8] {
            guard image.width > 0, image.height > 0, image.width <= 4096, image.height <= 4096,
                let context = CGContext(
                    data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: bitmapInfo), let raw = context.data
            else { throw MediaGPUFailure(description: "Media RGBA context") }
            context.setBlendMode(.copy)
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let source = UnsafeBufferPointer(
                start: raw.assumingMemoryBound(to: UInt8.self),
                count: context.bytesPerRow * image.height)
            var bytes: [UInt8] = []
            bytes.reserveCapacity(image.width * image.height * 4)
            for y in 0..<image.height {
                let from = y * context.bytesPerRow
                bytes.append(contentsOf: source[from..<(from + image.width * 4)])
            }
            return bytes
        }
    }
    /// Parent-invoked private-texture checks only. No views, windows, native
    /// events, panels, application activation, cursor or desktop APIs.
    @MainActor static func checkMediaPreparedImages(device: MTLDevice, proofURL: URL) throws {
        let renderer = try MetalRenderer(device: device), rgba = try MediaRGBA(),
            key = "fixture.media.rgba-orientation.v1"
        var bytes = [UInt8](repeating: 0, count: 8 * 8 * 4)
        for y in 0..<8 {
            for x in 0..<8 {
                let color: [UInt8] =
                    y < 4
                    ? (x < 4 ? [128, 0, 0, 128] : [0, 255, 0, 255])
                    : (x < 4 ? [0, 0, 255, 255] : [0, 0, 0, 0])
                let offset = (y * 8 + x) * 4
                bytes.replaceSubrange(offset..<(offset + 4), with: color)
            }
        }
        let pixels = ImagePreviewPixels(bytes: Data(bytes), width: 8, height: 8),
            before = renderer.hasPreparedImage(key)
        renderer.prepareImage(pixels, key: key)
        let after = renderer.hasPreparedImage(key)
        guard !before, after else {
            throw MediaGPUFailure(
                description: "Prepared-image readiness was not proven by actual upload")
        }
        renderer.commands = [.preparedImage(Rect(0, 0, 8, 8), key, 1)]
        let image = try renderer.image(size: CGSize(width: 8, height: 8), scale: 1),
            actual = try rgba.normalize(image), tolerance = 2
        var samples: [MediaGPUSample] = []
        for (name, x, y, expected) in [
            ("top-left premultiplied red", 1, 1, [128, 0, 0, 128]),
            ("top-right green", 6, 1, [0, 255, 0, 255]),
            ("bottom-left blue", 1, 6, [0, 0, 255, 255]),
            ("bottom-right transparent", 6, 6, [0, 0, 0, 0]),
        ] {
            let offset = (y * 8 + x) * 4, value = (0..<4).map { Int(actual[offset + $0]) },
                error = zip(value, expected).map { abs($0.0 - $0.1) }.max() ?? 0
            samples.append(
                .init(
                    name: name, x: x, y: y, expected: expected, actual: value,
                    maximumByteError: error))
            guard error <= tolerance else {
                throw MediaGPUFailure(
                    description: "Prepared-image orientation/alpha mismatch: " + name)
            }
        }
        var model = UIAvatarCropper(imageKey: key, naturalWidth: 8, naturalHeight: 8)
        model.prepare(
            in: Rect(20, 20, 560, 250), viewport: Rect(0, 0, 600, 300), at: 0, reducedMotion: true)
        @MainActor func renderPreview() throws {
            var list = DrawingList<ControlAction>(width: 600, height: 300)
            model.draw(id: "fixture.avatar.warm", into: &list)
            _ = try JSONEncoder().encode(list)
            renderer.commands = list.commands
            _ = try renderer.image(size: CGSize(width: 600, height: 300), scale: 1)
        }
        try renderPreview()
        let cold = MediaGPUCounters(renderer), revision = model.contentRevision
        model.advance(at: 1, visible: true, reducedMotion: false)
        guard let request = model.choose(at: 1),
            model.completeChoice(request, imageKey: key, naturalWidth: 8, naturalHeight: 8, at: 1)
        else {
            throw MediaGPUFailure(description: "Actual generation-keyed image replacement failed")
        }
        var scales: [Double] = []
        for time in [1.0, 1.05, 1.12, 1.35] {
            model.advance(at: time, visible: true, reducedMotion: false)
            scales.append(model.presentationScale)
            try renderPreview()
        }
        let warm = MediaGPUCounters(renderer)
        guard cold == warm, model.contentRevision == revision, scales.first == 0.96,
            scales.last == 1
        else {
            throw MediaGPUFailure(
                description: "Pure entrance motion regenerated preview pixels/glyphs")
        }
        guard let descriptor = model.cropDescriptor else {
            throw MediaGPUFailure(description: "Crop descriptor missing")
        }
        let photo = try UILibraryMediaImageIO.photo(pixels: pixels),
            crop = try UILibraryMediaImageIO.crop(
                photo, sourceRect: descriptor.sourceRect, outputPixels: descriptor.outputPixels,
                circular: descriptor.circularMask), png = try UILibraryMediaImageIO.png(crop)
        let cropBytes = [UInt8](crop.bytes), side = crop.width,
            transparent = [0, side - 1, (side - 1) * side, side * side - 1].allSatisfy {
                cropBytes[$0 * 4 + 3] == 0
            },
            someOpaque = stride(from: 3, to: cropBytes.count, by: 4).contains {
                cropBytes[$0] > 200
            }
        guard crop.width == 256, crop.height == 256, transparent, someOpaque,
            let source = CGImageSourceCreateWithData(png as CFData, nil),
            let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil), decoded.width == 256,
            decoded.height == 256
        else { throw MediaGPUFailure(description: "Transparent256 PNG crop failed") }
        let proof = MediaGPUProof(
            sourceCommit: "83a885a0c3893547752ca8f33aea8c3add2ede92",
            scope:
                "Actual GPU RGBA upload/orientation/premultiplied alpha; cached96 preview under pure entrance scale; source-pixel CPU transparent crop/PNG. No desktop/native chooser or browser JPEG equivalence.",
            readinessBefore: before, readinessAfter: after, warmPreviewReused: true,
            transparentCrop: transparent, cropPNGReadable: true, passed: true, samples: samples,
            cold: cold, warm: warm, entranceScales: scales, cropPixels: 256, cropPNGBytes: png.count
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(proof).write(to: proofURL, options: .atomic)
    }
}
