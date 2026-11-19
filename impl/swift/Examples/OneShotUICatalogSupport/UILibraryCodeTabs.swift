import StingRender
import Foundation
import OneShotUI

/// Catalog composition only. Code rendering, keyboard and motion live in the SDK.
public struct UILibraryCodeTabsState: Sendable {
    public static let id = "code.tabs"
    public static let caption = "Same request in three languages, height animates between tabs"
    public var model = UICodeTabs()
    public private(set) var height = 0.0, contentY = 76.0, lastTime = 0.0
    private var width = -1.0, captionLines: [String] = []
    public init() {}
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public mutating func measure(width: Double, viewportWidth: Double, at time: Double) {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, time.isFinite, time >= lastTime
        else { return }
        if self.width != width {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            self.width = width
        }
        lastTime = time
        model.prepare(width: width, viewportWidth: viewportWidth, at: time)
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
        height = contentY + model.preferredHeight + 20
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, height - contentY - 20))
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false
    ) {
        guard time.isFinite, time >= lastTime else { return }
        model.advance(
            at: time, visible: available && body.clipped(to: viewport).height > 0,
            reducedMotion: reducedMotion)
        measure(width: body.width, viewportWidth: viewport.width, at: time)
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        if value == Self.id + ".copy" { return model.requestCopy(at: time) != nil }
        if let label = model.label(forTabID: value, id: Self.id) {
            _ = model.select(label, at: time)
            return true
        }
        return false
    }
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] {
        model.navigationCandidates(hits, id: Self.id)
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init("Tabbed example", .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            id: Self.id, in: contentBounds(in: body), focused: focused, hovered: hovered,
            into: &list)
    }
}

public extension UILibrary {
    static func codeTabsBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(154, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y, max(0, frame.width - 40), frame.height)
    }
}
