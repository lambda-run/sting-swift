import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    private static let sourcesHeights = IntrinsicMeasurements<Double>()
    static func sourcesPanelFixture() -> UISourcesPanel {
        UISourcesPanel(
            answer:
                "A 20% yearly discount sits right at the market norm [1] and pays for itself through lower churn: annual customers churn far less than monthly ones [2]. In your own data, yearly Pro customers stay almost three years on average [3], so the discount is recovered within the first few months.",
            sources: [
                .init(
                    title: "Pricing benchmarks 2026", domain: "saasreport.example",
                    snippet:
                        "Median yearly discount across 300 SaaS companies is 17%, with 20% the most common single value.",
                    letter: "B", color: .accent),
                .init(
                    title: "How annual plans reduce churn", domain: "growthnotes.example",
                    snippet:
                        "Customers on annual plans churned 3.4× less than monthly customers over 24 months.",
                    letter: "G", color: .success),
                .init(
                    title: "Your billing data, Q3", domain: "Internal · Postgres",
                    snippet:
                        "38% of Pro customers already pay yearly; their average lifetime is 31 months.",
                    letter: "N", color: .warning),
            ])
    }
    static func sourcesPanelCardHeight(width: Double) -> Double {
        sourcesHeights.value(for: width) {
            let bodyWidth = max(1, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
            var panel = UILibrary.sourcesPanelFixture()
            panel.prepare(width: bodyWidth)
            let value = panel.maximumHeight(width: bodyWidth) + 116
            return value
        }
    }
    static func sourcesPanelBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(103, width: width, scroll: scroll)
        return Rect(
            frame.x + 20, frame.y + 76, max(0, frame.width - 40), max(0, frame.height - 116))
    }
    static func sourcesPanelExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Sources panel", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Citations and source cards highlight each other.", x, card.y + 44, width, size: 11,
            ink: .muted)
        state.sourcesPanel.draw(
            in: Rect(x, card.y + 76, width, max(0, card.height - 116)), at: p.hintTime,
            focused: state.focusedValue, reducedMotion: p.reduceMotion, into: &list)
    }
}
