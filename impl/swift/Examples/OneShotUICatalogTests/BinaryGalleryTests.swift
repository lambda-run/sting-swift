import Foundation
import Testing
@testable import OneShotUI
@testable import StingRender
@testable import OneShotUICatalogSupport

struct BinaryGalleryTests {
    private func fnv(_ buffer: UIBinaryBuffer) -> UInt64 {
        buffer.withBytes { bytes in
            bytes.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        }
    }
    private func hex(_ bytes: Data) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
    private func prepare(
        _ state: inout UILibraryBinaryState, width: Double = 294, at time: Double = 0
    ) -> Rect {
        let height = state.measure(width: width, viewportWidth: width + 96),
            body = Rect(20, 100, width, height)
        state.prepare(in: body, viewport: Rect(0, 0, 1500, 5000), at: time)
        return body
    }
    @Test func exactSmallSourceRecipeHasIndependentFNVAndSectionBoundaryAnchors() {
        let data = UILibraryBinaryFixture.small
        #expect(data.count == 45056 && fnv(data) == 11560732578411638929)
        #expect(
            UILibraryBinaryFixture.sections.map(\.name) == [
                ".text", ".rodata", ".eh_frame", ".data", ".lzdata", ".symtab", ".strtab",
                ".shstrtab",
            ])
        #expect(
            UILibraryBinaryFixture.sections.map(\.offset) == [
                0x1000, 0x4000, 0x5800, 0x6000, 0x7000, 0x9000, 0xA200, 0xAA00,
            ])
        #expect(
            hex(data.bytes(in: .init(0, 32)))
                == "7f454c4602010100000000000000000002003e00010000000010400000000000")
        #expect(
            hex(data.bytes(in: .init(4096, 4128)))
                == "f30f1efa554889e54883ec284883c4100fb6000fb600e891fcffffc1e80889c7")
        #expect(
            hex(data.bytes(in: .init(28672, 28704)))
                == "4c5a504bf01f0000e5193c7a04000100709a0e4aab40d5139bde95b392bbfadf")
        #expect(
            hex(data.bytes(in: .init(43520, 43552)))
                == "002e74657874002e726f64617461002e65685f6672616d65002e64617461002e")
    }
    @Test func largeRecipeRepeatsRenoisesAndZeroesPartialTailWithoutEagerHundredMiB() throws {
        let sample = try #require(UILibraryBinaryFixture.large(megabytes: 1))
        #expect(sample.buffer.count == 1048576 && fnv(sample.buffer) == 17441764529322237295)
        #expect(
            hex(sample.buffer.bytes(in: .init(73728, 73760)))
                == "4c5a504bf01f0000e5193c7a0400010047ee0e74816d48b60834d18d567e896d")
        #expect(sample.buffer.bytes(in: .init(118784, 118816)) == Data(repeating: 0, count: 32))
        #expect(
            hex(sample.buffer.bytes(in: .init(1048544, 1048576)))
                == "cd7455c1e808488d05501e0000837dfc004801d04801d075a348897de84883c4")
        #expect(sample.sections.count == 8 && sample.sections.last?.range.end == 1048576)
    }
    @Test func fixtureCancellationAndMalformedSizesReturnNoPartiallyPreparedModel() {
        #expect(UILibraryBinaryFixture.large(megabytes: .nan) == nil)
        #expect(UILibraryBinaryFixture.large(megabytes: -1) == nil)
        #expect(UILibraryBinaryFixture.large(megabytes: 1, shouldContinue: { false }) == nil)
        #expect(
            UILibraryBinaryFixture.preparedLarge(megabytes: 1, shouldContinue: { false }) == nil)
    }
    @Test func sourceDefaultsResponsiveTabsAndActualHitsArePreparedWithoutLargeAllocation() {
        var state = UILibraryBinaryState()
        let body = prepare(&state)
        var list = DisplayList(width: 1500, height: 5000)
        state.draw(in: body, into: &list)
        #expect(
            state.model.buffer.identity == UILibraryBinaryFixture.small.identity
                && state.model.cursor == 0x4000 && state.model.tab == .map
                && state.model.layout?.tabbed == true)
        #expect(
            state.fields.isEmpty && list.hits.contains { $0.value == "code.binary.map.surface" }
                && list.hits.contains { $0.value == "code.binary.large" })
        let hex = state.activate("code.binary.tab.hex", at: 0)
        let hexBody = prepare(&state)
        var hexList = DisplayList(width: 1500, height: 5000)
        state.draw(in: hexBody, into: &hexList)
        #expect(
            hex && state.fields.map(\.id) == ["code.binary.hex.search", "code.binary.hex.goto"]
                && state.model.hex.preparedRows.count < 40)
        #expect(
            hexList.hits.contains { $0.value == "code.binary.hex.grid" }
                && !hexList.hits.contains { $0.value == "code.binary.map.surface" })
        var wide = UILibraryBinaryState()
        _ = prepare(&wide, width: 1184)
        #expect(
            wide.model.layout?.tabbed == false && wide.model.hex.inspector == .bottom
                && wide.fields.count == 2)
    }
    @Test func largeToggleRequestsGenerationSafeWorkerPayloadAndRemovalInvalidatesIt() {
        var state = UILibraryBinaryState()
        _ = prepare(&state)
        let identity = state.model.buffer.identity,
            started = state.activate("code.binary.large", at: 0),
            first = state.pendingFixtureGeneration, effects = state.takeEffects()
        #expect(
            started && state.large && state.model.buffer.identity == identity
                && effects.contains {
                    if case .prepareFixture(_, 100) = $0 { return true }
                    return false
                })
        let stopped = state.activate("code.binary.large", at: 0),
            stale = state.installFixture(
                generation: first ?? 0, model: UIBinaryView(buffer: UIBinaryBuffer([1])), at: 0)
        #expect(stopped && !stale && !state.large && state.model.cursor == 0x4000)
        let again = state.activate("code.binary.large", at: 0),
            pending = state.pendingFixtureGeneration
        state.unmount(at: 0)
        let removed = state.installFixture(
            generation: pending ?? 0, model: UIBinaryView(buffer: UIBinaryBuffer([1])), at: 0)
        #expect(again && !removed && state.pendingFixtureGeneration == nil)
    }
    @Test func acceptedPreparedModelResetsSourceCursorAndOldFieldGenerationsCannotEditIt() throws {
        var state = UILibraryBinaryState()
        _ = prepare(&state)
        let tab = state.activate("code.binary.tab.hex", at: 0)
        _ = prepare(&state)
        let old = try #require(state.fields.first?.generation),
            started = state.activate("code.binary.large", at: 0),
            generation = try #require(state.pendingFixtureGeneration)
        var prepared = UIBinaryView(buffer: UIBinaryBuffer([1, 2, 3]), sections: [])
        let metrics = prepared.prepareSourceMetrics(),
            installed = state.installFixture(generation: generation, model: prepared, at: 0)
        #expect(
            tab && started && metrics && installed && state.model.cursor == 0
                && state.model.tab == .map && state.model.hex.patch.isEmpty)
        state.updateField("code.binary.hex.search", text: "FF", generation: old, at: 0)
        #expect(state.model.hex.query.isEmpty)
    }
    @Test func sourceTabSwitchPreservesEditsQueryAndSharedCursorSelection() {
        var state = UILibraryBinaryState()
        _ = prepare(&state)
        let hex = state.activate("code.binary.tab.hex", at: 0)
        _ = prepare(&state)
        let changed = state.overwrite([(0x4000, 255)], at: 0)
        state.goTo(0x4008, select: 8, at: 0)
        state.setQuery("FF", at: 0)
        let map = state.activate("code.binary.tab.map", at: 0),
            back = state.activate("code.binary.tab.hex", at: 0)
        #expect(
            hex && changed && map && back && state.model.cursor == 0x4008
                && state.model.selection == UIByteRange(0x4008, 0x4010)
                && state.model.hex.patch[0x4000] == 255 && state.model.hex.query == "FF")
    }
    @Test func copiedGallerySnapshotHasIndependentSparseEditsAndNoDrawMutation() {
        var original = UILibraryBinaryState()
        let body = prepare(&original, width: 1184)
        var copy = original
        let changed = copy.overwrite([(0x4000, 255)], at: 0)
        let before = copy.model.map.geometryRevision
        var list = DisplayList(width: 1500, height: 5000)
        copy.draw(in: body, into: &list)
        #expect(
            changed && original.model.hex.patch.isEmpty && copy.model.hex.patch[0x4000] == 255
                && copy.model.map.geometryRevision == before)
        original.prepare(in: body, viewport: Rect(0, 0, 1500, 5000), at: 10)
        let oldHeight = original.height
        original.prepare(in: Rect(.nan, 0, 294, 500), viewport: Rect(0, 0, 390, 800), at: 11)
        _ = original.activate("code.binary.tab.hex", at: 9)
        #expect(
            original.lastTime == 10 && original.height == oldHeight && original.model.tab == .map)
    }
}

