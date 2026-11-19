import StingRender
import Foundation
import OneShotUI

/// Gallery-only owner of the source's controlled `open`, once-60%-visible cue,
/// decision toast and Cookie settings button. No persistence or tracker APIs.
public struct UILibraryCookieConsentState: Sendable {
    public var consent: UICookieConsent
    public private(set) var entered = false, decided = false, visible = false,
        reducedMotion = false, lastTime = 0.0
    private var settingsAt: Double?
    public init() {
        consent = UICookieConsent(categories: [
            .init(
                "essential", label: "Essential", description: "Required for the site to work",
                required: true),
            .init("analytics", label: "Analytics", description: "Anonymous usage stats"),
            .init("marketing", label: "Marketing", description: "Personalised ads"),
        ])
    }
    public var settingsMounted: Bool { decided || settingsAt != nil }
    public var settingsOpacity: Double {
        guard let at = settingsAt else { return decided ? 1 : 0 }
        let p = UIReactionMotion.easeOut(min(1, max(0, (lastTime - at) / 0.3)))
        return decided ? p : 1 - p
    }
    public var isAnimating: Bool {
        consent.isAnimating || (visible && !reducedMotion && settingsAt != nil)
    }
    public var nextDeadline: Double? { consent.nextDeadline }
    public mutating func prepare(
        in bounds: Rect, at now: Double, visibleFraction: Double, ownerAvailable: Bool,
        reducedMotion: Bool, coarse: Bool = false
    ) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        let fraction = visibleFraction.isFinite ? min(1, max(0, visibleFraction)) : 0
        visible = ownerAvailable && fraction > 0
        self.reducedMotion = reducedMotion
        consent.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if !entered && ownerAvailable && fraction >= 0.6 {
            entered = true
            consent.setOpen(!decided, at: now)
        }
        if !visible || reducedMotion { settingsAt = nil }
        if let at = settingsAt, now - at >= 0.3 { settingsAt = nil }
        consent.prepare(in: bounds, coarse: coarse)
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double)
        -> UICookieChoice?
    {
        guard now.isFinite, now >= lastTime else { return nil }
        lastTime = now
        if value == "settings" {
            guard decided else { return nil }
            decided = false
            settingsAt = visible && !reducedMotion ? now : nil
            consent.setOpen(entered, at: now)
            return nil
        }
        let action: UICookieConsent.Action
        switch value {
        case "customise": action = .customise
        case "reject": action = .reject
        case "accept": action = .accept
        default:
            guard value.hasPrefix("category.") else { return nil }
            action = .toggle(String(value.dropFirst(9)))
        }
        guard let choice = consent.activate(action, at: now) else { return nil }
        decided = true
        settingsAt = visible && !reducedMotion ? now : nil
        consent.setOpen(false, at: now)
        return choice
    }
    public static func decisionMessage(_ choice: UICookieChoice) -> String {
        switch choice.kind {
        case .accept: "All cookies accepted"
        case .reject: "Only essential cookies"
        case .custom: "Saved your choices"
        }
    }
}
public extension UILibrary {
    static func upgradePromptFixture() -> UIUpgradePrompt {
        UIUpgradePrompt(behavior: .sourcePreview)
    }
    static func upgradePromptCardHeight(state: UILibraryState) -> Double {
        96 + state.upgradePrompt.contentHeight
    }
    static func upgradePromptBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(112, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 76, max(0, frame.width - 40), max(0, frame.height - 96))
    }
    static func upgradePromptExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let body = Rect(card.x + 20, card.y + 76, max(0, card.width - 40), max(0, card.height - 96))
        list.commands.append(
            .styledText(
                Rect(card.x + 20, card.y + 18, body.width, 22),
                [StyledTextRun("Upgrade prompt", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Appears at the limit, with the value of upgrading", card.x + 20, card.y + 44,
            body.width, size: 11, ink: .muted)
        state.upgradePrompt.draw(
            id: "feedback.upgrade", in: body, focused: state.focusedValue,
            hovered: state.hoveredValue, confettiViewport: nil, into: &list)
    }
    static var cookieConsentCardHeight: Double { 376 }
    static func cookieConsentBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(113, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 76, max(0, frame.width - 40), 280)
    }
    static func cookieConsentExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let body = Rect(card.x + 20, card.y + 76, max(0, card.width - 40), 280)
        list.commands.append(
            .styledText(
                Rect(card.x + 20, card.y + 18, body.width, 22),
                [StyledTextRun("Cookie consent", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Reject is as easy as accept. Customise expands in place.", card.x + 20, card.y + 44,
            body.width, size: 11, ink: .muted)
        list.commands.append(.clipRounded(body, 8))
        list.commands.append(.rounded(body, 8, .background))
        list.commands.append(.roundedStroke(body.inset(0.5), 8, 1, .line))
        list.commands.append(.fill(Rect(body.x, body.y, body.width, 25), .panel))
        list.commands.append(.line(body.x, body.y + 25, body.x + body.width, body.y + 25, 1, .line))
        for i in 0..<3 {
            list.commands.append(
                .ellipse(Rect(body.x + 10 + Double(i) * 11, body.y + 9, 8, 8), .muted.opacity(0.45))
            )
        }
        list.commands.append(
            .rounded(Rect(body.x + 50, body.y + 6, max(0, body.width - 60), 14), 7, .raised))
        let x = body.x + 12, w = max(0, body.width - 24)
        list.commands.append(.rounded(Rect(x, body.y + 38, 12, 12), 3, .accent))
        list.commands.append(
            .rounded(Rect(x + 20, body.y + 40, min(48, max(0, w - 20)), 8), 4, .muted.opacity(0.4)))
        for (i, f) in [0.7, 0.92, 0.84, 0.6].enumerated() {
            list.commands.append(
                .rounded(
                    Rect(x, body.y + 60 + Double(i) * 16, w * f, i == 0 ? 12 : 8), 4,
                    i == 0 ? .muted.opacity(0.4) : .line))
        }
        for i in 0..<3 {
            list.commands.append(
                .rounded(
                    Rect(x + Double(i) * (w + 8) / 3, body.y + 130, max(0, (w - 16) / 3), 48), 4,
                    .raised))
        }
        if state.cookieConsent.settingsMounted {
            var button = DrawingList<HitAction>(width: list.width, height: list.height)
            let r = Rect(
                body.x + 10, body.y + body.height - 40, min(140, max(0, body.width - 20)), 30)
            UIControls.button(
                "Cookie settings", in: r,
                state: state.focusedValue == "feedback.cookie.settings" ? .focused : .normal,
                icon: .settings, action: .choose, value: "feedback.cookie.settings", into: &button)
            UIFeedbackDrawing.append(
                button, opacity: state.cookieConsent.settingsOpacity,
                interactive: state.cookieConsent.decided, clip: body, into: &list)
        }
        state.cookieConsent.consent.draw(
            id: "feedback.cookie", in: body, focused: state.focusedValue,
            hovered: state.hoveredValue, into: &list)
        list.commands.append(.unclip)
    }
}
