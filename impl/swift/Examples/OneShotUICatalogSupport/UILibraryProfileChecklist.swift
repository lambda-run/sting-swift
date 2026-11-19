import StingRender
import OneShotUI

/// PagesSection fixture content belongs to the catalog, never to the SDK block.
public struct UILibraryProfileState: Sendable {
    public static let id = "pages.profile"
    public static let summary = "Cover, avatar, stats and tabs. Follow toggles and the count rolls."
    public enum Effect: Sendable, Equatable {
        case followChange(Bool)
        case message
        case toast(title: String, description: String)
    }
    public private(set) var model = UIProfileCard(
        name: "Alex Lee",
        bio: "Design engineer at Northwind. Calm interfaces, fast feedback. Zürich.", pro: true,
        followers: 12849, following: 312, projects: 48,
        tabs: [
            .init(
                "posts", "Posts",
                parts: [
                    .post(title: "Designing calm dashboards", date: "2 days ago", color: .accent),
                    .post(
                        title: "Motion as feedback, not decoration", date: "1 week ago",
                        color: .syntaxString),
                ]),
            .init(
                "projects", "Projects", parts: [.badges(["UI library", "Flows", "Northwind web"])]),
            .init(
                "about", "About",
                parts: [
                    .text(
                        "Previously at Linear-style startups. Speaks English and German. Joined March 2021."
                    )
                ]),
        ])
    public private(set) var contentHeight = 0.0, metricRevision = 0, lastTime = 0.0,
        descriptionLines: [String] = []
    public var height: Double { contentHeight }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    private var width = -1.0, contentY = 0.0, available = false, coarse = false,
        effects: [Effect] = []
    public init() {}
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite else { return contentHeight }
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                Self.summary, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        self.coarse = coarse
        let previous = model.metricRevision
        let modelHeight = model.measure(width: width, coarse: coarse)
        if model.metricRevision != previous { metricRevision += 1 }
        contentHeight = contentY + modelHeight + 20
        return contentHeight
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, model.height)
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard now.isFinite, now >= lastTime,
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.height >= 0, viewport.width >= 0,
            viewport.height >= 0
        else { return }
        lastTime = now
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        let bounds = contentBounds(in: body), overlap = bounds.clipped(to: viewport)
        self.available = available && overlap.width > 0 && overlap.height > 0
        model.prepare(
            in: bounds, at: now, visible: self.available, reducedMotion: reducedMotion,
            coarse: coarse)
        drain()
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard now.isFinite, now >= lastTime, available else { return false }
        let handled: Bool
        if value == Self.id + ".follow" {
            handled = model.toggle(at: now)
        } else if value == Self.id + ".message" {
            handled = model.message(at: now)
        } else if value.hasPrefix(Self.id + ".tab.") {
            handled = model.select(String(value.dropFirst(Self.id.count + 5)), at: now)
        } else {
            return false
        }
        if handled {
            lastTime = now
            drain()
        }
        return handled
    }
    @discardableResult public mutating func key(_ key: String, focused: String?, at now: Double)
        -> Bool
    {
        guard now.isFinite, now >= lastTime, available, let focused else { return false }
        if key == "Enter" || key == " " {
            if focused == Self.id + ".follow" || focused == Self.id + ".message" {
                return activate(focused, at: now)
            }
        }
        guard focused.hasPrefix(Self.id + ".tab.") else { return false }
        let handled = model.key(key, focused: String(focused.dropFirst(Self.id.count + 1)), at: now)
        if handled {
            lastTime = now
            drain()
        }
        return handled
    }
    private mutating func drain() {
        for effect in model.takeEffects() {
            switch effect {
            case .followChange(let value): effects.append(.followChange(value))
            case .message:
                effects.append(.message)
                effects.append(
                    .toast(title: "Message Alex", description: "Opens a conversation in the inbox"))
            }
        }
    }
    public mutating func takeEffects() -> [Effect] {
        drain()
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        let stop = model.navigation.tabStopID.map { Self.id + ".tab." + $0 }
        return hits.filter { !$0.value.hasPrefix(Self.id + ".tab.") || $0.value == stop }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body.width == width else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Profile", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            id: Self.id, in: contentBounds(in: body), focused: focused, hovered: hovered,
            into: &list)
    }
}

public struct UILibraryChecklistState: Sendable {
    public static let id = "pages.checklist"
    public static let summary = "Progress ring, tick items off, celebrate at 100%"
    public enum Effect: Sendable, Equatable {
        case change([String])
        case complete
        case toast(title: String, description: String)
    }
    public private(set) var model = UIOnboardingChecklist(
        tasks: [
            .init("workspace", "Create your workspace", estimate: "~1 min"),
            .init("invite", "Invite a teammate", estimate: "~1 min"),
            .init("data", "Connect your data", estimate: "~3 min"),
            .init("dashboard", "Build your first dashboard", estimate: "~5 min"),
            .init("alerts", "Set up alerts", estimate: "~2 min"),
        ], defaultValue: ["workspace", "invite"])
    public private(set) var contentHeight = 0.0, metricRevision = 0, lastTime = 0.0,
        descriptionLines: [String] = []
    public var height: Double { contentHeight }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    private var width = -1.0, contentY = 0.0, available = false, effects: [Effect] = []
    public init() {}
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite else { return contentHeight }
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                Self.summary, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        let previous = model.metricRevision
        let modelHeight = model.measure(width: width, coarse: coarse)
        if model.metricRevision != previous { metricRevision += 1 }
        contentHeight = contentY + modelHeight + 20
        return contentHeight
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, model.height)
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard now.isFinite, now >= lastTime,
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.height >= 0, viewport.width >= 0,
            viewport.height >= 0
        else { return }
        lastTime = now
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        let bounds = contentBounds(in: body), overlap = bounds.clipped(to: viewport)
        self.available = available && overlap.width > 0 && overlap.height > 0
        model.prepare(
            in: bounds, viewport: viewport, at: now, visible: self.available,
            reducedMotion: reducedMotion, coarse: coarse)
        drain()
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard now.isFinite, now >= lastTime, available,
            let id = model.taskID(for: value, prefix: Self.id)
        else { return false }
        let handled = model.toggle(id, at: now)
        if handled {
            lastTime = now
            drain()
        }
        return handled
    }
    @discardableResult public mutating func key(_ key: String, focused: String?, at now: Double)
        -> Bool
    {
        guard key == " " || key == "Enter", let focused else { return false }
        return activate(focused, at: now)
    }
    private mutating func drain() {
        for effect in model.takeEffects() {
            switch effect {
            case .change(let value): effects.append(.change(value))
            case .complete:
                effects.append(.complete)
                effects.append(.toast(title: "Setup complete", description: "You’re ready to go"))
            }
        }
    }
    public mutating func takeEffects() -> [Effect] {
        drain()
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body.width == width else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Onboarding checklist", .text, style: TextStyle(bold: true))], 14,
                false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            id: Self.id, in: contentBounds(in: body), focused: focused, hovered: hovered,
            into: &list)
    }
    public func drawConfetti<List: ControlDrawing>(into list: inout List) {
        model.drawConfetti(into: &list)
    }

}
