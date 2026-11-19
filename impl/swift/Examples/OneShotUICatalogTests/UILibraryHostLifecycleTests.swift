import StingRender
import OneShotUICatalogSupport
import Testing

@MainActor struct UILibraryHostLifecycleTests {
    @Test func measuresBeforePreparationAndPreservesDistinctPhaseOrders() {
        var events: [String] = []
        let lifecycle = UILibraryHostLifecycle(entries: [
            .init(id: .date, synchronize: { _, _, _ in events.append("date.sync") }),
            .init(
                id: .diagram, prepare: { _, _, _ in events.append("diagram.prepare") },
                prepareOrder: 100,
                suspend: { _ in events.append("diagram.suspend") }),
            .init(id: .rows),
            .init(
                id: .collaboration, measure: { _, _, _ in events.append("collaboration.measure") },
                prepare: { _, _, _ in events.append("collaboration.prepare") }, prepareOrder: 101,
                synchronize: { _, _, _ in events.append("collaboration.sync") },
                suspend: { _ in events.append("collaboration.suspend") }),
            .init(
                id: .overlay, measure: { _, _, _ in events.append("overlay.measure") },
                prepare: { _, _, _ in events.append("overlay.prepare") }, prepareOrder: 20,
                synchronize: { _, _, _ in events.append("overlay.sync") }),
            .init(
                id: .formWorkflow, measure: { _, _, _ in events.append("forms.measure") },
                prepare: { _, _, _ in events.append("forms.prepare") }, prepareOrder: 20,
                synchronize: { _, _, _ in events.append("forms.sync") }),
        ])
        lifecycle.measure(width: 800, height: 600, at: 10)
        events.append("freeze")
        lifecycle.prepare(width: 800, height: 600, at: 10)
        lifecycle.synchronize(width: 800, height: 600, at: 10)
        lifecycle.suspend(at: 10)
        #expect(
            events == [
                "collaboration.measure", "overlay.measure", "forms.measure", "freeze",
                "overlay.prepare", "forms.prepare", "diagram.prepare", "collaboration.prepare",
                "date.sync", "collaboration.sync", "overlay.sync", "forms.sync",
                "diagram.suspend", "collaboration.suspend",
            ])
    }

    @Test func ignoresNonfiniteDeadlinesAndKeepsOverdueWorkScheduled() {
        let invalid = UILibraryHostLifecycle(entries: [
            .init(id: .date, deadline: { nil }, suspendedDeadline: { .infinity }),
            .init(id: .diagram, deadline: { .nan }, suspendedDeadline: { -.infinity }),
            .init(id: .collaboration, deadline: { .infinity }, suspendedDeadline: { .nan }),
        ])
        #expect(invalid.nextDeadline(at: 20) == nil)
        #expect(invalid.nextSuspendedDeadline(at: 20) == nil)
        let due = UILibraryHostLifecycle(entries: [
            .init(id: .date, deadline: { 21 }, suspendedDeadline: { 25 }),
            .init(id: .diagram, deadline: { 19 }, suspendedDeadline: { 20 }),
            .init(id: .collaboration, deadline: { .nan }, suspendedDeadline: { .infinity }),
        ])
        #expect(due.nextDeadline(at: 20) == 20 + 0.001)
        #expect(due.nextSuspendedDeadline(at: 20) == 20 + 0.001)
        #expect(due.nextDeadline(at: .nan) == nil)
        #expect(due.nextSuspendedDeadline(at: .infinity) == nil)
    }

    @Test func visibleModalWakeRequestsAFrameEvenWhenEverySectionIsUnavailable() {
        var deadlines: [Double?] = [12, 15]
        var suspended: [Int] = []
        let lifecycle = UILibraryHostLifecycle(entries: [
            .init(
                id: .pages, suspend: { _ in suspended.append(0) }, wakeAvailable: { false },
                suspendedDeadline: { deadlines[0] }),
            .init(
                id: .container, suspend: { _ in suspended.append(1) }, wakeAvailable: { false },
                suspendedDeadline: { deadlines[1] }),
        ])
        let visible = lifecycle.serviceWake(at: 10, canRender: true)
        #expect(visible.needsDisplay && visible.nextDeadline == 12)
        #expect(suspended == [0, 1])
        deadlines = [nil, nil]
        let modal = lifecycle.serviceWake(at: 15, canRender: true)
        #expect(modal.needsDisplay && modal.nextDeadline == nil)
        let hidden = lifecycle.serviceWake(at: 16, canRender: false)
        #expect(!hidden.needsDisplay && hidden.nextDeadline == nil)
    }

    @Test func storedCallbacksReadCurrentAvailabilityDeadlinesAndNativeInputs() {
        var available = true
        var deadline: Double? = 12
        var nativeIDs: Set<String> = ["first"]
        var suspensions: [Double] = []
        let lifecycle = UILibraryHostLifecycle(entries: [
            .init(
                id: .pages, suspend: { suspensions.append($0) },
                wakeAvailable: { available }, deadline: { deadline },
                suspendedDeadline: { deadline }, nativeInputIDs: { nativeIDs }),
            // Entries without a wake availability policy are not suspended by
            // the unavailable-owner pass, even if they have a suspend action.
            .init(id: .diagram, suspend: { _ in suspensions.append(-1) }),
        ])
        #expect(!lifecycle.suspendUnavailable(at: 10))
        #expect(lifecycle.nextDeadline(at: 10) == 12)
        #expect(lifecycle.nativeInputs()[.pages] == ["first"])
        available = false
        deadline = 17
        nativeIDs = ["second"]
        #expect(lifecycle.suspendUnavailable(at: 11))
        #expect(suspensions == [11])
        #expect(lifecycle.nextDeadline(at: 11) == 17)
        #expect(lifecycle.nextSuspendedDeadline(at: 11) == 17)
        #expect(lifecycle.nativeInputs()[.pages] == ["second"])
        deadline = nil
        #expect(lifecycle.nextDeadline(at: 11) == nil)
    }
}
