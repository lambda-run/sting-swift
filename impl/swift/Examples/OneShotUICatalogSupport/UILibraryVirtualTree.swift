import StingRender
import Foundation
@testable import OneShotUI

/// Literal generator from LayoutSection.tsx at 83a885a. The shared immutable
/// document is indexed once, and no labels require measurement to lay out rows.
public enum UILibraryVirtualTreeFixture {
    public static let title = "Tree view · 10k nodes"
    public static let caption =
        "Ten thousand files in a generated monorepo. Only the rows in view are rendered (flattened open folders), so Expand all stays instant; arrows, Page Up/Down and Home/End scroll the focused row into view."
    public static let packages = [
        "auth", "billing", "search", "analytics", "editor", "checkout", "catalog", "inbox",
        "calendar", "files", "teams", "settings", "reports", "notifications", "onboarding",
        "payments", "pricing", "profile", "admin", "audit", "chat", "docs", "exports", "imports",
        "webhooks",
    ]
    public static let directories = [
        "components", "hooks", "utils", "api", "types", "styles", "tests", "fixtures",
    ]
    public static let words = [
        "Button", "Panel", "Table", "List", "Header", "Footer", "Modal", "Form", "Field", "Card",
        "Badge", "Menu", "Tabs", "Toolbar", "Chart", "Filter", "Row", "Cell", "Item", "View",
    ]
    public static let defaultExpanded: Set<String> = [
        "mono", "packages", "auth", "auth/components",
    ]
    public static let document: UIVirtualTree.Document = {
        let ext = [
            "components": "tsx", "hooks": "ts", "utils": "ts", "api": "ts", "types": "ts",
            "styles": "css", "tests": "tsx", "fixtures": "json",
        ]
        var seed: UInt32 = 42
        func random() -> Double {
            seed = seed &+ 0x6d2b79f5
            var t = (seed ^ (seed >> 15)) &* (1 | seed)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4294967296
        }
        let pkgs = packages.map { pk in
            UIVirtualTree.Node(
                pk, pk,
                children: directories.map { d in
                    UIVirtualTree.Node(
                        pk + "/" + d, d,
                        children: (0..<50).map { i in
                            let word = words[(i + pk.count) % 20],
                                base =
                                    d == "hooks"
                                    ? "use\(word)\(i)"
                                    : d == "tests" ? "\(word)\(i).test" : "\(word)\(i)"
                            return UIVirtualTree.Node(
                                "\(pk)/\(d)/\(i)", base + "." + ext[d]!,
                                size: String(
                                    format: "%.1f KB", locale: Locale(identifier: "en_US_POSIX"),
                                    random() * 12 + 0.3))
                        })
                })
        }
        return UIVirtualTree.Document([
            .init(
                "mono", "monorepo",
                children: [
                    .init("packages", "packages", children: pkgs),
                    .init("readme", "README.md", size: "4.2 KB"),
                    .init("pkgjson", "package.json", size: "1.1 KB"),
                ])
        ])
    }()
    public static func model(all: Bool = false) -> UIVirtualTree {
        UIVirtualTree(
            document: document, defaultExpanded: all ? document.folderIDs : defaultExpanded,
            lines: true, ariaLabel: "Monorepo files")
    }
}

