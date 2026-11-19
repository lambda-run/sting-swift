import AppKit

/// Mission Control transforms the window and its layers together. A capture
/// aligned to its regular desktop frame cannot follow that compositing pass.
package struct BackdropOverview {
    struct Snapshot: Sendable {
        let isVisible: Bool
        let windowFrames: [CGWindowID: CGRect]
    }

    private var lastVisible: ContinuousClock.Instant?
    package var isVisible: Bool { lastVisible != nil }

    package init() {}

    @discardableResult
    package mutating func update(_ visible: Bool?, at time: ContinuousClock.Instant = .now) -> Bool {
        guard let visible else { return false }
        let wasVisible = isVisible
        if visible {
            lastVisible = time
        } else if let lastVisible, time - lastVisible >= .milliseconds(250) {
            // Keep tracking the compositor through brief gaps while changing Spaces.
            self.lastVisible = nil
        }
        return isVisible != wasVisible
    }

    package static func containsSurface(
        in windows: [[String: Any]], dock: pid_t?, windowManager: pid_t?
    ) -> Bool {
        windows.contains { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t,
                let layer = window[kCGWindowLayer as String] as? Int
            else { return false }
            // The Dock owns the overview on older macOS versions. On macOS
            // 27, WindowManager owns it. The layer-20 Dock exists outside it.
            return (owner == dock && layer == 18) || (owner == windowManager && layer == 19)
        }
    }

    static func readSnapshot() -> Snapshot? {
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
            as? [[String: Any]]
        else { return nil }
        let visible = containsSurface(
            in: windows,
            dock: NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
                .first?.processIdentifier,
            windowManager: NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.apple.WindowManager").first?.processIdentifier)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var frames: [CGWindowID: CGRect] = [:]
        for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == ownPID {
            guard let id = window[kCGWindowNumber as String] as? CGWindowID,
                let bounds = window[kCGWindowBounds as String] as? [String: Any],
                let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                !frame.isEmpty, !frame.isInfinite
            else { continue }
            frames[id] = frame
        }
        return Snapshot(isVisible: visible, windowFrames: frames)
    }

    /// Map a display texture back into the unscaled app view. WindowServer
    /// applies the forward transform to the whole window, including this layer.
    package static func texturePlacement(
        display: CGRect, view: CGRect, window: CGRect, thumbnail: CGRect
    ) -> CGRect? {
        guard !display.isEmpty, !window.isEmpty, !thumbnail.isEmpty else { return nil }
        let scaleX = thumbnail.width / window.width
        let scaleY = thumbnail.height / window.height
        guard scaleX.isFinite, scaleY.isFinite, scaleX > 0, scaleY > 0 else { return nil }
        let x = (display.minX - thumbnail.minX) / scaleX - (view.minX - window.minX)
        let y = (display.minY - thumbnail.minY) / scaleY - (view.minY - window.minY)
        return CGRect(x: x, y: y, width: display.width / scaleX, height: display.height / scaleY)
    }
}
