import Foundation
import Testing
@testable import OneShotUI
@testable import StingRender
@testable import OneShotUICatalogSupport

struct MasonryGalleryFixtureTests {
    private func ready() -> UILibraryMasonryGalleryState {
        var m = UILibraryMasonryGalleryState()
        let h = m.measure(width: 390, viewportWidth: 390)
        m.prepare(
            in: Rect(0, 0, 390, h), viewport: Rect(0, 100, 390, 1100),
            lightboxViewport: Rect(0, 0, 390, 1200), at: 0, reducedMotion: true)
        return m
    }
    @Test func exactFortyRecipesRetainFixedPerKindTitlesAndBatchRandomIndices() throws {
        let items = UILibraryMasonryGalleryFixture.items(count: 40)
        #expect(
            items.count == 40 && Set(items.map(\.id)).count == 40
                && Set(items.map(\.title)).count == 5)
        #expect(
            Array(items.prefix(5)).map(\.title) == [
                "Alpine morning", "Harbour dusk", "Rooftops", "Soft hills", "Mood board",
            ])
        #expect(Array(items.prefix(8)).map(\.ratio) == [1.25, 1, 1.6, 0.75, 1.35, 1.1, 1.5, 0.9])
        for i in 0..<40 {
            let small = try #require(UILibraryMasonryGalleryFixture.recipe(index: i, full: false)),
                full = try #require(UILibraryMasonryGalleryFixture.recipe(index: i, full: true))
            #expect(
                small.width == 360 && full.width == 1100 && small.seed == UInt32(i + 1)
                    && small.palette == (i * 5) % 8 && small.quality == 0.8 && full.quality == 0.88)
            #expect(
                small.height == Int((360 * items[i].ratio).rounded())
                    && full.height == Int((1100 * items[i].ratio).rounded()))
        }
    }
    @Test func firstVisibleEntryRequestsSixteenThumbnailsWithoutOffscreenJobsOrHeightChanges()
        throws
    {
        var offscreen = UILibraryMasonryGalleryState()
        let reserved = offscreen.measure(width: 390, viewportWidth: 390)
        offscreen.prepare(
            in: Rect(0, 5000, 390, reserved), viewport: Rect(0, 0, 390, 1200), at: 0,
            reducedMotion: true)
        let hiddenEffects = offscreen.takeEffects()
        #expect(
            offscreen.assetRequests.isEmpty
                && !hiddenEffects.contains {
                    if case .prepareImage = $0 { return true }
                    return false
                })
        var m = ready()
        let requests = m.takeEffects().compactMap {
            if case .prepareImage(let r) = $0 { return r }
            return nil
        }
        #expect(
            requests.count == 16 && requests.allSatisfy { !$0.full && $0.viewerGeneration == nil })
        let first = try #require(requests.first), height = m.height,
            wrong = m.completeAsset(generation: first.generation, key: "wrong", ready: true, at: 1),
            ready = m.completeAsset(
                generation: first.generation, key: first.key, ready: true, at: 1)
        _ = m.measure(width: 390, viewportWidth: 390)
        #expect(
            !wrong && ready && m.height == height && m.model.items.first?.thumbnailKey == first.key)
        let stale = m.completeAsset(
            generation: first.generation, key: first.key, ready: true, at: 1)
        #expect(!stale)
    }
    @Test func loadMoreAddsEightUntilFortyAndLocalSaveResolvesAt350Milliseconds() throws {
        var m = ready()
        _ = m.takeEffects()
        for (step, count) in [24, 32, 40].enumerated() {
            let accepted = m.activate(m.id(for: .loadMore), at: Double(step + 1))
            #expect(accepted && m.model.items.count == count && m.model.hasMore == (count < 40))
        }
        let end = m.activate(m.id(for: .loadMore), at: 3)
        #expect(!end)
        let saved = m.activate(m.id(for: .save(.number(0))), at: 4)
        #expect(saved && m.nextDeadline == 4.35)
        let h = m.measure(width: 390, viewportWidth: 390)
        m.prepare(
            in: Rect(0, 0, 390, h), viewport: Rect(0, 0, 390, 1200), at: 4.349, reducedMotion: true)
        #expect(m.model.saving.count == 1 && m.model.saved.isEmpty)
        m.prepare(
            in: Rect(0, 0, 390, h), viewport: Rect(0, 0, 390, 1200), at: 4.35, reducedMotion: true)
        let effects = m.takeEffects()
        #expect(
            m.model.saving.isEmpty && m.model.saved == [.number(0)]
                && effects.contains(
                    .toast(title: "Saved", description: "Alpine morning", tone: .success))
        )
    }
    @Test func viewerUsesWholeWindowViewportAndOnlyModalControlsAreNavigationStops() throws {
        var m = ready()
        let opened = m.activate(m.id(for: .open(.number(0))), at: 1), height = m.height
        m.prepare(
            in: Rect(0, 0, 390, height), viewport: Rect(0, 100, 390, 1100),
            lightboxViewport: Rect(0, 0, 390, 1200), at: 1, reducedMotion: true)
        #expect(opened && m.model.lightbox.layout?.viewport == Rect(0, 0, 390, 1200))
        var list = DisplayList(width: 390, height: 1200)
        m.draw(in: Rect(0, 0, 390, height), into: &list)
        m.drawOverlays(viewport: Rect(0, 0, 390, 1200), into: &list)
        let candidates = m.navigationCandidates(hits: list.hits)
        #expect(
            !candidates.isEmpty
                && candidates.allSatisfy { $0.value.hasPrefix("media.masonry.lightbox.") }
                && candidates.contains { $0.value == m.lightboxID(for: .close) })
        let first = try canonicalTestJSON(list)
        var again = DisplayList(width: 390, height: 1200)
        m.draw(in: Rect(0, 0, 390, height), into: &again)
        m.drawOverlays(viewport: Rect(0, 0, 390, 1200), into: &again)
        #expect(try canonicalTestJSON(again) == first)
    }
}
