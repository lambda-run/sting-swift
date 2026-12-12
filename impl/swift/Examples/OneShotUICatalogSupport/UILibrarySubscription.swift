import StingRender
import OneShotUI

public extension UILibrary {
    static func subscriptionCardHeight(width: Double) -> Double { 700 }
    static func subscriptionBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(90, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 116, max(0, frame.width - 40), 340)
    }
    static func subscriptionCard(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let machine = state.subscription, x = card.x + 20, width = max(0, card.width - 40)
        let current = UISubscriptionDiagram.displayedState(
            machine, at: p.hintTime, reducedMotion: p.reduceMotion)
        let busy = UISubscriptionDiagram.isTransitioning(
            machine, at: p.hintTime, reducedMotion: p.reduceMotion)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 22.4),
                [StyledTextRun("State diagram", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Subscription lifecycle · composite state, history, guards and actions.", x,
            card.y + 44, width, size: 11, ink: .muted)
        let autoWidth = min(164, width * 0.55), start = list.hits.count
        UIControls.toggle(
            "Auto-play", on: state.subscriptionAuto, in: Rect(x, card.y + 76, autoWidth, 32),
            state: state.focusedValue == "subscription.auto" ? .focused : .normal,
            action: .choose, value: "subscription.auto", into: &list)
        if list.hits.count > start {
            list.hits[start].accessibility.role = .checkbox
            list.hits[start].accessibility.checked = state.subscriptionAuto
        }
        UIControls.button(
            "Reset",
            in: Rect(x + autoWidth + 12, card.y + 76, min(112, max(0, width - autoWidth - 12)), 32),
            state: state.focusedValue == "subscription.reset" ? .focused : .normal,
            action: .choose, value: "subscription.reset", into: &list)
        UISubscriptionDiagram.draw(
            machine, id: "subscription", in: Rect(x, card.y + 116, width, 340), at: p.hintTime,
            reducedMotion: p.reduceMotion, horizontal: state.subscriptionHorizontal,
            focused: state.focusedValue == "subscription", into: &list)
        let name = machine.node(current)?.label ?? current,
            context = UISubscriptionDiagram.context(machine, current: current)
        list.text(
            "Current state: " + name + (context.isEmpty ? "" : " · " + context), x, card.y + 472,
            width, size: 12)
        let events = UISubscriptionDiagram.availableEvents(machine, current: current),
            columns = width < 640 ? 2 : 4,
            buttonWidth = max(0, (width - Double(columns - 1) * 8) / Double(columns))
        for (i, event) in events.enumerated() {
            let value = "subscription.event." + event,
                rect = Rect(
                    x + Double(i % columns) * (buttonWidth + 8),
                    card.y + 500 + Double(i / columns) * 38, buttonWidth, 32)
            UIControls.button(
                event, in: rect,
                state: busy
                    ? .disabled
                    : (state.focusedValue == value
                        ? .focused : state.hoveredValue == value ? .hovered : .normal),
                action: .choose, value: value, accessibilityLabel: "Fire " + event, into: &list)
        }
        if events.isEmpty {
            list.text(
                "No events from here · Reset starts again", x, card.y + 507, width, size: 11,
                ink: .muted)
        }
        list.text("History", x, card.y + 580, width, size: 10, ink: .muted)
        // The logical core sends synchronously. Present the new log row when its
        // travelling dot arrives, matching the source's visible state handoff.
        let history = Array(
            (busy ? machine.trace.dropLast() : machine.trace[...]).suffix(3).reversed())
        if history.isEmpty {
            list.text(
                "Fire an event to start", x + 8, card.y + 605, width - 16, size: 11, ink: .muted)
        }
        for (i, entry) in history.enumerated() {
            let row = Rect(x, card.y + 600 + Double(i) * 30, width, 28)
            list.commands.append(.rounded(row, 5, .raised))
            list.text(
                entry.event, row.x + 8, row.y + 1, max(0, row.width - 16), size: 10, mono: true)
            let from = machine.node(entry.from)?.label ?? entry.from,
                to = machine.node(entry.to)?.label ?? entry.to
            let detail =
                from + " → " + to + (entry.guardLabel.map { " · [" + $0 + "]" } ?? "")
                + (entry.actionLabel.map { " · / " + $0 } ?? "")
            list.text(detail, row.x + 8, row.y + 15, max(0, row.width - 16), size: 8, ink: .muted)
        }
    }
}
