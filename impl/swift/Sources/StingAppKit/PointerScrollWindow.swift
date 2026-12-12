import AppKit
import OneShotUIAppKit

/// Scroll input belongs to the view under the pointer, independently of key focus.
@MainActor
open class PointerScrollWindow: DirectCornerResizeWindow {
    private weak var scrollTarget: NSView?
    private weak var lastScrollReceiver: NSView?
    private let nativeGestureReceivers = NSHashTable<NSView>.weakObjects()
    private func deliver(_ event: NSEvent, to receiver: NSView) {
        lastScrollReceiver = receiver
        if receiver is NSScrollView, (!event.phase.isEmpty || !event.momentumPhase.isEmpty) {
            nativeGestureReceivers.add(receiver)
        }
        onScrollRoute?(event, receiver)
        receiver.scrollWheel(with: event)
    }
    private func clearGesture() {
        scrollTarget = nil
        lastScrollReceiver = nil
        nativeGestureReceivers.removeAllObjects()
    }
    /// Optional outer scroll owner for surfaces containing native editors.
    package weak var scrollBoundary: NSView?
    /// An embedding host may retain a genuine platform content receiver (for
    /// example WebKit). Nil preserves the ordinary editor/canvas route.
    package var nativeScrollRoute: ((NSView, NSEvent) -> NSView?)?
    private func route(_ hit: NSView, for event: NSEvent) -> NSView {
        if let receiver = nativeScrollRoute?(hit, event), receiver.window === self {
            return receiver
        }
        guard let boundary = scrollBoundary, hit === boundary || hit.isDescendant(of: boundary)
        else { return hit }
        let horizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        var view: NSView? = hit
        while let current = view, current !== boundary {
            if let scroll = current as? NSScrollView, let document = scroll.documentView {
                let bounds = scroll.contentView.bounds, frame = document.frame
                let lower = horizontal ? frame.minX : frame.minY,
                    upper = max(
                        lower,
                        (horizontal ? frame.maxX : frame.maxY)
                            - (horizontal ? bounds.width : bounds.height))
                let position = horizontal ? bounds.minX : bounds.minY
                let delta =
                    horizontal
                    ? -event.scrollingDeltaX
                    : -event.scrollingDeltaY * (document.isFlipped ? 1 : -1)
                if (delta > 0 && position < upper - 0.5) || (delta < 0 && position > lower + 0.5) {
                    return scroll
                }
            }
            view = current.superview
        }
        return boundary
    }
    package var onScrollRoute: ((NSEvent, NSView?) -> Void)?
    package var beforeNonScrollEvent: (() -> Void)?
    open override func willBeginDirectCornerResize() {
        beforeNonScrollEvent?()
    }
    open override func didEndDirectCornerResize() {
        super.didEndDirectCornerResize()
        scrollBoundary?.needsDisplay = true
    }
    open override func sendUnhandledWindowEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp,
            .otherMouseUp,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .keyDown, .keyUp, .magnify,
            .rotate:
            beforeNonScrollEvent?()
        default: break
        }
        // AppKit delivers wheel events to their window even when it is inactive.
        // Hit-test in the content's parent coordinates so scaled and nested
        // surfaces (including native text scroll views) receive the same event.
        // Keep the last gesture target for momentum after the fingers lift.
        if event.type == .scrollWheel {
            if event.phase.contains(.began) {
                nativeGestureReceivers.removeAllObjects()
                lastScrollReceiver = nil
            }
            let terminal =
                !event.phase.intersection([.ended, .cancelled]).isEmpty
                || !event.momentumPhase.intersection([.ended, .cancelled]).isEmpty
            if terminal, event.scrollingDeltaX == 0, event.scrollingDeltaY == 0 {
                var receivers = nativeGestureReceivers.allObjects.filter { $0.window === self }
                if let last = lastScrollReceiver, last.window === self,
                    !receivers.contains(where: { $0 === last })
                {
                    receivers.append(last)
                }
                if !receivers.isEmpty {
                    for receiver in receivers {
                        onScrollRoute?(event, receiver)
                        receiver.scrollWheel(with: event)
                    }
                    if !event.momentumPhase.intersection([.ended, .cancelled]).isEmpty
                        || event.phase.contains(.cancelled)
                    {
                        clearGesture()
                    }
                    return
                }
            }
        }
        if event.type == .scrollWheel, !event.momentumPhase.isEmpty {
            if let target = scrollTarget, target.window === self {
                let receiver = route(target, for: event)
                deliver(event, to: receiver)
                if !event.momentumPhase.intersection([.ended, .cancelled]).isEmpty {
                    clearGesture()
                }
                return
            }
        } else if event.type == .scrollWheel, let contentView {
            let point =
                contentView.superview?.convert(event.locationInWindow, from: nil)
                ?? event.locationInWindow
            scrollTarget = contentView.hitTest(point)
            if let target = scrollTarget {
                let receiver = route(target, for: event)
                deliver(event, to: receiver)
                if event.phase.contains(.cancelled) { clearGesture() }
                return
            }
        }
        super.sendUnhandledWindowEvent(event)
    }
}
