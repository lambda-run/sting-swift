import Foundation
import StingProtocol

/// Owns preference I/O off the UI actor. Merge edits against the latest file so
/// an open settings window cannot silently overwrite another editor's changes.
public actor SettingsFile<Document: Codable & Sendable> {
    public static var maximumBytes: Int { 1_048_576 }
    private let file: URL
    private let validate: @Sendable (Document) throws -> Void
    private var cachedData: Data?
    private var cachedDocument: Document?

    public init(file: URL, validate: @escaping @Sendable (Document) throws -> Void) {
        self.file = file
        self.validate = validate
    }

    public func load(orCreate initial: Document) throws -> Document {
        guard !FileManager.default.fileExists(atPath: file.path) else { return try read() }
        try write(initial)
        return initial
    }

    public func read() throws -> Document {
        let data = try readData()
        if data == cachedData, let cachedDocument { return cachedDocument }
        let document = try decode(data)
        cachedData = data
        cachedDocument = document
        return document
    }

    public func readData() throws -> Data {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.maximumBytes + 1) ?? Data()
        guard data.count <= Self.maximumBytes else {
            throw WorkspaceError.invalid("Settings file exceeds 1 MB")
        }
        return data
    }

    /// Explicit repair from the JSON editor; refuses to replace a file changed
    /// since the editor opened, even when the previous contents were invalid.
    public func repair(_ edited: Document, replacing original: Data) throws -> Document {
        guard try readData() == original else {
            throw WorkspaceError.invalid(
                "The settings file changed. Reopen the JSON editor before repairing it.")
        }
        try write(edited)
        return edited
    }

    public func merge(base: Document, edited: Document) throws -> Document {
        try validate(edited)
        let current = try read()
        let result = try Self.merged(base: base, edited: edited, current: current)
        try write(result)
        return result
    }

    public static func encoded(_ value: Document) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    private func decode(_ data: Data) throws -> Document {
        let document = try JSONDecoder().decode(Document.self, from: data)
        try validate(document)
        return document
    }
    public static func merged(base: Document, edited: Document, current: Document) throws
        -> Document
    {
        let merged = try mergeValue(
            base: object(base), edited: object(edited), current: object(current), path: [])
        let data = try JSONSerialization.data(withJSONObject: merged ?? [:], options: [.sortedKeys])
        return try JSONDecoder().decode(Document.self, from: data)
    }
    private static func object(_ value: Document) throws -> Any {
        try JSONSerialization.jsonObject(with: Self.encoded(value))
    }
    private func write(_ document: Document) throws {
        try validate(document)
        let data = try Self.encoded(document)
        guard data.count <= Self.maximumBytes else {
            throw WorkspaceError.invalid("Settings file exceeds 1 MB")
        }
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        cachedData = data
        cachedDocument = document
    }
    private static func equal(_ lhs: Any?, _ rhs: Any?) -> Bool {
        guard let lhs else { return rhs == nil }
        guard let rhs else { return false }
        return (lhs as? NSObject)?.isEqual(rhs) == true
    }
    private static func mergeValue(base: Any?, edited: Any?, current: Any?, path: [String]) throws
        -> Any?
    {
        if equal(base, edited) { return current }
        if equal(base, current) || equal(edited, current) { return edited }
        if let base = base as? [String: Any], let edited = edited as? [String: Any],
            let current = current as? [String: Any]
        {
            var result = current
            for key in Set(base.keys).union(edited.keys) {
                result[key] = try mergeValue(
                    base: base[key], edited: edited[key], current: current[key], path: path + [key])
            }
            return result
        }
        throw WorkspaceError.invalid(
            "Settings changed in another editor: \(path.joined(separator: ".")). Reload before saving this field."
        )
    }
}
