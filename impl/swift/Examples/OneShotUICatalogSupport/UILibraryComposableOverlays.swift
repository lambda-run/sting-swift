import StingRender
import Foundation
@testable import OneShotUI

/// Exact local OvPartsDemo fixture from OneShot v0.13. The reusable owners and
/// their caller-defined content are in UIOverlayParts, independent of this card.
public struct UILibraryComposableOverlaysState: Sendable {
    public static let id = "overlays.parts"
    public enum Effect: Sendable, Equatable {
        case focus(id: String)
        case restoreFocus(triggerID: String)
        case announce(String)
        case toast(title: String, description: String)
    }
    public struct NativeField: Sendable, Equatable {
        public let id: String, generation: UInt64, rect: Rect, text: String,
            accessibilityLabel: String
    }
    public struct Panel: UIOverlayPartsContent {
        public enum Mode: Sendable { case rename, details, archive, info, tooltip, person }
        public let mode: Mode
        public var name = "Website redesign", draft = "Website redesign", notify = true,
            sidebar = true, nativeInput = false
        public private(set) var pending = false, error: String?
        public private(set) var fieldRect = Rect(0, 0, 0, 0), ownerRect = Rect(0, 0, 0, 0)
        public init(_ mode: Mode) { self.mode = mode }
        private var base: String {
            UILibraryComposableOverlaysState.id + "." + String(describing: mode)
        }
        public var composition: UIOverlayParts.Content {
            let title: String, description: String
            switch mode {
            case .rename:
                title = "Rename project"
                description = "The name shows in the sidebar and in shared links."
            case .details:
                title = name
                description = "Created by Bea Kim · 24 files · 3 automations"
            case .archive:
                title = "Archive “\(name)”?"
                description =
                    "It leaves the sidebar and stops syncing. You can restore it from Settings."
            case .info:
                title = name
                description = "Owner @beakim · edited 2 h ago"
            case .tooltip:
                title = "Project info"
                description = ""
            case .person:
                title = "Bea Kim"
                description = "PM · Berlin"
            }
            var parts: [UIOverlayParts.Part] = [.title(id: base + ".title", text: title)]
            if !description.isEmpty {
                parts.append(.description(id: base + ".description", text: description))
            }
            switch mode {
            case .rename:
                parts += [
                    .custom(id: base + ".name"), .footer(id: base + ".footer"),
                    .close(id: base + ".cancel"), .close(id: base + ".save"),
                ]
            case .details:
                parts += [
                    .header(id: base + ".header"), .close(id: base + ".close"),
                    .custom(id: base + ".notify"), .custom(id: base + ".sidebar"),
                    .footer(id: base + ".footer"), .close(id: base + ".done"),
                ]
            case .archive:
                parts += [
                    .footer(id: base + ".footer"), .cancel(id: base + ".cancel"),
                    .action(id: base + ".action"),
                ]
            case .info: parts += [.custom(id: base + ".owner"), .close(id: base + ".gotit")]
            default: break
            }
            return .init(
                parts: parts,
                width: mode == .info
                    ? 240 : (mode == .person ? 200 : (mode == .tooltip ? 92 : 420)),
                side: mode == .info ? .top : .bottom, align: mode == .person ? .start : .center,
                sideOffset: mode == .info ? 10 : nil,
                arrow: mode == .info || mode == .tooltip || mode == .person, sheetSide: .start,
                ariaLabel: mode == .info ? "Project info" : nil)
        }
        public var nativeFocusIDs: [String] { mode == .rename ? [base + ".name"] : [] }
        public var nativeFocusRegions: [String: Rect] {
            mode == .rename ? [base + ".name": fieldRect] : [:]
        }
        public mutating func alertState(pending: Bool, error: String?) {
            self.pending = pending
            self.error = error
        }
        public mutating func mount() {
            if mode == .details {
                notify = true
                sidebar = true
            }
        }
        public mutating func measure(width: Double, coarse: Bool) -> Double {
            if mode == .tooltip { return 28 }
            if mode == .person { return 64 }
            let c = composition, padding = mode == .info ? 12.0 : 20.0,
                inner = max(1, width - padding * 2)
            let title =
                Double(
                    TextTypography.chunks(
                        c.title ?? "", width: inner, size: mode == .info ? 13 : 16, mono: false
                    ).count) * (mode == .info ? 19 : 24)
            let desc =
                Double(
                    TextTypography.chunks(c.description ?? "", width: inner, size: 13, mono: false)
                        .count) * 19.5
            let row = coarse ? 44.0 : 36.0, renameFooter = inner < 144 ? row * 2 + 8 : row,
                archiveFooter = inner < 180 ? row * 2 + 8 : row
            let errorHeight =
                error.map {
                    12 + Double(
                        TextTypography.chunks($0, width: max(1, inner - 20), size: 13, mono: false)
                            .count) * 19.5
                } ?? 0
            switch mode {
            case .rename:
                return padding * 2 + title + 6 + desc + 16 + 18 + 6 + row + 16 + renameFooter
            case .details:
                return max(310, padding * 2 + title + 12 + desc + 24 + row * 2 + 12 + row)
            case .archive: return padding * 2 + title + 6 + desc + errorHeight + 16 + archiveFooter
            case .info: return padding * 2 + title + 4 + 36 + 12 + row
            default: return 64
            }
        }
        public mutating func prepare(_ context: UIOverlayParts.Context) -> DrawingList<
            ControlAction
        > {
            let r = context.bounds, coarse = context.coarse, c = composition,
                p = mode == .info ? 12.0 : 20.0, w = max(0, r.width - 2 * p),
                row = coarse ? 44.0 : 36.0
            var list = DrawingList<ControlAction>(width: r.width, height: r.height)
            if mode == .tooltip {
                list.commands.append(.centerText(r, "Project info", 12, .onPrimary, false))
                return list
            }
            if mode == .person {
                list.commands.append(.ellipse(Rect(12, 18, 28, 28), .selected))
                list.commands.append(.centerText(Rect(12, 18, 28, 28), "BK", 10, .text, false))
                list.text("Bea Kim", 48, 13, max(0, r.width - 60), size: 13)
                list.text("PM · Berlin", 48, 34, max(0, r.width - 60), size: 12, ink: .muted)
                return list
            }
            var y = p
            for line in TextTypography.chunks(
                c.title ?? "", width: max(1, w - (mode == .details ? 40 : 0)),
                size: mode == .info ? 13 : 16, mono: false)
            {
                list.commands.append(
                    .styledText(
                        Rect(p, y, w, 24),
                        [StyledTextRun(line.text, .text, style: TextStyle(bold: true))],
                        mode == .info ? 13 : 16, false))
                y += mode == .info ? 19 : 24
            }
            y += mode == .details ? 12 : 6
            if mode == .info {
                list.text("Owner", p, y, 38, size: 12, ink: .muted)
                list.text("@beakim", p + 40, y, max(0, w - 40), size: 12, ink: .accent)
                ownerRect = Rect(p + 40, y, 62, 20)
                var owner = ControlRegion<ControlAction>(
                    ownerRect, .choose, base + ".owner",
                    accessibility: .init(
                        label: "@beakim",
                        role: .link))
                owner.keyboardID = owner.value
                list.hits.append(owner)
                list.text("· edited 2 h ago", p, y + 18, w, size: 12, ink: .muted)
                UIControls.button(
                    "Got it", in: Rect(p, r.height - p - row, w, row), action: .choose,
                    value: base + ".gotit", into: &list)
                return list
            }
            for line in TextTypography.chunks(
                c.description ?? "", width: max(1, w), size: 13, mono: false)
            {
                list.text(line.text, p, y, w, size: 13, ink: .muted)
                y += 19.5
            }
            y += 16
            switch mode {
            case .rename:
                list.text("Name", p, y, w, size: 12)
                y += 24
                fieldRect = Rect(p, y, w, row)
                list.commands.append(.rounded(fieldRect, 8, .panel))
                list.commands.append(.roundedStroke(fieldRect.inset(0.5), 8, 1, .line))
                if !nativeInput { list.text(draft, p + 10, y + 8, max(0, w - 20), size: 13) }
                var fieldHit = ControlRegion<ControlAction>(
                    fieldRect, .choose, base + ".name",
                    accessibility: .init(
                        label: "Name",
                        role: .group, hidden: nativeInput))
                fieldHit.keyboardID = fieldHit.value
                list.hits.append(fieldHit)
                y += row + 16
                UIControls.button(
                    "Cancel", in: Rect(w < 144 ? p : r.width - p - 144, y, min(64, w), row),
                    action: .choose, value: base + ".cancel", into: &list)
                UIControls.button(
                    "Save",
                    in: Rect(
                        r.width - p - min(72, w), y + (w < 144 ? row + 8 : 0), min(72, w), row),
                    variant: .primary,
                    state: draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? .disabled : .normal, action: .choose, value: base + ".save", into: &list)
            case .details:
                UIControls.button(
                    "", in: Rect(r.width - 52, 16, 32, 32), variant: .ghost, icon: .close,
                    action: .choose, value: base + ".close", accessibilityLabel: "Close",
                    into: &list)
                UIControls.toggle(
                    "Notify me about changes", on: notify, in: Rect(p, y, w, row), action: .toggle,
                    value: base + ".notify", into: &list)
                y += row + 12
                UIControls.toggle(
                    "Show in the sidebar", on: sidebar, in: Rect(p, y, w, row), action: .toggle,
                    value: base + ".sidebar", into: &list)
                UIControls.button(
                    "Done", in: Rect(r.width - p - 72, r.height - p - row, 72, row),
                    variant: .primary, action: .choose, value: base + ".done", into: &list)
            case .archive:
                if let error {
                    y -= 4
                    for line in TextTypography.chunks(
                        error, width: max(1, w - 20), size: 13, mono: false)
                    {
                        list.text(line.text, p + 20, y, w - 20, size: 13, ink: .danger)
                        y += 19.5
                    }
                    y += 16
                }
                UIControls.button(
                    "Cancel", in: Rect(w < 180 ? p : r.width - p - 180, y, min(72, w), row),
                    state: pending ? .disabled : .normal, action: .choose, value: base + ".cancel",
                    into: &list)
                UIControls.button(
                    "Archive",
                    in: Rect(
                        r.width - p - min(100, w), y + (w < 180 ? row + 8 : 0), min(100, w), row),
                    variant: .primary,
                    iconRotation: context.reducedMotion ? 0 : context.time * 2 * Double.pi / 0.8,
                    loading: pending, action: .choose, value: base + ".action", into: &list)
            default: break
            }
            return list
        }
        public mutating func activate(_ value: String, at time: Double) -> Bool {
            if value == base + ".notify" {
                notify.toggle()
                return true
            }
            if value == base + ".sidebar" {
                sidebar.toggle()
                return true
            }
            return false
        }
    }
    public private(set) var rename = UIOverlayParts.Root(
        id: UILibraryComposableOverlaysState.id + ".rename", kind: .dialog,
        trigger: .init(
            id: UILibraryComposableOverlaysState.id + ".rename.trigger", label: "Rename"),
        content: Panel(.rename))
    public private(set) var details = UIOverlayParts.Root(
        id: UILibraryComposableOverlaysState.id + ".details", kind: .sheet,
        trigger: .init(
            id: UILibraryComposableOverlaysState.id + ".details.trigger", label: "Details"),
        content: Panel(.details))
    public private(set) var archive = UIOverlayParts.Root(
        id: UILibraryComposableOverlaysState.id + ".archive", kind: .alertDialog,
        trigger: .init(
            id: UILibraryComposableOverlaysState.id + ".archive.trigger", label: "Archive"),
        content: Panel(.archive))
    public private(set) var info = UIOverlayParts.Root(
        id: UILibraryComposableOverlaysState.id + ".info", kind: .popover,
        trigger: .init(
            id: UILibraryComposableOverlaysState.id + ".info.trigger", label: "Project info"),
        content: Panel(.info))
    public private(set) var tooltip = UIOverlayParts.Root(
        id: UILibraryComposableOverlaysState.id + ".tooltip", kind: .tooltip,
        trigger: .init(
            id: UILibraryComposableOverlaysState.id + ".info.trigger", label: "Project info"),
        content: Panel(.tooltip), openDelay: 0.3)
    public private(set) var person = UIOverlayParts.Root(
        id: UILibraryComposableOverlaysState.id + ".person", kind: .hoverCard,
        trigger: .init(id: UILibraryComposableOverlaysState.id + ".info.owner", label: "@beakim"),
        content: Panel(.person))
    public private(set) var name = "Website redesign", draft = "Website redesign", archived = false,
        fieldGeneration: UInt64 = 0
    public private(set) var available = false, reducedMotion = false, lastTime = 0.0,
        contentHeight = 0.0, measurementRevision = 0
    public private(set) var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0)
    private var coarse = false, alive = true, measuredWidth = -1.0, caption: [String] = [],
        effects: [Effect] = []
    private var provider: (request: UIAsyncAlertDialog.Request, deadline: Double)?,
        toast: (title: String, description: String, deadline: Double)?
    public init() {}
    public var height: Double { contentHeight }
    public var activeModal: String? {
        archive.open ? "archive" : (details.open ? "details" : (rename.open ? "rename" : nil))
    }
    public var modalTitle: String? {
        archive.open
            ? archive.content.composition.title
            : (details.open ? name : (rename.open ? "Rename project" : nil))
    }
    public var modalBounds: Rect {
        archive.open
            ? archive.presentedPanel
            : (details.open
                ? details.presentedPanel
                : (rename.open
                    ? rename.presentedPanel
                    : (archive.mounted
                        ? archive.presentedPanel
                        : (details.mounted ? details.presentedPanel : rename.presentedPanel))))
    }
    public var nativeFocus: UIOverlayParts.FocusRequest? {
        if archive.open { return archive.pendingFocus }
        if details.open { return details.pendingFocus }
        if rename.open { return rename.pendingFocus }
        if info.open { return info.pendingFocus }
        return archive.pendingFocus ?? details.pendingFocus ?? rename.pendingFocus
            ?? info.pendingFocus
    }
    public var nativeFields: [NativeField] {
        guard available, rename.open else { return [] }
        let r = rename.content.fieldRect
        return [
            .init(
                id: Self.id + ".rename.name", generation: fieldGeneration,
                rect: rename.presentedRect(r), text: draft, accessibilityLabel: "Name")
        ]
    }
    public var overlayPanels: [Rect] {
        guard available else { return [] }
        var panels = [
            (rename.mounted, rename.presentedPanel), (details.mounted, details.presentedPanel),
            (archive.mounted, archive.presentedPanel),
            (info.mounted && info.available, info.presentedPanel),
            (tooltip.mounted && tooltip.available, tooltip.presentedPanel),
            (person.mounted && person.available, person.presentedPanel),
        ].compactMap { $0.0 ? $0.1 : nil }
        if let toastBounds { panels.append(toastBounds) }
        return panels
    }
    public var toastBounds: Rect? {
        guard available, toast != nil else { return nil }
        let w = min(280, max(0, viewport.width - 32))
        return Rect(viewport.x + viewport.width - w - 16, viewport.y + viewport.height - 88, w, 72)
    }
    public var isAnimating: Bool {
        rename.isAnimating || details.isAnimating || archive.isAnimating || info.isAnimating
            || tooltip.isAnimating || person.isAnimating
    }
    public var nextDeadline: Double? {
        [
            rename.nextDeadline, details.nextDeadline, archive.nextDeadline, info.nextDeadline,
            tooltip.nextDeadline, person.nextDeadline, provider?.deadline,
            available ? toast?.deadline : nil,
        ].compactMap { $0 }.filter { $0 > lastTime }.min()
    }
    public var providerDeadline: Double? { provider?.deadline }
    private func accepts(_ time: Double) -> Bool { alive && time.isFinite && time >= lastTime }
    public static let captionText =
        "Dialog, Sheet, AlertDialog, Popover, Tooltip and HoverCard as parts. The ⓘ button is one element that is both a tooltip and a popover trigger (two nested asChilds)."
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width > 0 else { return 0 }
        if measuredWidth != width || self.coarse != coarse {
            measuredWidth = width
            self.coarse = coarse
            caption = TextTypography.chunks(Self.captionText, width: width, size: 12, mono: false)
                .map(\.text)
            var rows = 1.0, x = 0.0
            for desired in [72.0, 72, 80, 36] {
                let w = min(desired, width)
                if x > 0, x + w > width {
                    rows += 1
                    x = 0
                }
                x += w + 8
            }
            contentHeight =
                76 + rows * (coarse ? 44 : 36) + (rows - 1) * 8 + 12 + Double(caption.count) * 17
                + 20
            measurementRevision += 1
        }
        return contentHeight
    }
    private func triggers() -> [Rect] {
        let row = coarse ? 44.0 : 36.0, w = [72.0, 72, 80, 36], gap = 8.0
        var x = body.x, y = body.y + 76, result: [Rect] = []
        for width in w {
            if x > body.x, x + width > body.x + body.width {
                x = body.x
                y += row + gap
            }
            result.append(Rect(x, y, min(width, body.width), row))
            x += width + gap
        }
        return result
    }
    private mutating func advance(to time: Double) {
        if let work = provider, work.deadline <= time {
            provider = nil
            let completed = archive.resolve(work.request, outcome: .completed, at: work.deadline)
            if completed {
                archived = true
                archive.trigger.disabled = true
            }
            drain(at: work.deadline)
        }
        if let t = toast, available, time >= t.deadline { toast = nil }
        lastTime = time
    }
    private mutating func drain(at time: Double) {
        let pending =
            rename.takeEffects() + details.takeEffects() + archive.takeEffects()
            + info.takeEffects() + tooltip.takeEffects() + person.takeEffects()
        for effect in pending {
            switch effect {
            case .focus(let r): effects.append(.focus(id: r.id))
            case .restoreFocus(let r): effects.append(.restoreFocus(triggerID: r.id))
            case .requestConfirm(_, let request):
                provider = (request, time + 0.7)
                _ = archive.resolve(request, outcome: .pending, at: time)
            case .announce(let text): effects.append(.announce(text))
            default: break
            }
        }
        for effect in archive.takeEffects() {
            if case .focus(let r) = effect { effects.append(.focus(id: r.id)) }
        }
    }
    private mutating func prepareOwners(at time: Double, nativeInputs: Set<String> = []) {
        let anchors = triggers(), modal = activeModal != nil, currentDraft = draft,
            currentName = name
        rename.updateContent {
            $0.draft = currentDraft
            $0.name = currentName
            $0.nativeInput = nativeInputs.contains(Self.id + ".rename.name")
        }
        details.updateContent { $0.name = currentName }
        archive.updateContent { $0.name = currentName }
        info.updateContent { $0.name = currentName }
        rename.prepare(
            anchor: anchors[0], viewport: viewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
        details.prepare(
            anchor: anchors[1], viewport: viewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
        archive.prepare(
            anchor: anchors[2], viewport: viewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
        info.prepare(
            anchor: anchors[3], viewport: viewport, at: time, available: available && !modal,
            reducedMotion: reducedMotion, coarse: coarse)
        tooltip.prepare(
            anchor: anchors[3], viewport: viewport, at: time, available: available && !modal,
            reducedMotion: reducedMotion, coarse: coarse)
        let owner = info.presentedRect(info.content.ownerRect)
        person.prepare(
            anchor: owner, viewport: viewport, at: time,
            available: available && info.open && !modal, reducedMotion: reducedMotion,
            coarse: coarse, ancestorsVisible: info.open && info.available)
        drain(at: time)
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool, reducedMotion: Bool,
        coarse: Bool = false, nativeInputs: Set<String> = []
    ) {
        guard accepts(time) else { return }
        advance(to: time)
        self.body = body
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        prepareOwners(at: time, nativeInputs: nativeInputs)
    }
    @discardableResult public mutating func activate(
        _ value: String, at time: Double, defaultPrevented: Bool = false
    ) -> Bool {
        guard accepts(time), available, !defaultPrevented else { return false }
        advance(to: time)
        let full = value.hasPrefix(Self.id) ? value : Self.id + "." + value
        let prefix = Self.id
        if full.hasSuffix(".outside") { return pointerOutside(at: time) }
        if full.hasSuffix(".panel") { return true }
        if full == prefix + ".rename.trigger" {
            guard activeModal == nil else { return false }
            draft = name
            fieldGeneration &+= 1
            let resetDraft = draft
            rename.updateContent { $0.draft = resetDraft }
        }
        if full == prefix + ".rename.save" {
            guard rename.open else { return false }
            let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            name = trimmed
            effects.append(.toast(title: "Renamed", description: trimmed))
            effects.append(.announce("Renamed. " + trimmed))
            toast = ("Renamed", trimmed, time + 4.2)
        }
        let result: Bool
        if full.hasPrefix(prefix + ".rename.") {
            result = rename.activate(full, at: time)
        } else if full.hasPrefix(prefix + ".details.") {
            guard activeModal == nil || details.open else { return false }
            result = details.activate(full, at: time)
        } else if full.hasPrefix(prefix + ".archive.") {
            guard activeModal == nil || archive.open else { return false }
            result = archive.activate(full, at: time)
        } else if full == prefix + ".toast.close" {
            toast = nil
            result = true
        } else {
            guard activeModal == nil else { return false }
            result = info.activate(full, at: time)
        }
        drain(at: time)
        prepareOwners(at: time)
        return result
    }
    @discardableResult public mutating func updateNativeField(
        id: String, text: String, generation: UInt64, at time: Double
    ) -> Bool {
        guard accepts(time), rename.open, id == Self.id + ".rename.name",
            generation == fieldGeneration
        else { return false }
        advance(to: time)
        draft = text
        prepareOwners(at: time, nativeInputs: [id])
        return true
    }
    @discardableResult public mutating func acknowledgeFocus(
        _ request: UIOverlayParts.FocusRequest, focused: String?
    ) -> Bool {
        if rename.pendingFocus == request {
            return rename.acknowledgeFocus(request, focused: focused)
        }
        if details.pendingFocus == request {
            return details.acknowledgeFocus(request, focused: focused)
        }
        if archive.pendingFocus == request {
            return archive.acknowledgeFocus(request, focused: focused)
        }
        return info.acknowledgeFocus(request, focused: focused)
    }
    public mutating func observeFocus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        rename.observeFocus(id)
        details.observeFocus(id)
        archive.observeFocus(id)
        info.observeFocus(id)
        hover(Self.id + ".info.trigger", inside: id == Self.id + ".info.trigger", at: time)
        hover(Self.id + ".info.owner", inside: id == Self.id + ".info.owner", at: time)
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, shift: Bool = false, defaultPrevented: Bool = false,
        at time: Double
    ) -> Bool {
        guard accepts(time), available, !defaultPrevented else { return false }
        advance(to: time)
        let result: Bool
        switch activeModal {
        case "archive": result = archive.key(key, focused: focused, shift: shift, at: time)
        case "details": result = details.key(key, focused: focused, shift: shift, at: time)
        case "rename":
            if focused == Self.id + ".rename.name", key == "Enter" { return false }
            if key == "Enter" || key == " ", let focused, focused != Self.id + ".rename.name" {
                return activate(focused, at: time)
            }
            result = rename.key(key, focused: focused, shift: shift, at: time)
        default:
            if key == "Escape", person.open {
                result = person.key(key, focused: focused, at: time)
            } else if key == "Escape", tooltip.open {
                result = tooltip.key(key, focused: focused, at: time)
            } else if key == "Enter" || key == " " {
                return focused.map { activate($0, at: time) } ?? false
            } else {
                result = info.key(key, focused: focused, shift: shift, at: time)
            }
        }
        drain(at: time)
        prepareOwners(at: time)
        return result
    }
    public mutating func hover(_ id: String, inside: Bool, at time: Double) {
        guard accepts(time), available else { return }
        advance(to: time)
        if id == Self.id + ".info.trigger" { tooltip.hover(inside: inside, at: time) }
        if id == Self.id + ".info.owner" || id == Self.id + ".person.panel" {
            person.hover(inside: inside, at: time)
        }
        prepareOwners(at: time)
    }
    @discardableResult public mutating func pointerDown(
        x: Double, y: Double, target: String? = nil, at time: Double
    ) -> Bool {
        guard accepts(time), available else { return false }
        advance(to: time)
        if let activeModal {
            let panel = modalBounds
            if panel.contains(x, y) { return false }
            let result: Bool
            switch activeModal {
            case "archive": result = archive.outside(at: time)
            case "details": result = details.outside(at: time)
            default: result = rename.outside(at: time)
            }
            drain(at: time)
            prepareOwners(at: time)
            return result
        }
        if person.open, !person.presentedPanel.contains(x, y), target != Self.id + ".info.owner" {
            _ = person.outside(at: time)
        }
        if info.open, !info.presentedPanel.contains(x, y),
            !(person.open && person.available && person.presentedPanel.contains(x, y)),
            target != Self.id + ".info.trigger"
        {
            _ = info.outside(at: time)
        }
        if tooltip.open, target != Self.id + ".info.trigger" { _ = tooltip.outside(at: time) }
        drain(at: time)
        prepareOwners(at: time)
        return false
    }
    @discardableResult public mutating func pointerOutside(target: String? = nil, at time: Double)
        -> Bool
    {
        pointerDown(
            x: -Double.greatestFiniteMagnitude, y: -Double.greatestFiniteMagnitude, target: target,
            at: time)
    }
    @discardableResult public mutating func scrollModal(by delta: Double) -> Bool {
        switch activeModal {
        case "rename": return rename.scroll(by: delta)
        case "details": return details.scroll(by: delta)
        case "archive": return archive.scroll(by: delta)
        default: return false
        }
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        fieldGeneration &+= 1
        provider = nil
        toast = nil
        rename.unmount(at: time)
        details.unmount(at: time)
        archive.unmount(at: time)
        info.unmount(at: time)
        tooltip.unmount(at: time)
        person.unmount(at: time)
        effects = []
        available = false
        alive = false
        lastTime = time
    }
    public mutating func takeEffects() -> [Effect] {
        defer { effects = [] }
        return effects
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body.width > 0 else { return }
        let hitStart = list.hits.count
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Composable overlays", .text, style: TextStyle(bold: true))], 14,
                false))
        list.text(
            "Build overlays from reusable parts.", body.x, body.y + 44, body.width, size: 11,
            ink: .muted)
        let boxes = triggers(),
            labels = ["Rename", "Details", archived ? "Archived" : "Archive", ""]
        for index in boxes.indices {
            let id =
                Self.id + "."
                + ["rename.trigger", "details.trigger", "archive.trigger", "info.trigger"][index]
            UIControls.button(
                labels[index], in: boxes[index],
                state: index == 2 && archived
                    ? .disabled : (focused == id ? .focused : (hovered == id ? .hovered : .normal)),
                icon: index == 3 ? .information : nil, action: .choose, value: id,
                accessibilityLabel: index == 3 ? "Project info" : nil, into: &list)
            if !list.hits.isEmpty, list.hits.last?.value == id {
                let i = list.hits.count - 1
                list.hits[i].keyboardID = id
                list.hits[i].accessibility.role = .button
                let opened =
                    index == 0
                    ? rename.open
                    : (index == 1 ? details.open : (index == 2 ? archive.open : info.open))
                list.hits[i].accessibility.expanded = opened
                list.hits[i].accessibility.controlsID =
                    opened
                    ? Self.id + "." + ["rename", "details", "archive", "info"][index] + ".panel"
                    : nil
                if index == 3, tooltip.open { list.hits[i].accessibility.help = "Project info" }
            }
            if index == 2, !archived {
                list.commands.append(.roundedStroke(boxes[index], 8, 1, .danger))
                list.commands.append(.centerText(boxes[index], "Archive", 12, .danger, false))
            }
        }
        let y = (boxes.last?.y ?? body.y + 76) + (coarse ? 44 : 36) + 12
        for (index, line) in caption.enumerated() {
            list.text(line, body.x, y + Double(index) * 17, body.width, size: 12, ink: .muted)
        }
        if !available { list.hits.removeSubrange(hitStart..<list.hits.count) }
    }
    public func drawOverlay(
        viewport: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard available else { return }
        rename.draw(
            nativeTextRects: nativeInputs.contains(Self.id + ".rename.name")
                ? [rename.content.fieldRect] : [], into: &list)
        details.draw(into: &list)
        archive.draw(into: &list)
        info.draw(into: &list)
        person.draw(into: &list)
        tooltip.draw(into: &list)
        if let toast {
            let w = min(280, max(0, viewport.width - 32)),
                r = Rect(
                    viewport.x + viewport.width - w - 16, viewport.y + viewport.height - 88, w, 72)
            list.commands.append(.rounded(r, 12, .panel))
            list.commands.append(.roundedStroke(r.inset(0.5), 12, 1, .line))
            list.text(toast.title, r.x + 12, r.y + 10, w - 44, size: 13)
            list.text(toast.description, r.x + 12, r.y + 33, w - 24, size: 12, ink: .muted)
            UIControls.button(
                "", in: Rect(r.x + w - 32, r.y + 4, 28, 28), variant: .ghost, icon: .close,
                action: .choose, value: Self.id + ".toast.close",
                accessibilityLabel: "Dismiss notification", into: &list)
        }
    }
    public func drawOverlays(
        viewport: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        drawOverlay(
            viewport: viewport, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
            into: &list)
    }
}
