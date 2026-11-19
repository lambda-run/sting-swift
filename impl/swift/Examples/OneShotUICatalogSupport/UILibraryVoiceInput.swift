import StingRender
import Foundation
import OneShotUI

public struct UILibraryVoiceInputState: Sendable {
    public static let cardIndex = 176, id = "ai.voice", title = "Voice input",
        caption = "Live waveform while listening"
    public typealias Field = UILibraryAIField
    public typealias Effect = UIVoiceInput.Effect
    public private(set) var model = UIVoiceInput(transcript: "Move the meeting to three"),
        height = 160.0, lastTime = 0.0, generation: UInt64 = 1, focusedID: String?
    public var fields: [Field] { [] }
    public var nativeInputIDs: Set<String> { [] }
    public var overlayPanels: [Rect] { [] }
    public var overlayPanel: Rect? { nil }
    public var isAnimating: Bool { available && model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public var available: Bool { !disposed && visible && enabled }
    private var body = Rect(0, 0, 0, 0), contentY = 76.0, captionLines: [String] = [],
        preparedWidth = -1.0, visible = false, enabled = true, disposed = false, coarse = false
    public init() {}
    public init(model: UIVoiceInput) { self.model = model }
    private func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at now: Double? = nil, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, width <= 16384, viewportWidth.isFinite, viewportWidth >= 0
        else { return height }
        if preparedWidth != width {
            preparedWidth = width
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
        self.coarse = coarse
        height = contentY + (coarse ? 44 : 36) + 8 + 40 + 20
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.width <= 16384, body.height >= 0,
            viewport.width >= 0, viewport.height >= 0
        else { return }
        lastTime = now
        self.body = body
        enabled = available
        let r = body.clipped(to: viewport)
        visible = r.width > 0 && r.height > 0
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        model.advance(at: now, visible: self.available, reducedMotion: reducedMotion)
        model.prepare(width: body.width)
    }
    public mutating func synchronize(transcript: String? = nil, listening: Bool?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.synchronize(transcript: transcript, listening: listening, at: now)
        model.prepare(width: body.width)
    }
    @discardableResult public mutating func activate(_ id: String, at now: Double) -> Bool {
        guard accepts(now), available, id == Self.id + ".toggle" else { return false }
        lastTime = now
        return model.toggle(at: now)
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, at now: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard !isComposing, !isEditing, !modifiers.reservesNavigation,
            ["Enter", " "].contains(key), let focused
        else { return false }
        return activate(focused, at: now)
    }
    public mutating func focus(_ id: String?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        focusedID = id
    }
    @discardableResult public mutating func updateField(
        id: String, text: String, selection: NSRange? = nil, isComposing: Bool = false,
        generation: UInt64? = nil, at now: Double
    ) -> Bool { false }
    @discardableResult public mutating func commitField(_ id: String, at now: Double) -> Bool {
        false
    }
    public mutating func blurField(_ id: String, at now: Double) {}
    public mutating func takeEffects() -> [Effect] { model.takeEffects() }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.unmount(at: now)
        disposed = true
        visible = false
        generation &+= 1
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] { hits }
    public func draw(
        in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard !disposed, body == self.body else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init(Self.title, .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        var buffer = DrawingList<HitAction>(width: body.width, height: height)
        model.draw(
            in: Rect(body.x, body.y + contentY, body.width, max(0, height - contentY - 20)),
            id: Self.id, coarse: coarse, focused: focused, hovered: hovered, into: &buffer)
        list.commands += buffer.commands
        list.hits += buffer.hits
    }
    public func drawOverlays(
        viewport: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {}
    public func drawOverlays(
        nativeInputs: Set<String> = [], focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {}
}
