import AppKit
import OneShotUI
import StingAppKit
import StingRender

private struct LanguageCardText: UIOverlayPartsContent {
    let text: String
    let width: Double
    let isTooltip: Bool
    private var wrapWidth = 0.0
    private var lines: [String] = []

    init(text: String, width: Double, isTooltip: Bool) {
        self.text = text
        self.width = width
        self.isTooltip = isTooltip
    }

    var composition: UIOverlayParts.Content {
        .init(parts: [], width: width, side: .bottom, align: .start, sideOffset: 6, ariaLabel: text)
    }

    mutating func measure(width: Double, coarse: Bool) -> Double {
        if width != wrapWidth {
            wrapWidth = width
            lines = text.components(separatedBy: .newlines).flatMap {
                TextTypography.chunks($0, width: max(1, width - 24), size: 12, mono: false).map(\.text)
            }
        }
        return Double(lines.count) * 17 + 18
    }

    mutating func prepare(_ context: UIOverlayParts.Context) -> DrawingList<ControlAction> {
        var list = DrawingList<ControlAction>(width: context.bounds.width, height: context.bounds.height)
        for (index, line) in lines.enumerated() {
            list.text(line, 12, 9 + Double(index) * 17, max(1, context.bounds.width - 24),
                size: 12, ink: isTooltip ? .onPrimary : .text)
        }
        return list
    }
}

/// Positions OneShotUI content over TextKit in the editor viewport.
@MainActor final class DocumentLanguageCard: NSView {
    private let surface: SurfaceCanvas
    private var overlay: UIOverlayParts.Root<LanguageCardText>?
    private var passive = true

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { passive ? nil : super.hitTest(point) }

    init(surface: SurfaceCanvas) {
        self.surface = surface
        super.init(frame: .zero)
        surface.headerDragHeight = 0
        surface.autoresizingMask = [.width, .height]
        surface.clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
        surface.layer?.isOpaque = false
        addSubview(surface)
        surface.compose = { [weak self] width, height in
            var list = DisplayList(width: width, height: height)
            self?.overlay?.draw(into: &list)
            return list
        }
        surface.pixelScrollAction = { [weak self] delta in self?.scrollCard(by: delta) }
        surface.contextMenuAction = { [weak self] point in self?.showCopyMenu(at: point) == true }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @discardableResult func present(_ text: String, near anchor: NSRect, in viewport: NSRect, passive: Bool) -> Bool {
        let target = anchor.intersection(viewport)
        // Fit on one side of the glyph so a long message never covers its own caret.
        let room = max(target.minY - viewport.minY, viewport.maxY - target.maxY)
        let height = min(260, room - 14)
        guard !target.isEmpty, height >= 35, viewport.width >= 70 else { return false }
        let font = NSFont.systemFont(ofSize: 12)
        let naturalWidth = text.components(separatedBy: .newlines).map {
            ($0 as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0
        let width = min(420, viewport.width - 16, max(80, naturalWidth + 26))
        let mark = Rect(target.minX, target.minY, target.width, target.height)
        let bounds = Rect(viewport.minX, viewport.minY, viewport.width, viewport.height)
        var content = LanguageCardText(text: text, width: width, isTooltip: passive)
        let placement = UIOverlayParts.Placement(
            anchor: mark, width: width, height: min(height, content.measure(width: width, coarse: false)),
            viewport: bounds, side: .bottom, align: .start, gap: content.composition.sideOffset).rect
        var model = UIOverlayParts.Root(id: "document-language", kind: passive ? .tooltip : .popover,
            trigger: .init(id: "document-source", label: "Source text"), content: content, defaultOpen: true)
        // The native host positions the panel. Use its local viewport plus the
        // floating panel's edge inset so the full measured text stays scrollable.
        let localMark = Rect(mark.x - placement.x, mark.y - placement.y, mark.width, mark.height)
        let localBounds = Rect(0, 0, placement.width, placement.height).inset(-8)
        // Start the entrance at zero so the first native draw and subsequent scrolls
        // can all use the current uptime, with the entrance already complete.
        model.prepare(anchor: localMark, viewport: localBounds, at: 0, available: true, reducedMotion: true)
        model.prepare(anchor: localMark, viewport: localBounds,
            at: ProcessInfo.processInfo.systemUptime, available: true, reducedMotion: true)
        frame = NSRect(x: placement.x, y: placement.y, width: placement.width, height: placement.height)
        surface.frame = self.bounds
        overlay = model
        self.passive = passive
        isHidden = false
        surface.needsDisplay = true
        return true
    }

    private func scrollCard(by delta: Double) {
        guard var model = overlay, model.scroll(by: -delta) else { return }
        model.prepare(anchor: model.anchor, viewport: model.viewport,
            at: ProcessInfo.processInfo.systemUptime, available: true, reducedMotion: true)
        overlay = model
        surface.needsDisplay = true
    }

    private func showCopyMenu(at point: NSPoint) -> Bool {
        surface.actionMenu.show("Details", items: [.init("copy", "Copy")], at: point, in: surface) { [weak self] _ in
            self?.copyDetails()
        }
        return true
    }

    private func copyDetails() {
        guard let text = overlay?.content.text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
