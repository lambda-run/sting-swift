import Foundation
import Testing
import OneShotUI
@testable import StingRender
@testable import OneShotUICatalogSupport

struct MediaCardsGalleryTests {
    private func prepared(_ width: Double = 944, at now: Double = 0, ready: Bool = false) -> (
        UILibraryMediaCardsState, Rect, Rect
    ) {
        var state = UILibraryMediaCardsState()
        let height = state.measure(width: width, viewportWidth: width),
            body = Rect(20, 100, width, height), viewport = Rect(0, 0, width + 40, height + 120)
        state.setImagesReady(ready, at: now)
        state.prepare(in: body, viewport: viewport, at: now, reducedMotion: true)
        return (state, body, viewport)
    }
    private func drawing(_ state: UILibraryMediaCardsState, in body: Rect) -> DisplayList {
        var list = DisplayList(width: body.width + 40, height: body.height + 120)
        state.draw(in: body, into: &list)
        return list
    }
    private func json(_ commands: [DrawCommand]) throws -> Data {
        return try canonicalTestJSON(commands)
    }
    @Test func exactFourCardsAndArtworkRecipesAreRetained() {
        let contents = UILibraryMediaCardsFixture.contents,
            recipes = UILibraryMediaCardsFixture.recipes
        #expect(contents.count == 4 && recipes.count == 4)
        #expect(
            contents.map(\.title) == [
                "Field notes from the Engadin", "Designing for night mode", "The quiet harbour",
                "Colour systems that scale",
            ])
        #expect(
            contents[0].description
                == "A week of early starts and very cold coffee above St. Moritz.")
        #expect(contents.map(\.duration) == ["12:40", "08:15", "05:02", "18:30"])
        #expect(
            contents.map(\.date) == [
                "3 Nov · 4 min read", "29 Oct · 6 min read", "22 Oct · 8 min read",
                "14 Oct · 10 min read",
            ])
        #expect(recipes.map(\.seed) == [2, 3, 5, 7] && recipes.map(\.palette) == [0, 4, 1, 7])
        #expect(recipes.allSatisfy { $0.width == 480 && $0.height == 360 && $0.quality == 0.82 })
        #expect(zip(contents, recipes).allSatisfy { $0.0.imageKey == $0.1.key })
    }
    @Test func loadingNeedsBothOnceVisibleTimerAndActualImages() {
        var state = UILibraryMediaCardsState()
        let height = state.measure(width: 944, viewportWidth: 1280), body = Rect(0, 0, 944, height),
            grid = state.contentBounds(in: body)
        state.setImagesReady(true, at: 0)
        state.prepare(
            in: body, viewport: Rect(0, grid.y, 944, grid.height * 0.19), at: 0, reducedMotion: true
        )
        #expect(!state.seen && !state.loaded && state.nextDeadline == nil)
        state.prepare(
            in: body, viewport: Rect(0, grid.y, 944, grid.height * 0.21), at: 0, reducedMotion: true
        )
        #expect(state.seen && state.nextDeadline == 0.9)
        state.prepare(in: body, viewport: Rect(0, 0, 944, height), at: 0.899, reducedMotion: true)
        #expect(!state.loaded)
        state.prepare(in: body, viewport: Rect(0, 0, 944, height), at: 0.9, reducedMotion: true)
        #expect(state.loaded && state.models.allSatisfy { !$0.loading })
        var waiting = prepared(944, ready: false).0
        waiting.prepare(in: body, viewport: Rect(0, 0, 944, height), at: 1, reducedMotion: true)
        #expect(waiting.delayElapsed && !waiting.loaded && waiting.nextDeadline == nil)
        waiting.setImagesReady(true, at: 1.1)
        #expect(waiting.loaded && waiting.models.allSatisfy { !$0.loading })
    }
    @Test func sourceTimerCompletesOffscreenWithoutRecurringPastDeadline() {
        var (state, body, viewport) = prepared(944, ready: true)
        state.prepare(in: body, viewport: viewport, at: 0.9, available: false, reducedMotion: true)
        #expect(
            state.loaded && state.delayElapsed && !state.isAnimating && state.nextDeadline == nil)
        state.prepare(in: body, viewport: viewport, at: 3, available: true, reducedMotion: true)
        #expect(state.loaded && state.models.allSatisfy { !$0.loading })
    }
    @Test func gridUsesSource230MinimumAndSixteenGapAcrossWidthsAndCoarseMode() {
        for width in [230.0, 294, 476, 700, 944, 1214] {
            for coarse in [false, true] {
                var state = UILibraryMediaCardsState()
                let height = state.measure(width: width, viewportWidth: width, coarse: coarse),
                    body = Rect(20, 40, width, height)
                state.prepare(
                    in: body, viewport: Rect(0, 0, width + 40, height + 80), at: 0,
                    reducedMotion: true, coarse: coarse)
                let frames = state.cardFrames(in: body),
                    columns = max(1, Int(floor((width + 16) / 246)))
                #expect(
                    frames.count == 4
                        && frames.allSatisfy {
                            $0.width >= min(230, width) - 0.001 && $0.x >= body.x
                                && $0.x + $0.width <= body.x + width + 0.001
                        })
                if columns > 1 {
                    #expect(
                        abs(frames[1].x - frames[0].x - frames[0].width - 16) < 0.001
                            && frames[0].height == frames[1].height)
                }
                if columns < 4 { #expect(frames[columns].y == frames[0].y + frames[0].height + 16) }
            }
        }
    }
    @Test func actualLoadedControlsOnlyBookmarkAndChangesAreTyped() {
        var (state, body, viewport) = prepared(294, ready: true)
        state.prepare(in: body, viewport: viewport, at: 0.9, reducedMotion: true)
        let list = drawing(state, in: body), actions = list.hits.filter(\.acceptsInput)
        #expect(
            actions.count == 4
                && actions.allSatisfy {
                    $0.value.hasPrefix("media.cards.card.") && $0.value.hasSuffix(".bookmark")
                })
        let unknown = state.activate("media.cards.card.0.article", at: 1),
            changed = state.activate("media.cards.card.0.bookmark", at: 1)
        #expect(!unknown && changed && state.models[0].bookmarked)
        let effects = state.takeEffects()
        #expect(effects == [.bookmarkChange(index: 0, value: true)])
        let repeated = state.takeEffects()
        #expect(repeated.isEmpty)
    }
    @Test func readOnlyDrawingAndSnapshotCopiesDoNotAlterReadinessOrContent() throws {
        var (state, body, viewport) = prepared(294, ready: true)
        let copy = state, before = try json(drawing(copy, in: body).commands)
        _ = drawing(state, in: body)
        _ = drawing(state, in: body)
        state.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        #expect(state.loaded && !copy.loaded && copy.models.allSatisfy(\.loading))
        #expect(try json(drawing(copy, in: body).commands) == before)
        state.setImagesReady(false, at: .nan)
        state.prepare(in: Rect(.nan, 0, 294, 500), viewport: viewport, at: 2)
        #expect(state.loaded && state.lastTime == 1)
    }
}
