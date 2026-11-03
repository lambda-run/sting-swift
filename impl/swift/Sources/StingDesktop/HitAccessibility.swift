import AppKit
import StingRender

@MainActor
private final class HitButton:NSAccessibilityElement {
    nonisolated let pressed:@MainActor @Sendable ()->Void
    nonisolated let screenFrame:NSRect
    init(frame:NSRect,pressed:@escaping @MainActor @Sendable ()->Void) { self.screenFrame=frame; self.pressed=pressed; super.init() }
    nonisolated override func accessibilityFrame()->NSRect { screenFrame }
    nonisolated override func accessibilityPerformPress()->Bool {
        let action=pressed
        Task { @MainActor in action() }; return true
    }
}

/// The GPU draws controls; the OS receives their labels, bounds and press actions.
@MainActor
final class HitAccessibility {
    private var buttons:[String:HitButton]=[:]
    func update(view:NSView,hits:[HitRegion],perform:@escaping @MainActor @Sendable (HitRegion)->Void) {
        guard let window=view.window else { return }
        let labels:[HitAction:String]=[.attach:"Add context",.route:"Input mode",.approval:"Approval mode",.model:"Model connection",.send:"Send message",.close:"Close composer",.closePane:"Close pane",.focusPane:"Pane",.select:"Resource",.windowClose:"Close window",.choose:"Choose option",.choice:"Choose option"]
        var active:[String:HitButton]=[:],children:[Any]=view.subviews
        for (index,hit) in hits.enumerated() {
            let id="\(hit.action)|\(hit.value)|\(index)"
            let frame=window.convertToScreen(view.convert(NSRect(x:hit.rect.x,y:hit.rect.y,width:hit.rect.width,height:hit.rect.height),to:nil))
            let button=HitButton(frame:frame) { perform(hit) }
            button.setAccessibilityRole(.button)
            button.setAccessibilityEnabled(true)
            button.setAccessibilityLabel((labels[hit.action] ?? hit.action.rawValue)+(hit.value.isEmpty ? "":" · "+hit.value))
            button.setAccessibilityParent(view)
            button.setAccessibilityFrame(window.convertToScreen(view.convert(NSRect(x:hit.rect.x,y:hit.rect.y,width:hit.rect.width,height:hit.rect.height),to:nil)))
            active[id]=button; children.append(button)
        }
        buttons=active
        view.setAccessibilityRole(.group); view.setAccessibilityChildren(children)
    }
}
