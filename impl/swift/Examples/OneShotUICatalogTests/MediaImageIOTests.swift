import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct MediaImageIOTests {
    private func source(width: Int = 4, height: Int = 4, orientation: Int = 1) throws -> Data {
        var bytes = Data()
        for y in 0..<height {
            for x in 0..<width {
                bytes.append(contentsOf: [
                    UInt8(x * 200 / max(1, width - 1)), UInt8(y * 200 / max(1, height - 1)),
                    UInt8(40), 255,
                ])
            }
        }
        let provider = try #require(CGDataProvider(data: bytes as CFData))
        let image = try #require(
            CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: .init(
                    rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                        | CGBitmapInfo.byteOrder32Big.rawValue), provider: provider, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent))
        let output = try #require(CFDataCreateMutable(nil, 0))
        let destination = try #require(
            CGImageDestinationCreateWithData(output, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(
            destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    @Test func chosenImageChecksMimeSizeAndHeaderBeforeDecoding() throws {
        let bytes = try source(width: 4, height: 3)
        #expect(throws: UILibraryMediaImageIO.Failure.notImage) {
            try UILibraryMediaImageIO.decode(bytes, isImage: false, maxBytes: 0)
        }
        #expect(
            throws: UILibraryMediaImageIO.Failure.tooLarge(
                bytes: bytes.count, limit: bytes.count - 1)
        ) { try UILibraryMediaImageIO.decode(bytes, maxBytes: bytes.count - 1) }
        #expect(
            throws: UILibraryMediaImageIO.Failure.dimensions(width: 4, height: 3, maxPixels: 11)
        ) { try UILibraryMediaImageIO.decode(bytes, maxPixels: 11) }
        #expect(
            throws: UILibraryMediaImageIO.Failure.dimensions(
                width: 4, height: 3, maxPixels: 40_000_000)
        ) { try UILibraryMediaImageIO.decode(bytes, maxAxis: 3) }
        #expect(throws: UILibraryMediaImageIO.Failure.unreadable) {
            try UILibraryMediaImageIO.decode(Data("not an image".utf8))
        }
        let photo = try UILibraryMediaImageIO.decode(bytes, maxPixels: 12, maxAxis: 4)
        #expect(photo.width == 4 && photo.height == 3 && photo.preview.bytes.count == 4 * 3 * 4)
    }

    @Test func orientationCorrectionKeepsNaturalDimensionsAndPreviewAligned() throws {
        let photo = try UILibraryMediaImageIO.decode(source(width: 4, height: 2, orientation: 6))
        #expect(photo.width == 2 && photo.height == 4)
        #expect(photo.preview.width == 2 && photo.preview.height == 4)
    }

    @Test func cropUsesFractionalOriginalCoordinatesAndProducesTransparentCirclePNG() throws {
        let photo = try UILibraryMediaImageIO.decode(source())
        let square = try UILibraryMediaImageIO.crop(
            photo, sourceRect: Rect(1, 0, 2, 2), outputPixels: 32, circular: false)
        let circle = try UILibraryMediaImageIO.crop(
            photo, sourceRect: Rect(0.5, 0.25, 2, 2), outputPixels: 256)
        #expect(square.width == 32 && square.height == 32)
        // The top-half crop must preserve the source's small green coordinates;
        // an inverted crop would instead sample the bottom-half green values.
        let green = Array(stride(from: 1, to: square.bytes.count, by: 4)).map {
            Int(square.bytes[$0])
        }
        #expect(green.max() ?? 255 < 130)
        #expect(circle.bytes[3] == 0 && circle.bytes[(128 * 256 + 128) * 4 + 3] == 255)
        let png = try UILibraryMediaImageIO.png(circle)
        #expect(Array(png.prefix(8)) == [137, 80, 78, 71, 13, 10, 26, 10])
        let decoded = try UILibraryMediaImageIO.decode(png)
        #expect(decoded.width == 256 && decoded.height == 256)
        #expect(decoded.preview.bytes[3] == 0)
    }

    @Test func invalidCropCannotAllocateOrEncodeUnboundedOutput() throws {
        let photo = try UILibraryMediaImageIO.decode(source())
        for rect in [Rect(.nan, 0, 1, 1), Rect(-1, 0, 2, 2), Rect(0, 0, 5, 4), Rect(0, 0, 0, 1)] {
            #expect(throws: UILibraryMediaImageIO.Failure.unreadable) {
                try UILibraryMediaImageIO.crop(photo, sourceRect: rect)
            }
        }
        #expect(throws: UILibraryMediaImageIO.Failure.unreadable) {
            try UILibraryMediaImageIO.crop(
                photo, sourceRect: Rect(0, 0, 4, 4), outputPixels: Int.max)
        }
        #expect(throws: UILibraryMediaImageIO.Failure.unreadable) {
            try UILibraryMediaImageIO.png(.init(bytes: Data(), width: Int.max, height: 1))
        }
    }
}
