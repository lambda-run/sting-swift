import StingRender
import Foundation
@testable import OneShotUI

/// PagesSection's full-width settings specimen. All editing, clocks, and popup
/// geometry are values; the host owns native editors and actual theme changes.
public struct UILibrarySettingsPageState: Sendable {
    public static let cardIndex = 172, id = "pages.settings", title = "Settings page"
    public static let caption =
        "Section nav at the start, panels swap with a slide. Changes save automatically, and a failed save rolls back."
    public struct Field: Sendable {
        public let id: String, rect: Rect, text: String, placeholder: String, label: String,
            generation: UInt64, selection: NSRange, opacity: Double
    }
    public enum Effect: Sendable, Equatable {
        case focus(String)
        case theme(String)
        case action(title: String, description: String)
    }
    public struct ScrollResult: Sendable { public let handled: Bool, outerV: Double }
    public private(set) var model: UISettingsPage, height = 0.0, lastTime = 0.0,
        generation: UInt64 = 1, layout: UISettingsPage.Layout?, motion = UISettingsPageMotion(),
        focusedID: String?
    public var isAnimating: Bool { !disposed && motion.isAnimating }
    public var nextDeadline: Double? {
        disposed
            ? nil
            : [model.nextDeadline, motion.nextDeadline, backend.map(\.deadline).min()].compactMap {
                $0
            }.min()
    }
    public var nativeInputIDs: Set<String> { Set(fields.map(\.id)) }
    public var fields: [Field] {
        guard available, let layout else { return [] }
        return layout.rows.compactMap { item in
            guard case .text(let placeholder) = item.row.kind else { return nil }
            let value = Self.id + ".row." + item.row.id,
                text = model.value(item.row.id)?.string ?? ""
            let r = Rect(
                item.control.x + motion.panelX, item.control.y + motion.panelY, item.control.width,
                item.control.height)
            return Field(
                id: value, rect: r, text: text, placeholder: placeholder, label: item.row.label,
                generation: generation,
                selection: clampedSelection(selections[item.row.id], text: text),
                opacity: motion.panelOpacity)
        }
    }
    private func clampedSelection(_ value: NSRange?, text: String) -> NSRange {
        guard let value else { return NSRange(location: text.utf16.count, length: 0) }
        let location = min(text.utf16.count, max(0, value.location))
        return NSRange(
            location: location, length: min(max(0, value.length), text.utf16.count - location))
    }
    public var overlayPanels: [Rect] { overlayPanel.map { [$0] } ?? [] }
    public var overlayPanel: Rect? { available ? popupLayout?.rect : nil }
    public var navigationID: String { Self.id + ".nav." + (model.activeSection?.id ?? "") }
    private struct Backend: Sendable { let request: UISettingsPage.Save, deadline: Double }
    private var backend: [Backend] = [], effects: [Effect] = [], selections: [String: NSRange] = [:]
    private var popup: UIMenuState?, popupRow: String?, popupLayout: UIMenuPanelLayout?,
        popupScroll = 0.0
    private var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), width = -1.0, contentY = 76.0,
        scrollOffset = 0.0
    private struct HeightKey: Equatable, Sendable {
        let width: Double, coarse: Bool, section: UISettingsPage.Section?
        let sectionCount: Int, failure: String?
    }
    private var measuredHeightKey: HeightKey?
    private var revealedSection: String?, revealedWidth = -1.0
    private var captionLines: [String] = [], disposed = false, enabled = true, visible = false,
        reduced = false, coarse = false
    public var available: Bool { !disposed && enabled && visible }
    public init() { model = .init(sections: UISettingsPage.demoSections()) }
    public init(model: UISettingsPage) { self.model = model }
    private func accepts(_ time: Double) -> Bool { !disposed && time.isFinite && time >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at now: Double? = nil, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, width <= 16384, viewportWidth.isFinite, viewportWidth >= 0
        else { return height }
        if self.width != width {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        self.width = width
        self.coarse = coarse
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
        let key = HeightKey(
            width: width, coarse: coarse, section: model.activeSection,
            sectionCount: model.sections.count, failure: model.failure?.text)
        if key != measuredHeightKey {
            let panel = model.layout(in: Rect(0, 0, width, 400), coarse: coarse)
            height = contentY + panel.bounds.height + 20
            measuredHeightKey = key
        }
        return height
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(400, height - contentY - 20))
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
        self.viewport = viewport
        enabled = available
        reduced = reducedMotion
        self.coarse = coarse
        let overlap = body.clipped(to: viewport)
        visible = overlap.width > 0 && overlap.height > 0
        model.advance(at: now)
        collect(at: now)
        let ready = backend.filter { $0.deadline <= now }
        backend.removeAll { $0.deadline <= now }
        for task in ready {
            let rejected =
                task.request.rowID == "name"
                && task.request.value.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let accepted = model.complete(
                task.request, error: rejected ? "a display name is required" : nil, at: now)
            if accepted, !rejected, task.request.rowID == "theme" {
                effects.append(.theme(task.request.value.string))
                synchronizeTheme(task.request.value.string)
            }
        }
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        if !self.available {
            closePopup(restoringFocus: false)
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
        }
        // Saves and height changes still affect the gallery while this card is offscreen.
        guard visible else {
            layout = nil
            motion = UISettingsPageMotion()
            return
        }
        var next = model.layout(
            in: contentBounds(in: body), scrollOffset: scrollOffset, coarse: coarse)
        if next.horizontal,
            (revealedSection != model.activeSection?.id || revealedWidth != body.width),
            let selected = next.navItems.first(where: { $0.index == model.activeIndex })
        {
            var reveal = scrollOffset
            if selected.rect.x < next.nav.x {
                reveal += selected.rect.x - next.nav.x - 24
            } else if selected.rect.x + selected.rect.width > next.nav.x + next.nav.width {
                reveal += selected.rect.x + selected.rect.width - next.nav.x - next.nav.width + 24
            }
            scrollOffset = min(max(0, reveal), max(0, next.navContentWidth - next.nav.width))
            next = model.layout(
                in: contentBounds(in: body), scrollOffset: scrollOffset, coarse: coarse)
        } else if !next.horizontal {
            scrollOffset = 0
        }
        revealedSection = model.activeSection?.id
        revealedWidth = body.width
        layout = next
        motion.advance(
            layout: next, section: model.activeSection?.id, direction: model.direction,
            flashAt: model.flashAt, at: now, available: self.available, reducedMotion: reducedMotion
        )
        motion.retargetIndicator(
            next.navItems.first { $0.index == model.activeIndex }?.rect, at: now,
            animated: self.available && !reducedMotion)
        updatePopupLayout()
    }
    private mutating func refresh() {
        prepare(
            in: body, viewport: viewport, at: lastTime, available: enabled, reducedMotion: reduced,
            coarse: coarse)
    }
    private mutating func collect(at time: Double) {
        for effect in model.takeEffects() {
            switch effect {
            case .save(let request): backend.append(.init(request: request, deadline: time + 0.25))
            case .section: break
            case .action(let id):
                let titles = [
                    "2fa": "Two-factor authentication", "passkeys": "Add a passkey",
                    "sessions": "Active sessions", "plan": "Change plan",
                    "card": "Update payment method", "invoices": "Invoices",
                ]
                effects.append(
                    .action(
                        title: titles[id] ?? id, description: "Demo only: this would open a dialog")
                )
            }
        }
    }
    public mutating func takeEffects() -> [Effect] {
        collect(at: lastTime)
        defer { effects = [] }
        return effects
    }
    public mutating func synchronizeTheme(_ theme: String) {
        var sections = model.sections
        for si in sections.indices {
            for ri in sections[si].rows.indices where sections[si].rows[ri].id == "theme" {
                sections[si].rows[ri].value = .string(theme)
            }
        }
        model.synchronize(sections: sections)
    }
    public mutating func synchronize(sections: [UISettingsPage.Section], section: String? = nil) {
        guard !disposed else { return }
        model.synchronize(sections: sections, section: section)
        refresh()
    }
    private mutating func updatePopupLayout() {
        guard available, let popup, let popupRow,
            let anchor = layout?.rows.first(where: { $0.row.id == popupRow })?.control
        else {
            popupLayout = nil
            return
        }
        let point = Rect(anchor.x, anchor.y + anchor.height + 4, anchor.width, 0)
        popupLayout = UIMenuPanelLayout(
            items: popup.items, selected: popup.selection.first ?? 0, at: point, viewport: viewport,
            width: anchor.width, minimumRowHeight: coarse ? 40 : 32, scrollOffset: popupScroll)
    }
    private mutating func closePopup(restoringFocus: Bool) {
        let row = popupRow
        popup = nil
        popupRow = nil
        popupLayout = nil
        popupScroll = 0
        if restoringFocus, let row, available { effects.append(.focus(Self.id + ".row." + row)) }
    }
    public mutating func dismissPopup(at now: Double, restoringFocus: Bool = false) {
        guard accepts(now) else { return }
        lastTime = now
        closePopup(restoringFocus: restoringFocus)
    }
    private mutating func flushFocused() {
        if let focusedID, focusedID.hasPrefix(Self.id + ".row.") {
            model.flush(String(focusedID.dropFirst((Self.id + ".row.").count)))
            collect(at: lastTime)
        }
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available else { return false }
        lastTime = now
        if value == Self.id + ".outside" {
            closePopup(restoringFocus: false)
            return true
        }
        if value.hasPrefix(Self.id + ".option."), var menu = popup,
            let index = Int(value.dropFirst((Self.id + ".option.").count)),
            menu.items.indices.contains(index), let row = popupRow
        {
            menu.highlight(index, level: 0)
            guard let selection = menu.activate() else { return false }
            _ = model.change(row, value: .string(selection.id), at: now)
            closePopup(restoringFocus: true)
            collect(at: now)
            refresh()
            return true
        }
        if value.hasPrefix(Self.id + ".nav."),
            let index = model.sections.firstIndex(where: { Self.id + ".nav." + $0.id == value })
        {
            flushFocused()
            closePopup(restoringFocus: false)
            if model.select(index) { generation &+= 1 }
            refresh()
            return true
        }
        guard value.hasPrefix(Self.id + ".row."),
            let row = model.row(String(value.dropFirst((Self.id + ".row.").count))),
            model.activeSection?.rows.contains(where: { $0.id == row.id }) == true
        else { return false }
        switch row.kind {
        case .toggle:
            flushFocused()
            _ = model.change(row.id, value: .bool(!(model.value(row.id)?.bool ?? false)), at: now)
        case .text:
            closePopup(restoringFocus: false)
            effects.append(.focus(value))
        case .action:
            flushFocused()
            _ = model.performAction(row.id)
        case .select(let options):
            flushFocused()
            if popupRow == row.id {
                closePopup(restoringFocus: false)
            } else {
                let current = model.value(row.id)?.string
                popup = UIMenuState(
                    options.map {
                        UIMenuItem(
                            $0.value, $0.label,
                            kind: .radio(group: row.id, selected: $0.value == current),
                            closeOnSelect: true)
                    })
                if let index = options.firstIndex(where: { $0.value == current }) {
                    popup?.highlight(index, level: 0)
                }
                popupRow = row.id
                popupScroll = 0
            }
        }
        collect(at: now)
        refresh()
        return true
    }
    public mutating func focus(_ actualID: String?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        if actualID != focusedID { flushFocused() }
        focusedID = actualID
        refresh()
    }
    @discardableResult public mutating func updateField(
        id: String, text: String, selection: NSRange? = nil, isComposing: Bool = false,
        generation: UInt64? = nil, at now: Double
    ) -> Bool {
        guard accepts(now), generation == nil || generation == self.generation,
            id.hasPrefix(Self.id + ".row."),
            let row = model.row(String(id.dropFirst((Self.id + ".row.").count))),
            case .text = row.kind,
            model.activeSection?.rows.contains(where: { $0.id == row.id }) == true
        else { return false }
        lastTime = now
        if let selection {
            let location = min(text.utf16.count, max(0, selection.location))
            selections[row.id] = NSRange(
                location: location,
                length: min(max(0, selection.length), text.utf16.count - location))
        }
        guard !isComposing else { return true }
        guard model.value(row.id) != .string(text) else { return true }
        let changed = model.change(row.id, value: .string(text), at: now)
        collect(at: now)
        refresh()
        return changed
    }
    @discardableResult public mutating func commitField(_ id: String, at now: Double) -> Bool {
        guard accepts(now), id.hasPrefix(Self.id + ".row."),
            let row = model.row(String(id.dropFirst((Self.id + ".row.").count))),
            case .text = row.kind
        else { return false }
        lastTime = now
        model.flush(row.id)
        collect(at: now)
        refresh()
        return true
    }
    public mutating func blurField(_ id: String, at now: Double) { _ = commitField(id, at: now) }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hits.filter { hit in
            if hit.value.hasPrefix(Self.id + ".nav.") { return hit.value == navigationID }
            if hit.value.hasPrefix(Self.id + ".option.") || hit.value == Self.id + ".outside" {
                return false
            }
            return !hit.value.hasPrefix(Self.id + ".") || hit.acceptsInput
        }
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, at now: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), available, !isComposing, !modifiers.reservesNavigation else {
            return false
        }
        lastTime = now
        if var menu = popup {
            switch key {
            case "Escape":
                closePopup(restoringFocus: true)
                return true
            case "Tab":
                closePopup(restoringFocus: false)
                return false
            case "ArrowDown": menu.move(1)
            case "ArrowUp": menu.move(-1)
            case "Home": menu.move(0, last: false)
            case "End": menu.move(0, last: true)
            case "Enter", " ":
                guard let index = menu.selection.first else { return false }
                return activate(Self.id + ".option.\(index)", at: now)
            default: if key.count == 1 { menu.type(key, at: now) } else { return false }
            }
            popup = menu
            popupScroll = max(
                0,
                Double((menu.selection.first ?? 0) + 1) * (coarse ? 40 : 32) + 8
                    - (popupLayout?.rect.height ?? 200))
            updatePopupLayout()
            return true
        }
        guard let focused else { return false }
        if focused.hasPrefix(Self.id + ".nav."), !isEditing {
            let prior = model.activeIndex
            let accepted = model.navigate(key, horizontal: layout?.horizontal ?? false)
            if accepted {
                flushFocused()
                if prior != model.activeIndex { generation &+= 1 }
                effects.append(.focus(navigationID))
                refresh()
            }
            return accepted
        }
        if focused.hasPrefix(Self.id + ".row."),
            let row = model.row(String(focused.dropFirst((Self.id + ".row.").count)))
        {
            if case .text = row.kind {
                return key == "Enter" ? commitField(focused, at: now) : false
            }
            if case .select = row.kind, ["ArrowDown", "ArrowUp", "Enter", " "].contains(key) {
                return activate(focused, at: now)
            }
            if ["Enter", " "].contains(key) { return activate(focused, at: now) }
        }
        return false
    }
    public mutating func scrollResult(
        x: Double, y: Double, deltaX: Double, deltaY: Double, at now: Double
    ) -> ScrollResult {
        guard accepts(now), available, deltaX.isFinite, deltaY.isFinite else {
            return .init(handled: false, outerV: deltaY)
        }
        lastTime = now
        if let panel = popupLayout?.rect, panel.contains(x, y), let popup {
            let total = popup.items.reduce(8.0) { $0 + max($1.height, coarse ? 40 : 32) },
                transfer = UIScrollTransfer(
                    delta: deltaY, offset: popupScroll, maximum: max(0, total - panel.height))
            popupScroll = transfer.offset
            updatePopupLayout()
            return .init(handled: true, outerV: transfer.remainder)
        }
        if let layout, layout.horizontal, layout.nav.contains(x, y) {
            let transfer = UIScrollTransfer(
                delta: abs(deltaX) > 0 ? deltaX : deltaY, offset: scrollOffset,
                maximum: max(0, layout.navContentWidth - layout.nav.width))
            scrollOffset = transfer.offset
            let moved = model.layout(
                in: contentBounds(in: body), scrollOffset: scrollOffset, coarse: coarse)
            self.layout = moved
            motion.retargetIndicator(
                moved.navItems.first { $0.index == model.activeIndex }?.rect, at: now,
                animated: false)
            return .init(handled: true, outerV: abs(deltaX) > 0 ? deltaY : transfer.remainder)
        }
        return .init(handled: false, outerV: deltaY)
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.unmount()
        collect(at: now)
        closePopup(restoringFocus: false)
        effects.removeAll {
            if case .focus = $0 { return true }
            return false
        }
        disposed = true
        visible = false
        generation &+= 1
    }
    public func draw(
        in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard !disposed, body == self.body, let layout else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init(Self.title, .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        var buffer = DrawingList<HitAction>(width: body.width, height: height)
        UISettingsPageDrawing.draw(
            model, layout: layout, motion: motion, id: Self.id, nativeInputs: nativeInputs,
            focused: focused, hovered: hovered, available: available, into: &buffer)
        list.commands += buffer.commands
        list.hits += buffer.hits
    }
    public func drawOverlays(
        viewport: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard available, let popup, let popupLayout else { return }
        var outside = HitRegion(
            viewport, .choose, Self.id + ".outside", accessibility: .init(label: "Dismiss options"))
        outside.accessibility.hidden = true
        list.hits.append(outside)
        var buffer = DrawingList<HitAction>(width: viewport.width, height: viewport.height)
        UIContextMenu.draw(
            popup.items, selected: popup.selection.first ?? 0, layout: popupLayout,
            id: Self.id + ".option", into: &buffer)
        list.commands += buffer.commands
        list.hits += buffer.hits
    }
    public func drawOverlays(
        nativeInputs: Set<String> = [], focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        drawOverlays(
            viewport: viewport, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
            into: &list)
    }
}