struct BinaryLargeFixtureMapBudgetTests {
    /// Parent may execute this CPU-only proof with the headless gallery gate.
    /// One explicit100MiB source allocation; never run by init/measure/draw.
    @Test func authoredHundredMiBAllFourMapModesStayWithinCachedLayerBudget() throws {
        let fixture = try #require(UILibraryBinaryFixture.large(megabytes: 100))
        #expect(fixture.buffer.count == 104857600)
        for mode in UIByteMap.Mode.allCases {
            var map = UIByteMap(
                buffer: fixture.buffer, sections: fixture.sections, defaultMode: mode)
            map.prepare(
                id: "budget", in: Rect(0, 0, 300, 500), viewport: Rect(0, 0, 1000, 1000), at: 0)
            var list = DrawingList<ControlAction>(width: 1000, height: 1000)
            map.draw(id: "budget", into: &list)
            let inspection = try #require(UIDrawingLayer.inspect(list.commands))
            #expect(
                map.used == 16384 && map.bytesPerCell == 6400 && list.commands.count < 100
                    && inspection.commandCount < 17000)
            let revision = map.metricRevision, geometry = map.geometryRevision
            map.prepare(
                id: "budget", in: Rect(0, 0, 300, 500), viewport: Rect(0, 0, 1000, 1000), at: 1)
            #expect(map.metricRevision == revision && map.geometryRevision == geometry)
        }
    }
}
