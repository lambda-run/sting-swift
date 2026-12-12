import Foundation

package struct EditorSemanticToken: Sendable {
    package let range: NSRange
    package let type: String

    // LSP packs relative line, relative column, UTF-16 length, type and modifiers.
    package static func decode(_ data: [Int], legend: [String], source: String) -> [Self] {
        guard data.count.isMultiple(of: 5) else { return [] }
        let text = source as NSString
        var tokens: [Self] = []
        var start = 0, end = 0, contentEnd = 0, column = 0
        func readLine() {
            if start < text.length {
                text.getLineStart(
                    nil, end: &end, contentsEnd: &contentEnd,
                    for: NSRange(location: start, length: 0))
            } else {
                end = start
                contentEnd = start
            }
        }
        readLine()
        for index in stride(from: 0, to: data.count, by: 5) {
            let lines = data[index], offset = data[index + 1], length = data[index + 2]
            guard lines >= 0, offset >= 0, length > 0 else { return [] }
            for _ in 0..<lines {
                guard start < text.length else { return [] }
                start = end
                column = 0
                readLine()
            }
            guard offset <= contentEnd - start - column else { return [] }
            column += offset
            guard length <= contentEnd - start - column else { return [] }
            let type = data[index + 3]
            if legend.indices.contains(type) {
                tokens.append(
                    Self(
                        range: NSRange(location: start + column, length: length), type: legend[type]
                    ))
            }
        }
        return tokens
    }

    static let supportedTypes = [
        "namespace", "type", "class", "enum", "interface", "struct", "typeParameter",
        "parameter", "variable", "property", "enumMember", "function", "method", "macro",
        "keyword", "comment", "string", "number", "operator",
    ]
}
