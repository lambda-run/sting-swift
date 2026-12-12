import StingRender
/// Orders catalog lifecycle work without imposing common event-routing or
/// preparation semantics on its native hosts. This type owns no AppKit objects.
@MainActor public struct UILibraryHostLifecycle {
    public enum ID: Hashable {
        case date, diagram, rows, collaboration, overlay, pages, mapRun, layout
        case media, data, composite, showcase, container, formWorkflow
    }
    public typealias FrameAction = (Double, Double, Double) -> Void
    public struct Entry {
        let id: ID
        let measure: FrameAction?
        let prepare: FrameAction?
        let prepareOrder: Int?
        let synchronize: FrameAction?
        let suspend: ((Double) -> Void)?
        let wakeAvailable: (() -> Bool)?
        let deadline: (() -> Double?)?
        let suspendedDeadline: (() -> Double?)?
        let nativeInputIDs: (() -> Set<String>)?

        /// A nil wakeAvailable keeps an entry out of unavailable-owner wake
        /// servicing. The render pass services those entries (date/diagram).
        public init(
            id: ID, measure: FrameAction? = nil,
            prepare: FrameAction? = nil, prepareOrder: Int? = nil,
            synchronize: FrameAction? = nil, suspend: ((Double) -> Void)? = nil,
            wakeAvailable: (() -> Bool)? = nil, deadline: (() -> Double?)? = nil,
            suspendedDeadline: (() -> Double?)? = nil,
            nativeInputIDs: (() -> Set<String>)? = nil
        ) {
            self.id = id
            self.measure = measure
            self.prepare = prepare
            self.prepareOrder = prepareOrder
            self.synchronize = synchronize
            self.suspend = suspend
            self.wakeAvailable = wakeAvailable
            self.deadline = deadline
            self.suspendedDeadline = suspendedDeadline
            self.nativeInputIDs = nativeInputIDs
        }
    }
    private let entries: [Entry]
    private let preparationEntries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
        // Prepare order is fixed at registration. Preserve registration order
        // for ties and avoid sorting or recreating callbacks on every frame.
        self.preparationEntries = entries.enumerated().filter { $0.element.prepare != nil }.sorted {
            let left = $0.element.prepareOrder ?? $0.offset
            let right = $1.element.prepareOrder ?? $1.offset
            return left == right ? $0.offset < $1.offset : left < right
        }.map(\.element)
    }
    public func measure(width: Double, height: Double, at now: Double) {
        for entry in entries { entry.measure?(width, height, now) }
    }
    public func prepare(width: Double, height: Double, at now: Double) {
        for entry in preparationEntries { entry.prepare?(width, height, now) }
    }
    public func synchronize(width: Double, height: Double, at now: Double) {
        for entry in entries { entry.synchronize?(width, height, now) }
    }
    public func suspend(at now: Double) {
        for entry in entries { entry.suspend?(now) }
    }
    @discardableResult public func suspendUnavailable(at now: Double) -> Bool {
        var suspended = false
        for entry in entries where entry.wakeAvailable?() == false {
            entry.suspend?(now)
            suspended = true
        }
        return suspended
    }
    public func nextDeadline(at now: Double) -> Double? {
        nextDeadline(at: now, from: \.deadline)
    }
    public func nextSuspendedDeadline(at now: Double) -> Double? {
        nextDeadline(at: now, from: \.suspendedDeadline)
    }
    private func nextDeadline(
        at now: Double, from provider: KeyPath<Entry, (() -> Double?)?>
    ) -> Double? {
        guard now.isFinite else { return nil }
        var earliest: Double?
        for entry in entries {
            guard let deadline = entry[keyPath: provider]?(), deadline.isFinite else { continue }
            earliest = min(earliest ?? deadline, deadline)
        }
        return earliest.map { max($0, now + 0.001) }
    }
    public struct WakeDecision {
        public let needsDisplay: Bool
        public let nextDeadline: Double?
    }
    public func serviceWake(at now: Double, canRender: Bool) -> WakeDecision {
        guard now.isFinite else { return WakeDecision(needsDisplay: false, nextDeadline: nil) }
        let suspended = suspendUnavailable(at: now)
        return WakeDecision(
            needsDisplay: canRender,
            nextDeadline: suspended ? nextSuspendedDeadline(at: now) : nil
        )
    }
    public func nativeInputs() -> [ID: Set<String>] {
        Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.nativeInputIDs?() ?? []) })
    }
}
