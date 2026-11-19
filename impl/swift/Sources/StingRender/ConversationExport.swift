import Foundation
import StingProtocol

public enum ConversationExport {
    public enum Format: String, Sendable { case markdown = "md", json }
    public static func supports(_ node: ResourceNode) -> Bool {
        [.conversation, .agent].contains(node.content.kind) || node.execution?.isSession == true
    }
    public static func data(root: ResourceNode, snapshot: WorkspaceSnapshot, format: Format) throws -> Data {
        var roots = ConversationDocument.roots(in: snapshot)
        if !roots.contains(where: { $0.id == root.id }) { roots.append(root) }
        let document = ConversationDocument.make(root: root, snapshot: snapshot, roots: roots)
        if format == .json {
            let encoder = WireCodec.encoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(document)
        }
        var sections = ["# " + document.title]
        for message in document.messages {
            var parts = ["## " + message.role.rawValue.capitalized]
            for block in message.content {
                if let text = block.text { parts.append(text) }
                if let call = block.call {
                    let encoder = WireCodec.encoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    parts.append("### Tool call\n\n```json\n" + String(decoding: try encoder.encode(call), as: UTF8.self) + "\n```")
                }
                if let result = block.result {
                    parts.append("### Tool result\n\n```json\n" + String(decoding: try WireCodec.encoder().encode(result), as: UTF8.self) + "\n```")
                }
            }
            sections.append(parts.joined(separator: "\n\n"))
        }
        return Data((sections.joined(separator: "\n\n---\n\n") + "\n").utf8)
    }
}
