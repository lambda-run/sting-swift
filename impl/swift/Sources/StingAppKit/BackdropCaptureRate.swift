import CoreMedia
import Foundation
import OneShotUI
import os

package struct BackdropCaptureRate: Hashable, Sendable {
    package let limit: Int
    private let usesSystemMaximum: Bool

    package init(_ preference: UIGlassRefreshRate, displayMaximum: Int) {
        limit = preference.captureLimit(displayMaximum: displayMaximum)
        // Let ScreenCaptureKit follow the display when its maximum already
        // meets the Adaptive cap. Fixed presets and faster displays use a ceiling.
        usesSystemMaximum = preference == .adaptive && (1...limit).contains(displayMaximum)
    }

    package var minimumFrameInterval: CMTime {
        usesSystemMaximum ? .zero : CMTime(value: 1, timescale: CMTimeScale(limit))
    }
}

package final class BackdropCaptureCounter: Sendable {
    private let statistics = OSAllocatedUnfairLock(initialState: FrameStatistics())

    package init() {}

    package func record(at time: Double) {
        statistics.withLock { $0.record(at: time, cpuDuration: 0) }
    }

    package func label(at time: Double, limit: Int) -> String {
        let fps = statistics.withLock {
            $0.refresh(at: time)
            return $0.framesPerSecond
        }
        return String(format: "Capture · %.0f/%d FPS", fps, limit)
    }
}
