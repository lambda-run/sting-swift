import Foundation

public struct EditableDocument: Codable, Sendable {
    public let resourceID: String
    public let originalText: String
    public let path: String?
    public let encoding: TextEncoding
    public init(
        resourceID: String, originalText: String, path: String?, encoding: TextEncoding = .utf8
    ) {
        self.resourceID = resourceID
        self.originalText = originalText
        self.path = path
        self.encoding = encoding
    }
}
