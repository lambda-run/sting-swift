import OneShotUI
import Foundation

/// Presentation choices are shared by measurement and rendering, including
/// layouts prepared on background actors. They live only for this app session.
public final class SVGPresentation: @unchecked Sendable {
    public enum Mode: String, CaseIterable, Sendable {
        case preview, code, sideBySide, stacked
        public var title: String {
            switch self {
            case .preview: "Preview"
            case .code: "Code"
            case .sideBySide: "Side by side"
            case .stacked: "Top and bottom"
            }
        }
        public var next: Mode {
            switch self {
            case .preview: .code
            case .code: .sideBySide
            case .sideBySide: .stacked
            case .stacked: .preview
            }
        }
        public var icon: IconName {
            switch self {
            case .preview: .image
            case .code: .code
            case .sideBySide: .openInPane
            case .stacked: .stackedPanes
            }
        }
    }
    public static let shared = SVGPresentation()
    private let lock = NSLock()
    private var modes: [String: Mode] = [:]
    private var horizontalOffsets: [String: Double] = [:]
    public func horizontalOffset(for id: String) -> Double? {
        lock.withLock { horizontalOffsets[id] }
    }
    private var version = 0
    public var revision: Int { lock.withLock { version } }
    public func mode(for id: String) -> Mode { lock.withLock { modes[id] ?? .preview } }
    @discardableResult public func select(_ value: String) -> Bool {
        let parts = value.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return false }
        if parts[0].hasPrefix("pan:"), let offset = Double(parts[0].dropFirst(4)), offset.isFinite {
            lock.withLock {
                if horizontalOffsets.count >= 64 { horizontalOffsets.removeAll() }
                horizontalOffsets[parts[1]] = max(0, offset)
                version += 1
            }
            return true
        }
        guard let mode = Mode(rawValue: parts[0]) else { return false }
        lock.withLock {
            if modes.count >= 64, modes[parts[1]] == nil { modes.removeAll() }
            modes[parts[1]] = mode
            version += 1
        }
        return true
    }
    static func draw(
        source: String, code: String, id: String, mode: Mode, codeLayout: SourcePreviewLayout?,
        language: String = "SVG", diagram: MermaidDiagram? = nil, in rect: Rect, viewport: Rect,
        into list: inout DisplayList
    ) {
        let header = 40.0
        list.commands.append(.rounded(rect, 10, .raised))
        list.commands.append(.roundedStroke(rect, 10, 1, .line))
        let buttonWidth = min(30, max(0, rect.width - 16))
        let box = Rect(rect.x + rect.width - 8 - buttonWidth, rect.y + 4, buttonWidth, 30)
        if viewport.contains(box), Rect(0, 0, list.width, list.height).contains(box) {
            UIControls.button(
                "", in: box, variant: .ghost, icon: mode.icon, action: .svgPresentation,
                value: mode.next.rawValue + "|" + id,
                accessibilityLabel: language + " view: " + mode.title + ". Switch to "
                    + mode.next.title, into: &list)
        }
        if language == "Mermaid" {
            let compact =
                diagram.map {
                    $0.horizontalOverflow(width: rect.width - 16) > 0 && rect.width < 260
                } ?? false
            list.text(
                language, rect.x + 12, rect.y + 11, compact ? 0 : max(0, rect.width - 94), size: 10,
                ink: .muted)
            UIDocumentControls.copy(
                label: "Copy Mermaid source", value: code, id: "document.diagram:" + id,
                in: Rect(rect.x + rect.width - 76, rect.y + 4, 30, 30), viewport: viewport,
                iconOnly: true, into: &list)
        }
        let body = Rect(
            rect.x + 8, rect.y + header, rect.width - 16, max(0, rect.height - header - 8))
        let image: Rect?, sourceRect: Rect?
        switch mode {
        case .preview:
            image = body
            sourceRect = nil
        case .code:
            image = nil
            sourceRect = body
        case .sideBySide:
            let half = max(0, (body.width - 8) / 2)
            image = Rect(body.x, body.y, half, diagram == nil ? min(360, body.height) : body.height)
            sourceRect = Rect(body.x + half + 8, body.y, half, body.height)
        case .stacked:
            let previewHeight = diagram?.previewHeight(width: body.width) ?? 240
            image = Rect(body.x, body.y, body.width, previewHeight)
            sourceRect = Rect(
                body.x, body.y + previewHeight + 8, body.width,
                max(0, body.height - previewHeight - 8))
        }
        if let image {
            if let diagram {
                let maximum = diagram.horizontalOverflow(width: image.width),
                    offset = min(
                        maximum,
                        shared.horizontalOffset(for: id)
                            ?? diagram.initialHorizontalOffset(width: image.width))
                if maximum > 0 {
                    let buttons: [(String, Double, Double, String)]
                    if rect.width < 180 {
                        let reset = offset >= maximum
                        buttons = [
                            (
                                "›", rect.x + 8,
                                reset ? 0 : min(maximum, offset + image.width * 0.75),
                                reset ? "Return to diagram start" : "Pan diagram right"
                            )
                        ]
                    } else {
                        buttons = [
                            (
                                "‹", rect.x + rect.width - 154, max(0, offset - image.width * 0.75),
                                "Pan diagram left"
                            ),
                            (
                                "›", rect.x + rect.width - 116,
                                min(maximum, offset + image.width * 0.75), "Pan diagram right"
                            ),
                        ]
                    }
                    for (label, x, next, accessibility) in buttons {
                        let button = Rect(x, rect.y + 4, 30, 30)
                        if viewport.contains(button), rect.contains(button) {
                            UIControls.button(
                                label, in: button, variant: .ghost, action: .svgPresentation,
                                value: "pan:\(next)|" + id,
                                accessibilityLabel: accessibility, into: &list)
                        }
                    }
                }
                diagram.draw(in: image, horizontalOffset: offset, into: &list)
            } else {
                list.commands.append(.imagePreview(image, source, false))
            }
        }
        if let sourceRect, let codeLayout {
            // Draw the full source in the outer document's scrolling coordinate
            // space; never clamp to an inner viewport and strand later lines.
            list.commands.append(.clip(sourceRect.clipped(to: viewport)))
            list.text(
                language, sourceRect.x + 12, sourceRect.y + 12, max(0, sourceRect.width - 104),
                size: 10, ink: .muted)
            UIDocumentControls.copy(
                label: "Copy " + language + " code", value: code, id: "document.svg:" + id,
                in: Rect(sourceRect.x + sourceRect.width - 84, sourceRect.y + 5, 76, 30),
                viewport: viewport, into: &list)
            let sourceBody = Rect(
                sourceRect.x, sourceRect.y + 40, sourceRect.width, max(0, sourceRect.height - 40))
            let visible = sourceBody.clipped(to: viewport)
            codeLayout.draw(in: visible, scroll: max(0, visible.y - sourceBody.y), into: &list)
            list.commands.append(.unclip)
        }
    }
}
