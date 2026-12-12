import Foundation

/// The themed spans for one LSP response, in the document's original UTF-16 coordinates.
public struct SourceSyntax: Sendable {
    let revision = UUID()
    private let spans: [(range: NSRange, ink: Ink)]

    public init(semanticTokens: [(range: NSRange, type: String)]) {
        spans = semanticTokens.compactMap { token in
            let ink: Ink
            switch token.type {
            case "class", "struct", "interface", "enum", "type", "typeParameter", "namespace", "enumMember":
                ink = .source(.type)
            case "function", "method", "macro": ink = .source(.function)
            case "property": ink = .source(.type)
            case "keyword": ink = .source(.keyword)
            case "string": ink = .source(.string)
            case "number": ink = .source(.number)
            case "comment": ink = .source(.comment)
            case "operator": ink = .source(.punctuation)
            default: return nil
            }
            return (token.range, ink)
        }
    }

    package func forEachSpan(in range: NSRange, _ visit: (NSRange, Ink) -> Void) {
        var first = 0, end = spans.count
        while first < end {
            let middle = first + (end - first) / 2
            if NSMaxRange(spans[middle].range) <= range.location {
                first = middle + 1
            } else {
                end = middle
            }
        }
        for span in spans[first...] {
            guard span.range.location < NSMaxRange(range) else { break }
            visit(NSIntersectionRange(span.range, range), span.ink)
        }
    }
}
