import StingRender
import Foundation
import OneShotUI

/// Exact LiveAgentRunDemo fixture. Source replay arrival times are independent
/// of visual visibility/reduced motion; every side effect is a typed host intent.
public struct UILibraryAgentRunState: Sendable {
    public enum Playback: String, Sendable { case recorded, streaming, replayed }
    public enum Effect: Sendable, Equatable {
        case sourceChanged(UIAgentRunFixtures.Source, generation: UInt64)
        case viewChanged(UIAgentRunView.Mode)
        case replayStarted(generation: UInt64)
        case replayCompleted(generation: UInt64)
        case selection(UIAgentRunView.Selection?)
        case focus(String)
        case announcement(String)
    }
    public enum Key: Sendable {
        case left, right, up, down, home, end, pageUp, pageDown, enter, space, escape
    }
    public static let prefix = "live-agent-run", speed = 2.0
    private static let caption =
        "One run from OpenTelemetry, AI SDK or LangGraph. Replay as a live stream at 2×."
    public private(set) var source: UIAgentRunFixtures.Source = .otel,
        playback: Playback = .recorded, generation: UInt64 = 0
    public private(set) var recorded: UIAgentRun, view: UIAgentRunView
    public private(set) var sourceTabs = UITabNavigation(
        ids: UIAgentRunFixtures.Source.allCases.map(\.rawValue), selectedID: "otel")
    public private(set) var viewTabs = UITabNavigation(
        ids: UIAgentRunView.Mode.allCases.map(\.rawValue), selectedID: "waterfall")
    public private(set) var lastTime = 0.0, visible = false, reducedMotion = false, coarse = false
    public private(set) var body = Rect(0, 0, 0, 0), panel = Rect(0, 0, 0, 0),
        sourceBounds = Rect(0, 0, 0, 0), viewBounds = Rect(0, 0, 0, 0),
        replayBounds = Rect(0, 0, 0, 0)
    public private(set) var statusText = "Recorded"
    private var replay: UIAgentRunReplay?, reducer = UIAgentRunReducer(), effects: [Effect] = [],
        heights: [String: Double] = [:]
    private var commands: [DrawCommand] = [], hits: [ControlRegion<ControlAction>] = []
    private var captionWidth = -1.0, descriptionLines: [String] = []
    private var replayGeneration: UInt64?, lastFocus: String?, lastHover: String?
    public init() {
        let run = UIAgentRunFixtures.run(.otel)
        recorded = run
        view = UIAgentRunView(
            run: run, subtitle: UIAgentRunFixtures.Source.otel.label, id: Self.prefix + ".run")
    }
    public var run: UIAgentRun { view.run }
    public var mode: UIAgentRunView.Mode { view.mode }
    public var isAnimating: Bool {
        visible && (view.isAnimating || sourceTabs.isAnimating || viewTabs.isAnimating)
    }
    public var nextDeadline: Double? {
        let arrivals = replay?.nextDeadlineMs.map { $0 / 1000 }
        let visual = isAnimating ? lastTime + (coarse ? 1.0 / 30 : 1.0 / 60) : nil
        return [
            arrivals, visual, view.nextDeadline, sourceTabs.nextDeadline, viewTabs.nextDeadline,
        ].compactMap { $0 }.min()
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    private var heightKey: String { source.rawValue + ":" + mode.rawValue }
    private func captionLines(width: Double) -> [String] {
        if captionWidth == width { return descriptionLines }
        return TextTypography.chunks(Self.caption, width: max(1, width), size: 11, mono: false).map(
            \.text)
    }
    private static func controlsOffset(captionLines: Int) -> Double {
        44 + Double(max(1, captionLines)) * 16 + 16
    }
    /// BODY is (card.x+20, card.y, card.width-40, card.height). The helper owns
    /// the title/description; controls follow its wrapped caption (at least y+76).
    /// Bottom padding is 20.
    /// Measuring never changes caches or starts playback.
    public func measure(width: Double, viewportWidth: Double, coarse: Bool) -> Double {
        guard width.isFinite, viewportWidth.isFinite, width > 0, viewportWidth >= 0 else {
            return 0
        }
        let controlHeight = width < 640 ? 132.0 : 92.0
        let full = UIAgentRunView.recommendedHeight(run: recorded, mode: mode, width: width)
        return Self.controlsOffset(captionLines: captionLines(width: width).count) + controlHeight
            + max(full, heights[heightKey] ?? 0) + 20
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.height >= 0, viewport.width >= 0,
            viewport.height >= 0
        else { return }
        lastTime = time
        self.body = body
        self.visible = available && body.clipped(to: viewport).height > 0
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        _ = advanceReplay(at: time, generation: generation)
        if captionWidth != body.width {
            descriptionLines = captionLines(width: body.width)
            captionWidth = body.width
        }
        let narrow = body.width < 640,
            controlsY = body.y + Self.controlsOffset(captionLines: descriptionLines.count),
            sourceWidth = narrow ? body.width : min(390, max(0, body.width - 320))
        sourceBounds = Rect(body.x, controlsY, sourceWidth, 36)
        replayBounds = Rect(
            body.x + max(0, body.width - 148), controlsY + (narrow ? 44 : 0), min(148, body.width),
            32)
        viewBounds = Rect(body.x, controlsY + (narrow ? 88 : 48), min(360, body.width), 36)
        let panelY = controlsY + (narrow ? 132 : 92),
            panelHeight = max(0, body.height - (panelY - body.y) - 20)
        panel = Rect(body.x, panelY, body.width, panelHeight)
        heights[heightKey] = max(heights[heightKey] ?? 0, view.recommendedHeight(width: body.width))
        sourceTabs.advance(
            at: time, visible: visible && !reducedMotion, reducedMotion: reducedMotion)
        viewTabs.advance(at: time, visible: visible && !reducedMotion, reducedMotion: reducedMotion)
        let sourceCell = max(0, (sourceBounds.width - 8) / 3), viewCell = viewBounds.width / 3
        sourceTabs.prepare(
            frames: (0..<3).map { Rect(4 + Double($0) * sourceCell, 4, sourceCell, 28) },
            viewportLength: sourceBounds.width, at: time)
        viewTabs.prepare(
            frames: (0..<3).map { Rect(Double($0) * viewCell, 0, viewCell, 36) },
            viewportLength: viewBounds.width, at: time)
        view.prepare(
            id: Self.prefix + ".run", in: panel, viewport: viewport, at: time, visible: visible,
            reducedMotion: reducedMotion, coarse: coarse)
        statusText =
            playback == .streaming
            ? "Streaming at 2×…" : playback == .replayed ? "Replayed" : "Recorded"
        var list = DrawingList<ControlAction>(width: body.width, height: body.height)
        let clip = body.clipped(to: viewport)
        if visible, clip.width > 0, clip.height > 0 {
            list.commands.append(.clip(clip))
            list.text("Live agent run", body.x, body.y + 18, body.width, size: 14)
            for (i, line) in descriptionLines.enumerated() {
                list.text(
                    line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
            }
            let group = ControlRegion<ControlAction>(
                sourceBounds, .choose, Self.prefix + ".sources", accessibilityLabel: "Source",
                accessibilityRole: .radioGroup)
            list.hits.append(group)
            let first = list.hits.count
            let position = sourceTabs.indicatorRect.map {
                sourceCell > 0 ? ($0.x - 4) / sourceCell : 0
            }
            UIControls.segments(
                UIAgentRunFixtures.Source.allCases.map(\.label),
                selected: UIAgentRunFixtures.Source.allCases.firstIndex(of: source) ?? 0,
                in: sourceBounds,
                values: UIAgentRunFixtures.Source.allCases.map {
                    Self.prefix + ".source." + $0.rawValue
                }, position: position, into: &list)
            for i in first..<list.hits.count {
                let option = UIAgentRunFixtures.Source.allCases[i - first]
                list.hits[i].accessibilityRole = .radio
                list.hits[i].accessibilityChecked = option == source
                list.hits[i].accessibilityParentID = Self.prefix + ".sources"
                list.hits[i].keyboardID = Self.prefix + ".sources"
            }
            let status = Rect(
                body.x + (narrow ? 0 : sourceWidth + 12), controlsY + (narrow ? 51 : 7),
                max(0, body.width - (narrow ? 160 : sourceWidth + 172)), 20)
            list.text(statusText, status.x, status.y, status.width, size: 11, ink: .muted)
            var statusHit = ControlRegion<ControlAction>(
                status, .choose, Self.prefix + ".status", accessibilityLabel: statusText,
                accessibilityRole: .staticText)
            statusHit.accessibilityOnly = true
            statusHit.accessibilityBusy = playback == .streaming
            list.hits.append(statusHit)
            UIControls.button(
                "▶ Replay as stream", in: replayBounds, state: .normal, action: .choose,
                value: Self.prefix + ".replay",
                accessibilityLabel: "Replay as stream at twice speed", into: &list)
            drawViewTabs(into: &list)
            list.commands.append(.unclip)
            var panelList = DrawingList<ControlAction>(width: panel.width, height: panel.height)
            view.draw(into: &panelList)
            UIFeedbackDrawing.append(
                panelList, dy: reducedMotion ? 0 : viewTabs.panelY,
                opacity: reducedMotion ? 1 : viewTabs.panelOpacity,
                clip: panel.clipped(to: viewport), into: &list)
        }
        commands = list.commands
        hits = list.hits.map {
            var hit = $0
            hit.rect = hit.rect.clipped(to: clip)
            return hit
        }
        collectViewEffects()
    }
    public func draw<L: ControlDrawing>(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard body == self.body else { return }
        list.commands.append(contentsOf: commands)
        list.hits.append(
            contentsOf: hits.map { h in
                var target = ControlRegion<L.Action>(
                    h.rect, .choose, h.value, accessibilityLabel: h.accessibilityLabel,
                    accessibilityChecked: h.accessibilityChecked)
                target.accessibilityRole = h.accessibilityRole.flatMap {
                    ControlRegion<L.Action>.AccessibilityRole(rawValue: $0.rawValue)
                }
                target.accessibilityParentID = h.accessibilityParentID
                target.accessibilityControlsID = h.accessibilityControlsID
                target.accessibilityOnly = h.accessibilityOnly
                target.accessibilityHidden = h.accessibilityHidden
                target.accessibilityBusy = h.accessibilityBusy
                target.accessibilityHelp = h.accessibilityHelp
                target.keyboardID = h.keyboardID
                target.accessibilityLevel = h.accessibilityLevel
                target.accessibilityValue = h.accessibilityValue
                target.accessibilityMinimum = h.accessibilityMinimum
                target.accessibilityMaximum = h.accessibilityMaximum
                target.accessibilityPressed = h.accessibilityPressed
                target.accessibilityURL = h.accessibilityURL
                target.accessibilityEnabled = h.accessibilityEnabled
                target.accessibilityActiveDescendantID = h.accessibilityActiveDescendantID
                target.accessibilityModal = h.accessibilityModal
                target.accessibilityPositionInSet = h.accessibilityPositionInSet
                target.accessibilitySetSize = h.accessibilitySetSize
                target.accessibilityMultiselectable = h.accessibilityMultiselectable
                target.accessibilityExpanded = h.accessibilityExpanded
                target.slider = h.slider
                return target
            })
        // Roving navigation state survives blur. Paint from this frame's host
        // focus, translating composite IDs to their selected leaf; never bake
        // a focus ring into the prepared source segment commands.
        let paintedFocus: String?
        if focused == Self.prefix + ".sources" {
            paintedFocus = Self.prefix + ".source." + source.rawValue
        } else if focused == Self.prefix + ".views" {
            paintedFocus = Self.prefix + ".view." + mode.rawValue
        } else {
            paintedFocus = focused
        }
        if let paintedFocus,
            let h = hits.first(where: { $0.value == paintedFocus || $0.keyboardID == paintedFocus }
            ), h.rect.width > 0, h.rect.height > 0
        {
            list.commands.append(.roundedStroke(h.rect.inset(1), 4, 1.5, .accent))
        }
    }
    private func drawViewTabs(into list: inout DrawingList<ControlAction>) {
        let width = viewBounds.width / 3
        var group = ControlRegion<ControlAction>(
            viewBounds, .choose, Self.prefix + ".views", accessibilityLabel: "View",
            accessibilityRole: .group)
        group.accessibilityOnly = true
        list.hits.append(group)
        for (i, option) in UIAgentRunView.Mode.allCases.enumerated() {
            let rect = Rect(viewBounds.x + Double(i) * width, viewBounds.y, width, 36),
                selected = option == mode
            list.commands.append(
                .centerText(rect, option.label, 12, selected ? .text : .muted, false))
            var hit = ControlRegion<ControlAction>(
                rect, .choose, Self.prefix + ".view." + option.rawValue,
                accessibilityLabel: option.label, accessibilityRole: .tab,
                accessibilityChecked: selected)
            hit.accessibilityParentID = Self.prefix + ".views"
            hit.accessibilityControlsID = Self.prefix + ".run"
            hit.keyboardID = Self.prefix + ".views"
            list.hits.append(hit)
        }
        if let indicator = viewTabs.indicatorRect {
            list.commands.append(
                .rounded(
                    Rect(
                        viewBounds.x + indicator.x + 8, viewBounds.y + 33,
                        max(0, indicator.width - 16), 2), 1, .accent))
        }
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        if value == Self.prefix + ".replay" { return beginReplay(at: time) }
        if value.hasPrefix(Self.prefix + ".source."),
            let next = UIAgentRunFixtures.Source(
                rawValue: String(value.dropFirst((Self.prefix + ".source.").count)))
        {
            return setSource(next, at: time)
        }
        if value.hasPrefix(Self.prefix + ".view."),
            let next = UIAgentRunView.Mode(
                rawValue: String(value.dropFirst((Self.prefix + ".view.").count)))
        {
            return setView(next, at: time)
        }
        let handled = view.activate(value, at: time)
        if handled { lastTime = time }
        return handled
    }
    @discardableResult public mutating func setSource(
        _ next: UIAgentRunFixtures.Source, at time: Double
    ) -> Bool {
        guard accepts(time), next != source else { return false }
        cancelReplay()
        generation &+= 1
        source = next
        lastTime = time
        playback = .recorded
        recorded = UIAgentRunFixtures.run(next)
        let mode = view.mode
        view = UIAgentRunView(
            run: recorded, mode: mode, subtitle: next.label, id: Self.prefix + ".run")
        _ = sourceTabs.select(next.rawValue, at: time)
        effects.append(.sourceChanged(next, generation: generation))
        effects.append(.announcement(next.label + ", recorded run"))
        return true
    }
    @discardableResult public mutating func setView(_ next: UIAgentRunView.Mode, at time: Double)
        -> Bool
    {
        guard accepts(time) else { return false }
        let changed = view.setMode(next, at: time)
        if changed {
            lastTime = time
            _ = viewTabs.select(next.rawValue, at: time)
            effects.append(.viewChanged(next))
        }
        return changed
    }
    @discardableResult public mutating func beginReplay(at time: Double) -> Bool {
        guard accepts(time), (time * 1000).isFinite else { return false }
        cancelReplay()
        generation &+= 1
        replayGeneration = generation
        lastTime = time
        reducer.reset()
        replay = UIAgentRunReplay(
            source: recorded, speed: Self.speed, rebase: true, nowMs: time * 1000)
        playback = .streaming
        effects.append(.replayStarted(generation: generation))
        effects.append(.announcement("Streaming at 2×"))
        _ = advanceReplay(at: time, generation: generation)
        return true
    }
    private mutating func cancelReplay() {
        replay?.cancel()
        replay = nil
        replayGeneration = nil
        reducer.reset()
    }
    /// Explicit generation protects a host that delivers a previously queued
    /// tick after Replay or source replacement. Stale deliveries do nothing.
    @discardableResult public mutating func advanceReplay(
        at time: Double, generation expected: UInt64
    ) -> Bool {
        guard accepts(time), (time * 1000).isFinite, expected == generation,
            replayGeneration == expected, var replay
        else { return false }
        let updates = replay.advance(nowMs: time * 1000)
        self.replay = replay
        lastTime = time
        if !updates.isEmpty {
            reducer.apply(updates, nowMs: time * 1000)
            if let run = reducer.run { view.replace(run: run, subtitle: source.label, at: time) }
        }
        if replay.isFinished {
            self.replay = nil
            replayGeneration = nil
            playback = .replayed
            effects.append(.replayCompleted(generation: expected))
            effects.append(.announcement("Replayed"))
        }
        return !updates.isEmpty
    }
    @discardableResult public mutating func key(
        _ key: Key, focused: String?, at time: Double, alt: Bool = false, control: Bool = false,
        meta: Bool = false, isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), !alt, !control, !meta, !isEditing, !isComposing else { return false }
        lastTime = time
        let sources =
            focused == Self.prefix + ".sources"
            || focused?.hasPrefix(Self.prefix + ".source.") == true
        let views =
            focused == Self.prefix + ".views" || focused?.hasPrefix(Self.prefix + ".view.") == true
        if sources || views {
            let nav: UITabNavigation.Key
            switch key {
            case .left: nav = .left
            case .right: nav = .right
            case .home: nav = .home
            case .end: nav = .end
            case .enter: nav = .enter
            case .space: nav = .space
            default: return false
            }
            if sources {
                let handled = sourceTabs.key(nav, at: time)
                if let value = sourceTabs.selectedID,
                    let next = UIAgentRunFixtures.Source(rawValue: value)
                {
                    _ = setSource(next, at: time)
                }
                if let id = sourceTabs.focusedID {
                    effects.append(.focus(Self.prefix + ".source." + id))
                }
                return handled
            }
            let handled = viewTabs.key(nav, at: time)
            if let value = viewTabs.selectedID, let next = UIAgentRunView.Mode(rawValue: value) {
                _ = setView(next, at: time)
            }
            if let id = viewTabs.focusedID { effects.append(.focus(Self.prefix + ".view." + id)) }
            return handled
        }
        if focused == Self.prefix + ".replay", key == .enter || key == .space {
            return beginReplay(at: time)
        }
        guard focused?.hasPrefix(Self.prefix + ".run") == true else { return false }
        if key == .escape { return view.select(nil, at: time) }
        let traceKey: UITraceKey
        switch key {
        case .left: traceKey = .left
        case .right: traceKey = .right
        case .up: traceKey = .up
        case .down: traceKey = .down
        case .home: traceKey = .home
        case .end: traceKey = .end
        case .pageUp: traceKey = .pageUp
        case .pageDown: traceKey = .pageDown
        case .enter, .space: traceKey = .activate
        case .escape: return false
        }
        return view.key(traceKey, at: time, events: focused?.hasSuffix(".events") == true)
    }
    @discardableResult public mutating func pointer(_ value: String?, at time: Double) -> Bool {
        guard accepts(time), visible || value == nil else { return false }
        lastTime = time
        lastHover = value
        return view.pointer(value, at: time)
    }
    @discardableResult public mutating func scroll(
        by delta: Double, horizontal: Double = 0, atX x: Double, y: Double, at time: Double
    ) -> Bool {
        scrollResult(by: delta, horizontal: horizontal, atX: x, y: y, at: time).handled
    }
    public mutating func scrollResult(
        by delta: Double, horizontal: Double = 0, atX x: Double, y: Double, at time: Double
    ) -> UIAgentRunView.ScrollResult {
        guard accepts(time), [delta, horizontal, x, y].allSatisfy(\.isFinite), visible,
            panel.contains(x, y)
        else {
            return .init(
                remainderVertical: delta.isFinite ? delta : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        }
        lastTime = time
        let table = mode == .transit && view.tableBounds.contains(x, y)
        // The map owns horizontal panning. Vertical wheel input outside the
        // trace table belongs to the gallery, not to its hidden six-row list.
        if mode == .transit, !table {
            let horizontalResult = view.scrollResult(
                by: 0, horizontal: horizontal, table: false, at: time)
            return .init(
                consumedHorizontal: horizontalResult.consumedHorizontal, remainderVertical: delta,
                remainderHorizontal: horizontalResult.remainderHorizontal)
        }
        return view.scrollResult(by: delta, horizontal: horizontal, table: table, at: time)
    }
    private mutating func collectViewEffects() {
        for effect in view.takeEffects() {
            switch effect {
            case .selected(let selected): effects.append(.selection(selected))
            case .focus(let id): effects.append(.focus(id))
            case .announcement(let message): effects.append(.announcement(message))
            }
        }
    }
    public mutating func takeEffects() -> [Effect] {
        collectViewEffects()
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
}
