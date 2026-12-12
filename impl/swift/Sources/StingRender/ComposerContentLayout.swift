import OneShotUI
import StingProtocol

/// One coordinate system for the Metal attachments and native text editor.
public struct ComposerContentLayout: Sendable {
    public enum Metrics {
        public static let floatingTop = UISpacing.xl.points
        public static let dockedTop = UISpacing.sm.points
        public static let floatingHeight = 160.0
        public static let toolbarSide = UISpacing.xl.points
        public static let toolbarIconSide = 18.0
        public static let toolbarBottomInset = UISpacing.sm.points
        public static let sectionGap = UISpacing.sm.points
        public static let chipHeight = UISpacing.lg.points
        public static let chipRowHeight = chipHeight + UISpacing.sm.points
        public static let chipGap = UISpacing.sm.points
        public static let suggestionRowHeight = UISpacing.lg.points + UISpacing.xs.points
        public static let statusHeight = UISpacing.xxl.points
    }

    public let queue: Rect
    public let attachments: [Rect]
    public let attachmentHeight: Double
    public let editor: Rect
    public let close: Rect
    public let suggestions: [Rect]
    public let status: Rect
    public let dropTarget: Rect

    public init(
        width: Double, height: Double, docked: Bool,
        attachmentWidths: [Double], suggestionCount: Int, hasStatus: Bool, queueCount: Int = 0
    ) {
        let headerTop = docked ? Metrics.dockedTop : Metrics.floatingTop
        let inset = WorkspaceStyle.contentInset(for: width)
        let contentWidth = max(0, width - 2 * inset)
        let closeSide = min(UISpacing.xl.points, contentWidth)
        close = Rect(inset + contentWidth - closeSide, 0, closeSide, closeSide)
        let queueHeight = ComposerQueue.height(count: queueCount)
        queue = Rect(inset, headerTop, contentWidth, queueHeight)
        let top = headerTop + queueHeight
        let chips = Self.chips(width: width, top: top, widths: attachmentWidths)
        attachments = chips
        attachmentHeight = chips.last.map { $0.y - top + Metrics.chipRowHeight } ?? 0
        let toolbarTop = Self.toolbarTop(height: height)
        let statusHeight = hasStatus ? Metrics.statusHeight : 0
        let suggestionHeight = Self.suggestionHeight(count: suggestionCount)
        let editorBottom = toolbarTop - Metrics.sectionGap - statusHeight - suggestionHeight
        editor = Rect(
            inset, top + attachmentHeight,
            max(0, contentWidth - closeSide - UISpacing.xs.points),
            max(0, editorBottom - top - attachmentHeight))
        suggestions = (0..<max(0, suggestionCount)).map { index in
            Rect(
                inset,
                editorBottom + Metrics.sectionGap + Double(index) * Metrics.suggestionRowHeight,
                contentWidth, Metrics.suggestionRowHeight - 1)
        }
        status = Rect(
            inset, toolbarTop - statusHeight, contentWidth, statusHeight)
        dropTarget = Rect(
            inset / 2, top,
            max(0, width - inset), max(0, toolbarTop - Metrics.sectionGap - top))
    }

    public static func toolbarTop(height: Double) -> Double {
        height - Metrics.toolbarBottomInset - Metrics.toolbarSide
    }

    public static func preferredHeight(
        width: Double, docked: Bool, attachmentWidths: [Double],
        suggestionCount: Int, hasStatus: Bool, queueCount: Int = 0
    ) -> Double {
        let chips = chips(width: width, top: 0, widths: attachmentWidths)
        let attachments = chips.last.map { $0.y + Metrics.chipRowHeight } ?? 0
        return (docked ? SessionLayout.inputHeight : Metrics.floatingHeight)
            + attachments + ComposerQueue.height(count: queueCount)
            + suggestionHeight(count: suggestionCount) + (hasStatus ? Metrics.statusHeight : 0)
    }

    private static func suggestionHeight(count: Int) -> Double {
        count > 0 ? Double(count) * Metrics.suggestionRowHeight + Metrics.sectionGap : 0
    }

    private static func chips(width: Double, top: Double, widths: [Double]) -> [Rect] {
        let inset = WorkspaceStyle.contentInset(for: width)
        let available = max(0, width - 2 * inset)
        var x = inset, y = top
        return widths.map { requested in
            let chipWidth = min(available, max(0, requested))
            if x > inset && x + chipWidth > width - inset {
                x = inset
                y += Metrics.chipRowHeight
            }
            let frame = Rect(x, y, chipWidth, Metrics.chipHeight)
            x += chipWidth + Metrics.chipGap
            return frame
        }
    }
}
