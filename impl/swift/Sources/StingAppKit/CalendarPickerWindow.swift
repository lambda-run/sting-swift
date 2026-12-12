import AppKit
import StingRender

/// Anchored native calendar using the same drawing, focus and presentation
/// machinery as the other app surfaces. Draft ranges commit only on completion.
@MainActor package final class CalendarPickerWindow: SurfaceWindowController {
    package private(set) var state: UICalendarState
    private let locale: Locale
    private let firstWeekday: Int
    private let chosen: (UICivilDate?, UICivilDate?) -> Void
    package var dismissed: (() -> Void)?
    private var focus = UICalendarControl.day.id
    private var offset = 0.0
    private var finished = false
    private var hovered: String?
    private var snapMonth = false
    private var clickMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private weak var ownerView: NSView?
    private var anchor = NSRect.zero
    package override var isDialog: Bool { true }
    private var calendarTop: Double { state.mode == .range ? 134 : 54 }
    private var contentHeight: Double { calendarTop + 364 }
    package init(
        mode: UICalendarState.Mode, start: UICivilDate?, end: UICivilDate? = nil,
        today: UICivilDate = .today(), locale: Locale = .current,
        firstWeekday: Int = Calendar.current.firstWeekday,
        chosen: @escaping (UICivilDate?, UICivilDate?) -> Void
    ) throws {
        state = UICalendarState(mode: mode, start: start, end: end, today: today)
        self.locale = locale
        self.firstWeekday = min(7, max(1, firstWeekday))
        self.chosen = chosen
        try super.init(
            title: mode == .range ? "Choose date range" : "Choose date", width: 352,
            height: mode == .range ? 498 : 418)
        window?.isMovable = false
        window?.styleMask.remove(.resizable)
        window?.level = .popUpMenu
        window?.minSize = NSSize(width: 160, height: 160)
        surface.keyAction = { [weak self] event in self?.key(event) ?? false }
        surface.pixelScrollAction = { [weak self] delta in self?.scroll(delta) }
        surface.hoverAction = { [weak self] hit in
            guard let self else { return }
            self.hovered = hit?.value
            self.state.preview = hit.flatMap {
                $0.action == .calendarDay ? UICivilDate($0.value) : nil
            }
            self.invalidate()
        }
    }
    package required init?(coder: NSCoder) { fatalError() }
    package override func render(_ list: inout DisplayList, width: Double, height: Double) {
        offset = min(max(0, offset), max(0, contentHeight - height))
        let viewport = Rect(0, 44, width, max(0, height - 44)), first = list.hits.count
        list.commands.append(.clip(viewport))
        if state.mode == .range {
            let width = (width - 40) / 2
            for (index, preset) in UICalendarPreset.allCases.enumerated() {
                UIControls.button(
                    preset.title,
                    in: Rect(
                        16 + Double(index % 2) * (width + 8), 54 + Double(index / 2) * 36 - offset,
                        width, 32), variant: .ghost,
                    state: focus == preset.rawValue
                        ? .focused : (hovered == preset.rawValue ? .hovered : .normal),
                    action: .calendarControl, value: preset.rawValue, into: &list)
            }
        }
        let position = motion.value(
            Double(state.month.index), for: "calendar.month", style: UICalendar.motionStyle,
            snap: snapMonth)
        snapMonth = false
        UICalendar.draw(
            state, in: Rect(16, calendarTop - offset, width - 32, 348), focus: focus,
            monthPosition: position, hovered: hovered, locale: locale, firstWeekday: firstWeekday,
            dayAction: .calendarDay, controlAction: .calendarControl, into: &list)
        list.commands.append(.unclip)
        let new = list.hits.dropFirst(first).filter { viewport.contains($0.rect) }
        list.hits = Array(list.hits.prefix(first)) + new
    }
    package override func handle(_ hit: HitRegion) {
        guard !finished, window?.isVisible == true else { return }
        if hit.action == .calendarDay, let date = UICivilDate(hit.value),
            UICalendarMonth(date) == state.month
        {
            focus = UICalendarControl.day.id
            if state.select(date) { commit() } else { invalidate() }
            return
        }
        guard hit.action == .calendarControl, let control = UICalendarControl(id: hit.value) else {
            return
        }
        focus = hit.value
        switch control {
        case .previous: state.shiftMonth(-1)
        case .next: state.shiftMonth(1)
        case .today:
            if state.mode == .single {
                _ = state.select(state.today)
                commit()
                return
            }
            state.preset(1)
            commit()
            return
        case .clear:
            state.clear()
            commit()
            return
        case .preset(let preset):
            guard state.mode == .range else { return }
            preset.apply(to: &state)
            commit()
            return
        case .day: return
        }
        invalidate()
    }
    private func commit() {
        chosen(state.start, state.end)
        close()
    }
    private var stops: [String] {
        (state.mode == .range ? UICalendarPreset.allCases.map(\.rawValue) : [])
            + (state.month.index > 0 ? [UICalendarControl.previous.id] : [])
            + (state.month.index < UICalendarMonth.lastIndex ? [UICalendarControl.next.id] : []) + [
                UICalendarControl.day.id, UICalendarControl.today.id, UICalendarControl.clear.id,
            ]
    }
    private func key(_ event: NSEvent) -> Bool {
        guard !finished, window?.isVisible == true,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        if event.keyCode == 53 {
            close()
            return true
        }
        if event.keyCode == 48 {
            let choices = stops, current = choices.firstIndex(of: focus) ?? 0
            focus =
                choices[
                    (current + (event.modifierFlags.contains(.shift) ? choices.count - 1 : 1))
                        % choices.count]
            reveal()
            invalidate()
            return true
        }
        if event.keyCode == 36 || event.keyCode == 49 {
            if focus == UICalendarControl.day.id {
                if state.select(state.focused) { commit() } else { invalidate() }
            } else {
                handle(HitRegion(Rect(0, 0, 1, 1), .calendarControl, focus))
            }
            return true
        }
        guard focus == UICalendarControl.day.id else { return false }
        switch event.keyCode {
        case 123: state.move(days: -1)
        case 124: state.move(days: 1)
        case 125: state.move(days: 7)
        case 126: state.move(days: -7)
        case 116:
            state.shiftMonth(event.modifierFlags.contains(.shift) ? -12 : -1)
            snapMonth = event.modifierFlags.contains(.shift)
        case 121:
            state.shiftMonth(event.modifierFlags.contains(.shift) ? 12 : 1)
            snapMonth = event.modifierFlags.contains(.shift)
        case 115, 119:
            let weekday =
                (UICivilDate.calendar.component(.weekday, from: state.focused.date) - firstWeekday
                    + 7) % 7
            state.move(days: event.keyCode == 115 ? -weekday : 6 - weekday)
        default: return false
        }
        reveal()
        invalidate()
        return true
    }
    private func reveal() {
        var frame = DisplayList(width: surface.bounds.width, height: contentHeight)
        let width = surface.bounds.width
        if case .preset? = UICalendarControl(id: focus) {
            offset = 0
            return
        }
        UICalendar.draw(
            state, in: Rect(16, calendarTop, width - 32, 348), focus: focus, locale: locale,
            firstWeekday: firstWeekday,
            dayAction: .calendarDay, controlAction: .calendarControl, into: &frame)
        let target = frame.hits.first {
            focus == UICalendarControl.day.id ? $0.value == state.focused.id : $0.value == focus
        }?.rect
        if let target {
            if target.y - offset < 48 { offset = max(0, target.y - 48) }
            if target.y + target.height - offset > surface.bounds.height - 4 {
                offset = target.y + target.height - surface.bounds.height + 4
            }
        }
    }
    package override func scroll(_ delta: Double) {
        offset = min(max(0, offset + delta), max(0, contentHeight - surface.bounds.height))
        invalidate()
    }
    package func show(above rect: NSRect, in view: NSView) {
        guard !finished, let parent = view.window, let window else { return }
        ownerView = view
        anchor = rect
        fitToOwner()
        parent.addChildWindow(window, ordered: .above)
        super.showWindow(nil)
        window.makeFirstResponder(surface)
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown])
        { [weak self] event in
            if let self, event.window !== self.window { self.close() }
            return event
        }
        for (name, object) in [
            (NSWindow.willCloseNotification, parent as AnyObject?),
            (NSApplication.didResignActiveNotification, nil),
        ] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: object, queue: .main)
                { [weak self] _ in Task { @MainActor in self?.close() } })
        }
        observers.append(
            NotificationCenter.default.addObserver(
                forName: DesktopAppearance.changed, object: nil, queue: .main
            ) { [weak self] _ in Task { @MainActor in self?.fitToOwner() } })
    }
    private func fitToOwner() {
        guard let view = ownerView, let parent = view.window, let window else { return }
        let anchor = parent.convertToScreen(view.convert(anchor, to: nil)),
            screen = parent.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
        let scale = DesktopAppearance.shared.value.textScale
        (window.contentView as? GlassHost)?.setLogicalContentSize(
            NSSize(
                width: min(352, (screen.width - 16) / scale),
                height: min(contentHeight, (screen.height - 16) / scale)))
        let size = window.frame.size,
            x = max(screen.minX + 8, min(anchor.minX, screen.maxX - size.width - 8))
        let candidate = anchor.minY - size.height - 8
        let y =
            candidate >= screen.minY + 8
            ? candidate : min(screen.maxY - size.height - 8, anchor.maxY + 8)
        window.setFrameOrigin(NSPoint(x: x, y: max(screen.minY + 8, y)))
        reveal()
        invalidate()
    }
    private func finish() {
        guard !finished else { return }
        finished = true
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        if let window { window.parent?.removeChildWindow(window) }
        dismissed?()
    }
    package override func close() {
        super.close()
        finish()
    }
    package override func windowWillClose(_ notification: Notification) {
        finish()
        super.windowWillClose(notification)
    }
}
