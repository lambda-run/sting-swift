import OneShotUI
import Foundation

/// A surface serializes expensive first measurement on this actor. Cancelled
/// widths are skipped before starting; wrapping checks cancellation as it works.
public actor DocumentPreparer {
    public private(set) var preparationCount = 0
    public init() {}
    public func prepare(source: String, width: Double) -> MarkdownRenderer.Prepared? {
        guard !Task.isCancelled else { return nil }
        let prepared = MarkdownRenderer.prepare(markdown: source, width: width)
        if prepared != nil { preparationCount += 1 }
        return prepared
    }
}

public struct DocumentPreparationRegion: Codable, Sendable {
    public var id, source: String
    public var width: Double
    public var viewport: Rect
    public var anchor: Int
    public init(id: String, source: String, width: Double, viewport: Rect, anchor: Int) {
        self.id = id
        self.source = source
        self.width = width
        self.viewport = viewport
        self.anchor = anchor
    }
}
