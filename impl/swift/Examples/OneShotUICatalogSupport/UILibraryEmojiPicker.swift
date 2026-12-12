import StingRender
import Foundation
@testable import OneShotUI

public extension UILibrary {
    static func emojiPickerFixture() -> UIEmojiInput { UIEmojiInput() }
    static func emojiPickerBody(width: Double, scroll: Double = 0) -> Rect {
        let c = card(120, width: width, scroll: scroll)
        return Rect(c.x + 20, c.y + 76, max(0, c.width - 40), max(0, c.height - 96))
    }
    /// Call once with the frame's captured clock, before row-height sampling.
    /// Preparing does not edit text or apply native focus.
    @discardableResult static func prepareEmojiPicker(
        _ model: inout UIEmojiInput, in body: Rect, viewport: Rect, at now: Double, visible: Bool,
        ownerAvailable: Bool = true, reducedMotion: Bool = false, coarse: Bool = false
    ) -> UIEmojiInput.Popup? {
        guard now.isFinite, now >= model.lastTime else { return nil }
        if !ownerAvailable { _ = model.dismiss(.ownerUnavailable, at: now) }
        model.advance(at: now, visible: visible && ownerAvailable, reducedMotion: reducedMotion)
        model.prepare(width: body.width, viewportHeight: viewport.height, coarse: coarse)
        guard ownerAvailable, let layout = model.layout(in: body) else { return nil }
        return model.preparePopup(anchor: layout.field, viewport: viewport, coarse: coarse)
    }
    static func emojiPickerExample(
        in card: Rect, model: UIEmojiInput, nativeEditor: Bool = true, focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        let body = Rect(card.x + 20, card.y + 76, max(0, card.width - 40), max(0, card.height - 96))
        list.commands.append(
            .styledText(
                Rect(body.x, card.y + 18, body.width, 23),
                [.init("Emoji picker", .text, style: .init(bold: true))], 14, false))
        list.text(
            "Categories, search, recently used", body.x, card.y + 44, body.width, size: 11,
            ink: .muted)
        model.draw(
            id: "forms.emoji", in: body, nativeEditor: nativeEditor, focused: focused,
            hovered: hovered, into: &list)
    }
    /// Global overlay pass, after every card clip. Its native search field uses
    /// the Popup returned by prepareEmojiPicker, including alpha/font scale.
    static func emojiPickerOverlay(
        in body: Rect, model: UIEmojiInput, viewport: Rect, nativeSearch: Bool = true,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard let layout = model.layout(in: body) else { return }
        model.drawPopup(
            id: "forms.emoji", anchor: layout.field, viewport: viewport,
            nativeSearch: nativeSearch && model.isOpen, hovered: hovered, into: &list)
    }
    static func emojiPickerFocusID(_ focus: UIEmojiInput.Focus) -> String {
        switch focus {
        case .editor: return "forms.emoji.input"
        case .trigger: return "forms.emoji.trigger"
        case .picker(let target): return UIEmojiPicker.id(for: target)
        }
    }
    static func emojiPickerNavigation(_ hits: [HitRegion], model: UIEmojiInput) -> [HitRegion] {
        let collapsed = UICompositeNavigation.collapsing(
            hits, stops: model.isOpen ? model.picker.navigationStops(id: "forms.emoji.picker") : [:]
        )
        // Global overlay drawing appends popup hits last. DOM order places the
        // popup immediately after its trigger and before the reaction chips.
        let popup = collapsed.filter { $0.value.hasPrefix("forms.emoji.picker.") }
        guard !popup.isEmpty else { return collapsed }
        var inline = collapsed.filter { !$0.value.hasPrefix("forms.emoji.picker.") }
        let insertion =
            inline.firstIndex { $0.value == "forms.emoji.trigger" }.map { $0 + 1 }
            ?? inline.endIndex
        inline.insert(contentsOf: popup, at: insertion)
        return inline
    }
}
