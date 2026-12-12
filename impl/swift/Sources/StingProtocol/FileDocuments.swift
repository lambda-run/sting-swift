import Foundation

public enum TextEncoding: String, Codable, Sendable {
    case utf8, utf8BOM, utf16LE, utf16BE
    public static func decode(_ data: Data) -> (String, TextEncoding)? {
        let bytes = Array(data.prefix(3))
        if bytes.starts(with: [0xFF, 0xFE]),
            let text = String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
        {
            return (text, .utf16LE)
        }
        if bytes.starts(with: [0xFE, 0xFF]),
            let text = String(data: data.dropFirst(2), encoding: .utf16BigEndian)
        {
            return (text, .utf16BE)
        }
        let bom = bytes == [0xEF, 0xBB, 0xBF]
        guard let text = String(data: bom ? data.dropFirst(3) : data, encoding: .utf8),
            !text.unicodeScalars.contains(where: {
                ($0.value < 32 && ![9, 10, 13].contains($0.value))
            })
        else { return nil }
        return (text, bom ? .utf8BOM : .utf8)
    }
    public func encode(_ text: String) -> Data {
        switch self {
        case .utf8: return Data(text.utf8)
        case .utf8BOM: return Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)
        case .utf16LE: return Data([0xFF, 0xFE]) + (text.data(using: .utf16LittleEndian) ?? Data())
        case .utf16BE: return Data([0xFE, 0xFF]) + (text.data(using: .utf16BigEndian) ?? Data())
        }
    }
}
public struct BinaryDocument: Codable, Sendable {
    public let resourceID: String
    public let path: String
    public let bytes: Data
    public let totalBytes: Int
    public let digest: String
    public var isComplete: Bool { bytes.count == totalBytes }
    public init(resourceID: String, path: String, bytes: Data, totalBytes: Int, digest: String) {
        self.resourceID = resourceID
        self.path = path
        self.bytes = bytes
        self.totalBytes = totalBytes
        self.digest = digest
    }
}
