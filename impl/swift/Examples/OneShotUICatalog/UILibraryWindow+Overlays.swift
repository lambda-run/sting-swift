import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    var overlayOwnerAvailable: Bool {
        !closed && window?.isVisible == true && window?.isMiniaturized == false
            && window?.occlusionState.contains(.visible) == true && !NSApp.isHidden
            && !state.drawerOpen
            && !drawerPresented && rowHost?.isModal != true && mediaHost?.isModal != true
            && monthYearPicker == nil
            && calendarPicker == nil && choices == nil && activeDialog?.window?.isVisible != true
    }
    func configureOverlayInputs() {
        overlayHost = UILibraryOverlayHost(
            in: surface,
            hooks: .init(
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                read: { [weak self] in self?.state.overlayPorts ?? UILibraryOverlayPortsState() },
                write: { [weak self] in self?.state.overlayPorts = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                focusCanvas: { [weak self] id in
                    guard let self, let window = self.window,
                        window.makeFirstResponder(self.surface),
                        window.firstResponder === self.surface
                    else { return false }
                    self.state.focusedValue = id
                    return true
                },
                reveal: { [weak self] in self?.revealFormRect($0) },
                invalidate: { [weak self] in self?.invalidate() },
                announce: { [weak self] text in
                    guard let self else { return }
                    let priority =
                        text.hasPrefix("Error:")
                        ? NSAccessibilityPriorityLevel.high : NSAccessibilityPriorityLevel.low
                    NSAccessibility.post(
                        element: self.surface, notification: .announcementRequested,
                        userInfo: [.announcement: text, .priority: priority.rawValue])
                },
                run: { [weak self] in self?.runOverlayCommand($0) },
                loadRecentIDs: { [weak self] in self?.loadCatalogDemoRecents($0) ?? [] },
                saveRecentIDs: { [weak self] key, ids in self?.saveCatalogDemoRecents(ids, key: key)
                }))
    }
    // A separate suite and explicit demo key keep palette recents out of
    // production Sting settings/history. Access occurs only through native host
    // callbacks, never SDK initialization, layout, or drawing.
    static var catalogDemoRecentsSuite: String {
        "dev.oneshot-ui.swift.catalog.demo-recents"
    }
    static var catalogDemoRecentsKey: String { "showcase:palette-recents" }
    static func isCatalogDemoRecentID(_ id: String) -> Bool {
        func contains(_ commands: [UICommandPalette.Command]) -> Bool {
            commands.contains { $0.id == id || contains($0.children ?? []) }
        }
        if contains(UILibraryCommandPalettesState.pageCommands) { return true }
        if id.hasPrefix("p:") {
            return UILibraryCommandPalettesState.people.contains(String(id.dropFirst(2)))
        }
        if id.hasPrefix("i:"), let number = Int(id.dropFirst(2)) {
            return (1000..<(1000 + UILibraryCommandPalettesState.issues.count)).contains(number)
        }
        return false
    }
    func loadCatalogDemoRecents(_ key: String) -> [String] {
        guard key == Self.catalogDemoRecentsKey,
            let defaults = UserDefaults(suiteName: Self.catalogDemoRecentsSuite)
        else { return [] }
        return (defaults.stringArray(forKey: "catalog." + key) ?? []).filter(
            Self.isCatalogDemoRecentID)
    }
    func saveCatalogDemoRecents(_ ids: [String], key: String) {
        guard key == Self.catalogDemoRecentsKey,
            let defaults = UserDefaults(suiteName: Self.catalogDemoRecentsSuite)
        else { return }
        defaults.set(ids.filter(Self.isCatalogDemoRecentID), forKey: "catalog." + key)
    }
    func measureOverlayPorts(width: Double, height: Double) {
        let columns = UILibrary.columns(width: width)
        let usable = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2)
        let column = max(
            0, (usable - Double(columns - 1) * UILibrary.cardGap) / Double(columns) - 40)
        state.overlayPorts.measure(
            .init(
                fullWidth: column,
                viewport: Rect(0, 0, width, height),
                coarse: false))
    }
    func prepareOverlayInputs(width: Double, height: Double, at now: Double) {
        let placement = GalleryPlacementContext(
            bodies: UILibrary.overlayPortBodies(width: width, scroll: offset),
            viewport: Rect(0, 0, width, height),
            at: now,
            available: overlayOwnerAvailable,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            coarse: false)
        guard needsHostPreparation(.overlay, for: placement) else { return }
        state.overlayPorts.prepare(placement)
    }
    func synchronizeOverlayInputs(width: Double, height: Double, at now: Double) {
        // All earlier native reveal callbacks may change offset. Rebuild the
        // owner's target rectangles with that final offset and same frame clock.
        prepareOverlayInputs(width: width, height: height, at: now)
        overlayHost.synchronize(
            bodies: UILibrary.overlayPortBodies(width: width, scroll: offset),
            viewport: Rect(0, 0, width, height),
            at: now, available: overlayOwnerAvailable, resolveInk: playgroundInkResolver)
    }
    func suspendOverlayInputs(at now: Double) {
        guard overlayHost != nil else { return }
        let previous = galleryRenderTime
        galleryRenderTime = now
        defer { galleryRenderTime = previous }
        withGalleryLayout {
            let width = surface.bounds.width
            let height = surface.bounds.height
            let bodies = UILibrary.overlayPortBodies(width: width, scroll: offset)
            let viewport = Rect(0, 0, width, height)
            state.overlayPorts.prepare(
                .init(
                    bodies: bodies,
                    viewport: viewport,
                    at: now,
                    available: false,
                    reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                    coarse: false))
            overlayHost.synchronize(
                bodies: bodies, viewport: viewport, at: now, available: false,
                resolveInk: playgroundInkResolver)
        }
    }
    func runOverlayCommand(_ action: String) {
        if action.hasPrefix("catalog."), let index = Int(action.dropFirst("catalog.".count)) {
            navigateToCard(index, animated: false)
        } else if action.hasPrefix("theme."),
            let theme = ColorTheme(rawValue: String(action.dropFirst("theme.".count)))
        {
            setPlaygroundTheme(theme)
        } else if action == "reset" {
            handle(HitRegion(Rect(0, 0, 0, 0), .choose, "reset"))
        }
        // Advanced palette fixture actions already update its visible last label.
    }
}

// Page owners share the immutable layout sample and wake task.
// Native text clients and callback effects are integrated separately by the host.
