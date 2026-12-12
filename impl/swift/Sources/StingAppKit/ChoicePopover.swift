import AppKit
import QuartzCore
import OneShotUI
import StingRender
import StingProtocol

package typealias PopoverChoice = UIChoice

package struct ChoiceSearchState {
    package var query: String
    package var selection: NSRange?
    package var highlighted: UIChoice?
}

@MainActor private final class PopoverPanel: NSPanel {
    package var keyHandler: ((NSEvent) -> Bool)?
    package var dismiss: (() -> Void)?
    package override var canBecomeKey: Bool { true }
    package override func keyDown(with event: NSEvent) {
        if keyHandler?(event) != true { super.keyDown(with: event) }
    }
    package override func cancelOperation(_ sender: Any?) { dismiss?() }
    package override func performClose(_ sender: Any?) { dismiss?() }
}

@MainActor private final class ChoiceSearchField: NSTextField {
    package var focusChanged: (() -> Void)?
    package override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { focusChanged?() }
        return accepted
    }
    package override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { focusChanged?() }
        return accepted
    }
}

/// The native adapter for the reference's select/combobox. The same cached
/// search, row renderer and original-index dispatch are exercised by the gallery.
@MainActor package final class ChoicePopover: NSObject, NSTextFieldDelegate {
    private let panel: PopoverPanel
    private let surface: SurfaceCanvas
    private let searchField = ChoiceSearchField()
    private var menu: UIChoiceMenu
    private var title: String
    private let searchable: Bool
    private let indicator: UIChoiceMenu.Indicator
    private let multiple: Bool
    private let dismissOnSelection: Bool
    private var headerHeight: Double
    private let preferredWidth: Double
    private let initialRow: Int?
    private let tabSelects: Bool
    private let initialSearchSelection: NSRange?
    private let preferredVisibleRows: Int
    private var maximumVisibleRows = 6
    private var choose: (Int) -> Void
    private let dismissed: () -> Void
    private var clickMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var ownerCloseObserver: NSObjectProtocol?
    private var closed = false
    private var controls: ModelControls?
    private var controlSliders: ModelControlSliders?
    private var focusControl: HitAction?
    private var searchHasFocus = false
    private var appearanceObserver: NSObjectProtocol?
    private var animationTimer: Timer?
    private var motion = ControlMotion()
    private var snapHighlight = false
    private var celebrationBegan: Double?
    private var presentation: ControlSpring?
    private var presentationOrigin: NSPoint?
    private var placement: (anchor: NSRect, screen: NSRect, preferBelow: Bool)?
    private let controlsChanged: ((InferenceOptions) -> Void)?
    private var baseHeader: Double { controls?.height ?? (title.isEmpty ? 8 : 38) }
    private var footerHeight: Double { searchable ? 24 : 0 }
    private var listLayout: ChoiceListLayout {
        menu.layout(headerHeight: headerHeight, maximumVisibleRows: maximumVisibleRows)
    }
    package var firstVisibleRow: Int { menu.firstVisibleRow }
    package var searchState: ChoiceSearchState {
        ChoiceSearchState(
            query: searchField.stringValue,
            selection: (searchField.currentEditor() as? NSTextView)?.selectedRange(),
            highlighted: menu.highlighted.map { menu.choices[$0] })
    }
    package var contentView: NSView { surface }
    package var displayList: DisplayList {
        compose(width: surface.bounds.width, height: surface.bounds.height)
    }
    package func displayList(theme: ColorTheme) -> DisplayList {
        compose(width: surface.bounds.width, height: surface.bounds.height, theme: theme)
    }
    package func updateChoices(_ choices: [PopoverChoice], choose: @escaping (Int) -> Void) {
        guard !closed else { return }
        menu.replaceChoices(choices, maximumVisibleRows: maximumVisibleRows)
        self.choose = choose
        snapHighlight = true
        if let placement {
            let origin = position(anchoredTo: placement.anchor, screen: placement.screen,
                preferBelow: placement.preferBelow, revealHighlight: false)
            if presentation != nil { presentationOrigin = origin }
        }
        // Retain the existing panel, field editor and presentation animation.
        surface.needsDisplay = true
    }

    /// Update model-specific controls in the same panel, retaining search and focus.
    package func updateModelSettings(title: String, controls: ModelControls) {
        guard !closed else { return }
        if self.title == title, let previous = self.controls,
            previous.efforts == controls.efforts, previous.speeds == controls.speeds,
            previous.options == controls.options
        { return }
        self.title = title
        controlSliders?.cancel(at: CACurrentMediaTime())
        self.controls = controls
        controlSliders = ModelControlSliders(controls)
        headerHeight = baseHeader + (searchable ? 48 : 0)
        if let field = focusControl, !controls.actions.contains(field) { focusControl = nil }
    }

    package init(
        title: String, choices: [PopoverChoice], width: Double = 390, initialRow: Int? = nil,
        controls: ModelControls? = nil,
        controlsChanged: ((InferenceOptions) -> Void)? = nil, tabSelects: Bool = false,
        searchable: Bool? = nil,
        indicator: UIChoiceMenu.Indicator = .check, multiple: Bool = false,
        dismissOnSelection: Bool = true,
        searchState: ChoiceSearchState? = nil, visibleRows: Int = 6,
        choose: @escaping (Int) -> Void, dismissed: @escaping () -> Void
    ) throws {
        self.title = title
        self.controls = controls
        self.controlsChanged = controlsChanged
        self.controlSliders = controls.map(ModelControlSliders.init)
        var menu = UIChoiceMenu(choices, initialRow: initialRow)
        if let state = searchState, !state.query.isEmpty {
            menu.filter(state.query)
            if let highlight = state.highlighted,
                let index = choices.firstIndex(where: {
                    $0.title == highlight.title && $0.detail == highlight.detail
                })
            {
                menu.highlight(index)
            }
            if let initialRow { menu.seek(initialRow) }
        }
        self.menu = menu
        self.choose = choose
        self.dismissed = dismissed
        self.searchable = searchable ?? (choices.count > 6)
        self.indicator = multiple ? .checkbox : indicator
        self.multiple = multiple
        self.dismissOnSelection = dismissOnSelection
        self.preferredWidth = width
        self.initialRow = initialRow
        self.tabSelects = tabSelects
        self.initialSearchSelection = searchState?.selection
        self.preferredVisibleRows = max(1, visibleRows)
        let base = controls?.height ?? (title.isEmpty ? 8.0 : 38.0)
        headerHeight = base + (self.searchable ? 48 : 0)
        let layout = ChoiceListLayout(
            count: max(1, choices.count), hasDetails: choices.contains { !$0.detail.isEmpty },
            headerHeight: headerHeight)
        let height = layout.height + (self.searchable ? 24 : 0)
        surface = try SurfaceCanvas(width: width, height: height)
        panel = PopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.contentView = GlassHost(surface, layered: true, scalesWindow: true)
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 14
        surface.layer?.masksToBounds = true
        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 13)
        searchField.placeholderString = "Search options…"
        searchField.setAccessibilityLabel("Search options")
        searchField.stringValue = searchState?.query ?? ""
        searchField.delegate = self
        searchField.isHidden = !self.searchable
        surface.addSubview(searchField)
        searchField.focusChanged = { [weak self] in self?.surface.needsDisplay = true }
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: DesktopAppearance.changed, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.surface.needsDisplay = true }
        }
        surface.compose = { [weak self] width, height in
            self?.compose(width: width, height: height) ?? DisplayList(width: width, height: height)
        }
        surface.action = { [weak self] hit in
            guard let self else { return }
            if hit.action == .reset, hit.value == "search" {
                self.clearSearch()
            } else if hit.action == .reset {
                self.controlSliders?.cancel(at: CACurrentMediaTime())
                self.celebrationBegan = nil
                self.controls?.options = InferenceOptions()
                self.controlsChanged?(InferenceOptions())
                self.surface.needsDisplay = true
            } else if let index = self.controls?.index(from: hit.value, for: hit.action) {
                self.setControl(hit.action, index: index)
            } else if hit.action == .choose, let index = Int(hit.value) {
                self.select(index)
            }
        }
        surface.hoverAction = { [weak self] hit in
            guard let self, hit?.action == .choose, let value = hit?.value, let index = Int(value)
            else { return }
            self.menu.highlight(index)
            self.surface.needsDisplay = true
        }
        surface.pointerAction = { [weak self] point in
            guard let self, let controls = self.controls else { return false }
            let width = self.surface.bounds.width
            guard
                let field = controls.actions.first(where: {
                    controls.sliderLayout(width: width, for: $0)?.hitRect.contains(point.x, point.y)
                        == true
                }),
                let value = self.controlSliders?.beginDrag(
                    field, x: point.x, width: width, controls: controls, at: CACurrentMediaTime(),
                    option: NSEvent.modifierFlags.contains(.option),
                    reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            else { return false }
            self.focusControl = field
            self.searchHasFocus = false
            self.panel.makeFirstResponder(self.panel)
            self.setControl(field, index: value)
            self.surface.needsDisplay = true
            return true
        }
        surface.pointerDragged = { [weak self] point in
            guard let self, let field = self.controlSliders?.draggingControl,
                let value = self.controlSliders?.drag(
                    to: point.x, at: CACurrentMediaTime(),
                    option: NSEvent.modifierFlags.contains(.option),
                    reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            else { return }
            self.setControl(field, index: value)
            self.surface.needsDisplay = true
        }
        surface.pointerEnded = { [weak self] _ in
            self?.controlSliders?.endDrag(
                at: CACurrentMediaTime(),
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            self?.surface.needsDisplay = true
        }
        surface.pixelScrollAction = { [weak self] pixels in
            guard let self else { return }
            self.menu.scroll(pixels: pixels, maximumVisibleRows: self.maximumVisibleRows)
            self.snapHighlight = true
            self.surface.needsDisplay = true
        }
        panel.dismiss = { [weak self] in self?.close() }
        panel.keyHandler = { [weak self] event in self?.key(event) ?? false }
    }

    private func compose(width: Double, height: Double, theme: ColorTheme? = nil) -> DisplayList {
        var list = DisplayList(width: width, height: height)
        let appearance = surface.localAppearance ?? DesktopAppearance.shared.value
        let palette = theme ?? appearance.theme,
            reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            now = CACurrentMediaTime()
        // Preserve semantic inks so the shared renderer applies glass and accessibility settings.
        let radius = appearance.rounded ? 14.0 : 0.0
        list.commands.append(.rounded(Rect(0, 0, width, height), radius, .panel))
        list.commands.append(
            .roundedStroke(Rect(0.5, 0.5, width - 1, height - 1), radius, 0.5, .line))
        if !title.isEmpty { list.text(title, 16, 12, width - 32, size: 12, ink: .muted) }
        motion.beginFrame(at: now, reducedMotion: reduced)
        if let controls {
            controlSliders?.advance(
                controls, at: now, focused: focusControl, reducedMotion: reduced)
            controlSliders?.draw(
                controls, width: width,
                celebration: reduced ? 1 : celebrationBegan.map { (now - $0) / 0.45 } ?? 1,
                focused: focusControl, at: now, reducedMotion: reduced, into: &list)
            list.commands.append(.icon(Rect(width - 34, 11, 16, 16), .refresh, .muted))
            list.hits.append(.init(Rect(width - 45, 2, 40, 34), .reset))
        }
        if searchable {
            let editor = UIControls.search(
                in: Rect(10, baseHeader + 4, width - 20, 36),
                hasQuery: !searchField.stringValue.isEmpty,
                focused: searchHasFocus, into: &list)
            searchField.frame = NSRect(
                x: editor.x, y: editor.y, width: editor.width, height: editor.height)
            let ink = palette.resolve(.text)
            searchField.textColor = NSColor(
                calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: 1)
        }
        let position = menu.highlightedRow.map {
            motion.value(
                Double($0) * listLayout.rowStride, for: "menu.highlight", style: .gentle,
                snap: snapHighlight)
        }
        snapHighlight = false
        var selections: [Int: Double] = [:]
        if multiple {
            for index in menu.choices.indices {
                selections[index] = motion.value(
                    menu.choices[index].selected ? 1 : 0, for: "menu.check:\(index)", style: .press)
            }
        }
        menu.draw(
            in: Rect(0, 0, width, height - footerHeight - 8), headerHeight: headerHeight,
            maximumVisibleRows: maximumVisibleRows,
            indicator: indicator, highlightPosition: position, selections: selections, into: &list)
        if searchable {
            let count = "\(menu.matches.count) \(menu.matches.count == 1 ? "option":"options")"
            let hint =
                multiple
                ? "\(menu.choices.filter(\.selected).count) selected · \(count) · ↵ Toggle · Esc Done"
                : count + (menu.highlighted == nil ? "" : " · ↑↓ Select · ↵ Apply")
                    + (dismissOnSelection ? "" : " · Esc Done")
            list.text(hint, 16, height - 24, width - 32, size: 10, ink: .muted)
        }
        motion.endFrame()
        if motion.isAnimating || controlSliders?.isAnimating == true
            || (!reduced && celebrationBegan.map { now - $0 < 0.45 } == true)
        {
            startAnimation()
        }
        // Explicit palette snapshots are used by previews only. Live menus keep
        // their roles until MetalBackend resolves the current appearance.
        if let theme {
            for i in list.commands.indices {
                list.commands[i] = list.commands[i].resolvingColors(with: theme)
            }
        }
        return list
    }

    package func controlTextDidChange(_ notification: Notification) {
        menu.filter(searchField.stringValue)
        snapHighlight = true
        surface.draw()
    }
    package func controlTextDidBeginEditing(_ notification: Notification) {
        searchHasFocus = true
        focusControl = nil
        surface.needsDisplay = true
    }
    package func controlTextDidEndEditing(_ notification: Notification) {
        searchHasFocus = false
        surface.needsDisplay = true
    }
    package func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector)
        -> Bool
    {
        if selector == #selector(NSResponder.moveDown(_:)) {
            move(1)
            return true
        }
        if selector == #selector(NSResponder.moveUp(_:)) {
            move(-1)
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            commit()
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        if selector == #selector(NSResponder.insertTab(_:))
            || selector == #selector(NSResponder.insertBacktab(_:))
        {
            if tabSelects {
                commit()
            } else {
                cycleFocus(backward: selector == #selector(NSResponder.insertBacktab(_:)))
            }
            return true
        }
        return false
    }
    private func clearSearch() {
        searchField.stringValue = ""
        menu.filter("")
        snapHighlight = true
        searchHasFocus = true
        panel.makeFirstResponder(searchField)
        surface.draw()
    }
    private func move(_ delta: Int) {
        let previous = menu.firstVisibleRow
        menu.move(delta, maximumVisibleRows: maximumVisibleRows)
        if previous != menu.firstVisibleRow { snapHighlight = true }
        surface.needsDisplay = true
    }
    private func commit() { if let index = menu.highlighted { select(index) } }
    private func cycleFocus(backward: Bool) {
        // nil denotes list navigation; the other stops are native search/sliders.
        let stops: [HitAction?] =
            (searchable ? [.choose] : []) + [nil]
            + (controls?.efforts.isEmpty == false ? [.effort] : [])
            + (controls?.speeds.isEmpty == false ? [.speed] : [])
        let current = stops.firstIndex { $0 == (searchHasFocus ? .choose : focusControl) } ?? 0
        let next = stops[(current + (backward ? stops.count - 1 : 1)) % stops.count]
        searchHasFocus = next == .choose
        focusControl = searchHasFocus ? nil : next
        panel.makeFirstResponder(searchHasFocus ? searchField : panel)
        surface.needsDisplay = true
    }
    private func key(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        if event.keyCode == 48 {
            if tabSelects {
                commit()
            } else {
                cycleFocus(backward: event.modifierFlags.contains(.shift))
            }
            return true
        }
        let key = event.charactersIgnoringModifiers?.lowercased(),
            left = event.keyCode == 123 || event.charactersIgnoringModifiers == "h",
            right = event.keyCode == 124 || event.charactersIgnoringModifiers == "l"
        if let field = focusControl, let controls {
            let sliderKey: UIMagnetSlider.Key?
            switch event.keyCode {
            case 123: sliderKey = .left
            case 124: sliderKey = .right
            case 125: sliderKey = .down
            case 126: sliderKey = .up
            case 115: sliderKey = .home
            case 119: sliderKey = .end
            case 116: sliderKey = .pageUp
            case 121: sliderKey = .pageDown
            default: sliderKey = left ? .left : (right ? .right : nil)
            }
            if let sliderKey,
                let index = controlSliders?.key(
                    sliderKey, for: field, controls: controls, at: CACurrentMediaTime(),
                    reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            {
                setControl(field, index: index)
                surface.needsDisplay = true
                return true
            }
        }
        if event.keyCode == 53 {
            close()
        } else if event.keyCode == 125 || key == "j" {
            move(1)
        } else if event.keyCode == 126 || key == "k" {
            move(-1)
        } else if event.keyCode == 115 || event.keyCode == 119 {
            menu.jump(toLast: event.keyCode == 119, maximumVisibleRows: maximumVisibleRows)
            snapHighlight = true
            surface.needsDisplay = true
        } else if event.keyCode == 36 || right || (multiple && event.keyCode == 49) {
            commit()
        } else if left {
            close()
        } else {
            return false
        }
        return true
    }
    package func show(above rect: NSRect, in view: NSView) {
        show(anchoredTo: rect, in: view, preferBelow: false)
    }
    package func show(below rect: NSRect, in view: NSView) {
        show(anchoredTo: rect, in: view, preferBelow: true)
    }
    private func show(anchoredTo rect: NSRect, in view: NSView, preferBelow: Bool) {
        guard !closed, let parent = view.window else { return }
        if let appearance = (view as? SurfaceCanvas)?.localAppearance {
            surface.setAppearance(appearance)
            (panel.contentView as? GlassHost)?.setAppearance(appearance)
        }
        if let ownerCloseObserver { NotificationCenter.default.removeObserver(ownerCloseObserver) }
        ownerCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: parent, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        let anchor = parent.convertToScreen(view.convert(rect, to: nil)),
            screen = parent.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? anchor
        placement = (anchor, screen, preferBelow)
        let origin = position(anchoredTo: anchor, screen: screen, preferBelow: preferBelow,
            revealHighlight: true)
        let x = origin.x, y = origin.y
        parent.addChildWindow(panel, ordered: .above)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduced ? 1 : 0
        if !reduced { panel.setFrameOrigin(NSPoint(x: x, y: y - 6)) }
        panel.makeKeyAndOrderFront(nil)
        searchHasFocus = searchable
        panel.makeFirstResponder(searchable ? searchField : panel)
        surface.draw()
        if searchable, !searchField.stringValue.isEmpty,
            let editor = searchField.currentEditor() as? NSTextView
        {
            let length = (searchField.stringValue as NSString).length,
                range = initialSearchSelection ?? NSRange(location: length, length: 0)
            let location = min(length, range.location)
            editor.setSelectedRange(
                NSRange(location: location, length: min(length - location, range.length)))
        }
        if !reduced {
            let now = CACurrentMediaTime()
            presentation = ControlSpring(0, time: now, style: .gentle)
            presentation?.retarget(1, at: now)
            presentationOrigin = NSPoint(x: x, y: y)
            startAnimation()
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown])
        { [weak self] event in
            if let self, event.window !== self.panel { self.close() }
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.close() } }
    }
    private func position(
        anchoredTo anchor: NSRect, screen: NSRect, preferBelow: Bool, revealHighlight: Bool
    ) -> NSPoint {
        let scale = (surface.localAppearance ?? DesktopAppearance.shared.value).textScale
        let available = max(
            1,
            Int((screen.height / scale - headerHeight - footerHeight - 24) / listLayout.rowStride))
        maximumVisibleRows = min(preferredVisibleRows, available)
        menu.clamp(maximumVisibleRows: maximumVisibleRows)
        if revealHighlight { menu.reveal(maximumVisibleRows: maximumVisibleRows) }
        let width = min(preferredWidth, max(160, (screen.width - 16) / scale)),
            rows = max(1, min(maximumVisibleRows, menu.choices.count))
        let height = headerHeight + Double(rows) * listLayout.rowStride + 8 + footerHeight
        (panel.contentView as? GlassHost)?.setLogicalContentSize(
            NSSize(width: width, height: height))
        let size = panel.frame.size
        let x = max(screen.minX + 8, min(anchor.minX, screen.maxX - size.width - 8))
        let above = anchor.maxY + 8, below = anchor.minY - size.height - 8
        let fitsAbove = above + size.height <= screen.maxY
        let fitsBelow = below >= screen.minY
        let candidate = (preferBelow && fitsBelow) || !fitsAbove ? below : above
        let y = max(screen.minY + 8, min(candidate, screen.maxY - size.height - 8))
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        return NSPoint(x: x, y: y)
    }
    private func setControl(_ field: HitAction, index: Int) {
        guard var controls else { return }
        if field == .effort, index >= 0, index <= controls.efforts.count {
            controls.options.effort = index == 0 ? nil : controls.efforts[index - 1]
        } else if field == .speed, index >= 0, index <= controls.speeds.count {
            controls.options.speed = index == 0 ? nil : controls.speeds[index - 1]
        } else {
            return
        }
        guard self.controls?.options != controls.options else { return }
        if field == .speed, controls.options.speed == .fast {
            celebrationBegan = CACurrentMediaTime()
        }
        self.controls = controls
        controlsChanged?(controls.options)
        surface.draw()
    }
    private func startAnimation() {
        guard !closed, animationTimer == nil,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                guard self.panel.isVisible, !self.closed else {
                    self.animationTimer?.invalidate()
                    self.animationTimer = nil
                    return
                }
                if var spring = self.presentation, let origin = self.presentationOrigin {
                    spring.retarget(
                        1, at: CACurrentMediaTime(),
                        reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                    self.panel.alphaValue = min(1, max(0, spring.value))
                    self.panel.setFrameOrigin(
                        NSPoint(x: origin.x, y: origin.y - 6 * (1 - spring.value)))
                    self.presentation = spring.isAnimating ? spring : nil
                    if !spring.isAnimating { self.presentationOrigin = nil }
                }
                self.surface.draw()
                let celebrating =
                    !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    && self.celebrationBegan.map { CACurrentMediaTime() - $0 < 0.45 } == true
                if !self.motion.isAnimating && self.controlSliders?.isAnimating != true
                    && !celebrating && self.presentation == nil
                {
                    self.animationTimer?.invalidate()
                    self.animationTimer = nil
                }
            }
        }
        animationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private func select(_ index: Int) {
        guard !closed, menu.canChoose(index) else { return }
        if multiple {
            menu.toggleSelection(index)
            choose(index)
            surface.draw()
        } else if dismissOnSelection {
            close()
            choose(index)
        } else {
            choose(index)
            if !closed { surface.needsDisplay = true }
        }
    }
    package func close() {
        guard !closed else { return }
        closed = true
        animationTimer?.invalidate()
        animationTimer = nil
        motion.reset()
        controlSliders?.cancel(at: CACurrentMediaTime())
        presentation = nil
        presentationOrigin = nil
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
        appearanceObserver = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        if let ownerCloseObserver { NotificationCenter.default.removeObserver(ownerCloseObserver) }
        ownerCloseObserver = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        dismissed()
    }
}
