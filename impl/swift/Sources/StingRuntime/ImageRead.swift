import Foundation
import StingProtocol
#if canImport(ImageIO)
    import ImageIO
    import UniformTypeIdentifiers
#endif

enum ImageRead {
    private enum Policy {
        static let maximumSourceBytes = 20 * 1024 * 1024
        static let maximumPayloadBytes = 512 * 1024
        static let maximumThumbnailEdge = 1568
    }
    static let extensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp",
    ]
    static func read(path: String) throws -> ModelImage {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Policy.maximumSourceBytes + 1) ?? Data()
        guard data.count <= Policy.maximumSourceBytes else {
            throw WorkspaceError.invalid("Image exceeds the 20 MiB reading limit.")
        }
        #if canImport(ImageIO)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: Policy.maximumThumbnailEdge,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                    ] as CFDictionary)
            else { throw WorkspaceError.invalid("This image could not be decoded.") }
            let png = NSMutableData()
            if let destination = CGImageDestinationCreateWithData(
                png, UTType.png.identifier as CFString, 1, nil)
            {
                CGImageDestinationAddImage(destination, image, nil)
                if CGImageDestinationFinalize(destination), png.length <= Policy.maximumPayloadBytes
                {
                    return ModelImage(mediaType: "image/png", data: png as Data, path: path)
                }
            }
            for quality in [0.85, 0.65, 0.4, 0.2] {
                let output = NSMutableData()
                guard
                    let destination = CGImageDestinationCreateWithData(
                        output, UTType.jpeg.identifier as CFString, 1, nil)
                else { continue }
                CGImageDestinationAddImage(
                    destination, image,
                    [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                if CGImageDestinationFinalize(destination),
                    output.length <= Policy.maximumPayloadBytes
                {
                    return ModelImage(mediaType: "image/jpeg", data: output as Data, path: path)
                }
            }
            throw WorkspaceError.invalid("Image could not be reduced to the preview size limit.")
        #else
            let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
            let types = [
                "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
                "webp": "image/webp",
            ]
            guard let type = types[ext], data.count <= Policy.maximumPayloadBytes else {
                throw WorkspaceError.invalid(
                    "Use a PNG, JPEG, GIF or WebP image smaller than 512 KiB on this host.")
            }
            return ModelImage(mediaType: type, data: data, path: path)
        #endif
    }
}
