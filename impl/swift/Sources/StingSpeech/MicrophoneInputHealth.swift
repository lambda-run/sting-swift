import Foundation

/// Distinguishes an active callback from a working microphone. Some device
/// handoffs continue to deliver buffers containing only digital silence.
public struct MicrophoneInputHealth: Sendable {
    public private(set) var lastBufferAt: TimeInterval = 0
    public private(set) var lastSignalAt: TimeInterval = 0

    public init() {}

    public mutating func record(_ samples: [Float], at time: TimeInterval) {
        guard !samples.isEmpty else { return }
        lastBufferAt = time
        if samples.contains(where: { $0.isFinite && abs($0) > 0.00001 }) {
            lastSignalAt = time
        }
    }

    public func isStalled(since start: TimeInterval, now: TimeInterval) -> Bool {
        now - max(start, lastBufferAt) > 1.5
    }

    public func isSilent(since start: TimeInterval, now: TimeInterval) -> Bool {
        now - max(start, lastSignalAt) > 1.5
    }
}
