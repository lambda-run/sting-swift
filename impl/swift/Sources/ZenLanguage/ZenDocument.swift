import CZenParser
import Foundation

package struct ZenPosition {
    package let line: Int
    package let character: Int
    package var json: [String: Int] { ["line": line, "character": character] }
}

package struct ZenDocument {
    package struct Token {
        package let range: NSRange
        package let type: String
    }
    struct Symbol {
        let range: NSRange
        let scope: NSRange?
    }
    package let source: String
    package private(set) var tokens: [Token] = []
    package private(set) var errors: [NSRange] = []
    private var identifiers: [(range: NSRange, name: String)] = []
    private var symbols: [String: [Symbol]] = [:]
    private var imports: [String: String] = [:]
    private let byteOffsets: [Int]
    private let lineStarts: [Int]

    package init(_ source: String) {
        self.source = source
        var offsets = [0], lines = [0], utf16 = 0, afterCR = false
        for scalar in source.unicodeScalars {
            offsets.append(contentsOf: repeatElement(utf16, count: scalar.utf8.count - 1))
            utf16 += scalar.utf16.count
            offsets.append(utf16)
            if scalar == "\n", afterCR { lines[lines.count - 1] = utf16 }
            else if scalar == "\n" || scalar == "\r" { lines.append(utf16) }
            afterCR = scalar == "\r"
        }
        byteOffsets = offsets
        lineStarts = lines
        guard source.utf8.count < UInt32.max, let parser = ts_parser_new() else { return }
        defer { ts_parser_delete(parser) }
        guard ts_parser_set_language(parser, tree_sitter_zen()) else { return }
        let tree = source.withCString { ts_parser_parse_string(parser, nil, $0, UInt32(source.utf8.count)) }
        guard let tree else { return }
        defer { ts_tree_delete(tree) }
        let raw = source as NSString
        // An explicit stack also handles incomplete, deeply nested editor input.
        var pending = [(ts_tree_root_node(tree), "", "", nil as NSRange?)]
        while let (node, parent, field, inheritedScope) = pending.popLast() {
            let kind = String(cString: ts_node_type(node))
            let range = byteRange(Int(ts_node_start_byte(node)), Int(ts_node_end_byte(node)))
            let scope = ["block", "function", "function_signature"].contains(kind) ? range : inheritedScope
            if ts_node_is_error(node) || ts_node_is_missing(node) { errors.append(range) }

            func child(_ field: String) -> TSNode {
                ts_node_child_by_field_name(node, field, UInt32(field.utf8.count))
            }
            func text(_ child: TSNode) -> String {
                guard !ts_node_is_null(child) else { return "" }
                return raw.substring(with: byteRange(Int(ts_node_start_byte(child)), Int(ts_node_end_byte(child))))
            }
            if kind == "import_declaration" {
                let module = text(child("module"))
                for i in 0..<ts_node_named_child_count(node) {
                    let item = ts_node_named_child(node, i)
                    guard String(cString: ts_node_type(item)) == "import_name" else { continue }
                    imports[text(ts_node_child_by_field_name(item, "name", 4))] = module
                }
            }
            if kind == "declaration" || kind == "let_statement" || kind == "parameter" || kind == "declaration_statement" {
                var name = child(kind == "let_statement" ? "target" : "name")
                if !ts_node_is_null(name), String(cString: ts_node_type(name)) == "declaration_name" {
                    name = ts_node_child_by_field_name(name, "name", 4)
                }
                if !ts_node_is_null(name), String(cString: ts_node_type(name)) == "identifier" {
                    let location = byteRange(Int(ts_node_start_byte(name)), Int(ts_node_end_byte(name)))
                    symbols[raw.substring(with: location), default: []].append(Symbol(range: location, scope: scope))
                }
            }
            if kind == "identifier" {
                let name = raw.substring(with: range)
                identifiers.append((range, name))
            }
            let type: String?
            switch kind {
            case "line_comment", "block_comment": type = "comment"
            case "string_literal", "char_literal": type = "string"
            case "number_literal": type = "number"
            case "boolean_literal", "scope_expression", "while", "inline", "defer": type = "keyword"
            case "self_type": type = "type"
            case "identifier":
                if field == "function" || (parent == "declaration_name" && Self.namesFunction(node)) { type = "function" }
                else if field == "type" || parent == "generic_type" || parent == "type_arguments"
                    || raw.substring(with: range).first?.isUppercase == true { type = "type" }
                else { type = nil }
            default: type = ts_node_child_count(node) == 0 && !ts_node_is_named(node) ? "operator" : nil
            }
            if let type, range.length > 0 {
                tokens.append(Token(range: range, type: type))
                continue
            }
            for index in (0..<ts_node_child_count(node)).reversed() {
                let field = ts_node_field_name_for_child(node, index).map { String(cString: $0) } ?? ""
                pending.append((ts_node_child(node, index), kind, field, scope))
            }
        }
    }

    private static func namesFunction(_ name: TSNode) -> Bool {
        let declaration = ts_node_parent(ts_node_parent(name))
        guard !ts_node_is_null(declaration) else { return false }
        let value = ts_node_child_by_field_name(declaration, "value", 5)
        guard !ts_node_is_null(value) else { return false }
        return ["function", "function_signature", "inline_function"].contains(String(cString: ts_node_type(value)))
    }

    package func byteRange(_ start: Int, _ end: Int) -> NSRange {
        let first = byteOffsets[min(max(0, start), byteOffsets.count - 1)]
        let last = byteOffsets[min(max(start, end, 0), byteOffsets.count - 1)]
        return NSRange(location: first, length: last - first)
    }

    package func position(_ offset: Int) -> ZenPosition {
        var low = 0, high = lineStarts.count
        while low + 1 < high {
            let middle = (low + high) / 2
            if lineStarts[middle] <= offset { low = middle } else { high = middle }
        }
        return ZenPosition(line: low, character: offset - lineStarts[low])
    }

    package func reference(line: Int, character: Int) -> (name: String, offset: Int)? {
        guard lineStarts.indices.contains(line), character >= 0,
            character <= (line + 1 < lineStarts.count ? lineStarts[line + 1] : byteOffsets.last!) - lineStarts[line] else { return nil }
        let offset = lineStarts[line] + character
        guard let symbol = identifiers.first(where: { NSLocationInRange(offset, $0.range) }) else { return nil }
        return (symbol.name, offset)
    }

    package func definition(_ name: String, at offset: Int? = nil) -> NSRange? {
        let candidates = symbols[name] ?? []
        if let offset, let local = candidates.last(where: {
            $0.range.location <= offset && $0.scope.map { NSLocationInRange(offset, $0) } == true
        }) { return local.range }
        return candidates.first { $0.scope == nil }?.range
    }

    package func module(importing name: String) -> String? { imports[name] }

    package func location(_ range: NSRange) -> [String: [String: Int]] {
        ["start": position(range.location).json, "end": position(NSMaxRange(range)).json]
    }
}
