import Foundation

/// Image bytes are carried separately from the textual tool summary on the wire.
public struct ModelImage: Sendable {
    public let mediaType: String
    public let data: Data
    public let path: String
    public init(mediaType: String, data: Data, path: String) {
        self.mediaType = mediaType
        self.data = data
        self.path = path
    }
    public var dataURL: String { "data:\(mediaType);base64,\(data.base64EncodedString())" }
    public var value: ActionValue {
        .object([
            "mediaType": .string(mediaType), "data": .string(data.base64EncodedString()),
            "path": .string(path),
        ])
    }
    public init?(result: ActionResult) {
        guard !result.isError, case .object(let content) = result.content,
            case .object(let image) = content["image"],
            let mediaType = image["mediaType"]?.string,
            ["image/png", "image/jpeg", "image/webp", "image/gif"].contains(mediaType),
            let encoded = image["data"]?.string, encoded.utf8.count <= 700_000,
            let data = Data(base64Encoded: encoded), !data.isEmpty
        else { return nil }
        self.init(mediaType: mediaType, data: data, path: image["path"]?.string ?? "")
    }
}
