import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct MapRunPortsGalleryTests {
    private func measure(_ state: inout UILibraryState, width: Double, coarse: Bool = false) {
        state.mapRunPorts.measure(
            .init(
                fullWidth: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
                viewport: Rect(0, UILibrary.contentTop - 8, width, 900 - UILibrary.contentTop + 8),
                coarse: coarse))
    }
    private func prepare(
        _ state: inout UILibraryState, width: Double, index: Int, at now: Double = 0,
        reducedMotion: Bool = true
    ) -> Double {
        measure(&state, width: width)
        return UILibrary.withComponentHeights(state: state) {
            let scroll = UILibrary.card(index, width: width).y - UILibrary.contentTop
            state.mapRunPorts.prepare(
                .init(
                    bodies: UILibrary.mapRunPortBodies(width: width, scroll: scroll),
                    viewport: Rect(
                        0, UILibrary.contentTop - 8, width, 900 - UILibrary.contentTop + 8),
                    at: now,
                    reducedMotion: reducedMotion))
            return scroll
        }
    }
    private func ownerBodies(_ ports: UILibraryMapRunPortsState, width: Double = 900) -> [Int: Rect]
    {
        Dictionary(
            uniqueKeysWithValues: (139...141).map {
                ($0, Rect(20, 20, width, ports.heights[$0] ?? 0))
            })
    }
    @Test func appendedPortsAreFullRowsInTheirSourceSectionsAndUseMeasuredHeightSnapshots() throws {
        #expect(
            UILibrary.componentCount >= 142
                && UILibrary.componentTitles.count == UILibrary.componentCount)
        #expect(Array(UILibrary.componentTitles[139...141]) == ["Map", "Globe", "Live agent run"])
        #expect(
            Set(UILibrary.componentOrder) == Set(0..<UILibrary.componentCount)
                && UILibrary.componentOrder.count == UILibrary.componentCount)
        let diagrams = try #require(UILibrary.navigationGroups.first { $0.id == "diagrams" }),
            ai = try #require(UILibrary.navigationGroups.first { $0.id == "ai" })
        #expect(
            diagrams.items.map(\.target).filter { [139, 140].contains($0) } == [139, 140]
                && ai.items.contains { $0.target == 141 })
        for width in [390.0, 920, 1280] {
            var state = UILibraryState()
            measure(&state, width: width)
            UILibrary.withComponentHeights(state: state) {
                let bodies = UILibrary.mapRunPortBodies(width: width),
                    full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2)
                for index in 139...141 {
                    let frame = UILibrary.card(index, width: width)
                    #expect(frame.width == full && frame.height == state.mapRunPorts.heights[index])
                    #expect(
                        (0..<UILibrary.componentCount).filter {
                            UILibrary.card($0, width: width).y == frame.y
                        } == [index])
                    #expect(
                        bodies[index] == Rect(frame.x + 20, frame.y, frame.width - 40, frame.height)
                    )
                }
            }
        }
    }
    @Test func actualGalleryDrawsRealMetricRouteAndReplayActionsWithoutMutatingInputState() {
        for (index, value) in [
            (139, "diagrams.map.metric.users"), (140, "diagrams.globe.auto"),
            (141, "live-agent-run.replay"),
        ] {
            var state = UILibraryState()
            let scroll = prepare(&state, width: 1280, index: index)
            let clock = state.mapRunPorts.lastTime, source = state.mapRunPorts.run.source,
                metric = state.mapRunPorts.map.model.metric
            var presentation = UILibraryPresentation()
            presentation.reduceMotion = true
            let list = UILibrary.withComponentHeights(state: state) {
                UILibrary.draw(
                    state: state, width: 1280, height: 900, scroll: scroll,
                    presentation: presentation)
            }
            #expect(list.hits.contains { $0.value == value })
            #expect(
                state.mapRunPorts.lastTime == clock && state.mapRunPorts.run.source == source
                    && state.mapRunPorts.map.model.metric == metric)
            if index == 140 {
                #expect(
                    list.commands.contains {
                        if case .marks(_, let shape, _) = $0 { return shape == .square }
                        return false
                    })
            }
            if index == 141 {
                #expect(
                    list.hits.contains { $0.value == "live-agent-run.source.otel" }
                        && list.hits.contains { $0.value == "live-agent-run.view.waterfall" })
            }
        }
    }
    @Test func cowModificationDetachesEveryOwnerAndEffectQueuesFromFrameCopies() {
        var original = UILibraryMapRunPortsState()
        let viewport = Rect(0, 0, 1000, 3000)
        original.measure(
            .init(
                fullWidth: 900,
                viewport: viewport))
        original.prepare(
            .init(
                bodies: ownerBodies(original),
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        var copy = original
        let metric = copy.map.activate("diagrams.map.metric.rev", at: 1),
            auto = copy.globe.activate("diagrams.globe.auto", at: 1),
            source = copy.run.setSource(.aiSDK, at: 1)
        #expect(
            metric && auto && source && copy.map.model.metric == "rev"
                && copy.globe.model.autoRotate && copy.run.source == .aiSDK)
        #expect(
            original.map.model.metric == "users" && !original.globe.model.autoRotate
                && original.run.source == .otel)
        #expect(copy.lastTime == 1 && original.lastTime == 0)
        let copiedEffects = copy.takeEffects(), originalEffects = original.takeEffects()
        #expect(
            copiedEffects.contains {
                if case .run(.sourceChanged(.aiSDK, _)) = $0 { return true }
                return false
            })
        #expect(
            !originalEffects.contains {
                if case .run(.sourceChanged) = $0 { return true }
                return false
            })
    }
    @Test func missingBodiesSuspendAllOwnersWhileRetainingReplayArrivalsAndRememberedGeometry() {
        var ports = UILibraryMapRunPortsState()
        let viewport = Rect(0, 0, 1000, 3000)
        ports.measure(
            .init(
                fullWidth: 900,
                viewport: viewport))
        let bodies = ownerBodies(ports)
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 0,
                reducedMotion: false))
        let started = ports.activate("live-agent-run.replay", at: 0)
        ports.prepare(
            .init(
                bodies: [:],
                viewport: viewport,
                at: 1,
                reducedMotion: true))
        #expect(
            started && !ports.map.model.visible && !ports.globe.model.visible && !ports.run.visible
                && !ports.isAnimating)
        #expect(
            ports.run.playback == .streaming && ports.nextDeadline != nil
                && ports.preparedBodies == bodies)
        ports.prepare(
            .init(
                bodies: [:],
                viewport: viewport,
                at: 20,
                available: false,
                reducedMotion: true))
        #expect(
            ports.run.playback == .replayed && ports.run.run.spans.count == 12
                && ports.run.run.events.count == 5)
        #expect(ports.nextDeadline == nil && !ports.isAnimating && ports.lastTime == 20)
        let finished = ports.takeEffects().filter {
            if case .run(.replayCompleted) = $0 { return true }
            return false
        }
        #expect(finished.count == 1)
    }
    @Test func absentBeforeFirstBodyStillAdvancesLogicalReplayAndMeasurementNeverChangesClocks() {
        var ports = UILibraryMapRunPortsState()
        let viewport = Rect(0, 0, 1000, 900)
        ports.measure(
            .init(
                fullWidth: 900,
                viewport: viewport,
                coarse: true))
        let heights = ports.heights
        let started = ports.run.beginReplay(at: 5), generation = ports.run.generation
        for _ in 0..<10 {
            ports.measure(
                .init(
                    fullWidth: 900,
                    viewport: viewport,
                    coarse: true))
        }
        #expect(
            started && ports.lastTime == 5 && ports.run.generation == generation
                && ports.heights == heights)
        ports.prepare(
            .init(
                bodies: [:],
                viewport: viewport,
                at: 6,
                available: false,
                reducedMotion: true,
                coarse: true))
        #expect(
            ports.run.playback == .streaming && ports.run.run.spans.count > 1
                && ports.nextDeadline != nil && ports.preparedBodies.isEmpty)
        ports.prepare(
            .init(
                bodies: [:],
                viewport: viewport,
                at: 25,
                available: false,
                reducedMotion: true,
                coarse: true))
        #expect(ports.run.playback == .replayed && ports.nextDeadline == nil)
    }
    @Test func childClockAndNonfinitePreparationAreRejectedBeforeAnyAggregateMutation() {
        var ports = UILibraryMapRunPortsState()
        let viewport = Rect(0, 0, 1000, 3000)
        ports.measure(
            .init(
                fullWidth: 900,
                viewport: viewport))
        let bodies = ownerBodies(ports)
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 5,
                reducedMotion: true))
        let changed = ports.map.activate("diagrams.map.metric.rev", at: 10), heights = ports.heights
        ports.prepare(
            .init(
                bodies: [139: Rect(20, 0, 320, 50)],
                viewport: Rect(0, 0, 360, 200),
                at: 9,
                available: false))
        let stale = ports.activate("diagrams.globe.auto", at: 9),
            nan = ports.activate("live-agent-run.replay", at: .nan)
        ports.prepare(
            .init(
                bodies: [140: Rect(.nan, 0, 320, 50)],
                viewport: viewport,
                at: 11,
                available: false))
        ports.prepare(
            .init(
                bodies: [:],
                viewport: Rect(0, 0, .infinity, 100),
                at: 11,
                available: false))
        #expect(
            changed && !stale && !nan && ports.lastTime == 10 && ports.heights == heights
                && ports.preparedBodies == bodies)
        #expect(
            ports.map.model.visible && ports.globe.model.visible && !ports.globe.model.autoRotate)
    }
    @Test func semanticCountryActivationAndTypedNestedEffectsWorkWithoutPointerBoundingBoxStops() {
        var ports = UILibraryMapRunPortsState()
        let viewport = Rect(0, 0, 1000, 3000)
        ports.measure(
            .init(
                fullWidth: 900,
                viewport: viewport))
        let bodies = ownerBodies(ports)
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        var raw = DisplayList(width: 1000, height: 3000)
        for index in 139...141 { ports.draw(index, in: bodies[index]!, into: &raw) }
        let country = raw.hits.first { $0.value == "diagrams.map.country.840" }
        #expect(country?.accessibility.only == true && country?.acceptsInput == false)
        let activated = ports.activate("diagrams.map.country.840", at: 1),
            moved = ports.key("ArrowRight", focused: "diagrams.map.metric.users", at: 1),
            effects = ports.takeEffects()
        #expect(activated && moved && ports.map.model.metric == "rev")
        #expect(effects.contains(.map(.focus("diagrams.map.metric.rev"))))
        let unknown = ports.activate("pages.profile.follow", at: 2),
            reserved = ports.key(
                "ArrowLeft", focused: "diagrams.map.metric.rev", at: 2, modifiers: .command)
        #expect(!unknown && !reserved && ports.map.model.metric == "rev")
    }
    @Test func keyboardCandidatesCollapseThreeCompositesWithoutChangingRawAccessibilityMetadata() {
        var ports = UILibraryMapRunPortsState()
        let viewport = Rect(0, 0, 1000, 3000)
        ports.measure(
            .init(
                fullWidth: 900,
                viewport: viewport))
        let bodies = ownerBodies(ports)
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        var raw = DisplayList(width: 1000, height: 3000)
        for index in 139...141 { ports.draw(index, in: bodies[index]!, into: &raw) }
        let navigation = ports.navigationCandidates(hits: raw.hits)
        #expect(raw.hits.filter { $0.value.hasPrefix("diagrams.map.metric.") }.count == 3)
        #expect(raw.hits.filter { $0.value.hasPrefix("live-agent-run.source.") }.count == 3)
        #expect(raw.hits.filter { $0.value.hasPrefix("live-agent-run.view.") }.count == 3)
        #expect(
            navigation.filter { $0.value.hasPrefix("diagrams.map.metric.") }.map(\.value) == [
                "diagrams.map.metric.users"
            ])
        #expect(
            navigation.filter { $0.value.hasPrefix("live-agent-run.source.") }.map(\.value) == [
                "live-agent-run.source.otel"
            ])
        #expect(
            navigation.filter { $0.value.hasPrefix("live-agent-run.view.") }.map(\.value) == [
                "live-agent-run.view.waterfall"
            ])
        #expect(
            raw.hits.filter { $0.value.hasPrefix("live-agent-run.source.") }.allSatisfy {
                $0.accessibility.role == .radio
            })
    }
    @Test func overlayPassUsesRememberedMapBodyAndDoesNotMutateFramesOrSpillWhenUnavailable() throws
    {
        var ports = UILibraryMapRunPortsState()
        let viewport = Rect(0, 0, 1000, 3000)
        ports.measure(
            .init(
                fullWidth: 900,
                viewport: viewport))
        let bodies = ownerBodies(ports)
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        let body = try #require(bodies[139]), g = try #require(ports.map.layout(in: body)),
            hub = UILibraryGeographyFixture.mapHubs[0]
        ports.map.pointerMove(
            x: g.map.x + hub.x * g.scale, y: g.map.y + hub.y * g.scale, in: body, at: 0)
        let revision = ports.map.model.geometryRevision
        var a = DisplayList(width: 1000, height: 3000), b = a
        ports.drawOverlays(viewport: viewport, into: &a)
        ports.drawOverlays(viewport: viewport, into: &b)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(
            !a.commands.isEmpty && a.hits.isEmpty && ports.map.model.geometryRevision == revision)
        #expect(try encoder.encode(a) == encoder.encode(b))
        ports.prepare(
            .init(
                bodies: [:],
                viewport: viewport,
                at: 1,
                available: false,
                reducedMotion: true))
        var hidden = DisplayList(width: 1000, height: 3000)
        ports.drawOverlays(viewport: viewport, into: &hidden)
        #expect(hidden.commands.isEmpty)
    }
}
