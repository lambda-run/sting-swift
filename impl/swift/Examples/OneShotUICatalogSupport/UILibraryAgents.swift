import StingRender
import Foundation
import OneShotUI

public struct UILibraryAgentState: Sendable {
    public var transit = UITransitSimulation()
    public var trace = UITraceWaterfall.example()
    public var mapHorizontal = 0.0, traceHorizontal = 0.0
    public var selectedStation: String?, selectedJob: Int?
    public var selectedLine: String?
    public var traceFailure = false, traceSeen = false
    public var startupElapsed = 0.0, startupStage = 0
    public init() {}
}

public extension UILibrary {
    // Width here is the window width, as in card(_:width:scroll:). Calculate
    // the full-width tail directly: asking card88 for its width would recurse.
    static func transitMapHeight(width: Double) -> Double {
        UIAgentTransitMap.height(width: max(0, contentWidth(width) - inset * 2 - 40))
    }
    static func transitCardHeight(width: Double) -> Double {
        let inner = max(0, contentWidth(width) - inset * 2 - 40)
        return (inner < 640 ? 420 : 336) + transitMapHeight(width: width) + 242
    }
    static func transitBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(88, width: width, scroll: scroll), inner = max(0, frame.width - 40)
        return Rect(
            frame.x + 20, frame.y + (inner < 640 ? 420 : 336), inner, transitMapHeight(width: width)
        )
    }
    static func transitJobsBody(width: Double, scroll: Double = 0) -> Rect {
        let map = transitBody(width: width, scroll: scroll)
        return Rect(map.x, map.y + map.height + 12, map.width, 198)
    }
    // Reserve room for the larger fixture at narrow widths and for inspection
    // details so collapse and fixture changes keep the gallery's scroll position.
    private static let traceBodyHeight =
        UITraceWaterfall.example(failure: true).expandedHeight(width: 0) + 80
    static let traceCardHeight = 156 + traceBodyHeight + 64
    static func traceBody(width: Double, scroll: Double = 0) -> Rect {
        traceBody(in: card(89, width: width, scroll: scroll))
    }
    private static func traceBody(in card: Rect) -> Rect {
        Rect(card.x + 20, card.y + 156, max(0, card.width - 40), traceBodyHeight)
    }
    static func transitSlider(_ id: String, width: Double, scroll: Double = 0) -> UISliderLayout {
        let frame = card(88, width: width, scroll: scroll), inner = max(0, frame.width - 40),
            narrow = inner < 640, w = narrow ? inner : max(0, (inner - 20) / 2),
            capacity = id.hasSuffix("capacity")
        let x = frame.x + 20 + (capacity && !narrow ? w + 20 : 0),
            y = frame.y + (capacity && narrow ? 180 : 132)
        return UISliderLayout(in: Rect(x, y, w, 30))
    }

    static func agentCard(
        _ index: Int, in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        if index == 88 {
            transitCard(in: card, state: state, presentation: p, into: &list)
        } else if index == 89 {
            traceCard(in: card, state: state, presentation: p, into: &list)
        }
    }

    private static func agentTitle(
        _ title: String, subtitle: String, in card: Rect, into list: inout DisplayList
    ) {
        list.commands.append(
            .styledText(
                Rect(card.x + 20, card.y + 18, card.width - 40, 22.4),
                [StyledTextRun(title, .text, style: TextStyle(bold: true))], 14, false))
        list.text(subtitle, card.x + 20, card.y + 44, card.width - 40, size: 11, ink: .muted)
    }
    private static func agentButton(
        _ title: String, value: String, in rect: Rect, state: UILibraryState, primary: Bool = false,
        accessibilityLabel: String? = nil, into list: inout DisplayList
    ) {
        UIControls.button(
            title, in: rect, variant: primary ? .primary : .secondary,
            state: state.focusedValue == value
                ? .focused : (state.hoveredValue == value ? .hovered : .normal),
            action: .choose, value: value, accessibilityLabel: accessibilityLabel, into: &list)
    }

    private static func transitCard(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let model = state.agents.transit, x = card.x + 20, width = max(0, card.width - 40),
            narrow = width < 640
        agentTitle(
            "Agent transit map",
            subtitle: "Agent teams, shared queues, approvals and a connected job trace.", in: card,
            into: &list)
        let buttonWidth = min(112, max(0, (width - 16) / 3))
        for (i, item) in [
            (model.paused ? "Play" : "Pause", "pause"), ("Step", "step"), ("Reset", "reset"),
        ].enumerated() {
            agentButton(
                item.0, value: "agent.transit." + item.1,
                in: Rect(x + Double(i) * (buttonWidth + 8), card.y + 76, buttonWidth, 32),
                state: state, into: &list)
        }
        if !narrow {
            list.commands.append(
                .rightText(
                    Rect(x + 360, card.y + 84, max(0, width - 360), 18),
                    String(
                        format: "%.1fs · %d running · %d queued", model.clock, model.activeCount,
                        model.queue.count), 10, .muted, true))
        }
        let sliderWidth = narrow ? width : max(0, (width - 20) / 2)
        let capacityX = narrow ? x : x + sliderWidth + 20, capacityY = card.y + (narrow ? 164 : 116)
        list.text("Speed", x, card.y + 116, sliderWidth - 54, size: 10, ink: .muted)
        list.commands.append(
            .rightText(
                Rect(x + sliderWidth - 50, card.y + 116, 50, 16),
                String(format: "%.2g×", model.speed), 10, .text, true))
        UISlider.draw(
            UISliderValue(model.speed, range: 0.25...3, step: 0.25), label: "Simulation speed",
            id: "agent.transit.speed",
            layout: UISliderLayout(in: Rect(x, card.y + 132, sliderWidth, 30)),
            focused: state.focusedValue == "slider:agent.transit.speed",
            action: .adjustSlider, into: &list)
        list.text("Max jobs", capacityX, capacityY, sliderWidth - 44, size: 10, ink: .muted)
        list.commands.append(
            .rightText(
                Rect(capacityX + sliderWidth - 40, capacityY, 40, 16), String(model.maxJobs), 10,
                .text, true))
        UISlider.draw(
            UISliderValue(Double(model.maxJobs), range: 1...6), label: "Maximum concurrent jobs",
            id: "agent.transit.capacity",
            layout: UISliderLayout(in: Rect(capacityX, capacityY + 16, sliderWidth, 30)),
            focused: state.focusedValue == "slider:agent.transit.capacity",
            action: .adjustSlider, into: &list)
        let toggle = Rect(x, card.y + (narrow ? 212 : 164), narrow ? width : min(292, width), 32),
            start = list.hits.count
        UIControls.toggle(
            "Human in the loop", on: model.hitl, in: toggle,
            state: state.focusedValue == "agent.transit.hitl" ? .focused : .normal, action: .choose,
            value: "agent.transit.hitl", into: &list)
        if list.hits.count > start {
            list.hits[start].accessibility.role = .checkbox
            list.hits[start].accessibility.checked = model.hitl
        }
        let chips: [UITransitSimulation.Workflow] = [.feature, .purchase, .regression, .intake],
            columns = narrow ? 2 : 4
        let chipWidth = max(0, (width - Double(columns - 1) * 8) / Double(columns))
        for (i, workflow) in chips.enumerated() {
            agentButton(
                workflow.event, value: "agent.transit.fire." + workflow.rawValue,
                in: Rect(
                    x + Double(i % columns) * (chipWidth + 8),
                    card.y + (narrow ? 252 : 208) + Double(i / columns) * 38, chipWidth, 32),
                state: state, into: &list)
        }
        transitApprovals(
            in: Rect(x, card.y + (narrow ? 328 : 252), width, 80), narrow: narrow, state: state,
            into: &list)
        let map = Rect(
            x, card.y + (narrow ? 420 : 336), width, UIAgentTransitMap.height(width: width))
        let selected = state.agents.selectedJob.flatMap { model.job($0) }
        let hoverJob = state.hoveredValue.flatMap {
            $0.hasPrefix("agent.transit.job.") ? Int($0.dropFirst("agent.transit.job.".count)) : nil
        }.flatMap { model.job($0) }
        let lit = (hoverJob ?? selected)?.lines ?? state.agents.selectedLine.map { Set([$0]) }
        let overlay = UIAgentTransitMap.Overlay(
            tokens: model.mapTokens(reducedMotion: p.reduceMotion), marks: model.stationMarks,
            heat: model.heat, litLines: lit,
            eventLabel: model.events.last(where: { $0.kind == .queued })?.message)
        let firstMapHit = list.hits.count
        UIAgentTransitMap.draw(
            overlay, id: "agent.transit", in: map, clock: model.clock,
            reducedMotion: p.reduceMotion, selectedStation: state.agents.selectedStation,
            focused: state.focusedValue == "agent.transit",
            horizontalOffset: state.agents.mapHorizontal, into: &list)
        clipAgentGroups(from: firstMapHit, values: ["agent.transit"], into: &list)
        let jobs = Rect(map.x, map.y + map.height + 12, map.width, 198)
        transitJobs(in: jobs, state: state, into: &list)
        list.text(
            "Synthetic usage · \(model.metrics.completed) completed · \(model.metrics.rejected) rejected · \(model.metrics.dropped) dropped",
            x, map.y + map.height + 216, width, size: 10, ink: .muted)
    }

    private static func transitApprovals(
        in rect: Rect, narrow: Bool, state: UILibraryState, into list: inout DisplayList
    ) {
        let model = state.agents.transit, approvals = model.approvals, columns = narrow ? 1 : 2
        let width = min(272, max(0, (rect.width - Double(columns - 1) * 8) / Double(columns)))
        if approvals.isEmpty {
            list.commands.append(.roundedStroke(rect, 8, 1, .line))
            list.text(
                "No approvals waiting", rect.x + 12, rect.y + 16, rect.width - 24, size: 12,
                ink: .muted)
            list.text(
                model.hitl
                    ? "Human / Risk wait here · auto-approve after 25s"
                    : "Human in the loop is off.", rect.x + 12, rect.y + 41, rect.width - 24,
                size: 10, ink: .muted)
        }
        for (i, token) in approvals.prefix(columns).enumerated() {
            let box = Rect(rect.x + Double(i) * (width + 8), rect.y, width, 80),
                job = model.job(token.jobID)
            list.commands.append(.rounded(box, 8, .warning.opacity(0.06)))
            list.commands.append(.roundedStroke(box, 8, 1, .warning.opacity(0.5)))
            list.text(
                "#\(token.jobID) " + (job?.name ?? "Approval"), box.x + 8, box.y + 5,
                box.width - 54, size: 10)
            list.commands.append(
                .rightText(
                    Rect(box.x + box.width - 44, box.y + 5, 36, 16),
                    "\(Int(ceil(token.remaining)))s", 10, token.remaining < 6 ? .warning : .muted,
                    true))
            let extra =
                approvals.count > columns && i == columns - 1
                ? " · +\(approvals.count - columns) waiting" : ""
            list.text(
                token.station + extra, box.x + 8, box.y + 22, box.width - 16, size: 9, ink: .muted)
            let buttonWidth = max(0, (box.width - 24) / 2)
            let label = "job \(token.jobID), " + (job?.name ?? token.station)
            agentButton(
                "Reject", value: "agent.transit.reject.\(token.id)",
                in: Rect(box.x + 8, box.y + 42, buttonWidth, 30), state: state,
                accessibilityLabel: "Reject " + label, into: &list)
            agentButton(
                "Approve", value: "agent.transit.approve.\(token.id)",
                in: Rect(box.x + 16 + buttonWidth, box.y + 42, buttonWidth, 30), state: state,
                primary: true, accessibilityLabel: "Approve " + label, into: &list)
        }
    }

    static func transitJobSummary(_ job: UITransitSimulation.Job, clock: Double) -> String {
        let elapsed = (job.finishedAt ?? clock) - job.startedAt
        return
            "Job \(job.id), \(job.name), \(job.rejected ? "rejected" : job.done ? "completed" : job.state). "
            + String(
                format: "%.1f seconds, %.0f synthetic tokens, USD %.4f.", elapsed, job.usedTokens,
                job.usd) + (job.parentID.map { " Triggered by job \($0)." } ?? "")
    }
    private static func transitJobs(
        in rect: Rect, state: UILibraryState, into list: inout DisplayList
    ) {
        let model = state.agents.transit, jobs = Array(model.jobs.prefix(6)),
            narrow = rect.width < 640
        list.commands.append(.rounded(rect, 7, .panel))
        list.commands.append(.roundedStroke(rect, 7, 1, .line))
        list.text(
            "Job trace · last 30s", rect.x + 8, rect.y + 2, max(0, rect.width - 174), size: 9,
            ink: .muted)
        list.commands.append(
            .rightText(
                Rect(rect.x + max(0, rect.width - 166), rect.y + 2, min(158, rect.width), 14),
                "seconds · tokens · USD", 9, .muted, false))
        let groupRect = Rect(rect.x, rect.y + 18, rect.width, 180)
        let selected = state.agents.selectedJob.flatMap { model.job($0) }
        var group = HitRegion(
            groupRect, .choose, "agent.transit.jobs",
            accessibility: .init(
                label: selected.map { transitJobSummary($0, clock: model.clock) }
                    ?? model.summary, role: .group))
        group.accessibility.help =
            "Up and Down inspect the six recent jobs; Home and End jump. Escape clears the followed job."
        list.hits.append(group)
        if UIControls.showsFocusOutlines, state.focusedValue == "agent.transit.jobs" {
            list.commands.append(.roundedStroke(groupRect.inset(1), 5, 1.5, .accent))
        }
        list.commands.append(.clip(groupRect))
        let nameWidth = narrow ? max(70, rect.width * 0.48) : min(260, rect.width * 0.32)
        let numbersWidth = narrow ? min(138, max(0, rect.width - nameWidth - 8)) : 196.0
        let timeline = Rect(
            rect.x + nameWidth, rect.y + 18, max(0, rect.width - nameWidth - numbersWidth - 10), 180
        )
        let indices = Dictionary(
            uniqueKeysWithValues: jobs.enumerated().map { ($0.element.id, $0.offset) })
        for (i, job) in jobs.enumerated() {
            if let parent = job.parentID, let parentIndex = indices[parent] {
                let childY = rect.y + 33 + Double(i) * 30,
                    parentY = rect.y + 33 + Double(parentIndex) * 30
                list.commands.append(
                    .line(rect.x + 4, parentY, rect.x + 4, childY, 1, .muted.opacity(0.5)))
                list.commands.append(
                    .line(rect.x + 4, childY, rect.x + 10, childY, 1, .muted.opacity(0.5)))
            }
        }
        for i in 0..<6 {
            let row = Rect(rect.x, rect.y + 18 + Double(i) * 30, rect.width, 30)
            list.commands.append(.line(row.x, row.y, row.x + row.width, row.y, 0.5, .line))
            guard i < jobs.count else { continue }
            let job = jobs[i], followed = state.agents.selectedJob == job.id
            if followed { list.commands.append(.fill(row, .accent.opacity(0.08))) }
            let color =
                UIAgentTransitMap.route(
                    model.tokens.first(where: { $0.jobID == job.id })?.line ?? job.segments.last?
                        .line ?? "memory")?.color ?? .muted
            list.commands.append(.ellipse(Rect(row.x + 10, row.y + 6, 18, 18), color))
            list.commands.append(
                .centerText(
                    Rect(row.x + 10, row.y + 6, 18, 18), String(job.id), 9, .onPrimary, true))
            list.text(job.name, row.x + 34, row.y + 1, max(0, nameWidth - 38), size: 10)
            list.text(
                job.rejected ? "Rejected" : job.done ? "Done" : job.state, row.x + 34, row.y + 15,
                max(0, nameWidth - 38), size: 8,
                ink: job.rejected ? .danger : job.done ? .success : .muted)
            let elapsed = (job.finishedAt ?? model.clock) - job.startedAt
            if narrow {
                let stats = String(
                    format: "%.1fs · %.1fk · %.3f", elapsed, job.usedTokens / 1000, job.usd)
                list.commands.append(
                    .rightText(
                        Rect(row.x + row.width - numbersWidth - 6, row.y + 2, numbersWidth, 15),
                        stats, 9, .muted, true))
            } else {
                let values = [
                    String(format: "%.1fs", elapsed),
                    String(format: "%.0f", (job.usedTokens / 100).rounded() * 100),
                    String(format: "%.4f", job.usd),
                ]
                for (j, value) in values.enumerated() {
                    list.commands.append(
                        .rightText(
                            Rect(row.x + row.width - 198 + Double(j) * 64, row.y + 8, 60, 16),
                            value, 10, .muted, true))
                }
            }
            // A finished row freezes its own 30-second window, as in the source.
            let now = job.finishedAt ?? model.clock, left = now - 30
            let strip =
                narrow
                ? Rect(row.x + nameWidth, row.y + 21, max(0, row.width - nameWidth - 8), 4)
                : Rect(timeline.x, row.y + 10, timeline.width, 10)
            list.commands.append(.clip(strip))
            for segment in job.segments {
                let end = segment.endedAt ?? now
                guard end >= left else { continue }
                let x = strip.x + (segment.startedAt - left) / 30 * strip.width,
                    w = max(1, (end - segment.startedAt) / 30 * strip.width)
                let ink = UIAgentTransitMap.route(segment.line)?.color ?? .muted
                list.commands.append(
                    .rounded(
                        Rect(
                            x, strip.y + (segment.branch ? 1 : 0), w,
                            max(1, strip.height - (segment.branch ? 2 : 0))), 1,
                        segment.kind == .work ? ink : ink.opacity(segment.kind == .wait ? 0.3 : 0.6)
                    ))
            }
            list.commands.append(.unclip)
            list.hits.append(
                HitRegion(
                    row, .choose, "agent.transit.job.\(job.id)",
                    accessibility: .init(
                        label: transitJobSummary(job, clock: model.clock),
                        hidden: true)))
        }
        if jobs.isEmpty {
            list.text(
                "Fire an event, or wait for the Indexing loop.", groupRect.x + 10, groupRect.y + 12,
                groupRect.width - 20, size: 11, ink: .muted)
        }
        list.commands.append(.unclip)
    }

    private static func traceCard(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let model = state.agents.trace, x = card.x + 20, width = max(0, card.width - 40)
        agentTitle(
            "Trace waterfall", subtitle: "Follow nested calls, timing, annotations and outcomes.",
            in: card, into: &list)
        let buttonWidth = min(132, max(0, (width - 16) / 3))
        for (i, item) in [
            (model.finished ? "Replay" : model.playing ? "Pause" : "Play", "play"),
            ("Reset", "reset"),
            (state.agents.traceFailure ? "Show success" : "Show failure", "failure"),
        ].enumerated() {
            agentButton(
                item.0, value: "trace.waterfall." + item.1,
                in: Rect(x + Double(i) * (buttonWidth + 8), card.y + 76, buttonWidth, 32),
                state: state, into: &list)
        }
        let labels = ["0.5×", "1×", "1.2×", "2×", "4×"], speeds = [0.5, 1.0, 1.2, 2.0, 4.0],
            values = ["0.5", "1", "1.2", "2", "4"].map { "trace.waterfall.speed." + $0 }
        let start = list.hits.count
        UIControls.segments(
            labels, selected: speeds.firstIndex(of: model.speed) ?? 2,
            in: Rect(x, card.y + 116, width, 40), values: values,
            focused: values.firstIndex(of: state.focusedValue ?? ""), into: &list)
        for i in start..<list.hits.count {
            list.hits[i].accessibility.role = .radio
            list.hits[i].accessibility.checked = speeds[i - start] == model.speed
        }
        let firstTraceHit = list.hits.count, body = traceBody(in: card)
        let top = contentTop - 8, viewport = Rect(0, top, list.width, max(0, list.height - top))
        model.draw(
            id: "trace.waterfall", in: body, at: p.hintTime,
            horizontal: state.agents.traceHorizontal, progress: p.traceCollapse,
            focused: state.focusedValue, reducedMotion: p.reduceMotion, visibleIn: viewport,
            into: &list)
        clipAgentGroups(
            from: firstTraceHit, values: ["trace.waterfall.rows", "trace.waterfall.events"],
            into: &list)
        list.text(
            "Arrow keys inspect and expand spans · Shift-scroll pans the timeline", x,
            body.y + body.height + 16, width, size: 10, ink: .muted)
    }
    private static func clipAgentGroups(
        from first: Int, values: Set<String>, into list: inout DisplayList
    ) {
        let top = contentTop - 8, viewport = Rect(0, top, list.width, max(0, list.height - top))
        for index in first..<list.hits.count where values.contains(list.hits[index].value) {
            list.hits[index].rect = list.hits[index].rect.clipped(to: viewport)
        }
    }
}
