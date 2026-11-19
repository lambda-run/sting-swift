import Foundation

/// Uses a monotonic clock. Hiding a surface never discards or retargets its draft.
public struct ComposerVisibility: Sendable {
    public static let typingGrace = 8.0
    private var lastEdit: TimeInterval?
    public init() {}
    public mutating func edited(at time: TimeInterval) { lastEdit = time }
    public func hideDelay(afterLeavingAt time: TimeInterval) -> TimeInterval {
        guard let lastEdit else { return 0 }
        return max(0, min(Self.typingGrace, Self.typingGrace - (time - lastEdit)))
    }
}
