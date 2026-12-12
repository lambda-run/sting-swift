import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    private static let motionHeights = IntrinsicMeasurements<Double>()
    static func motionPlaygroundCardHeight(width: Double) -> Double {
        motionHeights.value(for: width) {
            let value =
                UIMotionPlayground().height(
                    width: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)) + 96
            return value
        }
    }
    static func motionPlaygroundBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(104, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 76, max(0, frame.width - 40), max(0, frame.height - 96))
    }
    static func motionPlaygroundSlider(_ part: String, width: Double, scroll: Double = 0)
        -> UISliderLayout
    {
        let geometry = UIMotionPlayground().layout(
            in: motionPlaygroundBody(width: width, scroll: scroll))
        return part == "bounce" ? geometry.bounceSlider : geometry.durationSlider
    }
    static func motionPlaygroundExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Motion playground", .text, style: TextStyle(bold: true))], 14, false
            ))
        list.text(
            "Tune motion and copy the Swift call.", x, card.y + 44, width, size: 11, ink: .muted)
        state.motionPlayground.draw(
            id: "motion.playground", in: Rect(x, card.y + 76, width, max(0, card.height - 96)),
            focused: state.focusedValue, sliderAction: .adjustSlider, into: &list)
    }
}
