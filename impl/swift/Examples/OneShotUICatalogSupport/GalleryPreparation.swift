import Foundation
import StingRender

public struct GalleryMeasureContext: Sendable {
    public let fullWidth, columnWidth: Double
    public internal(set) var viewport: Rect
    public let time: Double
    public let reducedMotion, coarse: Bool

    public init(
        fullWidth: Double, columnWidth: Double? = nil, viewport: Rect,
        at time: Double = 0, reducedMotion: Bool = false, coarse: Bool = false
    ) {
        self.fullWidth = fullWidth
        self.columnWidth = columnWidth ?? fullWidth
        self.viewport = viewport
        self.time = time
        self.reducedMotion = reducedMotion
        self.coarse = coarse
    }
}

public struct GalleryPlacementContext: Sendable, Equatable {
    public let bodies: [Int: Rect], viewport: Rect, overlayViewport: Rect?
    public let time: Double
    public let available, reducedMotion, coarse, feedbackPaused: Bool

    public init(
        bodies: [Int: Rect], viewport: Rect, overlayViewport: Rect? = nil,
        at time: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false, feedbackPaused: Bool = false
    ) {
        self.bodies = bodies
        self.viewport = viewport
        self.overlayViewport = overlayViewport
        self.time = time
        self.available = available
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        self.feedbackPaused = feedbackPaused
    }
}

public protocol GalleryOwner: Sendable {
    var heights: [Int: Double] { get }
    mutating func measure(_ context: GalleryMeasureContext)
    mutating func prepare(_ context: GalleryPlacementContext)
}
