import StingRender
import Foundation
@testable import OneShotUI

/// Complete pinned six-week launch plan. Fixture identity is separate from the
/// reusable scheduler; there are no generated tasks, providers or fake events.
public struct UILibraryGanttState: Sendable {
    public static let phases: [UIGantt.Phase] = [
        .init(
            "disc", "Discovery",
            tasks: [
                .init(
                    "res", "Research", start: 0, duration: 5, progress: 1, owner: "AL",
                    color: .accent),
                .init(
                    "int", "Interviews", start: 3, duration: 6, progress: 1, owner: "BK",
                    color: .accent),
            ]),
        .init(
            "des", "Design",
            tasks: [
                .init(
                    "wf", "Wireframes", start: 9, duration: 5, progress: 1, owner: "BK",
                    color: .syntaxNumber),
                .init(
                    "vd", "Visual design", start: 14, duration: 8, progress: 0.6, owner: "CM",
                    color: .syntaxNumber),
            ]),
        .init(
            "bld", "Build",
            tasks: [
                .init(
                    "api", "API", start: 15, duration: 13, progress: 0.35, owner: "DN",
                    color: .syntaxString),
                .init(
                    "fe", "Frontend", start: 22, duration: 10, progress: 0.1, owner: "EP",
                    color: .syntaxString),
                .init(
                    "qa", "QA", start: 32, duration: 5, progress: 0, owner: "CM", color: .warning),
            ]),
        .init(
            "lch", "Launch",
            tasks: [
                .init(
                    "docs", "Docs", start: 31, duration: 6, progress: 0, owner: "AL", color: .muted),
                .init(
                    "go", "Go live", start: 38, duration: 0, progress: 0, owner: "EP",
                    color: .syntaxNumber),
            ]),
    ]
    public static let dependencies: [UIGantt.Dependency] = [
        .init("res", "wf"), .init("int", "wf"), .init("wf", "vd"), .init("vd", "fe"),
        .init("api", "qa"), .init("fe", "qa"), .init("qa", "go"), .init("docs", "go"),
    ]
    public static let people = [
        "AL": "Alex Lee", "BK": "Bea Kim", "CM": "Chris Moe", "DN": "Dana Ng", "EP": "Eli Park",
    ]
    public private(set) var model = UIGantt(
        phases: Self.phases, dependencies: Self.dependencies,
        start: UICalendarDate(year: 2026, month: 10, day: 19)!, days: 42, today: 19,
        people: Self.people, milestone: "go", magnets: .init())
    public private(set) var contentHeight = 0.0, descriptionLines: [String] = [], metricRevision = 0
    private var preparedWidth = -1.0, top = 0.0
    public init() {}
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    /// Sample prior visibility before the gallery freezes its shared height.
    /// This method never chooses actual visibility or tooltip placement.
    public mutating func measure(
        width: Double, viewportWidth: Double, at now: Double, reducedMotion: Bool = false,
        coarse: Bool = false
    ) {
        guard width.isFinite, width >= 0, now.isFinite, now >= model.lastTime else { return }
        if width != preparedWidth {
            preparedWidth = width
            descriptionLines = TextTypography.chunks(
                "The plan: phases, progress, dependencies and milestones. Drag a bar to move it (on touch, hold it first), drag its right edge to change duration; dependants reschedule automatically.",
                width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        top = 44 + Double(descriptionLines.count) * 16 + 16
        model.prepare(
            width: width, viewportWidth: viewportWidth, coarse: coarse, at: now,
            visible: model.visible, reducedMotion: reducedMotion)
        contentHeight = top + model.contentHeight + 20
    }
    /// `body` retains cardTop y and only insets the full-row card horizontally.
    /// Source inView is once, amount0.3 of the chart box, not a dummy origin.
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, reducedMotion: Bool = false,
        coarse: Bool = false, available: Bool = true
    ) {
        guard now.isFinite, now >= model.lastTime else { return }
        measure(
            width: body.width, viewportWidth: viewport.width, at: now, reducedMotion: reducedMotion,
            coarse: coarse)
        let area = Rect(body.x, body.y + top, body.width, model.contentHeight),
            chart = model.layout(in: area)?.chart ?? area, overlap = chart.clipped(to: viewport),
            visible =
                available && overlap.width > 0 && overlap.height > 0 && chart.height > 0
                && (model.hasRevealed || overlap.height / chart.height >= 0.3)
        if !available { model.unmount(at: now) }
        model.prepare(
            width: body.width, viewportWidth: viewport.width, coarse: coarse, at: now,
            visible: visible, reducedMotion: reducedMotion)
        contentHeight = top + model.contentHeight + 20
    }
    public func chartBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + top, body.width, model.contentHeight)
    }
    @discardableResult public mutating func perform(
        at now: Double, _ action: (inout UIGantt) -> Void
    ) -> [UIGantt.Effect] {
        guard now.isFinite, now >= model.lastTime else { return [] }
        action(&model)
        return model.takeEffects()
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body.width == preparedWidth else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Gantt", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(in: chartBounds(in: body), focused: focused, hovered: hovered, into: &list)
    }
    public func drawOverlay(viewport: Rect, into list: inout DisplayList) {
        model.drawTooltip(viewport: viewport, into: &list)
    }
}
