import StingRender
import Foundation
@testable import OneShotUI

/// Exact LayoutSection.tsx LAYOUT_BOARD specimen; rendering and input ownership
/// remain separate from the reusable board. No provider, clock or native editor.
public struct UILibraryKanbanState: Sendable {
    public static let id = "layout.kanban"
    public static let title = "Kanban board"
    public static let caption =
        "Drag cards between columns and drag a column header to reorder columns. On touch, press and hold a card to pick it up. In progress has a WIP limit of 3."
    public static let fixture: [UIKanban.Column] = [
        .init(
            id: "backlog", title: "Backlog", color: .muted,
            cards: [
                .init(
                    id: "k1", title: "Interview five enterprise customers",
                    tag: .init("Research", tone: .ok), priority: .high, due: "Nov 12",
                    assignees: ["Alex Lee"],
                    checklist: [
                        .init("Draft script", done: true), .init("Book calls", done: true),
                        .init("Run 5 interviews"), .init("Synthesis doc"),
                    ]),
                .init(
                    id: "k2", title: "Empty states for reports", tag: .init("Design", tone: .warn),
                    priority: .low, due: "Nov 14", assignees: ["Bea Kim"],
                    cover: .init(.syntaxNumber, .warning)),
                .init(
                    id: "k3", title: "Write API pagination guide",
                    tag: .init("Docs", tone: .neutral), priority: .medium, due: "Nov 18",
                    assignees: ["Dana Ng"], blocked: "#471 cursor API"),
            ]),
        .init(
            id: "doing", title: "In progress", color: .accent, limit: 3,
            cards: [
                .init(
                    id: "k4", title: "Migrate auth to passkeys", tag: .init("Eng", tone: .accent),
                    priority: .high, due: "Nov 9", assignees: ["Chris Moe", "Dana Ng", "Alex Lee"],
                    comments: 6, attachments: 2,
                    pr: .init(
                        "#482",
                        checks: [.init("Build", .ok), .init("Tests", .ok), .init("E2E", .running)])),
                .init(
                    id: "k5", title: "Cut dashboard p95 latency", tag: .init("Perf", tone: .warn),
                    priority: .medium, due: "Nov 10", assignees: ["Eli Park"],
                    metric: .init(
                        "p95", value: "182 ms", delta: -12,
                        trend: [260, 248, 251, 230, 222, 210, 205, 196, 190, 182],
                        lowerIsBetter: true)),
            ]),
        .init(
            id: "review", title: "Review", color: .warning,
            cards: [
                .init(
                    id: "k6", title: "Fix CSV export encoding", tag: .init("Bug", tone: .bad),
                    priority: .high, due: "Nov 8", assignees: ["Eli Park", "Bea Kim"], comments: 3,
                    attachments: 1,
                    pr: .init("#479", checks: [.init("Build", .ok), .init("Tests", .bad)])),
                .init(
                    id: "k7", title: "Rate limiter for webhooks", tag: .init("Eng", tone: .accent),
                    priority: .medium, due: "Nov 11", assignees: ["Dana Ng"]),
            ]),
        .init(
            id: "done", title: "Done", color: .success,
            cards: [
                .init(
                    id: "k8", title: "Dark mode tokens", tag: .init("Design", tone: .warn),
                    priority: .low, due: "Nov 3",
                    assignees: ["Alex Lee", "Bea Kim", "Chris Moe", "Dana Ng"],
                    cover: .init(.text, .accent), comments: 12, attachments: 4)
            ]),
    ]
    public private(set) var model: UIKanban, height = 0.0, descriptionLines: [String] = [],
        metricRevision = 0
    private var width = -1.0, top = 76.0
    public init() {
        model = UIKanban(
            defaultValue: Self.fixture, doneColumn: "done",
            newCard: { title in
                .init(
                    id: "", title: title, tag: .init("Eng", tone: .accent), priority: .medium,
                    due: "Nov 20", assignees: ["Alex Lee"])
            })
    }
    public var lastTime: Double { model.lastTime }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public var dragPreview: UIKanban.DragPreview? { model.dragPreview }
    public var editor: UIKanban.Editor? { model.editor }
    public var editorID: String { Self.id + ".editor" }
    public var editorBounds: Rect? { model.editorBounds }
    public func controlID(_ control: UIKanban.Control) -> String {
        model.id(for: control, prefix: Self.id)
    }
    public func control(for value: String) -> UIKanban.Control? {
        model.control(for: value, prefix: Self.id)
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, viewportWidth >= 0 else {
            return 0
        }
        if width != self.width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            top = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
            metricRevision += 1
        }
        height =
            top + model.measure(width: width, viewportWidth: viewportWidth, coarse: coarse) + 20
        return height
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + top, body.width, max(0, height - top - 20))
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard time.isFinite, time >= lastTime else { return }
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        model.prepare(
            in: contentBounds(in: body), viewport: viewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
        height = top + model.contentSize.height + 20
    }
    public func draw(
        in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body.width == width else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun(Self.title, .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            id: Self.id, focused: focused, hovered: hovered,
            nativeEditor: nativeInputs.contains(editorID), into: &list)
    }
    public func drawOverlays(viewport: Rect, into list: inout DisplayList) {
        model.drawOverlays(id: Self.id, viewport: viewport, into: &list)
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard let c = control(for: value) else { return false }
        return model.activate(c, at: time)
    }
    @discardableResult public mutating func key(
        _ key: UIKanban.Key, focused: String?, at time: Double, alt: Bool = false,
        shift: Bool = false, control: Bool = false, meta: Bool = false, isEditing: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        guard let c = focused.flatMap({ self.control(for: $0) }) else { return false }
        return model.key(
            key, from: c, at: time, alt: alt, shift: shift, control: control, meta: meta,
            isEditing: isEditing, isComposing: isComposing)
    }
    @discardableResult public mutating func pointerDown(
        _ value: String, x: Double, y: Double, pointer: UIKanban.PointerKind = .mouse,
        button: Int = 0, touchActionNone: Bool = false, at time: Double
    ) -> Bool {
        guard let c = control(for: value) else { return false }
        return model.pointerDown(
            c, x: x, y: y, pointer: pointer, button: button, touchActionNone: touchActionNone,
            at: time)
    }
    @discardableResult public mutating func pointerMove(x: Double, y: Double, at time: Double)
        -> Bool
    { model.pointerMove(x: x, y: y, at: time) }
    public mutating func pointerUp(at time: Double, cancelled: Bool = false) {
        model.pointerUp(at: time, cancelled: cancelled)
    }
    public mutating func cancel(at time: Double) { model.cancelPointer(at: time) }
    public mutating func focus(_ value: String?, at time: Double) {
        let target = value.flatMap { control(for: $0) }
        model.focus(target, at: time)
    }
    public mutating func hover(_ value: String?, at time: Double) {
        let target = value.flatMap { control(for: $0) }
        model.hover(target, at: time)
    }
    public mutating func updateEditor(text: String, generation: UInt64, at time: Double) {
        model.updateEditor(text: text, generation: generation, at: time)
    }
    @discardableResult public mutating func commitEditor(
        id: String, generation: UInt64, at time: Double, shift: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        model.commitEditor(
            id: id, generation: generation, at: time, shift: shift, isComposing: isComposing)
    }
    public mutating func cancelEditor(generation: UInt64, at time: Double) {
        model.cancelEditor(generation: generation, at: time)
    }
    @discardableResult public mutating func scroll(
        by vertical: Double, horizontal: Double, at time: Double
    ) -> UIKanban.ScrollResult { model.scroll(by: vertical, horizontal: horizontal, at: time) }
    @discardableResult public mutating func reveal(_ control: UIKanban.Control, at time: Double)
        -> Rect?
    { model.reveal(control, at: time) }
    public mutating func takeEffects() -> [UIKanban.Effect] { model.takeEffects() }
    public mutating func synchronize(value: [UIKanban.Column]?, at time: Double) {
        model.synchronize(value: value, at: time)
    }
    public mutating func consumeClickGuard(at time: Double) -> Bool {
        model.consumeClickGuard(at: time)
    }
}
