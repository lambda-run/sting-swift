import StingAppKit
#if os(macOS)
    import AppKit
    import OneShotUI
    import OneShotUIAppKit
    import StingRender
import OneShotUICatalogSupport

    /// Native text clients for the submission form's inline and popup date segments.
    /// The aggregate supplies prepared geometry and owns scheduling and presentation.
    @MainActor final class UILibraryFormWorkflowDateHost {
        struct Hooks {
            var clock: () -> Double
            var read: () -> UILibraryFormSubmissionState
            var publish:
                (UILibraryFormSubmissionState, [UILibraryFormSubmissionState.Effect]) -> Void
            var reveal: (OneShotUI.Rect) -> Void
            var invalidate: () -> Void
            var focusedID: () -> String?
            var setFocused: (String?) -> Void
            var navigate: (Bool) -> Void
            var announce: (String) -> Void
        }
        private enum Owner: CaseIterable, Hashable {
            case field, time
            var timeRow: Bool { self == .time }
            var id: String {
                UILibraryFormSubmissionState.prefix + "kickoff." + (timeRow ? "time" : "field")
            }
        }
        private struct Placement {
            var bounds: OneShotUI.Rect, alpha: Double = 1, scale: Double = 1
            var transform: ((OneShotUI.Rect) -> OneShotUI.Rect)?
            var generation: UInt64
            func presented(_ rect: OneShotUI.Rect) -> OneShotUI.Rect { transform?(rect) ?? rect }
        }
        private enum Observation {
            case value(Owner, String, UIDateSegments.Segment, UInt64)
            case focus(Owner, UIDateSegments.Segment?, UInt64)
        }
        private struct FocusRequest {
            let owner: Owner, segment: UIDateSegments.Segment, selectAll: Bool, generation: UInt64
        }
        private let hooks: Hooks
        private var adapters: [Owner: NativeDateSegments] = [:],
            placements: [Owner: Placement] = [:], generations: [Owner: UInt64] = [:]
        private var body = OneShotUI.Rect(0, 0, 0, 0), viewport = OneShotUI.Rect(0, 0, 0, 0),
            pending: [FocusRequest] = [], observed: [Observation] = []
        private var available = false, removed = false, applying = false, placing = false,
            synchronizing = false, dispatching = false
        private var frameTime = 0.0, compositionOwners = Set<Owner>()

        init(in canvas: SurfaceCanvas, hooks: Hooks) {
            self.hooks = hooks
            for owner in Owner.allCases {
                let adapter = NativeDateSegments(
                    in: canvas, id: owner.id, label: owner.timeRow ? "Kick-off time" : "Kick-off")
                adapters[owner] = adapter
                adapter.insert = { [weak self, weak adapter] text, segment, marked in
                    guard let self, !self.removed, !self.applying, !marked else { return }
                    if self.compositionOwners.remove(owner) != nil,
                        let native = adapter?.editor(for: segment)?.string
                    {
                        self.observeValue(owner, text: native, segment: segment)
                    } else {
                        _ = self.edit(owner) { $0.input(text, in: segment, at: $1) }
                    }
                }
                adapter.paste = { [weak self] text, _ in
                    guard let self, !self.removed, !self.applying else { return }
                    let model = self.hooks.read().nativeModel(timeRow: owner.timeRow),
                        zone = self.hooks.read().kickoff.timeZone
                    _ = self.edit(owner) { value, now in
                        if owner.timeRow { return value.paste(text, at: now) }
                        return value.paste(
                            text, at: now,
                            parser: { raw in
                                if let parsed = UIZonedClock.parseISO(raw),
                                    let instant = parsed.instant,
                                    let parts = UIZonedClock.zonedParts(at: instant, timeZone: zone)
                                {
                                    return UIDateSegments.values(
                                        from: parts.segmentWall,
                                        hourCycle: model.configuration.hourCycle)
                                }
                                return UIDateSegments.parse(raw, configuration: model.configuration)
                            })
                    }
                }
                adapter.key = { [weak self] key, segment, modifiers, marked in
                    guard let self, !self.applying, !marked else { return false }
                    return self.edit(owner) {
                        $0.key(key, in: segment, at: $1, modifiers: modifiers, isComposing: marked)
                    }
                }
                adapter.focusChanged = { [weak self] segment in
                    self?.observeFocus(owner, segment: segment)
                }
                adapter.navigate = { [weak self] _, backward in
                    guard let self, !self.removed, !self.applying else { return }
                    self.pending = []
                    self.hooks.navigate(backward)
                }
                adapter.nativeValueChanged = { [weak self] text, segment, marked in
                    guard let self, !self.applying, !marked else { return }
                    self.compositionOwners.remove(owner)
                    self.observeValue(owner, text: text, segment: segment)
                }
                adapter.compositionChanged = { [weak self] _, marked in
                    guard let self, !self.removed, !self.applying else { return }
                    if marked { self.compositionOwners.insert(owner) }
                    self.hooks.invalidate()
                }
            }
        }
        var nativeViews: [NSView] { Owner.allCases.flatMap { adapters[$0]?.nativeViews ?? [] } }
        var nativeIDs: Set<String> {
            guard available, !removed else { return [] }
            var ids = Set<String>()
            let state = hooks.read()
            for owner in Owner.allCases {
                guard let placement = placements[owner], placement.generation == state.generation,
                    let modelGeometry = state.nativeModel(timeRow: owner.timeRow).geometry(
                        in: placement.bounds)
                else { continue }
                let clip = placement.presented(modelGeometry.content).clipped(to: viewport)
                for descriptor in state.kickoffEditors(in: body, timeRow: owner.timeRow) {
                    guard let editor = adapters[owner]?.editor(for: descriptor.segment),
                        !editor.isHiddenOrHasHiddenAncestor
                    else { continue }
                    let visible = placement.presented(descriptor.frame).clipped(to: clip)
                    if visible.width > 0, visible.height > 0 { ids.insert(descriptor.id) }
                }
            }
            return ids
        }
        func owns(_ id: String) -> Bool {
            target(id) != nil || Owner.allCases.contains { id == $0.id + ".padding" }
        }
        func isFocused(_ id: String) -> Bool {
            guard let (owner, segment) = target(id), nativeIDs.contains(id) else { return false }
            return adapters[owner]?.focusedSegment == segment
        }
        private func target(_ id: String) -> (Owner, UIDateSegments.Segment)? {
            for owner in Owner.allCases {
                let prefix = owner.id + "."
                if id.hasPrefix(prefix),
                    let segment = UIDateSegments.Segment(
                        rawValue: String(id.dropFirst(prefix.count)))
                {
                    return (owner, segment)
                }
            }
            return nil
        }
        private func time() -> Double {
            max(hooks.read().lastTime, synchronizing ? frameTime : hooks.clock())
        }
        private func generation(_ owner: Owner) -> UInt64? { generations[owner] }
        private static func overlaps(_ a: OneShotUI.Rect, _ b: OneShotUI.Rect) -> Bool {
            let r = a.clipped(to: b)
            return r.width > 0 && r.height > 0
        }
        private static func same(_ a: OneShotUI.Rect, _ b: OneShotUI.Rect) -> Bool {
            abs(a.x - b.x) < 0.5 && abs(a.y - b.y) < 0.5 && abs(a.width - b.width) < 0.5
                && abs(a.height - b.height) < 0.5
        }

        /// Reads the frame sample; it never prepares the model or advances its clock.
        func synchronize(
            in body: OneShotUI.Rect, viewport: OneShotUI.Rect, at now: Double, available: Bool,
            occluders: [OneShotUI.Rect], resolveInk: (Ink) -> Ink
        ) {
            guard !removed, !synchronizing, now.isFinite, now >= hooks.read().lastTime else {
                return
            }
            synchronizing = true
            frameTime = now
            self.body = body
            self.available = available
            self.viewport = viewport
            defer { synchronizing = false }
            let state = hooks.read()
            var next: [Owner: Placement] = [:]
            if available, !state.disposed,
                let field = state.geometry(in: body)?.fields["kickoff"]?.field,
                let layout = state.kickoff.layout(in: field)
            {
                if !occluders.contains(where: { Self.overlaps($0, layout.field) }) {
                    next[.field] = .init(bounds: layout.field, generation: state.generation)
                }
                if state.kickoff.open,
                    let popup = state.kickoff.popup(in: field, viewport: viewport),
                    popup.opacity > 0.001
                {
                    let panel = popup.presentation(popup.bounds).clipped(to: viewport),
                        time = popup.presentation(popup.timeField)
                    if !occluders.contains(where: {
                        !Self.same($0, panel) && !Self.same($0, popup.bounds)
                            && !Self.same($0, popup.bounds.clipped(to: viewport))
                            && Self.overlaps($0, time)
                    }) {
                        next[.time] = .init(
                            bounds: popup.timeField, alpha: popup.opacity, scale: popup.scale,
                            transform: popup.presentation, generation: state.generation)
                    }
                }
            }
            placing = true
            // Old placement generations remain available while hide/resign commits
            // marked text. A reset's new generation cannot receive those callbacks.
            let empty = OneShotUI.Rect(0, 0, 0, 0)
            for owner in Owner.allCases {
                guard let adapter = adapters[owner] else { continue }
                let placement = next[owner].flatMap { placement in
                    let visible = placement.presented(placement.bounds).clipped(to: viewport)
                    return visible.width > 0 && visible.height > 0 ? placement : nil
                }
                guard placement != nil || adapter.nativeViews.contains(where: { !$0.isHidden })
                else { continue }
                adapter.synchronize(
                    state.nativeModel(timeRow: owner.timeRow),
                    in: placement?.bounds ?? empty,
                    viewport: placement == nil ? empty : viewport,
                    resolveInk: resolveInk, alpha: placement?.alpha ?? 1,
                    fontScale: placement?.scale ?? 1, transform: placement?.transform)
            }
            placing = false
            placements = next
            let events = observed
            observed = []
            for event in events {
                switch event {
                case .value(let owner, let text, let segment, let generation):
                    reconcile(owner, text: text, segment: segment, generation: generation)
                case .focus(let owner, let segment, let generation):
                    if adapters[owner]?.focusedSegment == segment {
                        nativeFocus(owner, segment: segment, generation: generation)
                    }
                }
            }
            for owner in Owner.allCases { generations[owner] = state.generation }
            if !available { pending = [] } else { dispatchFocus() }
        }
        @discardableResult private func edit(
            _ owner: Owner, generation expected: UInt64? = nil, allowUnavailable: Bool = false,
            _ action: (inout UIDateSegments, Double) -> UIDateSegments.Event
        ) -> Bool {
            guard !removed, !applying, (available || allowUnavailable),
                let generation = expected ?? self.generation(owner)
            else { return false }
            let now = time()
            var candidate = hooks.read(), event = UIDateSegments.Event()
            guard candidate.generation == generation else { return false }
            _ = candidate.editKickoff(timeRow: owner.timeRow, generation: generation, at: now) {
                value in
                event = action(&value, now)
                return event
            }
            guard event.handled else { return false }
            // A native veto consumes the semantic command but rolls back the copy.
            _ = commit(candidate, at: now)
            return true
        }
        private func split(_ effects: [UILibraryFormSubmissionState.Effect]) -> (
            native: [Owner: [UIDateSegments.Effect]], other: [UILibraryFormSubmissionState.Effect]
        ) {
            var native: [Owner: [UIDateSegments.Effect]] = [:],
                other: [UILibraryFormSubmissionState.Effect] = []
            for effect in effects {
                switch effect {
                case .segment(let value): native[.field, default: []].append(value)
                case .timeSegment(let value): native[.time, default: []].append(value)
                default: other.append(effect)
                }
            }
            return (native, other)
        }
        @discardableResult private func apply(
            _ native: [Owner: [UIDateSegments.Effect]], generation: UInt64, requestFocus: Bool
        ) -> Bool {
            // An action edits one genuine client. Validate it atomically before the
            // acknowledged value copy is visible to the aggregate.
            let changed = native.values.filter {
                $0.contains {
                    if case .edit = $0 { return true }
                    return false
                }
            }
            guard changed.count <= 1 else { return false }
            applying = true
            defer { applying = false }
            for owner in Owner.allCases {
                let effects = native[owner] ?? [],
                    edits = effects.filter {
                        if case .edit = $0 { return true }
                        return false
                    }
                if !edits.isEmpty,
                    adapters[owner]?.apply(.init(handled: true, effects: edits)) != true
                {
                    return false
                }
            }
            if requestFocus {
                for owner in Owner.allCases {
                    for effect in native[owner] ?? [] {
                        if case .focus(let segment, let all) = effect {
                            pending.append(
                                .init(
                                    owner: owner, segment: segment, selectAll: all,
                                    generation: generation))
                        }
                    }
                }
            }
            return true
        }
        @discardableResult private func commit(
            _ proposed: UILibraryFormSubmissionState, at now: Double, requestFocus: Bool = true
        ) -> Bool {
            var candidate = proposed
            let effects = split(candidate.takeEffects())
            guard
                apply(effects.native, generation: candidate.generation, requestFocus: requestFocus)
            else { return false }
            hooks.publish(candidate, effects.other)
            hooks.invalidate()
            if requestFocus { dispatchFocus() }
            return true
        }
        /// The parent already drained this batch. It keeps all non-native effects.
        func acceptNativeEffects(_ effects: [UILibraryFormSubmissionState.Effect], timeRow: Bool) {
            guard !removed else { return }
            let owner: Owner = timeRow ? .time : .field
            let native = split(effects).native[owner] ?? []
            guard !native.isEmpty else { return }
            _ = apply([owner: native], generation: hooks.read().generation, requestFocus: true)
            dispatchFocus()
        }
        private func observeValue(_ owner: Owner, text: String, segment: UIDateSegments.Segment) {
            guard !removed, !applying, let generation = generation(owner) else { return }
            if placing {
                observed.append(.value(owner, text, segment, generation))
            } else {
                reconcile(owner, text: text, segment: segment, generation: generation)
            }
        }
        private func reconcile(
            _ owner: Owner, text: String, segment: UIDateSegments.Segment, generation: UInt64
        ) {
            _ = edit(owner, generation: generation, allowUnavailable: true) { value, now in
                value.reconcile(text, in: segment, at: now)
            }
        }
        private func observeFocus(_ owner: Owner, segment: UIDateSegments.Segment?) {
            guard !removed, !applying, let generation = generation(owner) else { return }
            if placing {
                observed.append(.focus(owner, segment, generation))
                return
            }
            pending = []
            nativeFocus(owner, segment: segment, generation: generation)
        }
        private func nativeFocus(
            _ owner: Owner, segment: UIDateSegments.Segment?, generation: UInt64
        ) {
            guard !removed, hooks.read().generation == generation,
                adapters[owner]?.focusedSegment == segment
            else { return }
            let now = time()
            var candidate = hooks.read()
            _ = candidate.editKickoff(timeRow: owner.timeRow, generation: generation, at: now) {
                $0.focus(segment, at: now)
            }
            if let segment {
                for other in Owner.allCases
                where other != owner && adapters[other]?.focusedSegment == nil
                    && candidate.nativeModel(timeRow: other.timeRow).focused != nil
                {
                    _ = candidate.editKickoff(
                        timeRow: other.timeRow, generation: generation, at: now
                    ) { $0.focus(nil, at: now) }
                }
                let id = owner.id + "." + segment.rawValue
                hooks.setFocused(id)
                candidate.focus(id, at: now)
            } else if hooks.focusedID()?.hasPrefix(owner.id + ".") == true {
                hooks.setFocused(nil)
                candidate.focus(nil, at: now)
            }
            _ = commit(candidate, at: now, requestFocus: false)
        }
        @discardableResult func focus(_ id: String, selectAll: Bool = true) -> Bool {
            guard !removed, available else { return false }
            let selection: (Owner, UIDateSegments.Segment)?
            if let target = target(id) {
                selection = target
            } else if let owner = Owner.allCases.first(where: { id == $0.id + ".padding" }) {
                let model = hooks.read().nativeModel(timeRow: owner.timeRow)
                selection =
                    (model.shown.first(where: { model.values[$0] == nil }) ?? model.shown.first).map
                { (owner, $0) }
            } else {
                selection = nil
            }
            guard let (owner, segment) = selection else { return false }
            pending = []
            return focusActual(
                .init(
                    owner: owner, segment: segment, selectAll: selectAll,
                    generation: hooks.read().generation))
        }
        func cancelPendingFocus() { pending = [] }
        private func dispatchFocus() {
            guard !removed, available, !placing, !applying, !dispatching,
                !adapters.values.contains(where: { $0.isComposing }), let request = pending.last
            else { return }
            pending = []
            dispatching = true
            defer { dispatching = false }
            if !focusActual(request), request.generation == hooks.read().generation {
                pending = [request]
            }
        }
        private func focusActual(_ request: FocusRequest) -> Bool {
            guard !removed, available, !placing, request.generation == hooks.read().generation,
                let placement = placements[request.owner],
                placement.generation == request.generation, let adapter = adapters[request.owner],
                !adapters.values.contains(where: { $0.isComposing })
            else { return false }
            let id = request.owner.id + "." + request.segment.rawValue,
                model = hooks.read().nativeModel(timeRow: request.owner.timeRow)
            guard !model.disabled, model.shown.contains(request.segment), nativeIDs.contains(id)
            else { return false }
            if let rect = hooks.read().kickoffEditors(in: body, timeRow: request.owner.timeRow)
                .first(where: { $0.segment == request.segment })?.frame
            {
                hooks.reveal(placement.presented(rect))
            }
            applying = true
            adapter.focus(request.segment, selectAll: request.selectAll)
            applying = false
            guard adapter.focusedSegment == request.segment else { return false }
            nativeFocus(request.owner, segment: request.segment, generation: request.generation)
            return hooks.focusedID() == id
        }
        func remove() {
            guard !removed else { return }
            applying = true
            pending = []
            observed = []
            compositionOwners = []
            for adapter in adapters.values {
                adapter.insert = nil
                adapter.paste = nil
                adapter.key = nil
                adapter.focusChanged = nil
                adapter.navigate = nil
                adapter.nativeValueChanged = nil
                adapter.compositionChanged = nil
                adapter.remove()
            }
            adapters = [:]
            placements = [:]
            generations = [:]
            available = false
            removed = true
            applying = false
        }
    }
#endif
