import StingRender
import Foundation
@testable import OneShotUI

/// Exact DataSection ShortcutSheet fixture: General and Navigation inline;
/// Open all reveals those groups plus Editing in the shared modal Dialog.
public struct UILibraryShortcutSheetState: Sendable {
    public static let id = "data.shortcuts"
    public static let caption = "Grouped sheet. The full sheet opens as an overlay."
    public static let groups: [UIShortcutGroup] = [
        .init(
            "General",
            items: [
                .init("Command palette", ["⌘", "K"]), .init("Toggle theme", ["⌘", "⇧", "L"]),
                .init("Shortcuts", ["?"]),
            ]),
        .init(
            "Navigation",
            items: [
                .init("Toggle sidebar", ["["]), .init("Go to inbox", ["G", "I"]),
                .init("Next item", ["J"]), .init("Previous item", ["K"]),
            ]),
        .init(
            "Editing",
            items: [
                .init("Bold", ["⌘", "B"]), .init("Undo", ["⌘", "Z"]), .init("Save", ["⌘", "S"]),
            ]),
    ]
    public enum Effect: Sendable, Equatable {
        case openChanged(Bool)
        case focus(String)
        case restoreFocus, exitComplete
    }
    public private(set) var dialog: UIShortcutSheetDialog
    public let inlineSheet = UIShortcutSheet(
        groups: Array(UILibraryShortcutSheetState.groups.prefix(2)))
    public private(set) var height = 0.0, lastTime = 0.0, available = false, measurementRevision = 0
    public private(set) var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0)
    private var width = -1.0, viewportWidth = -1.0, coarse = false, reducedMotion = false,
        disposed = false
    private var sheetLayout: UIShortcutSheet.Layout?, titleLines: [String] = [],
        captionLines: [String] = [], captionY = 44.0, contentY = 76.0
    private var effects: [Effect] = []
    public init(hotkey: Bool = false) {
        dialog = .init(id: Self.id, groups: Self.groups, hotkey: hotkey)
    }
    public var open: Bool { dialog.open }
    public var mounted: Bool { dialog.mounted }
    public var isModal: Bool { available && dialog.root.available && mounted }
    public var modalBounds: Rect { dialog.modalBounds }
    public var overlayPanels: [Rect] { isModal ? [modalBounds.clipped(to: viewport)] : [] }
    public var isAnimating: Bool { dialog.isAnimating }
    public var nextDeadline: Double? { dialog.nextDeadline }
    private func accepts(_ time: Double) -> Bool { !disposed && time.isFinite && time >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at time: Double? = nil, coarse: Bool = false
    ) -> Double {
        guard accepts(time ?? lastTime), width.isFinite, width > 0, width <= 16384,
            viewportWidth.isFinite, viewportWidth >= 0, viewportWidth <= 16384
        else { return height }
        if let time { lastTime = time }
        if self.width != width || self.viewportWidth != viewportWidth || self.coarse != coarse {
            self.width = width
            self.viewportWidth = viewportWidth
            self.coarse = coarse
            titleLines = TextTypography.chunks(
                runs: [.init("Keyboard shortcuts", .text, style: .init(bold: true))],
                width: max(1, width - 100), size: 14, mono: false
            ).map(\.text)
            captionY = max(44, 18 + max(Double(titleLines.count) * 23, coarse ? 32 : 24) + 3)
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            contentY = captionY + Double(captionLines.count) * 16 + 16
            let layout = inlineSheet.measure(width: width, viewportWidth: viewportWidth)
            sheetLayout = layout
            height = contentY + layout.height + 20
            measurementRevision += 1
        }
        return height
    }
    public func triggerBounds(in body: Rect) -> Rect {
        Rect(body.x + max(0, body.width - 90), body.y + 18, min(90, body.width), coarse ? 32 : 24)
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width > 0, body.width <= 16384, body.height >= 0,
            viewport.width >= 0, viewport.height >= 0, viewport.width <= 16384,
            viewport.height <= 16384
        else { return }
        self.body = body
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        lastTime = time
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        refresh(at: time)
        collect(at: time)
    }
    private mutating func refresh(at time: Double) {
        dialog.prepare(
            anchor: triggerBounds(in: body), viewport: viewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
    }
    private mutating func collect(at time: Double) {
        // Controlled requests are committed by this gallery owner. Preparation
        // after the commit yields Close autofocus in the same event turn.
        var pending = dialog.takeEffects()
        for _ in 0..<3 {
            guard !pending.isEmpty else { break }
            for effect in pending {
                switch effect {
                case .openChanged(_, let value):
                    effects.append(.openChanged(value))
                    dialog.synchronizeOpen(value, at: time)
                case .focus(let request): effects.append(.focus(request.id))
                case .restoreFocus: effects.append(.restoreFocus)
                case .exitComplete: effects.append(.exitComplete)
                default: break
                }
            }
            pending = dialog.takeEffects()
        }
    }
    @discardableResult public mutating func activate(
        _ value: String, at time: Double, defaultPrevented: Bool = false
    ) -> Bool {
        guard accepts(time), available, !defaultPrevented else { return false }
        lastTime = time
        let handled = dialog.activate(value, at: time)
        collect(at: time)
        return handled
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, at time: Double,
        modifiers: UICompositeModifiers = [], isEditing: Bool = false, isComposing: Bool = false,
        defaultPrevented: Bool = false
    ) -> Bool {
        guard accepts(time), available, !defaultPrevented else { return false }
        lastTime = time
        if !dialog.open, focused == Self.id + ".trigger", !isEditing, !isComposing,
            !modifiers.reservesNavigation, key == "Enter" || key == " "
        {
            return activate(Self.id + ".trigger", at: time)
        }
        let handled = dialog.key(
            key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
            isComposing: isComposing, defaultPrevented: defaultPrevented)
        collect(at: time)
        return handled
    }
    public mutating func focus(_ value: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        dialog.focus(value, at: time)
    }
    @discardableResult public mutating func scrollModal(by delta: Double) -> Bool {
        dialog.scroll(by: delta)
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        let restore = dialog.mounted
        lastTime = time
        dialog.unmount(at: time)
        available = false
        disposed = true
        effects = []
        if restore { effects.append(.restoreFocus) }
    }
    public mutating func takeEffects() -> [Effect] {
        defer { effects = [] }
        return effects
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard !disposed, body.width == width, let layout = sheetLayout else { return }
        var part = DrawingList<HitAction>(width: body.width, height: height)
        for (index, line) in titleLines.enumerated() {
            part.commands.append(
                .styledText(
                    Rect(body.x, body.y + 18 + Double(index) * 23, max(1, body.width - 100), 23),
                    [.init(line, .text, style: .init(bold: true))], 14, false))
        }
        for (index, line) in captionLines.enumerated() {
            part.text(
                line, body.x, body.y + captionY + Double(index) * 16, body.width, size: 11,
                ink: .muted)
        }
        let trigger = triggerBounds(in: body), value = Self.id + ".trigger"
        UIControls.button(
            "", in: trigger, variant: .ghost,
            state: focused == value ? .focused : (hovered == value ? .hovered : .normal),
            action: .choose, value: value, accessibilityLabel: "Open all keyboard shortcuts",
            into: &part)
        if let last = part.hits.indices.last { part.hits[last].accessibility.role = .button }
        part.text(
            "Open all", trigger.x + 8, trigger.y + (trigger.height - 17.6) / 2,
            max(0, trigger.width - 30), size: 11, ink: .muted)
        UIShortcutKeycap.draw(
            "?",
            in: Rect(trigger.x + trigger.width - 22, trigger.y + (trigger.height - 16) / 2, 14, 16),
            into: &part)
        inlineSheet.draw(
            layout: layout, id: Self.id + ".inline",
            in: Rect(body.x, body.y + contentY, body.width, layout.height), into: &part)
        list.commands += part.commands
        if available { list.hits += part.hits }
    }
    public func drawOverlays(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard !disposed, available, viewport == self.viewport else { return }
        dialog.draw(focused: focused, hovered: hovered, into: &list)
    }
    public func drawOverlay(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) { drawOverlays(viewport: viewport, focused: focused, hovered: hovered, into: &list) }
}
