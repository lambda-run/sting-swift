import StingRender
import Foundation
@testable import OneShotUI

/// Authored ProfileForm: a local draft and an explicitly local 800ms save demo.
public struct UILibraryUnsavedForm: Sendable {
    public static let cardIndex = 163, id = "forms.profile", title = "Form with unsaved changes",
        caption = "Edit anything and a save bar slides up. Reset restores, Save validates first."
    public struct FieldDescriptor: Sendable, Equatable {
        public let field: UIProfileDraft.Field, id, label, value, placeholder: String
        public let frame, contentFrame: Rect
        public let fontSize: Double, generation: UInt64, enabled: Bool, multiline: Bool,
            invalid: Bool
        public var mono: Bool { false }
    }
    public private(set) var model = UIProfileDraft(), height = 420.0, lastTime = 0.0,
        descriptionLines: [String] = [], metricRevision = 0
    public private(set) var form = Rect(0, 0, 0, 0), frames: [UIProfileDraft.Field: Rect] = [:],
        popup: Rect?, popupField: UIProfileDraft.Field?, menu = UIChoiceMenu([])
    private var preparedFields: [FieldDescriptor] = [], bioLines: [String] = [],
        body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), notify = Rect(0, 0, 0, 0),
        contentY = 0.0, formHeight = 0.0, width = -1.0, bioKey = "", bioWidth = -1.0,
        bioFont = -1.0, viewportWidth = 0.0, popupScroll = 0.0
    private var coarse = false, available = false, visible = false, reducedMotion = false,
        mounted = true
    public init() {}
    public var fields: [FieldDescriptor] { mounted && available && visible ? preparedFields : [] }
    public var isAnimating: Bool { mounted && model.isAnimating }
    public var nextDeadline: Double? { mounted ? model.nextDeadline : nil }
    public var overlayPanels: [Rect] { popup.map { [$0] } ?? [] }
    public var isCapturing: Bool { false }
    public var focusOrder: [String] {
        guard mounted, available, visible else { return [] }
        return ["name", "email", "role", "tz", "bio", "notify"].map { Self.id + "." + $0 }
            + (model.bar.open && !model.saving
                ? [Self.id + ".bar.reset", Self.id + ".bar.save"] : [])
    }
    private func accepts(_ now: Double) -> Bool { mounted && now.isFinite && now >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at now: Double = 0, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0 else {
            return 0
        }
        self.coarse = coarse
        self.viewportWidth = viewportWidth
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        let inner = max(0, width - 34), font = coarse ? 16.0 : 13.0
        if bioFont != font || bioWidth != inner
            || Array(bioKey.utf16) != Array(model.values.bio.utf16)
        {
            bioWidth = inner
            bioFont = font
            bioKey = model.values.bio
            bioLines = model.values.bio.components(separatedBy: "\n").flatMap {
                TextTypography.chunks(
                    $0.isEmpty ? " " : $0, width: max(1, inner - 24), size: font, mono: false
                ).map(\.text)
            }
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        let input = coarse ? 44.0 : 36.0, row = 20.0 + 6 + input, error = model.bad ? 22.0 : 0,
            topRows = viewportWidth >= 640 ? 2.0 : 4.0
        let bioHeight = max(font * 1.625 * 2 + 18, Double(bioLines.count) * font * 1.625 + 18)
        formHeight =
            17 + topRows * row + (topRows - 1) * 12 + error + 12 + 26 + bioHeight + 12
            + (coarse ? 40 : 22) + 68 + 1
        height = contentY + formHeight + 20
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now), Self.valid(body), Self.valid(viewport) else { return }
        lastTime = now
        self.body = body
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        let clipped = body.clipped(to: viewport)
        visible = available && clipped.width > 0 && clipped.height > 0
        model.advance(at: now, visible: visible, reducedMotion: reducedMotion, available: available)
        _ = measure(width: body.width, viewportWidth: viewport.width, at: now, coarse: coarse)
        form = Rect(body.x, body.y + contentY, body.width, formHeight)
        let x = form.x + 17, y = form.y + 17, w = max(0, form.width - 34), gap = min(12, w),
            two = viewport.width >= 640, col = two ? max(0, (w - gap) / 2) : w,
            input = coarse ? 44.0 : 36.0, row = 26 + input, error = model.bad ? 22.0 : 0
        let keys: [UIProfileDraft.Field] = [.name, .email, .role, .tz]
        for (i, f) in keys.enumerated() {
            let r = two ? i / 2 : i, c = two ? i % 2 : 0, afterEmail = two ? r > 0 : i > 1,
                shake = f == .email ? model.mailShakeX : 0
            frames[f] = Rect(
                x + Double(c) * (col + gap) + shake,
                y + Double(r) * (row + 12) + 26 + (afterEmail ? error : 0), col, input)
        }
        let topRows = two ? 2.0 : 4.0, bioY = y + topRows * (row + 12) + error + 26,
            bioHeight = max(
                (coarse ? 16.0 : 13.0) * 1.625 * 2 + 18,
                Double(bioLines.count) * (coarse ? 16.0 : 13.0) * 1.625 + 18)
        frames[.bio] = Rect(x, bioY, w, bioHeight)
        notify = Rect(x, bioY + bioHeight + 12, w, coarse ? 40 : 22)
        preparedFields = [UIProfileDraft.Field.name, .email, .bio].map { f in
            let r = frames[f]!, font = coarse ? 16.0 : 13.0, multiline = f == .bio
            return FieldDescriptor(
                field: f, id: Self.id + "." + f.rawValue, label: Self.label(f),
                value: model.values[f], placeholder: "", frame: r,
                contentFrame: Rect(
                    r.x + 12, r.y + (multiline ? 9 : (r.height - font * 1.6) / 2),
                    max(0, r.width - 24), multiline ? max(0, r.height - 18) : font * 1.6),
                fontSize: font, generation: model.generation, enabled: available,
                multiline: multiline, invalid: f == .email && model.bad)
        }
        if !available || !visible {
            popupField = nil
            popup = nil
        } else {
            preparePopup()
        }
    }
    private static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height].allSatisfy(\.isFinite) && r.width >= 0 && r.height >= 0
    }
    private static func label(_ field: UIProfileDraft.Field) -> String {
        switch field {
        case .name: "Display name"
        case .email: "Email"
        case .role: "Role"
        case .tz: "Time zone"
        case .bio: "Bio"
        }
    }
    private mutating func reprepare() {
        prepare(
            in: body, viewport: viewport, at: lastTime, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
    }
    private func descriptor(_ id: String, generation: UInt64?) -> FieldDescriptor? {
        fields.first { $0.id == id && (generation == nil || generation == $0.generation) }
    }
    private func nativeDescriptor(_ id: String, generation: UInt64?) -> FieldDescriptor? {
        guard mounted, (available && visible) || generation != nil else { return nil }
        return preparedFields.first {
            $0.id == id && (generation == nil || generation == $0.generation)
        }
    }
    public mutating func takeEffects() -> [UIProfileDraft.Effect] { model.takeEffects() }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available, visible else { return false }
        lastTime = now
        if let f = descriptor(value, generation: nil) {
            popupField = nil
            model.requestFocus(f.field, at: now)
            reprepare()
            return true
        }
        if value == Self.id + ".notify" {
            model.setNotify(!model.values.notify, at: now)
        } else if value == Self.id + ".bar.reset", model.bar.open, !model.saving {
            model.reset(at: now)
        } else if value == Self.id + ".bar.save", model.bar.open, !model.saving {
            _ = model.save(at: now)
        } else if value == Self.id + ".role" || value == Self.id + ".tz" {
            let f: UIProfileDraft.Field = value.hasSuffix(".role") ? .role : .tz
            if popupField == f {
                popupField = nil
            } else {
                popupField = f
                popupScroll = 0
                menu = .init(
                    options(f).map { UIChoice(title: $0, selected: $0 == model.values[f]) })
            }
        } else if value.hasPrefix(Self.id + ".option."),
            let i = Int(value.dropFirst((Self.id + ".option.").count)), let f = popupField,
            options(f).indices.contains(i)
        {
            model.input(options(f)[i], field: f, at: now)
            popupField = nil
        } else {
            return false
        }
        reprepare()
        revealPopupSelection()
        return true
    }
    private func options(_ f: UIProfileDraft.Field) -> [String] {
        f == .role ? UIProfileDraft.roles : UIProfileDraft.timeZones
    }
    private var popupRowHeight: Double { coarse ? 44 : 36.8 }
    private var popupScrollMaximum: Double {
        guard let f = popupField, let popup else { return 0 }
        return max(0, Double(options(f).count) * popupRowHeight - max(0, popup.height - 8))
    }
    private mutating func revealPopupSelection() {
        guard let popup, let index = menu.highlighted else { return }
        let top = Double(index) * popupRowHeight
        popupScroll = min(popupScroll, top)
        popupScroll = min(popupScrollMaximum,
            max(popupScroll, top + popupRowHeight - max(0, popup.height - 8)))
    }
    public mutating func scrollPopup(by delta: Double, x: Double, y: Double, at now: Double)
        -> (handled: Bool, remainder: Double)
    {
        guard accepts(now), available, visible, delta.isFinite, x.isFinite, y.isFinite,
            let popup, popup.contains(x, y) else { return (false, delta) }
        lastTime = now
        let transfer = UIScrollTransfer(delta: delta, offset: popupScroll, maximum: popupScrollMaximum)
        popupScroll = transfer.offset
        return (true, transfer.remainder)
    }
    private mutating func preparePopup() {
        guard let f = popupField, let anchor = frames[f] else {
            popup = nil
            return
        }
        let h = min(Double(options(f).count) * popupRowHeight + 8, max(0, viewport.height - 16)),
            w = min(max(0, viewport.width - 16), max(anchor.width, 180)),
            x = min(
                max(viewport.x + 8, anchor.x),
                max(viewport.x + 8, viewport.x + viewport.width - 8 - w)),
            bottom = anchor.y + anchor.height + 6
        let y =
            bottom + h <= viewport.y + viewport.height - 8
            ? bottom : max(viewport.y + 8, anchor.y - 6 - h)
        popup = Rect(x, min(y, max(viewport.y + 8, viewport.y + viewport.height - 8 - h)), w, h)
        popupScroll = min(popupScrollMaximum, max(0, popupScroll))
    }
    @discardableResult public mutating func acknowledgeFocus(
        id: String, generation: UInt64? = nil, at now: Double
    ) -> Bool {
        guard accepts(now), let f = descriptor(id, generation: generation) else { return false }
        lastTime = now
        return model.acknowledgeFocus(f.field, generation: f.generation, at: now)
    }
    @discardableResult public mutating func updateField(
        id: String, text: String, at now: Double, isComposing: Bool = false,
        generation: UInt64? = nil
    ) -> Bool {
        guard accepts(now), let f = nativeDescriptor(id, generation: generation) else {
            return false
        }
        lastTime = now
        let accepted = model.commitNativeText(
            text, field: f.field, generation: f.generation, isComposing: isComposing, at: now)
        reprepare()
        return accepted
    }
    @discardableResult public mutating func commitField(
        id: String, at now: Double, generation: UInt64? = nil
    ) -> Bool {
        guard accepts(now), nativeDescriptor(id, generation: generation) != nil else {
            return false
        }
        lastTime = now
        model.blur(at: now)
        return true
    }
    @discardableResult public mutating func cancelField(
        id: String, at now: Double, generation: UInt64? = nil
    ) -> Bool { commitField(id: id, at: now, generation: generation) }
    @discardableResult public mutating func focus(_ value: String, at now: Double) -> Bool {
        guard accepts(now), focusOrder.contains(value) else { return false }
        lastTime = now
        if let f = descriptor(value, generation: nil) { model.requestFocus(f.field, at: now) }
        return true
    }
    @discardableResult public mutating func prepareFocus(_ value: String, at now: Double) -> Bool {
        focus(value, at: now)
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at now: Double, isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), available, visible, !isComposing else { return false }
        lastTime = now
        if popupField != nil {
            switch key {
            case "Escape", "Tab":
                popupField = nil
                reprepare()
                return key == "Escape"
            case "ArrowDown": menu.move(1)
            case "ArrowUp": menu.move(-1)
            case "Home": menu.jump(toLast: false)
            case "End": menu.jump(toLast: true)
            case "Enter", " ", "Space":
                guard let i = menu.highlighted else { return false }
                return activate(Self.id + ".option.\(i)", at: now)
            default: return false
            }
            revealPopupSelection()
            return true
        }
        guard let focused, focusOrder.contains(focused), descriptor(focused, generation: nil) == nil
        else { return false }
        if key == "Enter" || key == " " || key == "Space"
            || (key == "ArrowDown" && (focused.hasSuffix(".role") || focused.hasSuffix(".tz")))
        {
            return activate(focused, at: now)
        }
        return false
    }
    public mutating func dismissOverlays(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        popupField = nil
        popup = nil
    }
    public func preservesNativeFocus(_ value: String) -> Bool { false }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.unmount(at: now)
        mounted = false
        available = false
        visible = false
        popup = nil
        popupField = nil
        preparedFields = []
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout DisplayList
    ) {
        guard mounted, body == self.body else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun(Self.title, .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        let first = list.hits.count
        list.commands.append(.rounded(form, 8, .panel))
        list.commands.append(.roundedStroke(form.inset(0.5), 8, 1, .line))
        list.commands.append(.clipRounded(form, 8))
        for field in UIProfileDraft.Field.allCases {
            guard let r = frames[field] else { continue }
            let id = Self.id + "." + field.rawValue,
                labelX = r.x - (field == .email ? model.mailShakeX : 0)
            list.commands.append(
                .styledText(
                    Rect(labelX, r.y - 26, r.width, 20),
                    [StyledTextRun(Self.label(field), .text, style: TextStyle(bold: true))], 13,
                    false))
            if field == .role || field == .tz {
                UIControls.select(
                    model.values[field], in: r,
                    state: !available ? .disabled : focused == id ? .focused : .normal, value: id,
                    accessibilityLabel: Self.label(field), into: &list)
                if let i = list.hits.lastIndex(where: { $0.value == id }) {
                    list.hits[i].accessibility.expanded = popupField == field
                    list.hits[i].accessibility.controlsID = Self.id + ".list"
                }
            } else if let f = preparedFields.first(where: { $0.field == field }) {
                UIControls.field(
                    in: r,
                    state: !available
                        ? .disabled : focused == id || model.focused == field ? .focused : .normal,
                    invalid: f.invalid, into: &list)
                if !nativeInputs.contains(id) {
                    if f.multiline {
                        list.commands.append(.clip(f.contentFrame))
                        for (i, line) in bioLines.enumerated() {
                            list.text(
                                line, f.contentFrame.x,
                                f.contentFrame.y + Double(i) * f.fontSize * 1.625,
                                f.contentFrame.width, size: f.fontSize)
                        }
                        list.commands.append(.unclip)
                    } else {
                        list.text(
                            f.value, f.contentFrame.x, f.contentFrame.y, f.contentFrame.width,
                            size: f.fontSize)
                    }
                }
                var hit = HitRegion(
                    r, .choose, id,
                    accessibility: .init(
                        label: f.label,
                        hidden: nativeInputs.contains(id)))
                hit.accessibility.enabled = available
                hit.accessibility.help = f.invalid ? "Check the email address" : nil
                list.hits.append(hit)
            }
            if field == .email, model.bad {
                list.text(
                    "Check the email address", labelX, r.y + r.height + 6, r.width, size: 12,
                    ink: .danger)
            }
        }
        UIUnsavedFormSwitch.draw(
            "Email notifications", on: model.values.notify, in: notify,
            position: model.notifyPosition, scale: model.notifyScale, coarse: coarse,
            focused: focused == Self.id + ".notify", enabled: available, value: Self.id + ".notify",
            into: &list)
        model.bar.draw(
            id: Self.id + ".bar", in: form, focused: focused, hovered: hovered,
            available: available, into: &list)
        list.commands.append(.unclip)
        for i in first..<list.hits.count {
            list.hits[i].rect = list.hits[i].rect.clipped(to: form)
            if !available || !visible { list.hits[i].accessibility.enabled = false }
        }
    }
    public func drawOverlays(viewport: Rect, focused: String? = nil, into list: inout DisplayList) {
        guard mounted, available, visible, let popup, let f = popupField else { return }
        list.commands.append(.backdrop(popup, 8, 1))
        list.commands.append(.rounded(popup, 8, .panel))
        list.commands.append(.roundedStroke(popup.inset(0.5), 8, 1, .line))
        let content = popup.inset(4).clipped(to: viewport)
        list.commands.append(.clip(content))
        var group = HitRegion(
            popup, .choose, Self.id + ".list",
            accessibility: .init(
                label: Self.label(f),
                role: .listbox))
        group.accessibility.only = true
        list.hits.append(group)
        for (i, value) in options(f).enumerated() {
            let r = Rect(
                popup.x + 4, popup.y + 4 + Double(i) * popupRowHeight - popupScroll,
                max(0, popup.width - 8), popupRowHeight)
            let visibleRow = r.clipped(to: content)
            guard visibleRow.width > 0, visibleRow.height > 0 else { continue }
            if menu.highlighted == i { list.commands.append(.rounded(r, 6, .raised)) }
            UIChoiceMenu.drawRow(
                UIChoice(title: value, selected: value == model.values[f]), in: r, into: &list)
            var hit = HitRegion(
                visibleRow, .choose, Self.id + ".option.\(i)",
                accessibility: .init(
                    label: value, role: .option,
                    checked: value == model.values[f]))
            hit.accessibility.parentID = Self.id + ".list"
            hit.accessibility.positionInSet = i + 1
            hit.accessibility.setSize = options(f).count
            list.hits.append(hit)
        }
        list.commands.append(.unclip)
    }
}
