import StingRender
import Foundation
import OneShotUI

/// Pure decisions shared by the native adapter and CPU catalog validation.
/// These functions neither acknowledge responders nor synthesize input.
public enum UILibraryCompositeInputRouting {
    public enum LinkSpace: Sendable, Equatable { case notApplicable, native, pageScroll(Double) }

    /// A duplicate Metal AX element stays hidden, but its real, currently
    /// mounted native editor still needs an ordinary keyboard traversal anchor.
    public static func nativeKeyboardAnchor(_ hit: HitRegion, nativeInputs: Set<String>) -> Bool {
        UILibraryCompositePortsState.owns(hit.value) && nativeInputs.contains(hit.value)
    }

    /// Space on an anchor scrolls the page instead of invoking primary click.
    /// Reserved system/editor modifiers retain native dispatch; Shift reverses
    /// ordinary Space's page direction. Triggers/buttons use their own actions.
    public static func linkSpace(
        key: String, hit: HitRegion, modifiers: UICompositeModifiers = [], viewportHeight: Double
    ) -> LinkSpace {
        guard key == " ", hit.value.hasPrefix("navigation.mega."), hit.accessibility.role == .link,
            hit.accessibility.url != nil, hit.acceptsInput
        else { return .notApplicable }
        guard modifiers.intersection([.command, .control, .option]).isEmpty,
            viewportHeight.isFinite, viewportHeight > 0
        else { return .native }
        return .pageScroll(max(48, viewportHeight * 0.9) * (modifiers.contains(.shift) ? -1 : 1))
    }
}
