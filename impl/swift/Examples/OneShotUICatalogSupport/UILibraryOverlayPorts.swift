import StingRender
@testable import OneShotUI

public extension UILibrary {
    static func overlayPortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: ([131, 132, 133, 134, 167]).map { index in
                let card = card(index, width: width, scroll: scroll)
                return (index, Rect(card.x + 20, card.y, max(0, card.width - 40), card.height))
            })
    }
}

/// One value snapshot for layout, native placement and drawing. Owners remain
/// independent; copying the gallery must not recreate providers or their data.
public struct UILibraryOverlayPortsState: GalleryOwner {
    public enum Modal: Sendable { case basic, advanced, alert, parts }
    private final class Storage: @unchecked Sendable {
        var tour: UILibraryOnboardingTourState
        var basic, advanced: UILibraryCommandPalettesState
        var alert: UILibraryAsyncAlertDialogState
        var parts: UILibraryComposableOverlaysState
        init() {
            tour = UILibraryOnboardingTourState()
            basic = UILibraryCommandPalettesState(
                kind: .basic, commands: UILibraryOverlayPortsState.catalogCommands())
            advanced = UILibraryCommandPalettesState(kind: .pagesAndAsync)
            alert = UILibraryAsyncAlertDialogState()
            parts = UILibraryComposableOverlaysState()
        }
        init(copying other: Storage) {
            tour = other.tour
            basic = other.basic
            advanced = other.advanced
            alert = other.alert
            parts = other.parts
        }
    }
    private var storage = Storage()
    public init() {}
    private mutating func makeUnique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }
    public var tour: UILibraryOnboardingTourState {
        get { storage.tour }
        _modify {
            makeUnique()
            yield &storage.tour
        }
    }
    public var basic: UILibraryCommandPalettesState {
        get { storage.basic }
        _modify {
            makeUnique()
            yield &storage.basic
        }
    }
    public var advanced: UILibraryCommandPalettesState {
        get { storage.advanced }
        _modify {
            makeUnique()
            yield &storage.advanced
        }
    }
    public var alert: UILibraryAsyncAlertDialogState {
        get { storage.alert }
        _modify {
            makeUnique()
            yield &storage.alert
        }
    }
    public var parts: UILibraryComposableOverlaysState {
        get { storage.parts }
        _modify {
            makeUnique()
            yield &storage.parts
        }
    }
    public var heights: [Int: Double] {
        [
            131: tour.contentHeight, 132: basic.contentHeight, 133: advanced.contentHeight,
            134: alert.contentHeight, 167: parts.contentHeight,
        ]
    }
    public var isAnimating: Bool {
        tour.isAnimating || basic.isAnimating || advanced.isAnimating || alert.isAnimating
            || parts.isAnimating
    }
    public var nextDeadline: Double? {
        [
            tour.nextDeadline, basic.nextDeadline, advanced.nextDeadline, alert.nextDeadline,
            parts.nextDeadline,
        ].compactMap { $0 }.min()
    }
    /// Source focus and scroll locks follow open, rather than the retained exit
    /// bitmap. Visible exiting panels are still returned for editor occlusion.
    public var activeModal: Modal? {
        alert.open
            ? .alert
            : (advanced.isOpen
                ? .advanced : (basic.isOpen ? .basic : (parts.activeModal != nil ? .parts : nil)))
    }
    public var isModal: Bool { activeModal != nil }
    public var hasPresentedModal: Bool {
        basic.available && basic.isOpen || advanced.available && advanced.isOpen
            || alert.available && alert.open || parts.available && parts.activeModal != nil
    }
    public var overlayPanels: [Rect] {
        var result: [Rect] = []
        if basic.hasOverlay, let panel = basic.model.layout?.panel { result.append(panel) }
        if advanced.hasOverlay, let panel = advanced.model.layout?.panel { result.append(panel) }
        if alert.mounted { result.append(alert.modalBounds) }
        result.append(contentsOf: alert.toastBounds)
        result.append(contentsOf: parts.overlayPanels)
        return result
    }
    public mutating func measure(_ context: GalleryMeasureContext) {
        let columnWidth = context.columnWidth, viewport = context.viewport, coarse = context.coarse
        tour.measure(width: columnWidth, viewportWidth: viewport.width, coarse: coarse)
        basic.measure(width: columnWidth, viewportWidth: viewport.width, coarse: coarse)
        advanced.measure(width: columnWidth, viewportWidth: viewport.width, coarse: coarse)
        alert.measure(width: columnWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = parts.measure(width: columnWidth, viewportWidth: viewport.width, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, now = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        if let body = bodies[131] {
            tour.prepare(
                in: body, viewport: viewport, at: now, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[132] {
            basic.prepare(
                in: body, viewport: viewport, at: now, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[133] {
            advanced.prepare(
                in: body, viewport: viewport, at: now, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[134] {
            alert.prepare(
                in: body, viewport: viewport, at: now, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[167] {
            parts.prepare(
                in: body, viewport: viewport, at: now,
                available: available && !basic.isOpen && !advanced.isOpen && !alert.open,
                reducedMotion: reducedMotion, coarse: coarse)
        }
    }
    public func draw(
        _ index: Int, in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        switch index {
        case 131: tour.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 132:
            basic.draw(
                in: body, nativeInput: nativeInputs.contains(basic.editorID), focused: focused,
                hovered: hovered, into: &list)
        case 133:
            advanced.draw(
                in: body, nativeInput: nativeInputs.contains(advanced.editorID), focused: focused,
                hovered: hovered, into: &list)
        case 134: alert.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 167: parts.draw(in: body, focused: focused, hovered: hovered, into: &list)
        default: break
        }
    }
    public func drawOverlays(
        viewport: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        parts.drawOverlays(
            viewport: viewport, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
            into: &list)
        basic.drawOverlay(
            viewport: viewport, nativeInput: nativeInputs.contains(basic.editorID),
            focused: focused, hovered: hovered, into: &list)
        advanced.drawOverlay(
            viewport: viewport, nativeInput: nativeInputs.contains(advanced.editorID),
            focused: focused, hovered: hovered, into: &list)
        alert.drawOverlay(viewport: viewport, focused: focused, hovered: hovered, into: &list)
    }
    /// Native composition of the source shell's grouped palette. Destinations
    /// are the current Swift catalog, with request-only navigation/theme actions.
    public static func catalogCommands() -> [UICommandPalette.Command] {
        var navigation: [UICommandPalette.Command] = [], components: [UICommandPalette.Command] = []
        for group in UILibrary.navigationGroups {
            if let first = group.items.first {
                navigation.append(
                    .init(
                        id: "section." + group.id, label: "Go to " + group.label, group: "Navigate",
                        icon: .stackedPanes, keywords: [group.id, group.label], hint: "Section",
                        action: "catalog.\(first.target)"))
            }
            for item in group.items {
                components.append(
                    .init(
                        id: "component.\(item.target)",
                        label: UILibrary.componentTitles[item.target], group: "Components",
                        icon: .stackedPanes, keywords: [item.label, group.label], hint: group.label,
                        action: "catalog.\(item.target)"))
            }
        }
        var commands = navigation + components
        commands.append(
            .init(
                id: "action.theme", label: "Switch theme…", group: "Actions", icon: .sun,
                keywords: ["appearance", "light", "dark", "glass"],
                children: ColorTheme.allCases.map { theme in
                    .init(
                        id: "theme." + theme.rawValue, label: theme.title, group: "Appearance",
                        action: "theme." + theme.rawValue)
                }))
        commands.append(
            .init(
                id: "action.reset", label: "Reset playground", group: "Actions", icon: .refresh,
                keywords: ["reset", "examples", "demo"], action: "reset"))
        return commands
    }
}
