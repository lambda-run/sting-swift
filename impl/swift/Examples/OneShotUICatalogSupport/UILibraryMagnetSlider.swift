import StingRender
import OneShotUI

public extension UILibrary {
    static func magnetSliderBody(width: Double, scroll: Double = 0) -> Rect {
        let card = card(107, width: width, scroll: scroll)
        return Rect(card.x + 20, card.y + 76, max(0, card.width - 40), 264)
    }
    static func magnetSliderLayout(_ part: String, width: Double, scroll: Double = 0)
        -> UISliderLayout
    {
        magnetSliderLayout(part, in: magnetSliderBody(width: width, scroll: scroll))
    }
    static func magnetSliderLayout(_ part: String, in body: Rect) -> UISliderLayout {
        let y = body.y + (part == "volume" ? 40 : 200), inset = part == "volume" ? 8.0 : 10.0
        let height = part == "volume" ? 6.0 : 4.0
        return UISliderLayout(
            track: Rect(
                body.x + inset, y + 16 - height / 2, max(0, body.width - inset * 2), height),
            hitRect: Rect(body.x, y, body.width, 32), thumbDiameter: part == "volume" ? 16 : 20)
    }
    static func magnetSliderExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40),
            body = Rect(x, card.y + 76, width, 264), model = state.magnetSliders
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Slider with magnets", .text, style: TextStyle(bold: true))], 14,
                false))
        list.text(
            "Detents, a recommended band, and a price range.", x, card.y + 44, width, size: 11,
            ink: .muted)
        list.text("Volume", x, body.y, width - 80, size: 13, ink: .muted)
        model.volume.drawReadout(
            in: Rect(x, body.y, width, 20), at: p.hintTime, reducedMotion: p.reduceMotion,
            into: &list)
        let volume = magnetSliderLayout("volume", in: body)
        model.volume.drawTrack(
            id: "magnet.slider.volume", label: "Volume", in: volume,
            focused: state.focusedValue == "slider:magnet.slider.volume",
            sliderAction: .adjustSlider,
            at: p.hintTime, reducedMotion: p.reduceMotion, into: &list)
        let before = list.hits.count
        UIControls.segments(
            ["Edges", "Center", "Inside"],
            selected: UIMagnet.Pull.allCases.firstIndex(of: model.pull) ?? 0,
            in: Rect(x, body.y + 80, min(width, 250), 32),
            values: UIMagnet.Pull.allCases.map { "magnet.slider.pull." + $0.rawValue },
            focused: UIMagnet.Pull.allCases.firstIndex {
                state.focusedValue == "magnet.slider.pull." + $0.rawValue
            }, into: &list)
        for index in before..<list.hits.count {
            list.hits[index].accessibilityRole = .radio
            list.hits[index].accessibilityChecked =
                list.hits[index].value == "magnet.slider.pull." + model.pull.rawValue
            list.hits[index].accessibilityLabel =
                "Zone pull, " + UIMagnet.Pull.allCases[index - before].rawValue.capitalized
        }
        list.text(model.snapStatus, x, body.y + 120, width, size: 11, ink: .muted)
        list.hits.append(
            HitRegion(
                Rect(x, body.y + 118, width, 20), .feedbackStatus, "magnet.slider.status",
                accessibilityLabel: model.snapStatus, accessibilityRole: .staticText))
        list.text("Price", x, body.y + 160, width - 150, size: 13, ink: .muted)
        model.price.drawReadout(
            in: Rect(x, body.y + 160, width, 20), at: p.hintTime, reducedMotion: p.reduceMotion,
            into: &list)
        model.price.drawTrack(
            id: "magnet.slider.price", label: "Price", in: magnetSliderLayout("price", in: body),
            focused: state.focusedValue, sliderAction: .adjustSlider, at: p.hintTime,
            reducedMotion: p.reduceMotion, into: &list)
        list.text("⌥ drag: free · PgUp/PgDn: marks", x, body.y + 244, width, size: 10, ink: .muted)
    }
}
