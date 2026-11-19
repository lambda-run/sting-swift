import Foundation

/// Stable, path-safe identity shared by the desktop importer and daemon writer.
public enum ConversationStorage {
    public static func directoryName(for id: String) -> String {
        "chat-"
            + Data(id.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
    }
}
