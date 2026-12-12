import StingAppKit
import AppKit

@MainActor private final class CheckWindow: PointerScrollWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor private final class ScrollEvent: NSEvent {
    let owner: NSWindow
    let point: NSPoint
    let momentum: NSEvent.Phase
    var wheelY: CGFloat = -12
    var gesturePhase: NSEvent.Phase = []
    init(owner: NSWindow, point: NSPoint, momentum: NSEvent.Phase = []) {
        self.owner = owner
        self.point = point
        self.momentum = momentum
        super.init()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { owner }
    override var windowNumber: Int { owner.windowNumber }
    override var locationInWindow: NSPoint { point }
    override var momentumPhase: NSEvent.Phase { momentum }
    override var scrollingDeltaY: CGFloat { wheelY }
    override var scrollingDeltaX: CGFloat { 0 }
    override var phase: NSEvent.Phase { gesturePhase }
}

@MainActor private final class ScrollProbe: NSView {
    var received = 0
    override var acceptsFirstResponder: Bool { true }
    override func scrollWheel(with event: NSEvent) { received += 1 }
}

@MainActor private final class NativeScrollProbe: NSScrollView {
    var received = 0, ended = 0
    override func scrollWheel(with event: NSEvent) {
        received += 1
        if event.phase.contains(.ended) || event.momentumPhase.contains(.ended) { ended += 1 }
    }
}

/// Run from the repository root:
/// swiftc -module-cache-path .build/ModuleCache impl/swift/Sources/StingAppKit/PointerScrollWindow.swift scripts/checks/check-pointer-scroll.swift -o /tmp/sting-pointer-scroll-check
/// /tmp/sting-pointer-scroll-check --allow-desktop
/// Desktop-only: creates native windows and delivers synthetic events. Requires
/// an explicit user request; the flag alone does not authorize desktop testing.
@main enum PointerScrollCheck {
    @MainActor static func main() {
        guard CommandLine.arguments.contains("--allow-desktop") else {
            FileHandle.standardError.write(
                Data(
                    "Desktop checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.\n"
                        .utf8))
            exit(2)
        }
        let app = NSApplication.shared
        let active = CheckWindow(
            contentRect: NSRect(x: 100, y: 100, width: 300, height: 300), styleMask: [.borderless],
            backing: .buffered, defer: false)
        let inactive = CheckWindow(
            contentRect: NSRect(x: 500, y: 100, width: 300, height: 300), styleMask: [.borderless],
            backing: .buffered, defer: false)
        let activeProbe = ScrollProbe(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        active.contentView = activeProbe
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        inactive.contentView = content
        // Exercise the same coordinate scaling used by the glass window host.
        content.bounds = NSRect(x: 0, y: 0, width: 200, height: 200)
        let left = ScrollProbe(frame: NSRect(x: 0, y: 0, width: 100, height: 200))
        let right = NativeScrollProbe(frame: NSRect(x: 100, y: 0, width: 100, height: 200))
        right.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 500))
        content.addSubview(left)
        content.addSubview(right)
        active.makeFirstResponder(activeProbe)
        defer {
            inactive.orderOut(nil)
            active.orderOut(nil)
        }
        precondition(!inactive.isKeyWindow)
        let keyWindow = app.keyWindow
        let responder = active.firstResponder
        inactive.sendEvent(
            ScrollEvent(owner: inactive, point: left.convert(NSPoint(x: 50, y: 100), to: nil)))
        precondition(
            left.received == 1 && right.received == 0 && activeProbe.received == 0,
            "Inactive window must receive scrolling at the hovered view")
        inactive.sendEvent(
            ScrollEvent(owner: inactive, point: right.convert(NSPoint(x: 50, y: 100), to: nil)))
        precondition(
            left.received == 1 && right.received == 1,
            "Moving the pointer must select the native scroll view")
        inactive.sendEvent(
            ScrollEvent(
                owner: inactive, point: left.convert(NSPoint(x: 50, y: 100), to: nil),
                momentum: .began))
        inactive.sendEvent(
            ScrollEvent(
                owner: inactive, point: left.convert(NSPoint(x: 50, y: 100), to: nil),
                momentum: .ended))
        precondition(
            left.received == 1 && right.received == 3,
            "Momentum must remain with its original scroll view")
        inactive.sendEvent(
            ScrollEvent(owner: inactive, point: left.convert(NSPoint(x: 50, y: 100), to: nil)))
        precondition(
            left.received == 2 && right.received == 3, "A new gesture must follow the pointer")
        precondition(
            app.keyWindow === keyWindow && active.firstResponder === responder,
            "Scrolling must preserve key window and keyboard focus")
        active.sendEvent(ScrollEvent(owner: active, point: NSPoint(x: 150, y: 150)))
        precondition(
            activeProbe.received == 1, "The other window must still receive its own scrolling")
        // A surface boundary takes scrolling from single-line controls and exhausted editors.
        let boundary = ScrollProbe(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        let bounded = CheckWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: .borderless,
            backing: .buffered, defer: false)
        bounded.contentView = boundary
        bounded.scrollBoundary = boundary
        defer { bounded.orderOut(nil) }
        let input = NSTextField(frame: NSRect(x: 10, y: 10, width: 100, height: 24))
        boundary.addSubview(input)
        bounded.sendEvent(
            ScrollEvent(owner: bounded, point: input.convert(NSPoint(x: 40, y: 10), to: nil)))
        precondition(
            boundary.received == 1, "Single-line input must pass wheel input to the outer surface")
        let child = NativeScrollProbe(frame: NSRect(x: 10, y: 60, width: 150, height: 120)),
            document = NSView(frame: NSRect(x: 0, y: 0, width: 150, height: 500))
        child.documentView = document
        boundary.addSubview(child)
        child.contentView.scroll(to: NSPoint(x: 0, y: 200))
        let point = child.convert(NSPoint(x: 60, y: 60), to: nil)
        bounded.sendEvent(ScrollEvent(owner: bounded, point: point))
        precondition(
            child.received == 1 && boundary.received == 1,
            "An overflowing native child must retain its own scrolling")
        child.contentView.scroll(to: .zero)
        bounded.sendEvent(ScrollEvent(owner: bounded, point: point))
        precondition(
            boundary.received == 2, "The native child's lower boundary must release the page")
        let reverse = ScrollEvent(owner: bounded, point: point)
        reverse.wheelY = 12
        bounded.sendEvent(reverse)
        precondition(
            child.received == 2, "Reversing direction at the edge must scroll the child again")
        child.documentView?.frame.size.height = 80
        child.contentView.scroll(to: .zero)
        bounded.sendEvent(ScrollEvent(owner: bounded, point: point, momentum: .began))
        precondition(boundary.received == 3, "A child without overflow must also release momentum")
        // Native receivers must see gesture termination even after chaining to the page.
        document.frame.size.height = 500
        child.contentView.scroll(to: NSPoint(x: 0, y: 200))
        let began = ScrollEvent(owner: bounded, point: point)
        began.gesturePhase = .began
        bounded.sendEvent(began)
        child.contentView.scroll(to: .zero)
        let chained = ScrollEvent(owner: bounded, point: point)
        chained.gesturePhase = .changed
        bounded.sendEvent(chained)
        let ended = ScrollEvent(
            owner: bounded, point: input.convert(NSPoint(x: 20, y: 10), to: nil))
        ended.gesturePhase = .ended
        ended.wheelY = 0
        bounded.sendEvent(ended)
        precondition(
            child.ended == 1,
            "A native editor that handed scrolling to its parent must still receive zero-delta gesture end"
        )
        let momentumEnd = ScrollEvent(owner: bounded, point: point, momentum: .ended)
        momentumEnd.wheelY = 0
        bounded.sendEvent(momentumEnd)
        precondition(child.ended == 2, "Momentum end must finish the native receiver as well")
        print(
            "Pointer scroll checks passed: inactive window, scaled hit testing, native scroll view, independent windows, momentum, and unchanged keyboard focus."
        )
    }
}
