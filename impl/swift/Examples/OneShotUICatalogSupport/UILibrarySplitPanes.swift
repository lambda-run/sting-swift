import StingRender
import Foundation
import CoreText
import OneShotUI

/// LayoutSection.tsx's nested Explorer / editor.ts / Terminal composition.
/// Split behavior is entirely in the reusable SDK; this adapter supplies content.
public struct UILibrarySplitPanesState: Sendable {
    public static let id = "layout.split", cardIndex = 159, title = "Split panes"
    public static let caption =
        "Drag a divider to resize, double-click it to reset. Dividers snap to a third, half and two thirds (guides show while you drag; hold Alt to drag freely), and panes snap closed below their minimum."
    public static let explorerDivider = "layout.split.explorer.divider",
        terminalDivider = "layout.split.terminal.divider"
    public static let editorLines = [
        "import { useFlow } from \"./hooks\";", "", "export function App() {",
        "  const flow = useFlow(\"csv-import\");", "  return <Dashboard flow={flow} />;", "}",
    ]
    public static let terminalLines = [
        "❯ npm run dev", "  Ready in 640 ms", "  Local: http://localhost:3000",
    ]
    public typealias Effect = UISplitPane.Effect
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical, consumedHorizontal, remainderVertical,
            remainderHorizontal: Double
        public var handled: Bool { consumedVertical != 0 || consumedHorizontal != 0 }
    }
    public private(set) var outer = UISplitPane(
        defaultSize: 26, min: 14, label: "Resize explorer", magnets: .standard)
    public private(set) var inner = UISplitPane(
        defaultSize: 62, min: 18, direction: .vertical, label: "Resize terminal", magnets: .standard
    )
    public private(set) var tree: UIHierarchyState
    public private(set) var height = 0.0, lastTime = 0.0, metricRevision = 0
    public private(set) var contentBounds = Rect(0, 0, 0, 0), explorerBounds = Rect(0, 0, 0, 0),
        editorBounds = Rect(0, 0, 0, 0), terminalBounds = Rect(0, 0, 0, 0)
    public var isCapturing: Bool { outer.isCapturing || inner.isCapturing }
    public var isAnimating: Bool {
        outer.isAnimating || inner.isAnimating || (!reduced && available && !treeMotion.isEmpty)
    }
    public var nextDeadline: Double? {
        [
            outer.nextDeadline, inner.nextDeadline,
            isAnimating ? lastTime + 1 / (coarse ? 30 : 60) : nil,
        ].compactMap { $0 }.min()
    }
    private struct Offset: Sendable { var x = 0.0, y = 0.0 }
    private struct TreeMotion: Sendable { let from, to, at: Double }
    private var treeMotion: [String: TreeMotion] = [:], treeProgress: [String: Double] = [:]
    private var width = -1.0, viewportWidth = 0.0, top = 76.0, captionLines: [String] = [],
        body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0)
    private var available = false, reduced = false, coarse = false, disposed = false,
        focusedID: String?
    private var effects: [Effect] = [], headerCommands: [DrawCommand] = [],
        contentCommands: [DrawCommand] = [], threadCommands: [DrawCommand] = [],
        treeFocusCommands: [String: [DrawCommand]] = [:], hits: [HitRegion] = []
    private var offsets = [Offset(), Offset(), Offset()], contentWidths = [0.0, 0.0, 0.0],
        contentHeights = [0.0, 0.0, 0.0]
    private let highlighted: [[StyledTextRun]], editorWidth: Double, terminalWidth: Double,
        treeLabelWidths: [String: Double]
    public init() {
        let roots = [
            UIHierarchyNode(
                "src", "src",
                children: [
                    UIHierarchyNode(
                        "components", "components",
                        children: [
                            UIHierarchyNode("button", "Button.tsx"),
                            UIHierarchyNode("dialog", "Dialog.tsx"),
                        ]), UIHierarchyNode("main", "main.tsx"),
                ]),
            UIHierarchyNode(
                "public", "public", children: [UIHierarchyNode("favicon", "favicon.svg")]),
            UIHierarchyNode("pkg", "package.json"),
        ]
        let document = UIHierarchyDocument(roots)
        tree = UIHierarchyState(document, expanded: ["src", "components"])
        highlighted = Self.editorLines.map { UICodeTabs.highlight($0, language: .ts) }
        editorWidth = Self.editorLines.map { Self.textWidth($0, size: 12, mono: true) }.max() ?? 0
        terminalWidth =
            Self.terminalLines.map { Self.textWidth($0, size: 12, mono: true) }.max() ?? 0
        treeLabelWidths = Dictionary(
            uniqueKeysWithValues: document.entries.map {
                ($0.id, Self.textWidth($0.label, size: 12))
            })
    }
    private static func textWidth(_ value: String, size: Double, mono: Bool = false) -> Double {
        ceil(
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(
                    TextTypography.attributed([.init(value, .text)], size: size, mono: mono)), nil,
                nil, nil))
    }
    private func accepts(_ t: Double) -> Bool { !disposed && t.isFinite && t >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at time: Double = 0, coarse: Bool = false
    ) -> Double {
        guard accepts(time), width.isFinite, width >= 0, width <= 16384, viewportWidth.isFinite,
            viewportWidth >= 0
        else { return height }
        lastTime = time
        if self.width != width {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            self.width = width
            metricRevision += 1
        }
        self.viewportWidth = viewportWidth
        top = 44 + Double(max(1, captionLines.count)) * 16 + 16
        height = top + (viewportWidth < 640 ? 562 : 342) + 20
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.width <= 16384, body.height >= 0,
            viewport.width >= 0, viewport.height >= 0
        else { return }
        _ = measure(width: body.width, viewportWidth: viewport.width, at: time, coarse: coarse)
        self.body = body
        self.viewport = viewport
        self.available = available
        reduced = reducedMotion
        self.coarse = coarse
        for id in Array(treeMotion.keys) {
            let m = treeMotion[id]!, p = min(1, max(0, (time - m.at) / 0.32))
            treeProgress[id] =
                m.from + (m.to - m.from) * (reduced || !available ? 1 : Self.spring(p))
            if p >= 1 || reduced || !available { treeMotion[id] = nil }
        }
        contentBounds = Rect(body.x, body.y + top, body.width, viewportWidth < 640 ? 562 : 342)
        outer.prepare(
            in: contentBounds.inset(1), viewport: viewport, at: time, available: available,
            reducedMotion: reduced, coarse: coarse, id: Self.id + ".explorer")
        if let g = outer.layout {
            explorerBounds = g.first
            inner.prepare(
                in: g.second, viewport: viewport, at: time,
                available: available && g.second.width > 0 && g.second.height > 0,
                reducedMotion: reduced, coarse: coarse, id: Self.id + ".terminal")
            if let nested = inner.layout {
                editorBounds = nested.first
                terminalBounds = nested.second
            }
        }
        collect()
        rebuild()
    }
    private static func spring(_ p: Double) -> Double {
        if p >= 1 { return 1 }
        let z = 0.9, root = sqrt(1 - z * z)
        var lo = 0.5, hi = 200.0
        for _ in 0..<40 {
            let w = (lo + hi) / 2
            if exp(-z * w) / root > 0.001 { lo = w } else { hi = w }
        }
        func sample(_ i: Int) -> Double {
            if i == 32 { return 1 }
            let t = Double(i) / 32, w = hi, wd = w * root
            return ((1 - exp(-z * w * t) * (cos(wd * t) + z * w / wd * sin(wd * t))) * 1000)
                .rounded() / 1000
        }
        let x = max(0, p) * 32, i = Int(x), f = x - Double(i)
        return sample(i) + (sample(i + 1) - sample(i)) * f
    }
    private mutating func collect() {
        effects.append(contentsOf: outer.takeEffects())
        effects.append(contentsOf: inner.takeEffects())
    }
    public mutating func takeEffects() -> [Effect] {
        collect()
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    private func owner(_ id: String) -> Int? {
        id == Self.explorerDivider ? 0 : (id == Self.terminalDivider ? 1 : nil)
    }
    private mutating func refresh(at time: Double) {
        prepare(
            in: body, viewport: viewport, at: time, available: available, reducedMotion: reduced,
            coarse: coarse)
    }
    private mutating func changeTree(_ operation: (inout UIHierarchyState) -> Void, at time: Double)
    {
        let previous = tree.expanded
        operation(&tree)
        for entry in tree.document.entries
        where entry.folder && previous.contains(entry.id) != tree.expanded.contains(entry.id) {
            let from = treeProgress[entry.id] ?? (previous.contains(entry.id) ? 1.0 : 0.0),
                to = tree.expanded.contains(entry.id) ? 1.0 : 0.0
            if reduced {
                treeProgress[entry.id] = to
                treeMotion[entry.id] = nil
            } else {
                treeMotion[entry.id] = TreeMotion(from: from, to: to, at: time)
                treeProgress[entry.id] = from
            }
        }
        revealSelection()
        refresh(at: time)
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        if owner(value) != nil {
            lastTime = time
            return true
        }
        let rowPrefix = Self.id + ".tree.row.", linePrefix = Self.id + ".tree.collapse."
        if value.hasPrefix(rowPrefix) {
            let id = String(value.dropFirst(rowPrefix.count))
            guard let index = tree.document.indices[id], tree.visible.contains(index) else {
                return false
            }
            changeTree(
                { state in
                    state.select(id)
                    if state.document.entries[index].folder { state.toggle(id) }
                }, at: time)
            effects.append(.focus(rowPrefix + id))
            return true
        }
        if value.hasPrefix(linePrefix) {
            let id = String(value.dropFirst(linePrefix.count))
            guard tree.expanded.contains(id) else { return false }
            changeTree(
                { state in
                    state.toggle(id)
                    state.select(id)
                }, at: time)
            effects.append(.focus(rowPrefix + id))
            return true
        }
        return false
    }
    @discardableResult public mutating func doubleClick(_ value: String, at time: Double) -> Bool {
        guard accepts(time), let who = owner(value) else { return false }
        let accepted = who == 0 ? outer.doubleClick(at: time) : inner.doubleClick(at: time)
        if accepted { refresh(at: time) }
        return accepted
    }
    @discardableResult public mutating func setDividerValue(
        _ value: Double, for id: String, at time: Double
    ) -> Bool {
        guard accepts(time), let who = owner(id) else { return false }
        let accepted = who == 0 ? outer.setValue(value, at: time) : inner.setValue(value, at: time)
        if accepted { refresh(at: time) }
        return accepted
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), available, !isEditing, !isComposing, let focused else { return false }
        if let who = owner(focused) {
            let accepted =
                who == 0
                ? outer.key(key, at: time, modifiers: modifiers)
                : inner.key(key, at: time, modifiers: modifiers)
            if accepted { refresh(at: time) }
            return accepted
        }
        guard focused.hasPrefix(Self.id + ".tree"),
            modifiers.intersection([.control, .command, .option]).isEmpty
        else { return false }
        let keys: [String: UIHierarchyKey] = [
            "ArrowUp": .up, "ArrowDown": .down, "ArrowLeft": .left, "ArrowRight": .right,
            "Home": .home, "End": .end, "PageUp": .pageUp, "PageDown": .pageDown,
            "Enter": .activate,
        ]
        guard let move = keys[key] else { return false }
        let page = max(1, Int(max(0, explorerBounds.height - 44) / (coarse ? 36 : 24)) - 1)
        changeTree({ state in _ = state.move(move, page: page) }, at: time)
        if let selected = tree.selected {
            effects.append(.focus(Self.id + ".tree.row." + selected))
        }
        return true
    }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        focusedID = id
        outer.focus(id, at: time)
        inner.focus(id, at: time)
        collect()
    }
    @discardableResult public mutating func pointerDown(
        _ value: String, id: Int = 0, x: Double, y: Double, touch: Bool = false, pen: Bool = false,
        button: Int = 0, modifiers: UICompositeModifiers = [], at time: Double
    ) -> Bool {
        guard accepts(time), let who = owner(value) else { return false }
        let accepted =
            who == 0
            ? outer.pointerDown(
                id: id, x: x, y: y, touch: touch, pen: pen, button: button, modifiers: modifiers,
                at: time)
            : inner.pointerDown(
                id: id, x: x, y: y, touch: touch, pen: pen, button: button, modifiers: modifiers,
                at: time)
        if accepted { refresh(at: time) }
        return accepted
    }
    @discardableResult public mutating func pointerMove(
        id: Int = 0, x: Double, y: Double, buttons: Int = 1, modifiers: UICompositeModifiers = [],
        additionalTouches: Int = 0, at time: Double
    ) -> Bool {
        guard accepts(time) else { return false }
        let
            a = outer.pointerMove(
                id: id, x: x, y: y, buttons: buttons, modifiers: modifiers,
                additionalTouches: additionalTouches, at: time),
            b = inner.pointerMove(
                id: id, x: x, y: y, buttons: buttons, modifiers: modifiers,
                additionalTouches: additionalTouches, at: time)
        if a || b { refresh(at: time) }
        return a || b
    }
    @discardableResult public mutating func pointerUp(
        id: Int = 0, x: Double, y: Double, cancelled: Bool = false, at time: Double
    ) -> Bool {
        guard accepts(time) else { return false }
        let a = outer.pointerUp(id: id, x: x, y: y, cancelled: cancelled, at: time),
            b = inner.pointerUp(id: id, x: x, y: y, cancelled: cancelled, at: time)
        if a || b { refresh(at: time) }
        return a || b
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        outer.cancel(at: time)
        inner.cancel(at: time)
        refresh(at: time)
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        outer.unmount(at: time)
        inner.unmount(at: time)
        effects = []
        collect()
        disposed = true
        available = false
        treeMotion = [:]
        hits = []
        contentCommands = []
        lastTime = time
    }
    private func contentRect(_ index: Int) -> Rect {
        let r = index == 0 ? explorerBounds : (index == 1 ? editorBounds : terminalBounds)
        return Rect(
            r.x + (index == 0 ? 6 : 12), r.y + 32 + (index == 0 ? 6 : 10),
            max(0, r.width - (index == 0 ? 12 : 24)), max(0, r.height - (index == 0 ? 44 : 52)))
    }
    private mutating func revealSelection() {
        guard let selected = tree.selected,
            let index = tree.visible.firstIndex(where: { tree.document.entries[$0].id == selected })
        else { return }
        let h = coarse ? 36.0 : 24.0, r = contentRect(0), y = Double(index) * h
        offsets[0].y = max(0, min(offsets[0].y, y))
        if y + h > offsets[0].y + r.height { offsets[0].y = max(0, y + h - r.height) }
    }
    @discardableResult public mutating func scroll(
        by dy: Double, horizontal dx: Double = 0, x: Double = 0, y: Double = 0, at time: Double
    ) -> ScrollResult {
        let empty = ScrollResult(
            consumedVertical: 0, consumedHorizontal: 0, remainderVertical: dy,
            remainderHorizontal: dx)
        guard accepts(time), available, [dy, dx, x, y].allSatisfy(\.isFinite),
            viewport.contains(x, y),
            let i = (0..<3).first(where: { contentRect($0).contains(x, y) })
        else { return empty }
        let r = contentRect(i), old = offsets[i]
        offsets[i].x = min(max(0, contentWidths[i] - r.width), max(0, old.x + dx))
        offsets[i].y = min(max(0, contentHeights[i] - r.height), max(0, old.y + dy))
        lastTime = time
        rebuild()
        let cx = offsets[i].x - old.x, cy = offsets[i].y - old.y
        return ScrollResult(
            consumedVertical: cy, consumedHorizontal: cx, remainderVertical: dy - cy,
            remainderHorizontal: dx - cx)
    }
    private mutating func rebuild() {
        var list = DisplayList(width: body.width, height: height)
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init(Self.title, .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        headerCommands = list.commands
        list.commands = []
        threadCommands = []
        treeFocusCommands = [:]
        guard available else {
            contentCommands = []
            hits = []
            return
        }
        list.commands.append(.clipRounded(contentBounds, 10))
        list.fill(contentBounds, .panel)
        for (i, title) in ["EXPLORER", "EDITOR.TS", "TERMINAL"].enumerated() {
            let r = i == 0 ? explorerBounds : (i == 1 ? editorBounds : terminalBounds)
            list.commands.append(.clip(r))
            list.fill(Rect(r.x, r.y, r.width, 32), .raised.opacity(0.4))
            list.commands.append(.line(r.x, r.y + 31.5, r.x + r.width, r.y + 31.5, 1, .line))
            list.commands.append(
                .styledText(
                    Rect(r.x + 12, r.y + 8, max(0, r.width - 24), 18),
                    [.init(title, .muted, style: .init(bold: true))], 11, false))
            list.commands.append(.unclip)
        }
        contentWidths[1] = editorWidth
        contentWidths[2] = terminalWidth
        contentHeights[1] = Double(Self.editorLines.count) * 20.4
        contentHeights[2] = Double(Self.terminalLines.count) * 20.4
        let rowH = coarse ? 36.0 : 24.0
        let rows = UIHierarchyView.rows(tree, progress: treeProgress), scale = rowH / 32
        contentHeights[0] = (rows.last.map { $0.y + $0.height } ?? 0) * scale
        contentWidths[0] =
            tree.visible.map {
                let e = tree.document.entries[$0]
                return 4 + Double(e.depth) * 12 + 14 + 6 + 15 + 6 + (treeLabelWidths[e.id] ?? 0) + 8
            }.max() ?? 0
        for i in 0..<3 {
            let r = contentRect(i)
            offsets[i].x = min(max(0, contentWidths[i] - r.width), max(0, offsets[i].x))
            offsets[i].y = min(max(0, contentHeights[i] - r.height), max(0, offsets[i].y))
        }
        let treeRect = contentRect(0),
            treeClip = treeRect.clipped(to: explorerBounds).clipped(to: viewport)
        var treeRegion = HitRegion(
            treeClip, .choose, Self.id + ".tree",
            accessibility: .init(
                label: "Explorer",
                role: .tree))
        treeRegion.accessibility.only = true
        list.hits.append(treeRegion)
        list.commands.append(.clip(treeRect))
        threadCommands.append(.clip(treeRect))
        let allowed = Set(tree.visible)
        for row in rows where !row.closing && row.height > 0.01 {
            let entry = tree.document.entries[row.index],
                y = treeRect.y + row.y * scale - offsets[0].y, h = row.height * scale
            guard y + h > treeRect.y, y < treeRect.y + treeRect.height else { continue }
            let box = Rect(treeRect.x, y, max(treeRect.width, contentWidths[0]), h),
                x = treeRect.x + 4 + Double(entry.depth) * 12 - offsets[0].x, p = row.opacity
            list.commands.append(.clip(box))
            if tree.selected == entry.id {
                list.commands.append(.rounded(box, 6, .selected.opacity(p)))
            }
            if entry.folder {
                let open = treeProgress[entry.id] ?? (tree.expanded.contains(entry.id) ? 1 : 0)
                list.commands.append(
                    .rotatedIcon(
                        Rect(x + 1.5, y + (rowH - 11) / 2, 11, 11), .chevronRight,
                        .muted.opacity(p), open * Double.pi / 2))
            }
            let iconX = x + 20, iconY = y + (rowH - 15) / 2
            let iconInk: Ink =
                entry.folder
                ? .warning
                : (entry.label.hasSuffix(".svg")
                    ? .syntaxString : (entry.label.hasSuffix(".json") ? .warning : .accent))
            list.commands.append(
                .icon(
                    Rect(iconX, iconY, 15, 15), entry.folder ? .folder : .note, iconInk.opacity(p)))
            list.text(
                entry.label, iconX + 21, y + (rowH - (coarse ? 22.4 : 19.2)) / 2,
                max(0, box.width - (iconX - treeRect.x) - 29), size: coarse ? 14 : 12,
                ink: (tree.selected == entry.id ? Ink.accent : Ink.text).opacity(p))
            list.commands.append(.unclip)
            let rowID = Self.id + ".tree.row." + entry.id
            treeFocusCommands[rowID] = [
                .clip(treeRect), .roundedStroke(box.inset(1), 6, 2, .accent), .unclip,
            ]
            if allowed.contains(row.index), p >= 0.999 {
                let hitRect = box.clipped(to: treeClip)
                if hitRect.width > 0, hitRect.height > 0 {
                    var hit = HitRegion(
                        hitRect, .choose, rowID,
                        accessibility: .init(
                            label: entry.label,
                            role: .row, checked: tree.selected == entry.id))
                    hit.accessibility.parentID = Self.id + ".tree"
                    hit.accessibility.level = entry.depth
                    hit.accessibility.positionInSet = entry.position
                    hit.accessibility.setSize = entry.siblings
                    if entry.folder { hit.accessibility.expanded = tree.expanded.contains(entry.id) }
                    hit.keyboardID = tree.selected == entry.id ? rowID : nil
                    list.hits.append(hit)
                }
            }
            let ancestors = tree.document.ancestors(row.index).reversed().map { $0 }
            for (depth, owner) in ancestors.enumerated() {
                let own = depth == entry.depth - 1,
                    branch =
                        depth + 1 < ancestors.count
                        ? tree.document.entries[ancestors[depth + 1]] : entry,
                    cont = branch.position < branch.siblings
                if !own && !cont { continue }
                let gx = treeRect.x + 4 + Double(depth) * 12 + 7 - offsets[0].x,
                    ink: Ink =
                        tree.selected == tree.document.entries[owner].id
                            || (tree.selected == entry.id && own) ? .accent : .line
                if own && !cont {
                    threadCommands.append(.line(gx, y, gx, y + rowH / 2, 1, ink.opacity(p)))
                } else {
                    threadCommands.append(.line(gx, y, gx, y + h, 1, ink.opacity(p)))
                }
                if own {
                    threadCommands.append(
                        .line(
                            gx, y + rowH / 2, gx + (entry.folder ? 4 : 15), y + rowH / 2, 1,
                            ink.opacity(p)))
                }
                if allowed.contains(row.index), p >= 0.999 {
                    let hitRect = Rect(gx - 6, y, 12, h).clipped(to: treeClip)
                    if hitRect.width > 0, hitRect.height > 0 {
                        var hit = HitRegion(
                            hitRect, .choose,
                            Self.id + ".tree.collapse." + tree.document.entries[owner].id,
                            accessibility: .init(
                                label: "Collapse " + tree.document.entries[owner].label,
                                role: .button))
                        hit.accessibility.hidden = true
                        list.hits.append(hit)
                    }
                }
            }
        }
        list.commands.append(.unclip)
        threadCommands.append(.unclip)
        for i in 1...2 {
            let r = contentRect(i), lines = i == 1 ? Self.editorLines : Self.terminalLines
            list.commands.append(.clip(r))
            for (line, text) in lines.enumerated() {
                let y = r.y + Double(line) * 20.4 - offsets[i].y
                guard y + 20.4 > r.y, y < r.y + r.height else { continue }
                let runs: [StyledTextRun] =
                    i == 1
                    ? highlighted[line]
                    : (line == 0
                        ? [.init("❯", .success), .init(" npm run dev", .muted)]
                        : [.init(text, .muted)])
                list.commands.append(
                    .styledText(
                        Rect(r.x - offsets[i].x, y, max(r.width, contentWidths[i]), 20.4), runs, 12,
                        true))
            }
            list.commands.append(.unclip)
            let clipped = r.clipped(to: viewport)
            if clipped.width > 0, clipped.height > 0 {
                var semantic = HitRegion(
                    clipped, .choose, Self.id + (i == 1 ? ".editor.content" : ".terminal.content"),
                    accessibility: .init(
                        label: lines.joined(separator: "\n"),
                        role: .staticText))
                semantic.accessibility.only = true
                list.hits.append(semantic)
            }
        }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(contentBounds.inset(0.5), 10, 1, .line))
        contentCommands = list.commands
        hits = list.hits.filter { $0.rect.width > 0 && $0.rect.height > 0 }
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        let selected = tree.selected.map { Self.id + ".tree.row." + $0 }
        return hits.filter {
            $0.value == Self.explorerDivider || $0.value == Self.terminalDivider
                || $0.value == selected
        }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard !disposed, body == self.body else { return }
        list.commands.append(contentsOf: headerCommands)
        list.commands.append(contentsOf: contentCommands)
        list.hits.append(contentsOf: hits)
        if (hovered?.hasPrefix(Self.id + ".tree") ?? false)
            || ((focused ?? focusedID)?.hasPrefix(Self.id + ".tree") ?? false)
        {
            list.commands.append(contentsOf: threadCommands)
        }
        if let focus = focused ?? focusedID, let commands = treeFocusCommands[focus] {
            list.commands.append(contentsOf: commands)
        }
        inner.draw(id: Self.id + ".terminal", focused: focused, hovered: hovered, into: &list)
        outer.draw(id: Self.id + ".explorer", focused: focused, hovered: hovered, into: &list)
    }
}
