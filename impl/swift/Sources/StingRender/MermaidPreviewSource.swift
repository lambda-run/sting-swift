import Foundation

/// A bounded, immutable identity for native diagram presentation and copy state.
public enum MermaidPreviewSource {
    public static let prefix = "data:application/vnd.sting.mermaid;base64,"
    public static let maximumBytes = 32_768
    public static func encode(_ source: String) -> String? {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            source.utf8.count <= maximumBytes
        else { return nil }
        return prefix + Data(source.utf8).base64EncodedString()
    }
    public static func decode(_ marker: String) -> String? {
        guard marker.hasPrefix(prefix),
            marker.utf8.count <= prefix.utf8.count + (maximumBytes + 2) / 3 * 4,
            let data = Data(base64Encoded: String(marker.dropFirst(prefix.count))),
            data.count <= maximumBytes,
            let source = String(data: data, encoding: .utf8),
            !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return source
    }
}
