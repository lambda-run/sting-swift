import AppKit
import StingRender

@MainActor package final class AudioSeekAccessibility: ValueSliderAccessibility {
    package nonisolated var progress: Double { sliderValue.value }
    private nonisolated static func value(_ progress: Double) -> UISliderValue {
        UISliderValue(progress, range: 0...1, step: 0.05, accessibilityScale: 100, snapsToStep: false)
    }
    package init(
        progress: Double, label: String = "Audio position",
        change: @escaping @MainActor @Sendable (Double) -> Void
    ) {
        super.init(value: Self.value(progress), change: change)
        update(progress: progress, label: label, change: change)
    }
    package func update(
        progress: Double, label: String, change: @escaping @MainActor @Sendable (Double) -> Void
    ) {
        update(value: Self.value(progress), label: label, change: change)
    }
}
