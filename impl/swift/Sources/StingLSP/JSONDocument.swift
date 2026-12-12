import Foundation

/// The bundled server handles local syntax without a Node runtime or schema downloads.
/// Offsets stay in UTF-16 from the lexer through to the LSP response.
package struct JSONDocument {
    package static let legend = ["property", "string", "number", "keyword", "comment"]
    package let allowsComments: Bool
    package private(set) var tokens: [Int] = []
    package private(set) var diagnostics: [[String: Any]] = []
    private let units: [UInt16]
    private var lines = [0]
    private var index = 0
    private var lastLine = 0, lastColumn = 0
    private var line: Int { lines.count - 1 }
    private var column: Int { index - (lines.last ?? 0) }
    private var current: UInt16? { index < units.count ? units[index] : nil }
    private struct Problem: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    package init(_ text: String, allowsComments: Bool) {
        self.allowsComments = allowsComments
        units = Array(text.utf16)
        do {
            try space()
            try parse()
            try space()
            if current != nil { throw Problem("Unexpected text after the JSON value.") }
        } catch {
            let point = ["line": line, "character": column]
            diagnostics = [["severity": 1, "source": "JSON", "range": ["start": point, "end": point],
                "message": (error as? Problem)?.message ?? "Invalid JSON."]]
        }
    }

    package func hover(line: Int, column: Int) -> String? {
        var row = 0, col = 0
        for i in stride(from: 0, to: tokens.count, by: 5) {
            row += tokens[i]
            if row > line { break }
            col = (tokens[i] == 0 ? col : 0) + tokens[i + 1]
            if row == line, column >= col, column < col + tokens[i + 2] {
                return "JSON " + Self.legend[tokens[i + 3]]
            }
        }
        return nil
    }

    package func completions(line: Int, column: Int) -> [String] {
        guard lines.indices.contains(line), column >= 0, column <= units.count - lines[line] else { return [] }
        var end = lines[line] + column
        let caret = end
        while end > 0, (97...122).contains(units[end - 1]) { end -= 1 }
        let prefix = String(decoding: units[end..<caret], as: UTF16.self)
        while end > 0, [9, 10, 13, 32].contains(units[end - 1]) { end -= 1 }
        guard end == 0 || [58, 91, 44].contains(units[end - 1]) else { return [] }
        return ["true", "false", "null"].filter { $0.hasPrefix(prefix) }
    }

    @discardableResult private mutating func take(_ unit: UInt16) -> Bool {
        guard current == unit else { return false }
        index += 1
        return true
    }

    private mutating func mark(_ start: Int, _ kind: Int) {
        // Limit the token response independently of validation on large documents.
        guard index > start, tokens.count < 1_000_000 else { return }
        let col = start - (lines.last ?? 0)
        tokens += [line - lastLine, line == lastLine ? col - lastColumn : col, index - start, kind, 0]
        lastLine = line
        lastColumn = col
    }

    private mutating func newline() {
        if take(13) { take(10) } else { take(10) }
        lines.append(index)
    }

    private mutating func space() throws {
        while let c = current {
            switch c {
            case 32, 9: index += 1
            case 10, 13: newline()
            case 47 where allowsComments:
                var start = index
                index += 1
                if take(47) {
                    while current != nil && current != 10 && current != 13 { index += 1 }
                } else if take(42) {
                    while true {
                        guard let next = current else { throw Problem("Unclosed block comment.") }
                        if next == 10 || next == 13 {
                            mark(start, 4)
                            newline()
                            start = index
                        } else {
                            index += 1
                            if next == 42, take(47) { break }
                        }
                    }
                } else { throw Problem("Expected a comment.") }
                mark(start, 4)
            default: return
            }
        }
    }

    /// Keep nesting on the heap, including on small Swift concurrency worker stacks.
    private mutating func parse() throws {
        var closers: [UInt16] = []
        while true {
            if current == 123 || current == 91 {
                guard closers.count < 512 else { throw Problem("JSON nesting exceeds the parser limit.") }
                let close: UInt16 = current == 123 ? 125 : 93
                index += 1
                try space()
                if !take(close) {
                    closers.append(close)
                    if close == 125 { try propertyName() }
                    continue
                }
            } else {
                try scalar()
            }
            while let close = closers.last {
                try space()
                if take(close) {
                    closers.removeLast()
                    continue
                }
                guard take(44) else { throw Problem(close == 125 ? "Expected ',' or '}'." : "Expected ',' or ']'.") }
                try space()
                if allowsComments, take(close) {
                    closers.removeLast()
                    continue
                }
                if close == 125 { try propertyName() }
                break
            }
            if closers.isEmpty { return }
        }
    }

    private mutating func propertyName() throws {
        guard current == 34 else { throw Problem("Expected a double-quoted property name.") }
        try string(property: true)
        try space()
        guard take(58) else { throw Problem("Expected ':' after the property name.") }
        try space()
    }

    private mutating func scalar() throws {
        let start = index
        switch current {
        case 34: try string(property: false)
        case 116, 102, 110:
            let word = current == 116 ? "true" : (current == 102 ? "false" : "null")
            for unit in word.utf16 where !take(unit) { throw Problem("Expected \(word).") }
            mark(start, 3)
        default:
            guard current == 45 || digit else { throw Problem("Expected a JSON value.") }
            take(45)
            if !take(48) { try digits() }
            if take(46) { try digits() }
            if take(69) || take(101) {
                if !take(43) { take(45) }
                try digits()
            }
            mark(start, 2)
        }
    }

    private var digit: Bool { current.map { (48...57).contains($0) } ?? false }
    private mutating func digits() throws {
        guard digit else { throw Problem("Expected a digit.") }
        while digit { index += 1 }
    }

    private mutating func string(property: Bool) throws {
        let start = index
        index += 1
        while let c = current {
            if take(34) { mark(start, property ? 0 : 1); return }
            guard c >= 32 else { throw Problem("Escape control characters inside strings.") }
            if take(92) {
                if take(117) {
                    for _ in 0..<4 {
                        guard let hex = current, digit || (65...70).contains(hex) || (97...102).contains(hex)
                        else { throw Problem("Expected four hexadecimal digits after a Unicode escape.") }
                        index += 1
                    }
                } else {
                    guard let escape = current, [34, 47, 92, 98, 102, 110, 114, 116].contains(escape)
                    else { throw Problem("Invalid string escape.") }
                    index += 1
                }
            } else { index += 1 }
        }
        throw Problem("Unclosed string.")
    }
}
