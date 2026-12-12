import StingAppKit
import AppKit
import StingRender

@MainActor
final class GlassAppearanceWindow: SurfaceWindowController {
    private enum Key: UInt16 {
        case h = 4
        case j = 38
        case k = 40
        case l = 37
        case tab = 48
        case left = 123
        case right = 124
        case up = 126
        case down = 125
        case home = 115
        case end = 119
    }
    private enum Metrics {
        static let inset = SurfaceChrome.contentInset
        static let buttonHeight = 36.0
        static let buttonWidth = 88.0
    }
    private var drag = GlassSliderDrag()
    private var focused: GlassControl = .opacity
    private let appearance: DesktopAppearance

    init(appearance: DesktopAppearance = .shared) throws {
        self.appearance = appearance
        try super.init(
            title: GlassControls.title, width: GlassControls.windowWidth,
            height: GlassControls.windowHeight)
        surface.pointerAction = { [weak self] point in self?.beginDrag(at: point) ?? false }
        surface.pointerDragged = { [weak self] point in self?.updateDrag(at: point) }
        surface.pointerEnded = { [weak self] point in
            self?.updateDrag(at: point)
            self?.finishDrag()
        }
        surface.keyAction = { [weak self] event in self?.handleKey(event) ?? false }
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshControls), name: BackdropBlur.permissionChanged,
            object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshControls),
            name: NSApplication.didBecomeActiveNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func refreshControls() {
        guard window?.isVisible == true else { return }
        invalidate()
    }

    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        GlassControls.draw(
            appearance.value, focused: focused, adjustableBlur: BackdropBlur.shared.adjustable,
            into: &list)
        let footerY = height - Metrics.inset - Metrics.buttonHeight
        list.text(
            "Tab / j k switch · h l adjust · ⇧ larger steps", Metrics.inset, footerY + 12,
            width - 2 * Metrics.inset - Metrics.buttonWidth - 12, size: 9, ink: .muted)
        button(
            &list,
            Rect(
                width - Metrics.inset - Metrics.buttonWidth, footerY, Metrics.buttonWidth,
                Metrics.buttonHeight), "Reset", .reset)
    }
    override func handle(_ hit: HitRegion) {
        if hit.action == .backdropRefreshRate, let raw = Int(hit.value),
            let rate = GlassRefreshRate(rawValue: raw)
        {
            finishDrag()
            appearance.update { $0.glassRefreshRate = rate }
            invalidate()
            return
        }
        if hit.action == .backdropAccess {
            BackdropBlur.shared.requestAccess()
            invalidate()
            return
        }
        if let control = GlassControl(action: hit.action), let value = Double(hit.value) {
            focused = control
            appearance.update { control.set(value, in: &$0) }
            invalidate()
            return
        }
        guard hit.action == .reset else { return }
        finishDrag()
        appearance.update {
            $0.glassOpacity = nil
            $0.glassBlurAmount = nil
            $0.glassBlur = nil
            $0.glassRefreshRate = nil
            $0.glassNativeBlur = nil
        }
        invalidate()
    }
    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeFirstResponder(surface)
    }
    override func windowWillClose(_ notification: Notification) {
        finishDrag()
        super.windowWillClose(notification)
    }
    private func beginDrag(at point: CGPoint) -> Bool {
        let width = surface.bounds.width
        guard
            let control = GlassControl.allCases.filter({
                $0 != .blur || BackdropBlur.shared.adjustable
            }).first(where: { GlassSlider($0, width: width).hitRect.contains(point.x, point.y) })
        else { return false }
        focused = control
        drag.begin(
            GlassSlider(control, width: width), x: point.x,
            value: control.value(in: appearance.value))
        updateDrag(at: point)
        window?.makeFirstResponder(surface)
        return true
    }
    private func updateDrag(at point: CGPoint) {
        guard let control = drag.control,
            let value = drag.value(at: point.x, width: surface.bounds.width)
        else { return }
        appearance.update(persist: false) { control.set(value, in: &$0) }
        // Mouse tracking must paint immediately, rather than wait for a normal-mode redraw.
        invalidate()
    }
    private func finishDrag() {
        guard drag.control != nil else { return }
        drag.end()
        appearance.save()
    }
    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            let key = Key(rawValue: event.keyCode)
        else { return false }
        if [.tab, .j, .k, .up, .down].contains(key) {
            finishDrag()
            let controls = GlassControl.allCases.filter {
                $0 != .blur || BackdropBlur.shared.adjustable
            }
            let index = controls.firstIndex(of: focused) ?? 0
            let backward =
                key == .k || key == .up || (key == .tab && event.modifierFlags.contains(.shift))
            focused = controls[(index + (backward ? controls.count - 1 : 1)) % controls.count]
            invalidate()
            return true
        }
        finishDrag()
        if focused == .blur && !BackdropBlur.shared.adjustable { focused = .opacity }
        let control = focused,
            step = focused == .refresh ? 1.0 : (event.modifierFlags.contains(.shift) ? 0.1 : 0.01)
        appearance.update { value in
            switch key {
            case .h, .left: control.set(control.value(in: value) - step, in: &value)
            case .l, .right: control.set(control.value(in: value) + step, in: &value)
            case .home: control.set(control.range.lowerBound, in: &value)
            case .end: control.set(control.range.upperBound, in: &value)
            case .tab, .j, .k, .up, .down: break
            }
        }
        invalidate()
        return true
    }
}
