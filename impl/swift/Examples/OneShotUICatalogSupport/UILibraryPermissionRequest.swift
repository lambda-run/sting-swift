import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    private static let permissionHeights = IntrinsicMeasurements<Double>()
    static func permissionRequestFixture() -> UIPermissionRequest {
        UIPermissionRequest(
            title: "Send an email to 12 people",
            reason:
                "You asked to “let the launch list know about the delay”. Sending email is never automatic.",
            recipients: ["Alex Lee", "Ben Kim", "Cara Mills"], total: 12, list: "Launch list",
            draft: .init(
                subject: "Launch moved to Thursday",
                body:
                    "Hi all, quick heads up: we’re moving the launch from Tuesday to Thursday so legal can finish the terms review. Nothing else changes. Thanks for your patience."
            ), supportsUndo: true)
    }
    // Cache intrinsic geometry by width; changing panel state never reflows the catalog.
    static func permissionRequestCardHeight(width: Double) -> Double {
        permissionHeights.value(for: width) {
            let bodyWidth = max(1, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
            let value = UILibrary.permissionRequestFixture().maximumHeight(width: bodyWidth) + 116
            return value
        }
    }
    static func permissionRequestBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(100, width: width, scroll: scroll)
        return Rect(
            frame.x + 20, frame.y + 76, max(0, frame.width - 40), max(0, frame.height - 116))
    }
    static func permissionRequestExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        nativeEditors: Bool = true, into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40),
            body = Rect(x, card.y + 76, width, max(0, card.height - 116))
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, max(0, width - 78), 23),
                [StyledTextRun("Permission request", .text, style: TextStyle(bold: true))], 14,
                false))
        list.text(
            "Preview a draft, then allow or deny.", x, card.y + 44, width, size: 11, ink: .muted)
        state.permissionRequest.draw(
            id: "permission.request", in: body, at: p.hintTime, focused: state.focusedValue,
            nativeEditors: nativeEditors, shownHeight: p.permissionHeight,
            alwaysPosition: p.permissionAlwaysPosition, reducedMotion: p.reduceMotion, into: &list)
        let layout = state.permissionRequest.layout(
            in: body, at: p.hintTime, reducedMotion: p.reduceMotion)
        if !layout.buttons.contains(where: { $0.action == .reset }) {
            UIControls.button(
                "Reset", in: Rect(card.x + card.width - 84, card.y + 14, 64, 28), variant: .ghost,
                state: state.focusedValue == "permission.request.reset" ? .focused : .normal,
                action: .choose, value: "permission.request.reset",
                accessibilityLabel: "Reset permission example", into: &list)
        }
        list.text(
            "Local demo · No email is sent", x, card.y + card.height - 26, width, size: 10,
            ink: .muted)
    }
}