public struct UILibraryVirtualTreeState: Sendable {
    public static let id = "layout.big-tree"
    public private(set) var model: UIVirtualTree, height = 0.0, all = false,
        descriptionLines: [String] = [], metricRevision = 0
    private var width = -1.0, treeY = 0.0, controlsY = 0.0, body = Rect(0, 0, 0, 0),
        viewport = Rect(0, 0, 0, 0), available = false, coarse = false
    public init(model: UIVirtualTree = UILibraryVirtualTreeFixture.model()) { self.model = model }
    public var lastTime: Double { model.lastTime }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public var preferredFrameInterval: Double { model.preferredFrameInterval }
    public var isDisposed: Bool { model.isDisposed }
    public var countCaption: String { "10,229 nodes · 227 folders" }
    public mutating func takeEffects() -> [UIVirtualTree.Effect] { model.takeEffects() }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at now: Double = 0, coarse: Bool = false
    ) -> Double {
        guard !isDisposed, width.isFinite, width >= 0, width <= 1_000_000, viewportWidth.isFinite,
            viewportWidth >= 0
        else { return height }
        self.coarse = coarse
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                UILibraryVirtualTreeFixture.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        controlsY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        // Source flex-wrap gap-2: narrow cards place the action on a new line.
        let controlHeight = coarse ? 36.0 : 24.0
        let wraps = width < 282
        treeY = controlsY + controlHeight + (wraps ? controlHeight + 8 : 0) + 8
        height = treeY + 340 + 20
        return height
    }
    public func contentBounds(in body: Rect) -> Rect? {
        guard !isDisposed, body.width == width else { return nil }
        return Rect(body.x, body.y + treeY, body.width, 340)
    }
    public func actionBounds(in body: Rect) -> Rect? {
        guard !isDisposed, body.width == width else { return nil }
        let h = coarse ? 36.0 : 24.0, wraps = body.width < 282
        return Rect(
            body.x + (wraps ? 0 : 184), body.y + controlsY + (wraps ? h + 8 : 0),
            min(98, max(0, body.width)), h)
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard model.accepts(now), UIVirtualTree.valid(body), UIVirtualTree.valid(viewport) else {
            return
        }
        self.coarse = coarse
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        self.body = body
        self.viewport = viewport
        self.available = available
        guard let tree = contentBounds(in: body) else { return }
        // Source border + p-1: 330px of row room in the 340px shell.
        // Page keys use the source scroller's 338px client height.
        let rows = Rect(tree.x + min(5, tree.width / 2), tree.y + 5, max(0, tree.width - 10), 330)
        model.prepare(
            in: rows, viewport: viewport, at: now, available: available,
            reducedMotion: reducedMotion, coarse: coarse, pageViewportHeight: 338)
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard model.accepts(now), available else { return false }
        if value == Self.id + ".all", let action = actionBounds(in: body),
            action.clipped(to: viewport).width > 0, action.clipped(to: viewport).height > 0
        {
            all.toggle()
            model.remount(
                defaultExpanded: all
                    ? model.document.folderIDs : UILibraryVirtualTreeFixture.defaultExpanded,
                at: now)
            return true
        }
        return model.activate(value, prefix: Self.id, at: now)
    }
    @discardableResult public mutating func key(
        _ value: String, focused: String?, at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard model.accepts(now), available, let focused, !modifiers.reservesNavigation else {
            return false
        }
        if focused == Self.id + ".all", ["Enter", "Return", " ", "Space"].contains(value) {
            return activate(focused, at: now)
        }
        let key: UIVirtualTree.Key
        switch value {
        case "ArrowUp", "Up": key = .up
        case "ArrowDown", "Down": key = .down
        case "ArrowLeft", "Left": key = .left
        case "ArrowRight", "Right": key = .right
        case "Home": key = .home
        case "End": key = .end
        case "PageUp": key = .pageUp
        case "PageDown": key = .pageDown
        case "Enter", "Return": key = .enter
        default: return false
        }
        return model.key(key, focused: focused, prefix: Self.id, at: now, modifiers: modifiers)
    }
    public mutating func focus(_ value: String?, at now: Double) {
        let row = value.flatMap { model.row(for: $0, prefix: Self.id) != nil ? $0 : nil }
        model.focus(row, prefix: Self.id, at: now)
    }
    public mutating func unmount(at now: Double) {
        guard model.accepts(now) else { return }
        model.unmount(at: now)
        available = false
        height = 0
        width = -1
        body = Rect(0, 0, 0, 0)
        viewport = Rect(0, 0, 0, 0)
        descriptionLines = []
        treeY = 0
        controlsY = 0
    }
    public mutating func hover(_ value: String?, at now: Double) {
        model.hover(value, prefix: Self.id, at: now)
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        model.navigationCandidates(hits: hits, prefix: Self.id)
    }
    public mutating func scrollResult(
        by delta: Double, horizontal: Double = 0, atX x: Double, y: Double, in body: Rect,
        at now: Double
    ) -> UIVirtualTree.ScrollResult {
        guard model.accepts(now), available, [delta, horizontal, x, y].allSatisfy(\.isFinite),
            let tree = contentBounds(in: body), tree.contains(x, y), viewport.contains(x, y)
        else {
            return .init(
                remainderVertical: delta.isFinite ? delta : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        }
        return model.scrollResult(by: delta, horizontal: horizontal, at: now)
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard let tree = contentBounds(in: body), let action = actionBounds(in: body) else {
            return
        }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [
                    StyledTextRun(
                        UILibraryVirtualTreeFixture.title, .text, style: TextStyle(bold: true))
                ], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        list.text(
            countCaption, body.x, body.y + controlsY + (coarse ? 11 : 5), min(body.width, 176),
            size: 12, ink: .muted)
        let clipped = action.clipped(to: viewport)
        if available, clipped.width > 0, clipped.height > 0 {
            var button = DisplayList(width: list.width, height: list.height)
            UIControls.button(
                all ? "Collapse all" : "Expand all", in: action, variant: .secondary,
                state: focused == Self.id + ".all" ? .focused : .normal, action: .choose,
                value: Self.id + ".all", into: &button)
            list.commands.append(.clip(clipped))
            list.commands.append(contentsOf: button.commands)
            list.commands.append(.unclip)
            for var hit in button.hits {
                hit.rect = hit.rect.clipped(to: clipped)
                if hit.rect.width > 0, hit.rect.height > 0 { list.hits.append(hit) }
            }
        }
        list.commands.append(.roundedStroke(tree, 6, 1, .line))
        model.draw(id: Self.id, focused: focused, hovered: hovered, into: &list)
    }
}
