import Foundation
import UniformTypeIdentifiers
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// One serial worker owns source-art preparation and file/PNG processing.
/// All results are immutable values; the UI host acknowledges live generations
/// before adopting them. This actor never creates a panel or accesses input.
actor UILibraryMediaAssetOwner {
    private var artwork = UIMediaArtworkCache()
    enum Choice: Sendable {
        case ready(UILibraryMediaImageIO.Photo)
        case failure(UIAvatarCropper.Failure)
    }

    func prepare(_ recipe: UIMediaArtwork.Recipe) -> ImagePreviewPixels? { artwork.prepare(recipe) }

    func choose(_ url: URL, limits: UIAvatarCropper.Limits) -> Choice {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let properties = try url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
            let mime = properties.contentType?.preferredMIMEType
            guard mime?.hasPrefix("image/") == true else { return .failure(.notImage) }
            if let size = properties.fileSize, size > limits.maxBytes {
                return .failure(.tooLarge(bytes: size, limit: limits.maxBytes))
            }
            guard limits.maxBytes >= 0, limits.maxBytes < Int.max else {
                return .failure(.unreadable)
            }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            var bytes = Data()
            // A file may change after stat. Read at most limit+1 bytes, rather
            // than allocating an arbitrarily large Data from the chosen URL.
            while bytes.count <= limits.maxBytes {
                let count = min(65_536, limits.maxBytes - bytes.count + 1)
                guard let chunk = try file.read(upToCount: count), !chunk.isEmpty else { break }
                bytes.append(chunk)
            }
            let photo = try UILibraryMediaImageIO.decode(
                bytes, isImage: true, maxBytes: limits.maxBytes, maxPixels: limits.maxPixels,
                maxAxis: limits.maxAxis)
            return .ready(photo)
        } catch let failure as UILibraryMediaImageIO.Failure {
            switch failure {
            case .notImage: return .failure(.notImage)
            case .tooLarge(let bytes, let limit):
                return .failure(.tooLarge(bytes: bytes, limit: limit))
            case .dimensions(let width, let height, let maxPixels):
                return .failure(.dimensions(width: width, height: height, maxPixels: maxPixels))
            case .unreadable: return .failure(.unreadable)
            }
        } catch { return .failure(.unreadable) }
    }

    func export(_ descriptor: UIAvatarCropper.CropDescriptor, photo: UILibraryMediaImageIO.Photo?)
        throws -> Data
    {
        let source: UILibraryMediaImageIO.Photo
        if let photo {
            source = photo
        } else if let pixels = artwork.pixels(forKey: descriptor.imageKey) {
            source = try UILibraryMediaImageIO.photo(pixels: pixels)
        } else {
            throw UILibraryMediaImageIO.Failure.unreadable
        }
        guard source.width == descriptor.naturalWidth, source.height == descriptor.naturalHeight
        else { throw UILibraryMediaImageIO.Failure.unreadable }
        return try UILibraryMediaImageIO.png(
            UILibraryMediaImageIO.crop(
                source, sourceRect: descriptor.sourceRect, outputPixels: descriptor.outputPixels,
                circular: descriptor.circularMask))
    }
}
