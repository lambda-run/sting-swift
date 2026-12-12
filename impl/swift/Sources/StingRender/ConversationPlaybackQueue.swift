import Foundation

/// A clicked turn starts a queue at that turn. Pause retains it; failures and
/// leaving the window clear it. The queue contains paths from one meeting only.
public struct ConversationPlaybackQueue: Sendable, Equatable {
    public private(set) var remaining: [String] = []
    public init() {}
    public mutating func start(at source: String, sources: [String]) {
        guard let index = sources.firstIndex(of: source) else { remaining = []; return }
        remaining = Array(sources.dropFirst(index + 1))
    }
    public mutating func next() -> String? {
        guard !remaining.isEmpty else { return nil }
        return remaining.removeFirst()
    }
    public mutating func clear() { remaining = [] }
}
