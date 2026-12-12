import StingRender
import Foundation
import CoreText
@testable import OneShotUI

/// The two pinned OverlaysSection palette owners. The fake providers use only
/// authored deterministic fixtures and exact latency; no OS, RNG, storage or I/O.
public struct UILibraryCommandPalettesState: Sendable {
    public enum Kind: Sendable { case basic, pagesAndAsync }
    public let kind: Kind
    public var id: String { kind == .basic ? "overlays.palette.basic" : "overlays.palette.async" }
    public private(set) var model: UICommandPalette
    public private(set) var last = "", lastTime = 0.0, available = false, contentHeight = 0.0,
        metricRevision = 0
    public private(set) var descriptionLines: [String] = [], captionLines: [String] = []
    public var editorBounds: Rect? {
        guard available, model.open, let g = model.layout else { return nil }
        let scale = model.panelScale, cx = g.panel.x + g.panel.width / 2,
            cy = g.panel.y + g.panel.height / 2
        return Rect(
            cx + (g.input.x - cx) * scale, cy + (g.input.y - cy) * scale + model.panelY,
            g.input.width * scale, g.input.height * scale)
    }
    public var editorOpacity: Double { model.open ? model.panelOpacity : 0 }
    public var editorScale: Double { model.panelScale }
    public var editorID: String { id + ".input" }
    public var editorText: String { model.query }
    public var height: Double { contentHeight }
    public var isOpen: Bool { model.open }
    public var hasOverlay: Bool { model.mounted }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? {
        ([model.nextDeadline, job?.deadline].compactMap { $0 }).min()
    }
    public var nextOwnerDeadline: Double? {
        ([model.nextLoadDeadline, job?.deadline].compactMap { $0 }).min()
    }
    public var preferredFrameInterval: Double { 1 / 60 }
    private var measuredLast = "", lastLines: [String] = [], lastOnOwnRow = false
    private var body: Rect?, viewport: Rect?, width = -1.0, coarse = false, contentY = 0.0,
        captionY = 0.0, reducedMotion = false, mounted = true
    private var effects: [UICommandPalette.Effect] = [], job: Job?
    private struct Job: Sendable { let request: UICommandPalette.Request, deadline: Double }
    public init(kind: Kind, commands: [UICommandPalette.Command]? = nil, recentIDs: [String] = []) {
        self.kind = kind
        model = UICommandPalette(
            commands: commands ?? (kind == .basic ? Self.basicCommands : Self.pageCommands),
            open: false,
            placeholder: kind == .basic
                ? "Search components, use cases, actions, themes…"
                : "Search issues, people, actions…", suggestion: kind == .basic ? "chart" : "fix",
            loader: kind == .basic ? nil : "issues", recents: kind == .basic ? 0 : 3,
            recentKey: kind == .basic ? nil : "showcase:palette-recents", recentIDs: recentIDs)
    }
    public var title: String {
        kind == .basic ? "Command palette" : "Command palette · pages and async"
    }
    public var description: String {
        kind == .basic
            ? "Keyboard access to everything. Every word must match; tags show why."
            : "Groups, nested pages (Enter opens, Backspace on an empty search goes back), results from an API as you type (debounced, the stale request aborted), recent commands, and a virtualised list for long results."
    }
    public var caption: String {
        kind == .basic
            ? (coarse ? "or tap the search icon in the header" : "")
            : "Try “Assign to…” (people load as you type), “Add label…” (two levels), or type “fix” for hundreds of issues from the fake API."
    }
    /// Pure measurement: no provider, placement, visibility, animation or clock.
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite else { return contentHeight }
        if self.width != width || self.coarse != coarse || measuredLast != last {
            self.width = width
            self.coarse = coarse
            measuredLast = last
            descriptionLines = Self.lines(description, width: width, size: 11)
            captionLines = caption.isEmpty ? [] : Self.lines(caption, width: width, size: 12)
            let
                line = CTLineCreateWithAttributedString(
                    TextTypography.attributed([StyledTextRun(last, .text)], size: 12)),
                lastWidth = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
            lastOnOwnRow = !last.isEmpty && lastWidth + min(120, width) + 8 > width
            lastLines =
                last.isEmpty
                ? []
                : Self.lines(
                    last, width: lastOnOwnRow ? width : max(1, width - min(120, width) - 8),
                    size: 12)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        captionY =
            contentY + (coarse ? 40 : 32) + 12
            + (lastOnOwnRow ? 8 + Double(lastLines.count) * 18 : 0)
        contentHeight =
            (captionLines.isEmpty
                ? contentY + (coarse ? 40 : 32) : captionY + Double(captionLines.count) * 18) + 20
        return contentHeight
    }
    private static func lines(_ text: String, width: Double, size: Double) -> [String] {
        TextTypography.chunks(text, width: max(1, width), size: size, mono: false).map(\.text)
    }
    public func triggerBounds(in body: Rect) -> Rect? {
        guard body.width == width else { return nil }
        return Rect(body.x, body.y + contentY, min(120, body.width), coarse ? 40 : 32)
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard mounted, now.isFinite, now >= lastTime,
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0
        else { return }
        self.body = body
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        // Visibility is independent of lifecycle. App hiding pauses visual
        // motion while retaining the open page and completing owned API work;
        // only explicit close or unmount cancels a provider.
        process(through: now)
        lastTime = now
        model.advance(at: now, visible: available, reducedMotion: reducedMotion)
        model.prepare(viewport: viewport, coarse: coarse)
        drain(at: now)
    }
    private mutating func process(through now: Double) {
        while let due = nextOwnerDeadline, due <= now {
            let time = max(model.lastTime, due)
            model.advance(at: time, visible: available, reducedMotion: reducedMotion)
            drain(at: time)
            if let job, job.deadline <= time {
                self.job = nil
                _ = model.complete(
                    job.request, result: .success(Self.results(job.request)), at: time)
                drain(at: time)
            }
        }
    }
    private mutating func drain(at now: Double) {
        for effect in model.takeEffects() {
            switch effect {
            case .openChanged(let value):
                model.synchronizeOpen(value, at: now)
                drain(at: now)
            case .load(let request):
                job = Job(
                    request: request,
                    deadline: now
                        + (request.loader == "people"
                            ? 0.25 : 0.3 + Double(request.query.utf16.count) * 0.01))
            case .cancel(let request): if job?.request == request { job = nil }
            case .run(let action):
                if kind == .pagesAndAsync { last = action }
                effects.append(effect)
            default: effects.append(effect)
            }
        }
    }
    private func accepts(_ now: Double) -> Bool {
        mounted && now.isFinite && now >= lastTime && now >= model.lastTime
    }
    private mutating func advanceBeforeEvent(at now: Double) {
        process(through: now)
        lastTime = now
        model.advance(at: now, visible: available, reducedMotion: reducedMotion)
        drain(at: now)
    }
    public mutating func setOpen(_ value: Bool, at now: Double) {
        guard accepts(now), available || !value else { return }
        advanceBeforeEvent(at: now)
        model.setOpen(value, at: now)
        drain(at: now)
        if let viewport { model.prepare(viewport: viewport, coarse: coarse) }
    }
    public mutating func input(_ text: String, at now: Double) {
        guard accepts(now) else { return }
        advanceBeforeEvent(at: now)
        model.input(text, at: now)
        drain(at: now)
    }
    public mutating func didRestoreFocus(token: Int, at now: Double) {
        guard accepts(now) else { return }
        advanceBeforeEvent(at: now)
        model.didRestoreFocus(token: token, at: now)
        drain(at: now)
    }
    public mutating func synchronizeCommands(_ commands: [UICommandPalette.Command], at now: Double)
    {
        guard accepts(now) else { return }
        advanceBeforeEvent(at: now)
        model.synchronizeCommands(commands, at: now)
        drain(at: now)
    }
    public mutating func synchronizeRecentIDs(_ ids: [String], at now: Double) {
        guard accepts(now) else { return }
        advanceBeforeEvent(at: now)
        model.synchronizeRecentIDs(ids, at: now)
        drain(at: now)
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available, value.hasPrefix(id + ".") else { return false }
        advanceBeforeEvent(at: now)
        let suffix = String(value.dropFirst(id.count + 1))
        var handled = true
        if suffix == "open" {
            model.setOpen(true, at: now)
        } else if suffix == "shield" {
            return true
        } else if suffix == "outside" {
            model.setOpen(false, at: now)
        } else if suffix == "input" {
            effects.append(.focusSearch)
        } else if suffix == "suggest" {
            model.input(model.suggestedQuery, at: now)
        } else if suffix.hasPrefix("option."), let i = Int(suffix.dropFirst(7)) {
            handled = model.choose(i, at: now)
        } else if suffix.hasPrefix("back."), let i = Int(suffix.dropFirst(5)),
            model.pages.indices.contains(i)
        {
            model.back(to: i, at: now)
        } else {
            handled = false
        }
        drain(at: now)
        if let viewport { model.prepare(viewport: viewport, coarse: coarse) }
        return handled
    }
    @discardableResult public mutating func key(
        _ key: UICommandPalette.Key, at now: Double, isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), available else { return false }
        advanceBeforeEvent(at: now)
        let handled = model.key(key, at: now, isComposing: isComposing)
        drain(at: now)
        return handled
    }
    public mutating func hover(_ index: Int, at now: Double) {
        guard accepts(now), available else { return }
        advanceBeforeEvent(at: now)
        model.hover(index, at: now)
    }
    @discardableResult public mutating func scroll(delta: Double, at now: Double) -> Bool {
        guard accepts(now), available else { return false }
        advanceBeforeEvent(at: now)
        return model.scroll(by: delta)
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        advanceBeforeEvent(at: now)
        model.unmount(at: now)
        drain(at: now)
        job = nil
        mounted = false
        available = false
    }
    public mutating func takeEffects() -> [UICommandPalette.Effect] {
        defer { effects = [] }
        return effects
    }
    public func draw(
        in body: Rect, nativeInput: Bool = false, focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        guard let trigger = triggerBounds(in: body) else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init(title, .text, style: .init(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        let value = id + ".open"
        UIControls.button(
            "Open palette", in: trigger,
            state: focused == value ? .focused : hovered == value ? .hovered : .normal,
            action: .choose, value: value, into: &list)
        if kind == .pagesAndAsync {
            for (i, line) in lastLines.enumerated() {
                list.text(
                    line, lastOnOwnRow ? body.x : trigger.x + trigger.width + 8,
                    lastOnOwnRow
                        ? trigger.y + trigger.height + 8 + Double(i) * 18
                        : trigger.y + (trigger.height - 18) / 2,
                    lastOnOwnRow ? body.width : max(0, body.width - trigger.width - 8), size: 12,
                    ink: .muted)
            }
        }
        for (i, line) in captionLines.enumerated() {
            list.text(
                line, body.x, body.y + captionY + Double(i) * 18, body.width, size: 12, ink: .muted)
        }
    }
    public func drawOverlay(
        viewport: Rect, nativeInput: Bool = false, focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        guard available else { return }
        model.draw(
            id: id, nativeInput: nativeInput, focused: focused, hovered: hovered, into: &list)
    }

    public static let people = [
        "Alex Lee", "Bea Kim", "Chris Moe", "Dana Ng", "Eli Park", "Fay Ito", "Gus Roy", "Hana Ali",
        "Ivo Berg", "Jo Marsh", "Kai Sun", "Lea Brun",
    ]
    public struct Issue: Sendable, Equatable { public let number: Int, title, team: String }
    public static let issues: [Issue] = (0..<2400).map { i in
        let
            verbs = [
                "Fix", "Add", "Remove", "Refactor", "Document", "Speed up", "Test", "Polish",
                "Migrate", "Localise",
            ],
            nouns = [
                "date picker", "billing page", "search index", "login flow", "CSV export",
                "dark mode", "onboarding tour", "data grid", "webhooks", "chart tooltips",
                "file upload", "notifications", "API keys", "audit log", "mobile nav",
                "command palette",
            ]
        return Issue(
            number: 1000 + i, title: verbs[i % 10] + " " + nouns[(i * 7) % 16],
            team: ["Web", "Platform", "Design", "Mobile"][i % 4])
    }
    private static func results(_ request: UICommandPalette.Request) -> [UICommandPalette.Command] {
        let q = UICommandPalette.sourceTrim(request.query.lowercased())
        if request.loader == "people" {
            return people.filter { q.isEmpty || $0.lowercased().contains(q) }.map {
                .init(id: "p:" + $0, label: $0, group: "People", action: "Assigned to " + $0)
            }
        }
        guard request.loader == "issues", !q.isEmpty else { return [] }
        return issues.filter {
            ($0.title + " " + $0.team + " \($0.number)").lowercased().contains(q)
        }.prefix(400).map {
            .init(
                id: "i:\($0.number)", label: $0.title, group: "Issues", icon: .artifact,
                hint: "#\($0.number) · " + $0.team, action: "Opened #\($0.number) " + $0.title)
        }
    }
    public static let pageCommands: [UICommandPalette.Command] = [
        .init(
            id: "new-issue", label: "New issue", group: "Actions", icon: .add, shortcut: "C",
            action: "Created a new issue"),
        .init(
            id: "assign", label: "Assign to…", group: "Actions", icon: .person, loader: "people",
            placeholder: "Search people…"),
        .init(
            id: "status", label: "Change status…", group: "Actions", icon: .check,
            children: ["Backlog", "Todo", "In progress", "In review", "Done"].map {
                .init(id: "s:" + $0, label: $0, group: "Status", action: "Status set to " + $0)
            }),
        .init(
            id: "labels", label: "Add label…", group: "Actions", icon: .star,
            children: [
                .init(
                    id: "l-type", label: "Type…", group: "Labels",
                    children: ["Bug", "Feature", "Chore"].map {
                        .init(id: "lt:" + $0, label: $0, action: "Labelled " + $0)
                    }),
                .init(
                    id: "l-area", label: "Area…", group: "Labels",
                    children: ["Web", "Platform", "Design", "Mobile"].map {
                        .init(id: "la:" + $0, label: $0, action: "Labelled " + $0)
                    }),
            ]),
        .init(
            id: "inbox", label: "Go to inbox", group: "Navigation", icon: .conversation,
            shortcut: "G I", action: "Opened the inbox"),
        .init(
            id: "settings", label: "Go to settings", group: "Navigation", icon: .settings,
            shortcut: "G S", action: "Opened settings"),
        .init(
            id: "theme", label: "Switch theme…", group: "Preferences", icon: .sun,
            children: ["Light", "Dark", "System"].map {
                .init(id: "t:" + $0, label: $0, action: "Theme: " + $0)
            }),
    ]
    /// Exact fixed shell commands from showcase/index.tsx 438–457. The native
    /// host injects its real mounted Sections, Components, Tags and Themes ahead
    /// of these through init(commands:) or synchronizeCommands; no phantom cards.
    public static let basicCommands: [UICommandPalette.Command] = [
        .init(
            id: "act-toggle", label: "Toggle light / dark", group: "Actions", icon: .moon,
            shortcut: "⌘⇧L", keywords: ["theme", "mode", "dark mode", "light mode", "switch"],
            hint: "Theme", action: "act-toggle"),
        .init(
            id: "act-settings", label: "Open theme settings", group: "Actions", icon: .settings,
            keywords: [
                "appearance", "colours", "colors", "customise", "radius", "font", "palette",
            ], hint: "Appearance panel", action: "act-settings"),
        .init(
            id: "act-toast", label: "Show a toast", group: "Actions", icon: .bell,
            keywords: ["notification", "feedback", "demo"], hint: "Demo", action: "act-toast"),
        .init(
            id: "act-keys", label: "Keyboard shortcuts", group: "Actions", icon: .keyboard,
            shortcut: "?", keywords: ["help", "keys", "hotkeys", "keyboard"], hint: "Help",
            action: "act-keys"),
        .init(
            id: "act-modal", label: "Open modal", group: "Actions", icon: .stackedPanes,
            keywords: ["dialog", "overlay", "demo", "confirm"], hint: "Overlays demo",
            action: "act-modal"),
        .init(
            id: "act-drawer", label: "Open drawer", group: "Actions", icon: .panel,
            keywords: ["sheet", "side panel", "filters", "overlay", "demo"], hint: "Overlays demo",
            action: "act-drawer"),
        .init(
            id: "act-filter", label: "Filter components", group: "Actions", icon: .search,
            shortcut: "/", keywords: ["search", "sidebar", "tags", "use case"], hint: "Sidebar",
            action: "act-filter"),
        .init(
            id: "qa-toggle", label: "Design QA", group: "Tools", icon: .sliders, shortcut: "⇧D",
            keywords: ["audit", "spacing", "lint", "design review"], hint: "Panel",
            action: "qa-toggle"),
        .init(
            id: "qa-run", label: "Design QA: run audit", group: "Tools", icon: .check,
            keywords: ["audit", "spacing", "contrast", "alignment", "score"],
            hint: "Scan every card", action: "qa-run"),
        .init(
            id: "qa-measure", label: "Design QA: measure", group: "Tools", icon: .sliders,
            shortcut: "M", keywords: ["box model", "distance", "gap", "ruler", "spacing"],
            hint: "Hover to measure", action: "qa-measure"),
        .init(
            id: "qa-grid", label: "Design QA: grid overlay", group: "Tools", icon: .stackedPanes,
            shortcut: "G", keywords: ["8px", "baseline", "grid", "spacing"], hint: "Toggle",
            action: "qa-grid"),
        .init(
            id: "qa-outline", label: "Design QA: outlines", group: "Tools", icon: .stackedPanes,
            shortcut: "O", keywords: ["outline", "boxes", "debug", "layout"], hint: "Toggle",
            action: "qa-outline"),
        .init(
            id: "qa-cls", label: "Design QA: layout shift (CLS)", group: "Tools", icon: .chart,
            keywords: ["cls", "web vitals", "performance", "jank", "shift"], hint: "Live meter",
            action: "qa-cls"),
        .init(
            id: "mode-light", label: "Mode: Light", group: "Appearance", icon: .sun,
            action: "mode-light"),
        .init(
            id: "mode-dark", label: "Mode: Dark", group: "Appearance", icon: .moon,
            action: "mode-dark"),
        .init(
            id: "mode-system", label: "Mode: System", group: "Appearance", icon: .monitor,
            action: "mode-system"),
    ]
}
