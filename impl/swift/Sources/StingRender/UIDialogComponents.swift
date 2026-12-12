import Foundation
import OneShotUI

/// An immutable, measured review body: animating a dialog button must not parse
/// a long Markdown/JSON review on every frame.
public struct UIDialogContent: Sendable {
    public enum Format: Sendable { case markdown, code }
    private enum Body: Sendable {
        case markdown(MarkdownLayout)
        case code(SourceTextLayout)
    }
    private let body: Body
    public var height: Double {
        switch body {
        case .markdown(let layout): layout.height
        case .code(let layout): layout.height
        }
    }
    public init(_ source: String, width: Double, format: Format) {
        switch format {
        case .markdown: body = .markdown(MarkdownLayout(source, width: width))
        case .code:
            let columns = max(16, Int((width - 64) / 7.3))
            let wrapped = source.components(separatedBy: "\n").flatMap { line -> [String] in
                guard !line.isEmpty else { return [""] }
                var rest = line[...], rows: [String] = []
                while !rest.isEmpty {
                    let end =
                        rest.index(rest.startIndex, offsetBy: columns, limitedBy: rest.endIndex)
                        ?? rest.endIndex
                    rows.append(String(rest[..<end]))
                    rest = rest[end...]
                }
                return rows
            }.joined(separator: "\n")
            body = .code(SourceTextLayout(wrapped))
        }
    }
    public func draw(in rect: Rect, scroll: Double, into list: inout DisplayList) {
        switch body {
        case .markdown(let layout):
            MarkdownRenderer().draw(layout: layout, in: rect, scroll: scroll, into: &list)
        case .code(let layout):
            SourceTextRenderer().draw(
                layout: layout, path: "action.json", in: rect, scroll: scroll, into: &list)
        }
    }
}
