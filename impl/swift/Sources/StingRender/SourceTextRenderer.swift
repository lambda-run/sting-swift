import OneShotUI
import StingProtocol

public typealias SourceHighlighter = OneShotUI.UISourceHighlighter
public typealias SourceTextLayout = OneShotUI.UISourceTextLayout

/// App resource adapter for the shared source renderer.
public struct SourceTextRenderer: ContentRenderer {
    public init() {}
    public func draw(
        node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double,
        into list: inout DisplayList
    ) {
        draw(text: node.content.text, path: node.filePath, in: rect, scroll: scroll, into: &list)
    }
    public func draw(
        text: String, path: String?, in rect: Rect, scroll: Double = 0, lineNumbers: Bool = true,
        into list: inout DisplayList
    ) {
        UISourceTextRenderer().draw(
            text: text, path: path, in: rect, scroll: scroll, lineNumbers: lineNumbers, into: &list)
    }
    public func draw(
        layout: SourceTextLayout, path: String?, in rect: Rect, scroll: Double = 0,
        lineNumbers: Bool = true, into list: inout DisplayList
    ) {
        UISourceTextRenderer().draw(
            layout: layout, path: path, in: rect, scroll: scroll, lineNumbers: lineNumbers,
            into: &list)
    }
    public static func expandedSelectionLine(_ text: String) -> (text: String, offsets: [Int]) {
        UISourceTextRenderer.expandedSelectionLine(text)
    }
    public static func expandTabs(_ text: String, width: Int = 4) -> String {
        UISourceTextRenderer.expandTabs(text, width: width)
    }
}
