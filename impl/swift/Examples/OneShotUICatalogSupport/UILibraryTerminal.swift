import StingRender
import Foundation
import OneShotUI

/// Exact CodeSection.tsx:224 fixture at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92, composed with the native SDK player.
public struct UILibraryTerminalState: Sendable {
    public static let id = "code.terminal"
    public static let caption = "Commands type out, output streams in"
    public static let fixture: [UITerminal.Line] = [
        .command("npm create flow@latest my-app"),
        .output([.init("Creating project in ./my-app", .muted)]),
        .output([.init("✔", .success), .init(" Scaffolded 14 files", .text)]),
        .output([
            .init("✔", .success), .init(" Installed 212 packages ", .text),
            .init("in 3.1s", .muted),
        ]),
        .command("cd my-app && npm run dev"),
        .output([.init("▲", .accent), .init(" Ready in 640 ms", .text)]),
        .output([.init("  Local:   ", .text), .init("http://localhost:3000", .accent)]),
        .output([
            .init("!", .warning), .init(" 1 flow has no retries set ", .text),
            .init("(csv-import)", .muted),
        ]),
        .command("npm test"),
        .output([
            .init("✔", .success), .init(" 48 passed ", .text), .init("· 3 files · 1.2s", .muted),
        ]),
        .output([.init("Coverage", .muted), .init(" 91.4%", .text)]),
    ]
    public internal(set) var model = UITerminal(lines: UILibraryTerminalState.fixture)
    public private(set) var height = 0.0, contentY = 76.0, lastTime = 0.0
    private var width = -1.0, captionLines: [String] = []
    public init() {}
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public mutating func measure(
        width: Double, viewportWidth: Double, at time: Double, coarse: Bool = false
    ) {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, time.isFinite, time >= lastTime
        else { return }
        if self.width != width {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            self.width = width
        }
        lastTime = time
        model.prepare(width: width, coarse: coarse, at: time)
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
        height = contentY + model.preferredHeight + 20
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, height - contentY - 20))
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard time.isFinite, time >= lastTime else { return }
        measure(width: body.width, viewportWidth: viewport.width, at: time, coarse: coarse)
        let terminal = contentBounds(in: body), intersection = terminal.clipped(to: viewport)
        let fraction =
            available && terminal.width > 0 && terminal.height > 0
            ? (intersection.width / terminal.width) * (intersection.height / terminal.height) : 0
        model.advance(at: time, visibleFraction: fraction, reducedMotion: reducedMotion)
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard value == Self.id + ".replay" else { return false }
        return model.replay(at: time) != nil
    }
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] { hits }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init("Terminal", .text, style: .init(bold: true))], 14, false))
        for (index, line) in captionLines.enumerated() {
            list.text(
                line, body.x, body.y + 44 + Double(index) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            id: Self.id, in: contentBounds(in: body), focused: focused, hovered: hovered,
            into: &list)
    }
}

public extension UILibrary {
    static func terminalBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(156, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y, max(0, frame.width - 40), frame.height)
    }
}
