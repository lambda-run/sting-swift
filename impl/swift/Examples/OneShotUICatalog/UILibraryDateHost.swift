import StingAppKit
#if os(macOS)
    import AppKit
    @testable import OneShotUI
    import OneShotUIAppKit
    import StingRender
    import OneShotUICatalogSupport

    /// App-only ownership of the gallery's real date text clients. Preparation,
    /// clocks, drawing and event monitors remain with the gallery window.
    @MainActor final class UILibraryDateHost {
        struct Hooks {
            var clock: () -> Double
            var read: () -> UILibraryDatePortsState
            var write: (UILibraryDatePortsState) -> Void
            var focusedID: () -> String?
            var setFocused: (String?) -> Void
            var focusCanvas: (String) -> Bool
            var reveal: (OneShotUI.Rect) -> Void
            var invalidate: () -> Void
            var navigate: (Bool) -> Void
            var announce: ((String) -> Void)? = nil
        }
        private enum Owner: String, CaseIterable {
            case date = "dates.typed.date"
            case time = "dates.typed.time"
            case main = "inputs.zoned.field"
            case footer = "inputs.zoned.time"
            case inlineFrom = "dates.inline.from"
            case inlineTo = "dates.inline.to"
        }
        private struct FocusRequest {
            var id: String
            var selectAll: Bool
        }
        private struct Placement {
            var rect: OneShotUI.Rect
            var alpha = 1.0, scale = 1.0
            var transform: ((OneShotUI.Rect) -> OneShotUI.Rect)?
        }
        private weak var canvas: SurfaceCanvas?
        private let hooks: Hooks
        private var adapters: [Owner: NativeDateSegments] = [:]
        private let zone: NativeTextInput
        private var bodies: [Int: OneShotUI.Rect] = [:]
        private var viewport = OneShotUI.Rect(0, 0, 0, 0)
        private var placements: [Owner: Placement] = [:]
        private var available = false, removed = false, applying = false, placing = false,
            synchronizing = false
        private var pending: [FocusRequest] = []
        private var observed: [(Owner, String, UIDateSegments.Segment)] = []
        private var lostFocus: Set<Owner> = []
        private var pendingZoneBlur = false
        private var hovered: String?
        private var inlineCapture = false, inlineDownDay: UICalendarDate?
        private var frameTime = 0.0
        private var ink: (Ink) -> Ink = { $0 }
        private static let zoneID = "inputs.zoned.zone.input"
        private func eventTime() -> Double { synchronizing ? frameTime : hooks.clock() }
        private func ownerVisible(_ body: OneShotUI.Rect) -> Bool {
            body.clipped(to: viewport).height > 0 && body.clipped(to: viewport).width > 0
        }

        init(in canvas: SurfaceCanvas, hooks: Hooks) {
            self.canvas = canvas
            self.hooks = hooks
            zone = NativeTextInput(
                in: canvas, id: Self.zoneID, label: "Time zone", placeholder: "Search time zones")
            for owner in Owner.allCases {
                let adapter = NativeDateSegments(
                    in: canvas, id: owner.rawValue,
                    label: owner == .date || owner == .inlineFrom
                        ? "Date"
                        : owner == .inlineTo
                            ? "To date"
                            : owner == .time || owner == .footer ? "Time" : "Kick-off call")
                adapters[owner] = adapter
                adapter.insert = { [weak self] text, segment, marked in
                    guard let self, !self.applying, !marked else { return }
                    _ = self.edit(owner) { $0.input(text, in: segment, at: $1) }
                }
                adapter.paste = { [weak self] text, _ in
                    guard let self, !self.applying else { return }
                    if owner == .main {
                        let now = self.eventTime()
                        var state = self.hooks.read()
                        state.zoned.perform(at: now) { _ = ($0.paste(text, at: now)) }
                        _ = self.commit(state, at: now)
                    } else {
                        _ = self.edit(owner) { $0.paste(text, at: $1) }
                    }
                }
                adapter.key = { [weak self] key, segment, modifiers, marked in
                    guard let self, !self.applying, !marked else { return false }
                    return self.edit(owner) {
                        $0.key(key, in: segment, at: $1, modifiers: modifiers, isComposing: marked)
                    }
                }
                adapter.focusChanged = { [weak self] segment in
                    self?.nativeFocus(owner, segment: segment)
                }
                adapter.navigate = { [weak self] _, backward in
                    guard let self, !self.applying else { return }
                    self.hooks.navigate(backward)
                }
                adapter.nativeValueChanged = { [weak self] text, segment, marked in
                    guard let self, !self.applying, !marked else { return }
                    if self.placing {
                        self.observed.append((owner, text, segment))
                    } else {
                        self.reconcile(owner, text: text, segment: segment)
                    }
                }
                adapter.compositionChanged = { [weak self] _, _ in self?.hooks.invalidate() }
            }
            zone.changed = { [weak self] in self?.zoneChanged() }
            zone.focusChanged = { [weak self] focused in self?.zoneFocus(focused) }
            zone.command = { [weak self] selector in self?.zoneCommand(selector) ?? false }
        }
        var nativeViews: [NSView] {
            Owner.allCases.flatMap { adapters[$0]?.nativeViews ?? [] } + [zone.field]
        }
        func isNativeID(_ id: String) -> Bool { id == Self.zoneID || nativeTarget(id) != nil }
        private func nativeTarget(_ id: String) -> (Owner, UIDateSegments.Segment)? {
            for owner in Owner.allCases {
                let prefix = owner.rawValue + "."
                if id.hasPrefix(prefix),
                    let segment = UIDateSegments.Segment(
                        rawValue: String(id.dropFirst(prefix.count)))
                {
                    return (owner, segment)
                }
            }
            return nil
        }
        private func model(_ owner: Owner, in state: UILibraryDatePortsState) -> UIDateSegments {
            switch owner {
            case .date: return state.typed.model(.date)
            case .time: return state.typed.model(.time)
            case .main: return state.zoned.model.segments
            case .footer: return state.zoned.model.timeSegments
            case .inlineFrom: return state.inline.nativeModel(.from)
            case .inlineTo: return state.inline.nativeModel(.to)
            }
        }
        /// Apply native validation/undo before publishing the corresponding value-copy.
        @discardableResult private func edit(
            _ owner: Owner, allowUnavailable: Bool = false,
            _ action: (inout UIDateSegments, Double) -> UIDateSegments.Event
        ) -> Bool {
            guard !removed, (available || allowUnavailable) else { return false }
            let now = eventTime()
            var state = hooks.read(), event = UIDateSegments.Event()
            var native: [Owner: [UIDateSegments.Effect]] = [:]
            switch owner {
            case .date, .time:
                native[owner] = state.typed.edit(owner == .date ? .date : .time, at: now) { value in
                    event = action(&value, now)
                    return event
                }
            case .inlineFrom, .inlineTo:
                native[owner] = state.inline.edit(owner == .inlineFrom ? .from : .to, at: now) {
                    value in
                    event = action(&value, now)
                    return event
                }
            case .main:
                state.zoned.perform(at: now) { model in
                    _ = model.editField(at: now) { value in
                        event = action(&value, now)
                        return event
                    }
                }
            case .footer:
                state.zoned.perform(at: now) { model in
                    _ = model.editTime(at: now) { value in
                        event = action(&value, now)
                        return event
                    }
                }
            }
            guard event.handled else { return false }
            // A validation veto still consumes the semantic command. Falling through
            // would let AppKit perform a second, unrelated text edit.
            _ = commit(state, at: now, native: native)
            return true
        }
        @discardableResult private func commit(
            _ proposed: UILibraryDatePortsState, at now: Double,
            native initial: [Owner: [UIDateSegments.Effect]] = [:], restore: Bool = true
        ) -> Bool {
            guard !removed, now.isFinite else { return false }
            var state = proposed, native = initial, focus: [FocusRequest] = [],
                announcements: [String] = []
            var nextInlineCapture: Bool?
            for effect in state.constraints.takeEffects() {
                if case .focus(let target) = effect {
                    focus.append(.init(id: state.constraints.focusID(target), selectAll: true))
                }
            }
            for effect in state.typed.takeCalendarEffects() {
                if case .focus(let target) = effect {
                    focus.append(
                        .init(
                            id: state.typed.calendar.id(for: target, id: "dates.typed.calendar"),
                            selectAll: true))
                }
            }
            for effect in state.zoned.takeEffects() {
                switch effect {
                case .segment(let effect): native[.main, default: []].append(effect)
                case .timeSegment(let effect): native[.footer, default: []].append(effect)
                case .calendar(.focus(let target)):
                    focus.append(
                        .init(
                            id: state.zoned.model.calendar.id(
                                for: target, id: "inputs.zoned.calendar"), selectAll: true))
                case .focusTrigger:
                    if restore { focus.append(.init(id: "inputs.zoned.trigger", selectAll: true)) }
                case .restoreTriggerIfPopupFocused:
                    if restore, let id = hooks.focusedID(), isZonedPopupID(id) {
                        focus.append(.init(id: "inputs.zoned.trigger", selectAll: true))
                    }
                case .zone(.focusInput(let all)):
                    focus.append(.init(id: Self.zoneID, selectAll: all))
                default: break
                }
            }
            for effect in state.inline.takeEffects() {
                switch effect {
                case .calendar(.focus(let target)):
                    focus.append(
                        .init(
                            id: state.inline.model.calendar.id(
                                for: target, id: "dates.inline.calendar"), selectAll: true))
                case .calendar(.capturePointer(let captured)): nextInlineCapture = captured
                case .focusMode(let mode):
                    focus.append(.init(id: "dates.inline.mode." + mode.rawValue, selectAll: true))
                case .announce(let text): announcements.append(text)
                default: break
                }
            }
            let changedOwners = native.filter { entry in
                entry.value.contains {
                    if case .edit = $0 { return true }
                    return false
                }
            }
            // Each source action edits one native owner. Reject an unexpected batch
            // rather than partially committing two independently validated editors.
            guard changedOwners.count <= 1 else { return false }
            applying = true
            defer { applying = false }
            for owner in Owner.allCases {
                let effects = native[owner] ?? []
                let edits = effects.filter {
                    if case .edit = $0 { return true }
                    return false
                }
                if !edits.isEmpty,
                    adapters[owner]?.apply(.init(handled: true, effects: edits)) != true
                {
                    return false
                }
                for effect in effects {
                    if case .focus(let segment, let all) = effect {
                        focus.append(
                            .init(id: owner.rawValue + "." + segment.rawValue, selectAll: all))
                    }
                }
            }
            let previous = hooks.read().constraints.announcement
            hooks.write(state)
            if let nextInlineCapture {
                inlineCapture = nextInlineCapture
                if !nextInlineCapture { inlineDownDay = nil }
            }
            for text in announcements { hooks.announce?(text) }
            if !state.constraints.announcement.isEmpty, state.constraints.announcement != previous {
                hooks.announce?(state.constraints.announcement)
            }
            pending.append(contentsOf: focus)
            hooks.invalidate()
            return true
        }
        private func nativeFocus(_ owner: Owner, segment: UIDateSegments.Segment?) {
            guard !removed, !applying else { return }
            if !placing, segment != nil { pending.removeAll(keepingCapacity: true) }
            if placing {
                if segment == nil { lostFocus.insert(owner) }
                return
            }
            _ = edit(owner, allowUnavailable: segment == nil) { $0.focus(segment, at: $1) }
            if let segment {
                hooks.setFocused(owner.rawValue + "." + segment.rawValue)
            } else if hooks.focusedID()?.hasPrefix(owner.rawValue + ".") == true {
                hooks.setFocused(nil)
            }
        }
        /// NSTextView undo/composition reports the complete value, unlike insertText.
        /// Rebuild the shared digit buffer, then publish one model change.
        private func reconcile(_ owner: Owner, text: String, segment: UIDateSegments.Segment) {
            guard !removed else { return }
            _ = edit(owner, allowUnavailable: true) { value, now in
                value.reconcile(text, in: segment, at: now)
            }
        }

        /// Consume prepared geometry only; never prepares cards or samples animation
        /// a second time. The window supplies its captured frame timestamp.
        func synchronize(
            bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, at now: Double? = nil,
            available: Bool, resolveInk: @escaping (Ink) -> Ink
        ) {
            guard !removed else { return }
            self.bodies = bodies
            self.viewport = viewport
            self.available = available
            ink = resolveInk
            let state = hooks.read()
            frameTime =
                now
                ?? max(
                    state.constraints.lastTime, state.typed.lastTime, state.zoned.model.lastTime,
                    state.inline.model.lastTime)
            synchronizing = true
            defer { synchronizing = false }
            placements.removeAll(keepingCapacity: true)
            if available, let body = bodies[122], let g = state.typed.layout(in: body) {
                placements[.date] = .init(rect: g.dateField)
                placements[.time] = .init(rect: g.timeField)
            }
            if available, let body = bodies[155] {
                for field in state.inline.nativeFields(in: body) {
                    let owner: Owner = field.owner == .from ? .inlineFrom : .inlineTo,
                        dx = field.offsetX
                    placements[owner] = .init(
                        rect: field.bounds, alpha: field.opacity,
                        transform: { r in .init(r.x + dx, r.y, r.width, r.height) })
                    adapters[owner]?.nativeViews.first?.setAccessibilityLabel(field.label)
                }
            }
            var zoneRect: OneShotUI.Rect?
            if available, let body = bodies[123],
                let g = state.zoned.model.layout(in: state.zoned.pickerBounds(in: body))
            {
                placements[.main] = .init(rect: g.field)
                zoneRect = g.zone
                if ownerVisible(body), state.zoned.model.open,
                    let popup = state.zoned.popup(in: body, viewport: viewport)
                {
                    placements[.footer] = .init(
                        rect: popup.timeField, alpha: popup.opacity, scale: popup.scale,
                        transform: popup.presentation)
                }
            }
            placing = true
            let empty = OneShotUI.Rect(0, 0, 0, 0)
            for owner in Owner.allCases {
                guard let adapter = adapters[owner] else { continue }
                let p = placements[owner].flatMap { placement in
                    let rect = placement.transform?(placement.rect) ?? placement.rect
                    let visible = rect.clipped(to: viewport)
                    return visible.width > 0 && visible.height > 0 ? placement : nil
                }
                // Keep the model and reveal targets current. A hidden native
                // editor only needs a placement pass when it becomes visible.
                guard p != nil || adapter.nativeViews.contains(where: { !$0.isHidden }) else {
                    continue
                }
                adapter.synchronize(
                    model(owner, in: state), in: p?.rect ?? empty,
                    viewport: p == nil ? empty : viewport, resolveInk: resolveInk,
                    alpha: p?.alpha ?? 1, fontScale: p?.scale ?? 1, transform: p?.transform)
            }
            if let bounds = zoneRect,
                let p = state.zoned.model.zonePicker.inputPresentation(in: bounds)
            {
                zone.field.isEnabled = !state.zoned.model.zonePicker.disabled
                zone.field.isEditable = !state.zoned.model.zonePicker.readOnly
                zone.place(
                    p.editor, font: p.fontSize, ink: resolveInk(.text),
                    hidden: p.editor.width <= 0 || p.editor.height <= 0
                        || !viewport.contains(p.editor))
                if !pendingZoneBlur { zone.synchronize(state.zoned.model.zonePicker.text) }
            } else {
                zone.place(.init(0, 0, 0, 0), font: 13, ink: resolveInk(.text), hidden: true)
            }
            placing = false
            let edits = observed
            observed.removeAll(keepingCapacity: true)
            for (owner, text, segment) in edits { reconcile(owner, text: text, segment: segment) }
            let lost = lostFocus
            lostFocus.removeAll(keepingCapacity: true)
            for owner in lost where adapters[owner]?.focusedSegment == nil {
                nativeFocus(owner, segment: nil)
            }
            if pendingZoneBlur {
                pendingZoneBlur = false
                zoneFocus(false)
            }
            // Drain preparation-produced focus only at the same captured clock.
            _ = drainPreparedEffects(at: frameTime)
            dispatchFocus()
        }
        private func drainPreparedEffects(at now: Double) -> Bool {
            var state = hooks.read()
            // Avoid a write/invalidation on every idle frame.
            let c = state.constraints.takeEffects(), t = state.typed.takeCalendarEffects(),
                z = state.zoned.takeEffects(), i = state.inline.takeEffects()
            guard !c.isEmpty || !t.isEmpty || !z.isEmpty || !i.isEmpty else { return false }
            var requests: [FocusRequest] = []
            for e in c {
                if case .focus(let f) = e {
                    requests.append(.init(id: state.constraints.focusID(f), selectAll: true))
                }
            }
            for e in t {
                if case .focus(let f) = e {
                    requests.append(
                        .init(
                            id: state.typed.calendar.id(for: f, id: "dates.typed.calendar"),
                            selectAll: true))
                }
            }
            for e in z {
                switch e {
                case .calendar(.focus(let f)):
                    requests.append(
                        .init(
                            id: state.zoned.model.calendar.id(for: f, id: "inputs.zoned.calendar"),
                            selectAll: true))
                case .focusTrigger:
                    requests.append(.init(id: "inputs.zoned.trigger", selectAll: true))
                case .zone(.focusInput(let all)):
                    requests.append(.init(id: Self.zoneID, selectAll: all))
                default: break
                }
            }
            for e in i {
                switch e {
                case .calendar(.focus(let f)):
                    requests.append(
                        .init(
                            id: state.inline.model.calendar.id(for: f, id: "dates.inline.calendar"),
                            selectAll: true))
                case .calendar(.capturePointer(let captured)): inlineCapture = captured
                case .focusMode(let mode):
                    requests.append(
                        .init(id: "dates.inline.mode." + mode.rawValue, selectAll: true))
                case .announce(let text): hooks.announce?(text)
                default: break
                }
            }
            hooks.write(state)
            pending.append(contentsOf: requests)
            return true
        }
        private func dispatchFocus() {
            guard available, !placing, !removed,
                !adapters.values.contains(where: { $0.isComposing }), !zone.isComposing
            else { return }
            guard let request = pending.last else { return }
            pending.removeAll(keepingCapacity: true)
            if let (owner, segment) = nativeTarget(request.id) {
                guard let p = placements[owner], let adapter = adapters[owner] else {
                    pending = [request]
                    return
                }
                let state = hooks.read(), m = model(owner, in: state)
                guard m.shown.contains(segment), !m.disabled else { return }
                if let r = m.nativeEditors(id: owner.rawValue, in: p.rect).first(where: {
                    $0.segment == segment
                })?.frame {
                    hooks.reveal(p.transform?(r) ?? r)
                }
                applying = true
                adapter.focus(segment, selectAll: request.selectAll)
                applying = false
                if adapter.focusedSegment == segment {
                    hooks.setFocused(request.id)
                } else {
                    pending = [request]
                }
            } else if request.id == Self.zoneID {
                hooks.reveal(
                    .init(
                        zone.field.frame.origin.x, zone.field.frame.origin.y,
                        zone.field.frame.width, zone.field.frame.height))
                applying = true
                zone.focus()
                if request.selectAll { zone.editor?.selectAll(nil) }
                applying = false
                if zone.focused { hooks.setFocused(request.id) } else { pending = [request] }
            } else {
                if let rect = focusRect(request.id, in: hooks.read()) { hooks.reveal(rect) }
                if !hooks.focusCanvas(request.id) { pending = [request] }
            }
        }
        private func focusCanvas(_ id: String) -> Bool {
            guard hooks.focusCanvas(id) else {
                pending = [.init(id: id, selectAll: false)]
                return false
            }
            return true
        }
        @discardableResult func focus(_ id: String) -> Bool {
            guard available, !removed else { return false }
            pending.removeAll(keepingCapacity: true)
            if let (owner, segment) = nativeTarget(id) {
                guard model(owner, in: hooks.read()).shown.contains(segment) else { return false }
                let result = edit(owner) { $0.focus(segment, at: $1) }
                dispatchFocus()
                return result && hooks.focusedID() == id
            }
            let now = eventTime()
            var state = hooks.read(), accepted = false
            if id == Self.zoneID {
                state.zoned.perform(at: now) { model in
                    let instant = model.referenceInstant
                    model.zoneAction(at: now) { $0.focus(at: now, instant: instant) }
                }
                accepted = true
            } else if id == "dates.constraints.delivery" || id == "dates.constraints.delivery.today"
                || id == "dates.constraints.delivery.clear"
            {
                return focusCanvas(id)
            } else if id.hasPrefix("dates.inline.") {
                if id.hasPrefix("dates.inline.mode.") || id == "dates.inline.clear" {
                    return focusCanvas(id)
                }
                accepted = state.inline.focus(id, at: now)
            } else if id.hasPrefix("dates.constraints.") {
                accepted = state.constraints.focus(id, at: now)
            } else if let control = state.typed.calendar.control(
                for: id, id: "dates.typed.calendar")
            {
                state.typed.editCalendar(at: now) { _ = ($0.focus(control, at: now)) }
                accepted = true
            } else if let control = state.zoned.model.calendar.control(
                for: id, id: "inputs.zoned.calendar")
            {
                state.zoned.perform(at: now) {
                    _ = ($0.calendarAction(at: now) { $0.focus(control, at: now) })
                }
                accepted = true
            } else if id == "inputs.zoned.trigger" || id == "inputs.zoned.done"
                || id.hasPrefix("dates.typed.clock.")
            {
                return focusCanvas(id)
            }
            guard accepted else {
                if adapters.values.contains(where: { $0.focusedSegment != nil }) || zone.focused {
                    _ = hooks.focusCanvas(id)
                }
                return false
            }
            _ = commit(state, at: now)
            dispatchFocus()
            return hooks.focusedID() == id
        }
        @discardableResult func activate(_ id: String, modifiers: UICompositeModifiers = []) -> Bool
        {
            guard available, !removed, !modifiers.reservesNavigation else { return false }
            if isNativeID(id) { return focus(id) }
            if let owner = Owner.allCases.first(where: { id == $0.rawValue + ".padding" }) {
                let handled = edit(owner) { $0.focusFirstEmpty(at: $1) }
                dispatchFocus()
                return handled
            }
            if id == "inputs.zoned.zone.focus" { return focus(Self.zoneID) }
            if id.hasPrefix("dates.constraints.") || id.hasPrefix("dates.typed.")
                || id.hasPrefix("dates.inline.") || id == "inputs.zoned.trigger"
                || id == "inputs.zoned.done" || id.hasPrefix("inputs.zoned.calendar.")
            {
                guard hooks.focusCanvas(id) else { return true }
            }
            let now = eventTime()
            var state = hooks.read(), accepted = false
            if id.hasPrefix("dates.inline.calendar.day."), inlineCapture { return true }
            if id.hasPrefix("dates.inline.") {
                accepted = state.inline.activate(id, shift: modifiers.contains(.shift), at: now)
            } else if id.hasPrefix("dates.constraints.") {
                accepted = state.constraints.activate(
                    id, shift: modifiers.contains(.shift), at: now)
            } else if id.hasPrefix("dates.typed.") {
                accepted = state.typed.activate(id, at: now, shift: modifiers.contains(.shift))
            } else if id == "inputs.zoned.trigger" {
                state.zoned.perform(at: now) { $0.setOpen(!$0.open, at: now) }
                accepted = true
            } else if id == "inputs.zoned.done" {
                state.zoned.perform(at: now) { $0.dismiss(.done, at: now) }
                accepted = true
            } else if let control = state.zoned.model.calendar.control(
                for: id, id: "inputs.zoned.calendar")
            {
                state.zoned.perform(at: now) {
                    accepted = $0.calendarAction(at: now) {
                        $0.activate(control, shift: modifiers.contains(.shift), at: now)
                    }
                }
            } else if id.hasPrefix("inputs.zoned.zone.option."),
                let index = Int(id.dropFirst("inputs.zoned.zone.option.".count))
            {
                state.zoned.perform(at: now) {
                    $0.zoneAction(at: now) { accepted = $0.pick(index, at: now) }
                }
            }
            guard accepted else { return false }
            _ = commit(state, at: now)
            if id.hasPrefix("inputs.zoned.zone.option.") {
                pending.append(.init(id: Self.zoneID, selectAll: false))
            }
            dispatchFocus()
            return true
        }
        func key(_ event: NSEvent) -> Bool {
            guard available, !removed, event.type == .keyDown else { return false }
            let mods = UICompositeModifiers(event.modifierFlags), code = event.keyCode
            if zone.focused { return false }  // genuine field's command callback owns this
            if let owner = Owner.allCases.first(where: { adapters[$0]?.focusedSegment != nil }) {
                guard adapters[owner]?.isComposing != true else { return false }
                if owner == .main, code == 125, mods.contains(.option),
                    mods.intersection([.command, .control]).isEmpty
                {
                    let now = eventTime()
                    var state = hooks.read()
                    state.zoned.perform(at: now) { $0.setOpen(true, at: now) }
                    _ = commit(state, at: now)
                    dispatchFocus()
                    return true
                }
                if code == 53, hooks.read().zoned.model.open, (owner == .main || owner == .footer) {
                    closeZoned(escape: true)
                    return true
                }
                // Ordinary segment keys, including Return, belong to NSTextView.
                return false
            }
            guard !mods.reservesNavigation, let id = hooks.focusedID() else { return false }
            guard
                let key = Self.calendarKey(
                    code, shift: mods.contains(.shift),
                    characters: event.charactersIgnoringModifiers)
            else { return false }
            if key == .tab || key == .backtab { return false }  // aggregate splices portal stops after their trigger
            let now = eventTime()
            var state = hooks.read(), handled = false
            if id.hasPrefix("dates.inline.") {
                handled = state.inline.key(key, from: id, shift: mods.contains(.shift), at: now)
            } else if id.hasPrefix("dates.constraints.") {
                handled = state.constraints.key(
                    key, from: id, shift: mods.contains(.shift), at: now)
            } else if let control = state.typed.calendar.control(
                for: id, id: "dates.typed.calendar")
            {
                handled = state.typed.calendarKey(
                    key, from: control, shift: mods.contains(.shift), at: now)
            } else if id.hasPrefix("dates.typed.clock."), let composite = Self.compositeKey(key) {
                if let target = state.typed.clockKey(composite, at: now, modifiers: mods) {
                    pending.append(.init(id: target, selectAll: true))
                    handled = true
                }
            } else if id == "inputs.zoned.trigger", key == .enter || key == .space {
                return activate(id, modifiers: mods)
            } else if isZonedPopupID(id), key == .escape,
                state.zoned.model.calendar.quickPicker == nil
            {
                closeZoned(escape: true)
                return true
            } else if id == "inputs.zoned.done", key == .enter || key == .space {
                return activate(id, modifiers: mods)
            } else if let control = state.zoned.model.calendar.control(
                for: id, id: "inputs.zoned.calendar")
            {
                state.zoned.perform(at: now) {
                    handled = $0.calendarAction(at: now) {
                        $0.key(key, from: control, shift: mods.contains(.shift), at: now)
                    }
                }
            }
            guard handled else { return false }
            _ = commit(state, at: now)
            dispatchFocus()
            return true
        }
        private func closeZoned(escape: Bool, restore: Bool = true) {
            let now = eventTime()
            var state = hooks.read()
            state.zoned.perform(at: now) { $0.dismiss(escape ? .escape : .outside, at: now) }
            _ = commit(state, at: now, restore: restore)
            dispatchFocus()
        }
        private func zoneChanged() {
            guard !applying, !removed, available else { return }
            let now = eventTime(), text = zone.text, marked = zone.isComposing
            var state = hooks.read()
            state.zoned.perform(at: now) { model in
                let instant = model.referenceInstant
                model.zoneAction(at: now) {
                    $0.input(text, isComposing: marked, at: now, instant: instant)
                }
            }
            _ = commit(state, at: now)
        }
        private func zoneFocus(_ focused: Bool) {
            guard !applying, !removed else { return }
            if placing {
                if !focused { pendingZoneBlur = true }
                return
            }
            let now = eventTime()
            var state = hooks.read()
            state.zoned.perform(at: now) { model in
                let instant = model.referenceInstant
                model.zoneAction(at: now) {
                    if focused { $0.focus(at: now, instant: instant) } else { $0.blur(at: now) }
                }
            }
            _ = commit(state, at: now, restore: false)
            if focused {
                hooks.setFocused(Self.zoneID)
            } else if hooks.focusedID() == Self.zoneID {
                hooks.setFocused(nil)
            }
        }
        private func zoneCommand(_ selector: Selector) -> Bool {
            guard !applying, !zone.isComposing else { return false }
            let name = NSStringFromSelector(selector), key: UIAsyncOptions.Key
            switch name {
            case "moveUp:": key = .up
            case "moveDown:": key = .down
            case "insertNewline:", "insertNewlineIgnoringFieldEditor:": key = .enter
            case "cancelOperation:": key = .escape
            case "insertTab:", "insertBacktab:": key = .tab
            default: return false
            }
            let now = eventTime()
            var state = hooks.read(), handled = false
            state.zoned.perform(at: now) { model in
                let instant = model.referenceInstant
                model.zoneAction(at: now) { handled = $0.key(key, at: now, instant: instant) }
            }
            _ = commit(state, at: now, restore: false)
            if key == .tab {
                hooks.navigate(name == "insertBacktab:")
                return true
            }
            return handled
        }
        func pointerDown(_ event: NSEvent, at point: CGPoint) {
            guard available, !removed else { return }
            pending.removeAll(keepingCapacity: true)
            let state = hooks.read(), now = eventTime()
            var next = state, changed = false
            if let body = bodies[121], let g = state.constraints.geometry(in: body),
                state.constraints.delivery.isOpen,
                let p = state.constraints.delivery.popup(anchor: g.field, viewport: viewport),
                !Self.contains(Self.centered(p.bounds, scale: p.scale, dy: p.offsetY), point),
                !Self.contains(g.field, point)
            {
                next.constraints.dismissPopup(at: now)
                changed = true
            }
            if let body = bodies[123],
                let g = state.zoned.model.layout(in: state.zoned.pickerBounds(in: body))
            {
                if state.zoned.model.open, let p = state.zoned.popup(in: body, viewport: viewport),
                    !Self.contains(p.presentation(p.bounds), point),
                    !Self.contains(g.calendarButton, point)
                {
                    next.zoned.perform(at: now) { $0.dismiss(.outside, at: now) }
                    changed = true
                }
                if Self.contains(g.zone, point), !state.zoned.model.zonePicker.disabled,
                    !state.zoned.model.zonePicker.readOnly
                {
                    next.zoned.perform(at: now) { model in
                        let instant = model.referenceInstant
                        model.zoneAction(at: now) { $0.show(at: now, instant: instant) }
                    }
                    changed = true
                }
                if state.zoned.model.zonePicker.open, !Self.contains(g.zone, point),
                    state.zoned.model.zonePicker.popup(anchor: g.zone, viewport: viewport).map({
                        !Self.contains(
                            Self.zonePanel($0.panel, model: state.zoned.model.zonePicker.model),
                            point)
                    }) ?? true
                {
                    next.zoned.perform(at: now) { $0.zoneAction(at: now) { $0.blur(at: now) } }
                    changed = true
                }
            }
            if let body = bodies[155], ownerVisible(body),
                let geometry = state.inline.layout(in: body),
                let day = state.inline.model.calendar.day(
                    at: point.x, y: point.y, in: geometry.calendar),
                event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            {
                var began = false
                next.inline.editCalendar(at: now) {
                    began = $0.pointerDown(
                        on: day, x: point.x, y: point.y, button: Int(event.buttonNumber), at: now)
                }
                if began {
                    inlineDownDay = day
                    changed = true
                }
            }
            if changed {
                pending.removeAll()
                _ = commit(next, at: now, restore: false)
            }
        }
        func hover(at point: CGPoint?, hit: HitRegion?) {
            guard available, !removed else { return }
            let id = hit?.value
            guard id != hovered else { return }
            hovered = id
            let now = eventTime()
            var state = hooks.read()
            state.constraints.hover(id)
            state.inline.editCalendar(at: now) { calendar in
                if let id,
                    case .day(let day)? = calendar.control(for: id, id: "dates.inline.calendar")
                {
                    calendar.hover(day)
                } else {
                    calendar.hover(nil)
                }
            }
            state.typed.editCalendar(at: now) { calendar in
                if let id,
                    case .day(let day)? = calendar.control(for: id, id: "dates.typed.calendar")
                {
                    calendar.hover(day)
                } else {
                    calendar.hover(nil)
                }
            }
            state.zoned.perform(at: now) { model in
                _ = model.calendarAction(at: now) { calendar in
                    if let id,
                        case .day(let day)? = calendar.control(for: id, id: "inputs.zoned.calendar")
                    {
                        calendar.hover(day)
                    } else {
                        calendar.hover(nil)
                    }
                    return true
                }
                if let id, id.hasPrefix("inputs.zoned.zone.option."),
                    let index = Int(id.dropFirst("inputs.zoned.zone.option.".count))
                {
                    model.zoneAction(at: now) { $0.hover(index) }
                }
            }
            _ = commit(state, at: now)
        }
        /// The canvas owns genuine drag/up delivery; no event monitors or timers.
        @discardableResult func drag(_ event: NSEvent, at point: CGPoint) -> Bool {
            guard available, !removed, inlineCapture, let body = bodies[155],
                let g = hooks.read().inline.layout(in: body)
            else { return false }
            let now = eventTime()
            var state = hooks.read()
            let day = state.inline.model.calendar.day(at: point.x, y: point.y, in: g.calendar)
            state.inline.editCalendar(at: now) {
                $0.pointerMove(over: day, x: point.x, y: point.y, at: now)
            }
            _ = commit(state, at: now)
            return true
        }
        func end(at point: CGPoint) {
            guard !removed, inlineCapture || inlineDownDay != nil else { return }
            let now = eventTime()
            var state = hooks.read()
            let endDay = bodies[155].flatMap { body in
                state.inline.layout(in: body).flatMap {
                    state.inline.model.calendar.day(at: point.x, y: point.y, in: $0.calendar)
                }
            }
            state.inline.editCalendar(at: now) { calendar in
                calendar.pointerUp(at: now)
                // Canvas normally activates on mouseDown. Range capture defers
                // that activation to release, matching the source click/drag order.
                if let endDay {
                    _ = calendar.activate(.day(endDay), at: now)
                } else {
                    calendar.cancelPointer()
                }
            }
            inlineDownDay = nil
            _ = commit(state, at: now)
            dispatchFocus()
        }
        func scroll(_ event: NSEvent, at point: CGPoint, chainRemainder: (Double) -> Void) -> Bool {
            guard available, !removed,
                event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX), let body = bodies[123]
            else { return false }
            var state = hooks.read()
            let model = state.zoned.model
            guard model.zonePicker.open,
                let g = model.layout(in: state.zoned.pickerBounds(in: body)),
                let p = model.zonePicker.popup(anchor: g.zone, viewport: viewport)
            else { return false }
            let scale = model.zonePicker.model.panelScale
            guard scale > 0 else { return false }
            let local = CGPoint(
                x: p.panel.x + p.panel.width / 2 + (point.x - p.panel.x - p.panel.width / 2)
                    / scale,
                y: p.panel.y + (point.y - p.panel.y - model.zonePicker.model.panelY) / scale)
            guard Self.contains(p.content, local) else { return false }
            let delta = -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20),
                old = model.zonePicker.model.scrollOffset, now = eventTime()
            state.zoned.perform(at: now) { $0.zoneAction(at: now) { _ = ($0.scroll(by: delta)) } }
            let used = state.zoned.model.zonePicker.model.scrollOffset - old
            guard abs(used) > 0.0001 else { return false }
            _ = commit(state, at: now)
            let remainder = delta - used
            if abs(remainder) > 0.0001 { chainRemainder(remainder) }
            return true
        }
        func dismiss(ownerUnavailable: Bool = false) {
            guard !removed else { return }
            pending.removeAll()
            let now = eventTime()
            var state = hooks.read()
            if ownerUnavailable {
                state.constraints.unmount(at: now)
            } else {
                state.constraints.dismissPopup(at: now)
            }
            state.inline.editCalendar(at: now) { $0.cancelPointer() }
            inlineDownDay = nil
            inlineCapture = false
            state.zoned.perform(at: now) { model in
                model.dismiss(ownerUnavailable ? .ownerUnavailable : .outside, at: now)
                model.zoneAction(at: now) { $0.blur(at: now) }
            }
            _ = commit(state, at: now, restore: false)
        }
        var occlusion: (panels: [OneShotUI.Rect], above: [NSView]) {
            guard available, !removed else { return ([], []) }
            let state = hooks.read()
            var panels: [OneShotUI.Rect] = [], above: [NSView] = []
            if let body = bodies[121], ownerVisible(body),
                let g = state.constraints.geometry(in: body),
                let p = state.constraints.delivery.popup(anchor: g.field, viewport: viewport),
                p.opacity > 0.001
            {
                panels.append(
                    Self.centered(p.bounds, scale: p.scale, dy: p.offsetY).clipped(to: viewport))
            }
            if let body = bodies[123], ownerVisible(body),
                let p = state.zoned.popup(in: body, viewport: viewport), p.opacity > 0.001
            {
                panels.append(p.presentation(p.bounds).clipped(to: viewport))
                if state.zoned.model.open { above += adapters[.footer]?.nativeViews ?? [] }
            }
            if let body = bodies[123], ownerVisible(body),
                let g = state.zoned.model.layout(in: state.zoned.pickerBounds(in: body)),
                let p = state.zoned.model.zonePicker.popup(anchor: g.zone, viewport: viewport),
                state.zoned.model.zonePicker.model.panelOpacity > 0.001
            {
                let m = state.zoned.model.zonePicker.model
                panels.append(
                    .init(
                        p.panel.x + p.panel.width * (1 - m.panelScale) / 2, p.panel.y + m.panelY,
                        p.panel.width * m.panelScale, p.panel.height * m.panelScale))
                if state.zoned.model.zonePicker.open { above.append(zone.field) }
            }
            return (
                panels.map { $0.clipped(to: viewport) }.filter { $0.width > 0 && $0.height > 0 },
                above
            )
        }
        func remove() {
            guard !removed else { return }
            applying = true
            pending.removeAll()
            for adapter in adapters.values { adapter.remove() }
            zone.remove()
            adapters.removeAll()
            removed = true
            applying = false
        }
        private func focusRect(_ id: String, in state: UILibraryDatePortsState) -> OneShotUI.Rect? {
            if let body = bodies[121], let g = state.constraints.geometry(in: body) {
                if id == UILibraryCalendarConstraintsState.deliveryID { return g.field }
                if let c = state.constraints.calendar.control(
                    for: id, id: UILibraryCalendarConstraintsState.inlineID)
                {
                    return state.constraints.calendar.rect(for: c, in: g.inline)
                }
                if let p = state.constraints.delivery.popup(anchor: g.field, viewport: viewport) {
                    if id.hasSuffix(".today") { return p.today }
                    if id.hasSuffix(".clear") { return p.clear }
                    if let c = state.constraints.delivery.calendar.control(
                        for: id, id: UILibraryCalendarConstraintsState.deliveryID + ".calendar")
                    {
                        return state.constraints.delivery.calendar.rect(for: c, in: p.calendar)
                    }
                }
            }
            if let body = bodies[122], let g = state.typed.layout(in: body) {
                if id.hasPrefix("dates.typed.clock.") { return g.clock }
                if let c = state.typed.calendar.control(for: id, id: "dates.typed.calendar") {
                    return state.typed.calendar.rect(for: c, in: g.calendar)
                }
            }
            if let body = bodies[123],
                let g = state.zoned.model.layout(in: state.zoned.pickerBounds(in: body))
            {
                if id == "inputs.zoned.trigger" { return g.calendarButton }
                if let p = state.zoned.popup(in: body, viewport: viewport) {
                    if id == "inputs.zoned.done" { return p.presentation(p.done) }
                    if let c = state.zoned.model.calendar.control(
                        for: id, id: "inputs.zoned.calendar"),
                        let r = state.zoned.model.calendar.rect(for: c, in: p.calendar)
                    {
                        return p.presentation(r)
                    }
                }
            }
            if let body = bodies[155], let g = state.inline.layout(in: body) {
                if id.hasPrefix("dates.inline.mode.") { return g.mode }
                if id == "dates.inline.clear" { return g.clear }
                if let c = state.inline.model.calendar.control(for: id, id: "dates.inline.calendar")
                {
                    return state.inline.model.calendar.rect(for: c, in: g.calendar)
                }
            }
            return nil
        }
        private func isZonedPopupID(_ id: String) -> Bool {
            id.hasPrefix("inputs.zoned.calendar.") || id.hasPrefix("inputs.zoned.time.")
                || id == "inputs.zoned.done"
        }
        private static func contains(_ rect: OneShotUI.Rect, _ p: CGPoint) -> Bool {
            rect.contains(Double(p.x), Double(p.y))
        }
        private static func zonePanel(_ r: OneShotUI.Rect, model: UIAsyncOptions) -> OneShotUI.Rect
        {
            .init(
                r.x + r.width * (1 - model.panelScale) / 2, r.y + model.panelY,
                r.width * model.panelScale, r.height * model.panelScale)
        }
        private static func centered(_ r: OneShotUI.Rect, scale: Double, dy: Double)
            -> OneShotUI.Rect
        {
            .init(
                r.x + r.width * (1 - scale) / 2, r.y + r.height * (1 - scale) / 2 + dy,
                r.width * scale, r.height * scale)
        }
        private static func calendarKey(_ code: UInt16, shift: Bool, characters: String?)
            -> UIDateCalendar.Key?
        {
            switch code {
            case 123: return .left
            case 124: return .right
            case 126: return .up
            case 125: return .down
            case 115: return .home
            case 119: return .end
            case 116: return .pageUp
            case 121: return .pageDown
            case 36, 76: return .enter
            case 49: return .space
            case 53: return .escape
            case 48: return shift ? .backtab : .tab
            default: return nil
            }
        }
        private static func compositeKey(_ key: UIDateCalendar.Key) -> UICompositeKey? {
            switch key {
            case .left: return .left
            case .right: return .right
            case .up: return .up
            case .down: return .down
            case .home: return .home
            case .end: return .end
            case .enter: return .enter
            case .space: return .space
            default: return nil
            }
        }
    }
#endif
