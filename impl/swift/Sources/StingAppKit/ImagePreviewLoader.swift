import Foundation
import AppKit
import ImageIO
import CoreGraphics
import StingRender

package struct ImageFileVersion: Equatable, Sendable {
    package let size: UInt64
    package let modified: Double
    package let file: UInt64
    package init(inlineData: Data) {
        size = UInt64(inlineData.count)
        modified = 0
        file = 0
    }
    package init(_ path: String) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        file = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    }
}
package struct DecodedImagePreview: Sendable {
    package let pixels: ImagePreviewPixels
    package let width, height: Int
    package let version: ImageFileVersion
}
package enum ImagePreviewLoad: Sendable {
    case unchanged
    case ready(DecodedImagePreview)
    case failure(String)
}

package enum ImagePreviewLoader {
    /// ImageIO makes a bounded thumbnail without decoding a full-size source
    /// bitmap. Source decoding and orientation transforms run off the UI actor.
    package static func load(_ path: String, version: ImageFileVersion? = nil) -> ImagePreviewLoad {
        do {
            if path.hasPrefix(SVGPreviewSource.prefix)
                || URL(fileURLWithPath: path).pathExtension.lowercased() == "svg"
            {
                let data: Data
                let current: ImageFileVersion
                if path.hasPrefix(SVGPreviewSource.prefix) {
                    guard let decoded = SVGPreviewSource.decode(path) else {
                        return .failure("This SVG could not be read.")
                    }
                    data = decoded
                    current = ImageFileVersion(inlineData: data)
                } else {
                    current = try ImageFileVersion(path)
                    guard current.size <= 2_000_000 else {
                        return .failure("This SVG is too large to preview.")
                    }
                    data = try Data(contentsOf: URL(fileURLWithPath: path))
                }
                if current == version { return .unchanged }
                guard let image = NSImage(data: data), image.size.width.isFinite,
                    image.size.height.isFinite,
                    image.size.width > 0, image.size.height > 0
                else { return .failure("This SVG could not be rendered.") }
                // SVG is vector content: rasterize to the preview's bounded
                // resolution even when its intrinsic size is a small icon.
                let scale = 2048 / max(image.size.width, image.size.height)
                let width = max(1, Int(image.size.width * scale)),
                    height = max(1, Int(image.size.height * scale))
                guard
                    let bitmap = NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                        colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32),
                    let context = NSGraphicsContext(bitmapImageRep: bitmap)
                else { return .failure("This SVG could not be prepared.") }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                context.cgContext.clear(CGRect(x: 0, y: 0, width: width, height: height))
                image.draw(
                    in: NSRect(x: 0, y: 0, width: width, height: height), from: .zero,
                    operation: .copy, fraction: 1)
                NSGraphicsContext.restoreGraphicsState()
                guard let pixels = bitmap.bitmapData else {
                    return .failure("This SVG could not be prepared.")
                }
                if !path.hasPrefix(SVGPreviewSource.prefix), try ImageFileVersion(path) != current {
                    return .failure("The SVG changed while being read. Try again.")
                }
                let naturalWidth =
                    image.size.width < Double(Int.max / 2) ? max(1, Int(image.size.width)) : width
                let naturalHeight =
                    image.size.height < Double(Int.max / 2)
                    ? max(1, Int(image.size.height)) : height
                return .ready(
                    .init(
                        pixels: .init(
                            bytes: Data(bytes: pixels, count: width * height * 4), width: width,
                            height: height), width: naturalWidth, height: naturalHeight,
                        version: current))
            }
            let current = try ImageFileVersion(path)
            if current == version { return .unchanged }
            guard
                let source = CGImageSourceCreateWithURL(
                    URL(fileURLWithPath: path) as CFURL,
                    [kCGImageSourceShouldCache: false] as CFDictionary),
                let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                let height = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, width > 0,
                height > 0,
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 2048,
                        kCGImageSourceShouldCacheImmediately: true,
                    ] as CFDictionary)
            else {
                return .failure(
                    "This file could not be decoded as an image. Check the file and try again.")
            }
            guard
                let context = CGContext(
                    data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                let bytes = context.data
            else {
                return .failure("There isn’t enough memory to prepare this image.")
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard try ImageFileVersion(path) == current else {
                return .failure(
                    "The image changed while it was being read. Try again to load the current file."
                )
            }
            let orientation = (info[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            let swapped = [5, 6, 7, 8].contains(orientation)
            return .ready(
                .init(
                    pixels: .init(
                        bytes: Data(bytes: bytes, count: context.bytesPerRow * image.height),
                        width: image.width, height: image.height),
                    width: swapped ? height : width, height: swapped ? width : height,
                    version: current))
        } catch { return .failure(error.localizedDescription) }
    }
}
