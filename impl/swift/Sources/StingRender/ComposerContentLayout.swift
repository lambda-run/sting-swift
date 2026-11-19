import OneShotUI
import StingProtocol

/// One coordinate system for the Metal attachments and native text editor.
public struct ComposerContentLayout: Sendable {
    public enum Metrics {
        public static let horizontalInset = 24.0
        public static let editorTrailingInset = 48.0
        public static let floatingTop = 29.0
        public static let dockedTop = 8.0
        public static let floatingHeight = 160.0
        public static let toolbarSide = 32.0
        public static let toolbarIconSide = 18.0
        public static let toolbarGap = 6.0
        public static let toolbarBottomInset = 10.0
        public static let sectionGap = 8.0
        public static let chipHeight = 26.0
        public static let chipRowHeight = 34.0
        public static let chipGap = 6.0
        public static let suggestionRowHeight = 27.0
        public static let statusHeight = 48.0
    }

    public let queue: Rect
    public let attachments: [Rect]
    public let attachmentHeight: Double
    public let editor: Rect
    public let suggestions: [Rect]
    public let status: Rect
    public let dropTarget: Rect

    public init(
        width: Double, height: Double, docked: Bool,
        attachmentWidths: [Double], suggestionCount: Int, hasStatus: Bool, queueCount: Int = 0
    ) {
        let headerTop = docked ? Metrics.dockedTop : Metrics.floatingTop
        let queueHeight = ComposerQueue.height(count: queueCount)
        queue = Rect(Metrics.horizontalInset, headerTop, max(0, width - 2 * Metrics.horizontalInset), queueHeight)
        let top = headerTop + queueHeight
        let chips = Self.chips(width: width, top: top, widths: attachmentWidths)
        attachments = chips
        attachmentHeight = chips.last.map { $0.y - top + Metrics.chipRowHeight } ?? 0
        let toolbarTop = Self.toolbarTop(height: height)
        let statusHeight = hasStatus ? Metrics.statusHeight : 0
        let suggestionHeight = Self.suggestionHeight(count: suggestionCount)
        let editorBottom = toolbarTop - Metrics.sectionGap - statusHeight - suggestionHeight
        editor = Rect(
            Metrics.horizontalInset, top + attachmentHeight,
            max(0, width - Metrics.horizontalInset - Metrics.editorTrailingInset),
            max(0, editorBottom - top - attachmentHeight))
        suggestions = (0..<max(0, suggestionCount)).map { index in
            Rect(
                Metrics.horizontalInset,
                editorBottom + Metrics.sectionGap + Double(index) * Metrics.suggestionRowHeight,
                max(0, width - 2 * Metrics.horizontalInset), Metrics.suggestionRowHeight - 1)
        }
        status = Rect(
            Metrics.horizontalInset, toolbarTop - statusHeight,
            max(0, width - 2 * Metrics.horizontalInset), statusHeight)
        dropTarget = Rect(
            Metrics.horizontalInset / 2, top,
            max(0, width - Metrics.horizontalInset), max(0, toolbarTop - Metrics.sectionGap - top))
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
        let available = max(0, width - 2 * Metrics.horizontalInset)
        var x = Metrics.horizontalInset, y = top
        return widths.map { requested in
            let chipWidth = min(available, max(0, requested))
            if x > Metrics.horizontalInset && x + chipWidth > width - Metrics.horizontalInset {
                x = Metrics.horizontalInset
                y += Metrics.chipRowHeight
            }
            let frame = Rect(x, y, chipWidth, Metrics.chipHeight)
            x += chipWidth + Metrics.chipGap
            return frame
        }
    }
}
