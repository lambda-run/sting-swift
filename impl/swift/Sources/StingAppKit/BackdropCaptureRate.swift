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
    private let statistics = OSAllocatedUnfairLock(initialState: FrameSampleWindow())

    private let filtered = OSAllocatedUnfairLock(initialState: FrameSampleWindow())

    package init() {}

    package func recordFilter(at time: Double, gpuDuration: Double?) {
        filtered.withLock { $0.record(at: time, duration: gpuDuration) }
    }

    package func filterLabel(at time: Double) -> String {
        let sample = filtered.withLock { $0.snapshot(at: time) }
        let gpu = sample.milliseconds.map { String(format: "%.1f ms", $0) } ?? "–"
        return "Filter · \(sample.fps) FPS · GPU \(gpu)"
    }

    package func record(at time: Double) {
        statistics.withLock { $0.record(at: time) }
    }

    package func label(at time: Double, limit: Int) -> String {
        let fps = statistics.withLock { $0.snapshot(at: time).fps }
        return "Capture · \(fps)/\(limit) FPS"
    }
}
