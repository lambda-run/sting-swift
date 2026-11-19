import Foundation
import StingProtocol
import StingProviders

/// Synchronous primitives, invoked only through the bounded file-I/O queue.
enum FileDocuments {
    private enum Policy {
        static let editLimit = 4 * 1024 * 1024
        static let previewLimit = 64 * 1024
        static let tooLarge =
            "This file exceeds the 4 MiB editing limit. Open its hex preview or use an external editor."
        static let changed =
            "The file changed outside Sting. Your edit is kept open; reopen the file before saving."
        static let binaryLimit =
            "Hex editing is limited to complete files up to 4 MiB; byte insertion is not supported yet."
    }
    private static func read(_ path: String, limit: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        return try handle.read(upToCount: limit) ?? Data()
    }
    static func text(id: String, path: String) throws -> EditableDocument? {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory) else {
            throw WorkspaceError.invalid("This file no longer exists: \(path)")
        }
        guard !directory.boolValue else { return nil }
        let data = try read(path, limit: Policy.editLimit + 1)
        guard data.count <= Policy.editLimit else { throw WorkspaceError.invalid(Policy.tooLarge) }
        guard let (text, encoding) = TextEncoding.decode(data) else { return nil }
        return EditableDocument(resourceID: id, originalText: text, path: path, encoding: encoding)
    }
    static func binary(id: String, path: String) throws -> BinaryDocument {
        let total =
            try URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let data = try read(path, limit: Policy.editLimit)
        return BinaryDocument(
            resourceID: id, path: path, bytes: data, totalBytes: total,
            digest: ContentDigest.sha256Hex(data))
    }
    static func save(_ document: EditableDocument, text: String, path: String) throws
        -> EditableDocument
    {
        guard
            TextEncoding.decode(try read(path, limit: Policy.editLimit + 1))?.0
                == document.originalText
        else {
            throw WorkspaceError.invalid(Policy.changed)
        }
        try write(document.encoding.encode(text), to: URL(fileURLWithPath: path))
        return EditableDocument(
            resourceID: document.resourceID, originalText: text, path: path,
            encoding: document.encoding)
    }
    static func save(_ document: BinaryDocument, data: Data) throws -> BinaryDocument {
        guard document.isComplete, data.count == document.totalBytes else {
            throw WorkspaceError.invalid(Policy.binaryLimit)
        }
        let current = try binary(id: document.resourceID, path: document.path)
        guard current.digest == document.digest, current.totalBytes == document.totalBytes else {
            throw WorkspaceError.invalid(Policy.changed)
        }
        try write(data, to: URL(fileURLWithPath: document.path))
        return BinaryDocument(
            resourceID: document.resourceID, path: document.path, bytes: data,
            totalBytes: data.count, digest: ContentDigest.sha256Hex(data))
    }
    static func preview(_ path: String) throws -> (text: String?, truncated: Bool) {
        let data = try read(path, limit: Policy.previewLimit + 4),
            first = min(data.count, Policy.previewLimit)
        // Finish a UTF-8 scalar or UTF-16 surrogate crossing the soft byte limit.
        // Never discard invalid bytes to make a binary file look like text.
        for length in first...min(data.count, Policy.previewLimit + 3) {
            if let decoded = TextEncoding.decode(Data(data.prefix(length))) {
                return (decoded.0, data.count > length)
            }
        }
        return (nil, data.count > Policy.previewLimit)
    }
    private static func write(_ data: Data, to url: URL) throws {
        #if os(Linux)
            try AtomicFileWriter.writePreservingMode(data, to: url)
        #else
            try data.write(to: url, options: .atomic)
        #endif
    }
}
