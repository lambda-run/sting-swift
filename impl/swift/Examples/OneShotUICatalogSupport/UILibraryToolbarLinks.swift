import StingRender
import Foundation
import CoreText
@testable import OneShotUI

/// Authored NavigationSection fixture state. Its paragraph is a preview, as in
/// the source; Insert link has no handler and does not fabricate an editor.
public struct UILibraryToolbarState: Sendable {
    public var toolbar: UIToolbar, range: UIToggleGroup, weekends: UIToggleGroup
    public private(set) var layoutRevision = 0
    private var bodyWidth = 0.0
    private var key = "", previewLines: [String] = [], advances: [Double] = [], previewHeight = 0.0,
        badgeLine = 0, badgeX = 0.0
    public init() {
        let marks = [
            UIToggleGroup.Item("bold", .init("", accessibilityLabel: "Bold", glyph: .bold)),
            .init("italic", .init("", accessibilityLabel: "Italic", glyph: .italic)),
            .init("underline", .init("", accessibilityLabel: "Underline", glyph: .underline)),
        ]
        let alignment = [
            UIToggleGroup.Item(
                "start", .init("", accessibilityLabel: "Align start", glyph: .alignStart)),
            .init("center", .init("", accessibilityLabel: "Align center", glyph: .alignCenter)),
            .init("end", .init("", accessibilityLabel: "Align end", glyph: .alignEnd)),
        ]
        let groups = [
            "marks": UIToggleGroup(
                "Text style", items: marks, selection: .multiple, values: ["bold"], iconSize: true),
            "align": UIToggleGroup(
                "Alignment", items: alignment, selection: .single(), values: ["start"],
                iconSize: true),
        ]
        let items =
            marks.map {
                UIToolbar.Item($0.id, $0.label, kind: .toggleItem(group: "marks", value: $0.id))
            } + [.init("separator1", .init(""), kind: .separator)]
            + alignment.map {
                UIToolbar.Item(
                    "align." + $0.id, $0.label, kind: .toggleItem(group: "align", value: $0.id))
            } + [
                .init("separator2", .init(""), kind: .separator),
                .init("pin", .init("", accessibilityLabel: "Pin note", icon: .pin), kind: .toggle),
                .init("link", .init("", accessibilityLabel: "Insert link", glyph: .link)),
            ]
        toolbar = UIToolbar("Formatting", items: items, groups: groups, pressed: ["pin"])
        range = UIToggleGroup(
            "Range", items: ["Day", "Week", "Month"].map { .init($0.lowercased(), .init($0)) },
            selection: .single(), values: ["week"], outline: true)
        weekends = UIToggleGroup(
            "Show weekends",
            items: [.init("on", .init("Weekends", accessibilityLabel: "Show weekends"))],
            selection: .multiple, values: ["on"], outline: true)
    }
    public func navigationStops(id: String = "navigation.toolbar") -> [String: String] {
        var stops: [String: String] = [:]
        if let stop = toolbar.tabStop { stops[id + ".format"] = id + ".format." + stop }
        if let stop = range.tabStop { stops[id + ".range"] = id + ".range." + stop }
        if let stop = weekends.tabStop { stops[id + ".weekends"] = id + ".weekends." + stop }
        return stops
    }
    public mutating func focusNavigationTarget(_ value: String, id: String = "navigation.toolbar") {
        if value.hasPrefix(id + ".format.") {
            toolbar.focus(String(value.dropFirst((id + ".format.").count)))
        } else if value.hasPrefix(id + ".range.") {
            range.focus(String(value.dropFirst((id + ".range.").count)))
        } else if value.hasPrefix(id + ".weekends.") {
            weekends.focus(String(value.dropFirst((id + ".weekends.").count)))
        }
    }
    public var marks: [String] { toolbar.groups["marks"]?.values ?? [] }
    public var alignment: String { toolbar.groups["align"]?.values.first ?? "start" }
    public var pinned: Bool { toolbar.pressed.contains("pin") }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        toolbar.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        range.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        weekends.advance(at: now, visible: visible, reducedMotion: reducedMotion)
    }
    public var isAnimating: Bool {
        toolbar.isAnimating || range.isAnimating || weekends.isAnimating
    }
    public var nextDeadline: Double? { nil }
    @discardableResult public mutating func activate(_ suffix: String, at now: Double) -> UIToolbar
        .Effect?
    {
        if suffix.hasPrefix("format.") {
            return toolbar.activate(String(suffix.dropFirst(7)), at: now)
        }
        if suffix.hasPrefix("range.") { _ = range.activate(String(suffix.dropFirst(6)), at: now) }
        if suffix == "weekends.on" { _ = weekends.activate("on", at: now) }
        return nil
    }
    public mutating func prepare(width: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0 else { return }
        bodyWidth = width
        toolbar.prepare(width: width, coarse: coarse)
        range.prepare(width: width, coarse: coarse)
        weekends.prepare(width: width, coarse: coarse)
        let next = "\(width)/\(coarse)/\(marks.joined(separator:","))/\(alignment)/\(pinned)"
        guard next != key else { return }
        key = next
        let style = TextStyle(bold: marks.contains("bold"), italic: marks.contains("italic")),
            runs = [StyledTextRun("Ship the onboarding redesign by Friday.", .text, style: style)],
            inner = max(1, width - 24)
        previewLines = TextTypography.chunks(runs: runs, width: inner, size: 13, mono: false).map(
            \.text)
        advances = previewLines.map {
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(
                    TextTypography.attributed([.init($0, .text, style: style)], size: 13)), nil,
                nil, nil)
        }
        badgeLine = max(0, previewLines.count - 1)
        badgeX = (advances.last ?? 0) + 6
        if pinned, badgeX + 54 > inner {
            badgeLine += 1
            badgeX = 0
        }
        previewHeight = 16 + Double(max(previewLines.count, pinned ? badgeLine + 1 : 0)) * 23
        layoutRevision += 1
    }
    public var contentHeight: Double { contentHeight(width: bodyWidth) }
    public func contentHeight(width: Double) -> Double {
        let wrap = range.contentSize.width + 8 + weekends.contentSize.width > width
        return toolbar.contentHeight + 10 + previewHeight + 10
            + max(range.contentSize.height, weekends.contentSize.height)
            + (wrap ? weekends.contentSize.height + 8 : 0)
    }
    public func draw<L: ControlDrawing>(
        id: String, in bounds: Rect, focused: String? = nil, hovered: String? = nil,
        into list: inout L
    ) {
        let h = toolbar.contentHeight,
            preview = Rect(bounds.x, bounds.y + h + 10, bounds.width, previewHeight),
            inner = max(0, preview.width - 24),
            style = TextStyle(bold: marks.contains("bold"), italic: marks.contains("italic"))
        toolbar.draw(
            id: id + ".format", in: Rect(bounds.x, bounds.y, bounds.width, h),
            focused: focused == id + ".format" || focused?.hasPrefix(id + ".format.") == true,
            into: &list)
        list.commands.append(.rounded(preview, 7, .background))
        list.commands.append(.clip(preview))
        func shift(_ width: Double) -> Double {
            alignment == "center"
                ? max(0, (inner - width) / 2) : (alignment == "end" ? max(0, inner - width) : 0)
        }
        for (i, line) in previewLines.enumerated() {
            let total = advances[i] + (pinned && i == badgeLine ? 60 : 0),
                x = preview.x + 12 + shift(total), y = preview.y + 8 + Double(i) * 23
            list.commands.append(
                .styledText(
                    Rect(x, y, max(1, inner), 23), [.init(line, .text, style: style)], 13, false))
            if marks.contains("underline") {
                list.commands.append(.line(x, y + 15, x + advances[i], y + 15, 1, .text))
            }
        }
        if pinned {
            let total = (badgeLine < advances.count ? advances[badgeLine] + 60 : 54),
                x = preview.x + 12 + shift(total) + badgeX
            UIControls.badge(
                "Pinned", tone: .information,
                in: Rect(x, preview.y + 8 + Double(badgeLine) * 23, 54, 20), into: &list)
        }
        list.commands.append(.unclip)
        var previewHit = ControlRegion<L.Action>(
            preview, .choose, id + ".preview",
            accessibility: .init(
                label: "Ship the onboarding redesign by Friday."
                    + (pinned ? " Pinned" : ""), role: .staticText))
        previewHit.accessibility.only = true
        list.hits.append(previewHit)
        let y = preview.y + preview.height + 10,
            wrap = range.contentSize.width + 8 + weekends.contentSize.width > bounds.width
        range.draw(
            id: id + ".range",
            in: Rect(
                bounds.x, y, min(bounds.width, range.contentSize.width), range.contentSize.height),
            focused: focused == id + ".range" ? id + ".range." + (range.tabStop ?? "") : focused,
            hovered: hovered, into: &list)
        weekends.draw(
            id: id + ".weekends",
            in: Rect(
                wrap ? bounds.x : bounds.x + range.contentSize.width + 8,
                y + (wrap ? range.contentSize.height + 8 : 0),
                min(bounds.width, weekends.contentSize.width), weekends.contentSize.height),
            focused: focused == id + ".weekends" ? id + ".weekends.on" : focused, hovered: hovered,
            into: &list)
    }
}
public extension UILibrary {
    static func toolbarFixture() -> UILibraryToolbarState { UILibraryToolbarState() }
    static func linksAsButtonsFixture() -> UILinkButtonGroup {
        UILinkButtonGroup(
            links: [
                .init(
                    "navigation.links.pricing", .init("See pricing"), href: "#pages",
                    behavior: .router, variant: .primary),
                .init("navigation.links.docs", .init("Docs ↗"), href: "#navigation"),
                .init(
                    "navigation.links.settings",
                    .init("", accessibilityLabel: "Settings", icon: .settings), href: "#settings",
                    behavior: .router),
            ],
            menuLinks: ["Inbox", "Projects", "Reports"].map {
                .init(
                    "navigation.links." + $0.lowercased(), .init($0), href: "#" + $0.lowercased(),
                    behavior: .router)
            })
    }
    static func toolbarBody(width: Double, scroll: Double = 0) -> Rect {
        let c = card(116, width: width, scroll: scroll)
        return Rect(c.x + 20, c.y + 76, max(0, c.width - 40), max(0, c.height - 96))
    }
    static func linksAsButtonsBody(width: Double, scroll: Double = 0) -> Rect {
        let c = card(117, width: width, scroll: scroll)
        return Rect(c.x + 20, c.y + 76, max(0, c.width - 40), max(0, c.height - 96))
    }
    static func toolbarExample(
        in card: Rect, model: UILibraryToolbarState, focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        let body = Rect(card.x + 20, card.y + 76, max(0, card.width - 40), max(0, card.height - 96))
        list.commands.append(
            .styledText(
                Rect(body.x, card.y + 18, body.width, 23),
                [.init("Toolbar and toggle group", .text, style: .init(bold: true))], 14, false))
        list.text(
            "One Tab stop; arrows move, Space selects.", body.x, card.y + 44, body.width, size: 11,
            ink: .muted)
        model.draw(
            id: "navigation.toolbar", in: body, focused: focused, hovered: hovered, into: &list)
    }
    static func linksAsButtonsExample(
        in card: Rect, model: UILinkButtonGroup, focused: String? = nil, hovered: String? = nil,
        viewport: Rect, presses: [String: Double] = [:], hovers: [String: Double] = [:],
        into list: inout DisplayList
    ) {
        let body = Rect(card.x + 20, card.y + 76, max(0, card.width - 40), max(0, card.height - 96))
        list.commands.append(
            .styledText(
                Rect(body.x, card.y + 18, body.width, 23),
                [.init("Links as buttons (asChild)", .text, style: .init(bold: true))], 14, false))
        list.text(
            "Real links with button, icon and menu chrome.", body.x, card.y + 44, body.width,
            size: 11, ink: .muted)
        model.draw(
            id: "navigation.links", in: body, viewport: viewport, focused: focused,
            hovered: hovered, presses: presses, hovers: hovers, includeMenu: false, into: &list)
    }
}
