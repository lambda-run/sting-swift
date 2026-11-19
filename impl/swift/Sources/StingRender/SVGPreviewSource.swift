import Foundation

/// Inline SVG uses the existing asynchronous image pipeline without temporary files.
public enum SVGPreviewSource {
    public static let prefix = "data:image/svg+xml;base64,"
    public static func encode(_ source: String) -> String? {
        guard source.utf8.count <= 2_000_000, source.contains("<svg"),
            source.contains("</svg>")
                || source.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("/>")
        else { return nil }
        return prefix + Data(source.utf8).base64EncodedString()
    }
    public static func decode(_ source: String) -> Data? {
        guard source.hasPrefix(prefix), source.utf8.count <= 2_700_000 else { return nil }
        return Data(base64Encoded: String(source.dropFirst(prefix.count)))
    }
}
