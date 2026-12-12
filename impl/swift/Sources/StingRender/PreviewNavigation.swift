import Foundation

public struct PreviewViewport: Codable, Sendable {
    public let id: String
    public let bounds, visible, content: Rect
    public let pendingImage: String?

    public init(id: String, bounds: Rect, visible: Rect, content: Rect, pendingImage: String? = nil) {
        self.id = id
        self.bounds = bounds
        self.visible = visible
        self.content = content
        self.pendingImage = pendingImage
    }
}

/// Navigation is presentation state. Only widths that reflow Markdown
/// invalidate prepared text and notebook layouts.
public final class PreviewNavigation: @unchecked Sendable {
    public enum Width: String, CaseIterable, Sendable {
        case small, medium, full
        public var title: String { rawValue.capitalized }
        var next: Self {
            switch self {
            case .small: .medium
            case .medium: .full
            case .full: .small
            }
        }
        public func resolve(_ available: Double) -> Double {
            let portion: Double = switch self {
            case .small: 0.5
            case .medium: 0.75
            case .full: 1
            }
            return min(available, max(180, available * portion))
        }
    }

    private struct Camera {
        var zoom = 1.0, dx = 0.0, dy = 0.0

        func frame(in region: PreviewViewport) -> Rect {
            let base = region.content, bounds = region.bounds
            let width = base.width * zoom, height = base.height * zoom
            func position(_ origin: Double, _ span: Double, _ size: Double, _ preferred: Double)
                -> Double
            {
                if size <= span { return origin + (span - size) / 2 }
                return min(origin, max(origin + span - size, preferred))
            }
            return Rect(
                position(bounds.x, bounds.width, width, base.x + (base.width - width) / 2 + dx),
                position(bounds.y, bounds.height, height, base.y + (base.height - height) / 2 + dy),
                width, height)
        }

        mutating func place(x: Double, y: Double, in region: PreviewViewport) {
            let base = region.content
            let centerX = base.x + (base.width - base.width * zoom) / 2
            let centerY = base.y + (base.height - base.height * zoom) / 2
            dx = x - centerX
            dy = y - centerY
            let bounded = frame(in: region)
            dx = bounded.x - centerX
            dy = bounded.y - centerY
        }
    }

    public static let shared = PreviewNavigation()
    private let lock = NSLock()
    private var cameras: [String: Camera] = [:], widths: [String: Width] = [:]
    private var revision = 0

    var layoutRevision: Int { lock.withLock { revision } }
    func width(for id: String) -> Width { lock.withLock { widths[id] ?? .full } }
    public func frame(in region: PreviewViewport) -> Rect {
        lock.withLock { (cameras[region.id] ?? Camera()).frame(in: region) }
    }

    @discardableResult public func pan(_ region: PreviewViewport, dx: Double, dy: Double) -> Bool {
        guard dx.isFinite, dy.isFinite else { return false }
        return update(region) { camera, current in
            camera.place(x: current.x + dx, y: current.y + dy, in: region)
        }
    }

    @discardableResult public func zoom(
        _ region: PreviewViewport, by factor: Double, atX x: Double, y: Double
    ) -> Bool {
        guard factor.isFinite, factor > 0, x.isFinite, y.isFinite else { return false }
        return update(region) { camera, current in
            let old = camera.zoom
            camera.zoom = min(8, max(minimumZoom(in: region), old * factor))
            let ratio = camera.zoom / old
            camera.place(x: x - (x - current.x) * ratio, y: y - (y - current.y) * ratio, in: region)
        }
    }

    @discardableResult public func select(_ value: String, in frame: DisplayList) -> Bool {
        let parts = value.split(separator: "|", maxSplits: 1)
        guard parts.count == 2 else { return false }
        let id = String(parts[1])
        if parts[0].hasPrefix("width:"), let width = Width(rawValue: String(parts[0].dropFirst(6))) {
            lock.withLock {
                guard widths[id] != width else { return }
                if widths.count >= 128, widths[id] == nil {
                    if widths.keys.contains(where: { $0.hasPrefix("block:") }) { revision += 1 }
                    widths.removeAll()
                }
                widths[id] = width
                if id.hasPrefix("block:") { revision += 1 }
            }
            return true
        }
        guard let region = frame.previewViewports?.last(where: { $0.id == id && $0.pendingImage == nil })
        else { return false }
        switch parts[0] {
        case "in", "out":
            return zoom(region, by: parts[0] == "in" ? 1.25 : 0.8,
                atX: region.bounds.x + region.bounds.width / 2,
                y: region.bounds.y + region.bounds.height / 2)
        case "fit":
            return update(region) { camera, _ in
                camera = Camera(zoom: minimumZoom(in: region), dx: 0, dy: 0)
            }
        default:
            return false
        }
    }

    private func minimumZoom(in region: PreviewViewport) -> Double {
        min(1, region.bounds.width / region.content.width, region.bounds.height / region.content.height)
    }

    private func update(
        _ region: PreviewViewport, _ change: (inout Camera, Rect) -> Void
    ) -> Bool {
        guard region.content.width > 0, region.content.height > 0,
            region.bounds.width > 0, region.bounds.height > 0 else { return false }
        return lock.withLock {
            var camera = cameras[region.id] ?? Camera()
            let before = camera.frame(in: region)
            change(&camera, before)
            guard before != camera.frame(in: region) else { return false }
            if cameras.count >= 128, cameras[region.id] == nil { cameras.removeAll() }
            cameras[region.id] = camera
            return true
        }
    }

    static func drawControls(
        id: String, in rect: Rect, viewport: Rect, trailing: Double = 8, zoom: Bool = true,
        into list: inout DisplayList
    ) {
        let width = shared.width(for: id)
        var right = rect.x + rect.width - trailing
        func button(_ title: String, width: Double, value: String, label: String) {
            let target = Rect(right - width, rect.y + 4, width, 30)
            right -= width + 4
            guard rect.contains(target), viewport.contains(target) else { return }
            UIControls.button(title, in: target, variant: .ghost, action: .previewNavigation,
                value: value + "|" + id, accessibilityLabel: label, into: &list)
        }
        let available = rect.width - trailing
        if available >= 56 {
            button(width.title, width: min(76, available), value: "width:" + width.next.rawValue,
                label: "Preview width: " + width.title + ". Switch to " + width.next.title)
        }
        if zoom, available >= 196 {
            button("Fit", width: 42, value: "fit", label: "Fit preview")
            button("+", width: 30, value: "in", label: "Zoom in")
            button("−", width: 30, value: "out", label: "Zoom out")
        }
    }
}

public extension DisplayList {
    mutating func addPreviewViewport(_ viewport: PreviewViewport) {
        if previewViewports == nil { previewViewports = [] }
        previewViewports?.append(viewport)
    }

    func previewViewport(x: Double, y: Double) -> PreviewViewport? {
        guard let viewport = previewViewports?.last(where: {
            $0.pendingImage == nil && $0.visible.contains(x, y)
        }) else { return nil }
        if let hit = hit(x: x, y: y), ![.openLink, .openMedia, .focusPane].contains(hit.action) {
            return nil
        }
        return viewport
    }
}
