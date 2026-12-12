import StingAppKit
import AppKit
import StingRender
import StingProtocol

/// Desktop-only OS bridge check: creates a native window with isolated data.
/// Requires an explicit user request in addition to the command-line flag.
@main enum ControlAccessibilityCheck {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.contains("--allow-desktop") else {
            FileHandle.standardError.write(
                Data(
                    "Desktop checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.\n"
                        .utf8))
            exit(2)
        }
        _ = NSApplication.shared
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 500, height: 400), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        var list = DisplayList(width: 500, height: 400)
        ModelControls(efforts: [.low, .high], speeds: [], options: InferenceOptions()).draw(
            width: 500, into: &list)
        SessionLayout(content: Rect(0, 0, 500, 400), inputHeight: 112).drawFollowOutput(
            isFollowing: false, into: &list)
        list.hits.append(HitRegion(Rect(10, 10, 40, 20), .copyText, "private code payload"))
        let bridge = HitAccessibility()
        var dispatched: HitRegion?
        bridge.update(view: view, hits: list.hits) { dispatched = $0 }
        let elements = view.accessibilityChildren() as! [NSAccessibilityElement]
        let low = elements.first { $0.accessibilityLabel() == "Thinking, Low" }!
        precondition(low.isAccessibilityEnabled() && low.accessibilityFrame().width > 0)
        precondition(low.accessibilityPerformPress())
        for _ in 0..<20 where dispatched == nil { await Task.yield() }
        precondition(
            dispatched?.action == .effort && dispatched?.value == "1",
            "Readable names must preserve the original dispatch payload")
        precondition(elements.contains { $0.accessibilityLabel() == "Jump to latest output" })
        precondition(elements.contains { $0.accessibilityLabel() == "Copy code" })
        precondition(
            !elements.contains { $0.accessibilityLabel()?.contains("private code payload") == true }
        )
        // Inserting live traffic before an existing control must not invalidate
        // the OS element a person or assistive client is already interacting with.
        list.hits.insert(HitRegion(Rect(80, 80, 20, 20), .tubeMessage, "new-event"), at: 0)
        if let index = list.hits.firstIndex(where: { $0.accessibility.label == "Thinking, Low" }) {
            list.hits[index].rect = Rect(22, 33, 40, 24)
        }
        dispatched = nil
        bridge.update(view: view, hits: list.hits) { dispatched = $0 }
        let updated = view.accessibilityChildren() as! [NSAccessibilityElement]
        precondition(
            updated.first { $0.accessibilityLabel() == "Thinking, Low" } === low,
            "Live updates must preserve accessibility element identity")
        precondition(
            low.accessibilityFrame().height == 24,
            "A retained OS control must expose its current frame")
        precondition(low.accessibilityPerformPress())
        for _ in 0..<20 where dispatched == nil { await Task.yield() }
        precondition(
            dispatched?.rect.height == 24, "A retained OS control must dispatch the current hit")
        print(
            "Control accessibility passed: readable production controls, enabled frames, native press dispatch, follow-output action, and private payload protection"
        )
    }
}
