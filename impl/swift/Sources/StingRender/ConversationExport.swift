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
            return try document.jsonData()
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

public enum ConversationSourceFormat: String, CaseIterable, Sendable {
    case json, yaml
    public var menuTitle: String { "View as " + rawValue.uppercased() + "…" }

    public func text(for document: ConversationDocument) throws -> String {
        let data = try document.jsonData()
        if self == .json { return String(decoding: data, as: UTF8.self) }
        var lines: [String] = []
        func scalar(_ value: Any) throws -> String {
            let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            var text = ""
            for s in String(decoding: data, as: UTF8.self).unicodeScalars {
                switch s.value {
                case 0x7f...0x9f, 0x2028, 0x2029, 0xfeff: text += String(format: "\\u%04X", s.value)
                default: text.unicodeScalars.append(s)
                }
            }
            return text
        }
        func emit(_ value: Any, prefix: String, indent: Int) throws {
            let padding = String(repeating: " ", count: indent)
            let nextIndent = prefix.isEmpty ? indent : indent + 2
            if let fields = value as? [String: Any], !fields.isEmpty {
                if !prefix.isEmpty { lines.append(padding + prefix) }
                for (key, field) in fields.sorted(by: { $0.key < $1.key }) {
                    try emit(field, prefix: scalar(key) + ":", indent: nextIndent)
                }
            } else if let items = value as? [Any], !items.isEmpty {
                if !prefix.isEmpty { lines.append(padding + prefix) }
                for item in items { try emit(item, prefix: "-", indent: nextIndent) }
            } else {
                lines.append(padding + prefix + (prefix.isEmpty ? "" : " ") + (try scalar(value)))
            }
        }
        try emit(JSONSerialization.jsonObject(with: data), prefix: "", indent: 0)
        return lines.joined(separator: "\n") + "\n"
    }
}
