import Foundation

/// Settings opens at roughly half the usable display area, subject to legibility and screen limits.
package struct SettingsWindowPlacement {
    package let frame: CGRect
    package let minimumSize: CGSize

    package init(visibleFrame: CGRect, textScale: Double) {
        let available = visibleFrame.insetBy(dx: 16, dy: 16)
        minimumSize = CGSize(
            width: min(available.width, ceil(720 * textScale)),
            height: min(available.height, ceil(580 * textScale)))
        let fraction = sqrt(0.5)
        let width = min(available.width, max(minimumSize.width, (visibleFrame.width * fraction).rounded()))
        let height = min(available.height, max(minimumSize.height, (visibleFrame.height * fraction).rounded()))
        frame = CGRect(
            x: visibleFrame.midX - width / 2, y: visibleFrame.midY - height / 2,
            width: width, height: height)
    }
}
