import StingRender
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import OneShotUI

/// CPU-only media boundary. Call on a worker, after a genuine choose request;
/// neither decoding nor PNG encoding belongs in a model or a drawing pass.
public enum UILibraryMediaImageIO {
    public struct Photo: Sendable {
        public let image: CGImage
        public let preview: ImagePreviewPixels
        public var width: Int { image.width }
        public var height: Int { image.height }
    }

    public enum Failure: Error, Equatable, Sendable {
        case notImage, tooLarge(bytes: Int, limit: Int), dimensions(
            width: Int, height: Int, maxPixels: Double), unreadable
    }

    public static func decode(
        _ data: Data, isImage: Bool = true, maxBytes: Int = 15 * 1024 * 1024,
        maxPixels: Double = 40_000_000, maxAxis: Int = 16_384
    ) throws -> Photo {
        guard maxBytes >= 0, maxPixels.isFinite, maxPixels > 0, maxAxis > 0 else {
            throw Failure.unreadable
        }
        guard isImage else { throw Failure.notImage }
        guard data.count <= maxBytes else {
            throw Failure.tooLarge(bytes: data.count, limit: maxBytes)
        }
        // The native chooser supplies the MIME/type decision above. ImageIO
        // then proves readable image content without requiring LaunchServices
        // type conformance, which is unavailable in some headless processes.
        guard
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) != nil
        else { throw Failure.unreadable }
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        else { throw Failure.unreadable }
        // Reject from the header before requesting any decoded pixels. Keep the
        // multiplication in Double so hostile integer dimensions cannot wrap.
        guard width > 0, height > 0, width <= maxAxis, height <= maxAxis,
            Double(width) * Double(height) <= maxPixels
        else {
            throw Failure.dimensions(width: width, height: height, maxPixels: maxPixels)
        }
        guard
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(width, height),
                    kCGImageSourceShouldCacheImmediately: true,
                ] as CFDictionary)
        else { throw Failure.unreadable }
        let scale = min(1, 2048 / Double(max(image.width, image.height)))
        let preview = try pixels(
            image, width: max(1, Int((Double(image.width) * scale).rounded())),
            height: max(1, Int((Double(image.height) * scale).rounded())))
        return Photo(image: image, preview: preview)
    }

    /// Source coordinates refer to the full, orientation-correct original.
    /// Keep that immutable image for export rather than magnifying its GPU
    /// preview, which can be smaller for a large chosen photo.
    public static func crop(
        _ photo: Photo, sourceRect: Rect, outputPixels: Int = 256, circular: Bool = true
    ) throws -> ImagePreviewPixels {
        guard
            [sourceRect.x, sourceRect.y, sourceRect.width, sourceRect.height].allSatisfy(
                \.isFinite),
            sourceRect.width > 0, sourceRect.height > 0,
            Rect(0, 0, Double(photo.width), Double(photo.height)).contains(
                sourceRect, tolerance: 0.000001),
            outputPixels > 0, outputPixels <= 2048
        else { throw Failure.unreadable }
        guard let context = context(width: outputPixels, height: outputPixels) else {
            throw Failure.unreadable
        }
        let output = CGRect(x: 0, y: 0, width: outputPixels, height: outputPixels)
        if circular {
            context.addEllipse(in: output)
            context.clip()
        }
        let scaleX = Double(outputPixels) / sourceRect.width,
            scaleY = Double(outputPixels) / sourceRect.height
        // CGImage coordinates start at its top left. Transform the entire image
        // so fractional crop coordinates are preserved instead of expanding an
        // integral CGImage.cropping rectangle and changing its centre.
        context.draw(
            photo.image,
            in: CGRect(
                x: -sourceRect.x * scaleX,
                y: (sourceRect.y + sourceRect.height - Double(photo.height)) * scaleY,
                width: Double(photo.width) * scaleX, height: Double(photo.height) * scaleY))
        return try snapshot(context)
    }

    public static func png(_ pixels: ImagePreviewPixels) throws -> Data {
        let image = try photo(pixels: pixels).image
        guard let data = CFDataCreateMutable(nil, 0),
            let destination = CGImageDestinationCreateWithData(
                data, UTType.png.identifier as CFString, 1, nil)
        else { throw Failure.unreadable }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure.unreadable }
        return data as Data
    }

    /// A source-generated artwork fixture is already bounded decoded data.
    /// Keep its original pixels available to the same crop/export path.
    public static func photo(pixels: ImagePreviewPixels) throws -> Photo {
        guard pixels.width > 0, pixels.height > 0, pixels.width <= 2048, pixels.height <= 2048,
            pixels.bytes.count == pixels.width * pixels.height * 4,
            let provider = CGDataProvider(data: pixels.bytes as CFData),
            let image = CGImage(
                width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: pixels.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: bitmapInfo,
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw Failure.unreadable }
        return Photo(image: image, preview: pixels)
    }

    private static let bitmapInfo = CGBitmapInfo(
        rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    )
    private static func context(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0, width <= 2048, height <= 2048 else { return nil }
        let result = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo.rawValue)
        result?.interpolationQuality = .high
        return result
    }
    private static func pixels(_ image: CGImage, width: Int, height: Int) throws
        -> ImagePreviewPixels
    {
        guard let context = context(width: width, height: height) else { throw Failure.unreadable }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return try snapshot(context)
    }
    private static func snapshot(_ context: CGContext) throws -> ImagePreviewPixels {
        guard let bytes = context.data, context.bytesPerRow == context.width * 4 else {
            throw Failure.unreadable
        }
        return .init(
            bytes: Data(bytes: bytes, count: context.bytesPerRow * context.height),
            width: context.width, height: context.height)
    }
}
