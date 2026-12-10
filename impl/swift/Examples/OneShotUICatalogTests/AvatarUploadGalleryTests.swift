import Foundation
import OneShotUI
import StingRender
import OneShotUICatalogSupport
import Testing

struct AvatarUploadGalleryTests {
    private func canonical(_ value: DisplayList) throws -> Data {
        return try canonicalTestJSON(value)
    }
    @Test func fixtureUsesExactRecipeAndPreparedKeyWithoutAnExportConsumer() throws {
        var state = UILibraryAvatarUploadState()
        let recipe = UILibraryAvatarUploadState.fixtureRecipe
        #expect(
            recipe.kind == .city && recipe.width == 400 && recipe.height == 400 && recipe.seed == 44
                && recipe.palette == 2 && recipe.quality == 0.82)
        let height = state.measure(width: 300, viewportWidth: 390), body = Rect(20, 30, 300, height)
        state.prepare(in: body, viewport: Rect(0, 0, 390, 900), at: 0, reducedMotion: true)
        #expect(
            state.model.imageKey == recipe.key && state.model.naturalWidth == 400
                && state.model.zoom == 1.2 && !state.model.exportEnabled
                && state.nextDeadline == nil)
        var first = DisplayList(width: 390, height: 900),
            second = DisplayList(width: 390, height: 900)
        state.draw(in: body, into: &first)
        state.draw(in: body, into: &second)
        #expect(try canonical(first) == canonical(second))
        #expect(
            first.hits.contains {
                $0.value == "media.avatar.choose" && $0.accessibilityLabel == "Choose photo"
            })
        #expect(first.hits.first { $0.value == "media.avatar.zoom" }?.slider?.step == 0.01)
    }
    @Test func loadingPlaceholderHasSourceHeightAndInstallsOnlyPreparedFixtureData() throws {
        var state = UILibraryAvatarUploadState(imageReady: false)
        let fine = state.measure(width: 300, viewportWidth: 390), body = Rect(20, 30, 300, fine)
        state.prepare(in: body, viewport: Rect(0, 0, 390, 900), at: 1, reducedMotion: false)
        #expect(!state.imageReady && state.panel.height == 325 && state.isAnimating)
        var loading = DisplayList(width: 390, height: 900)
        state.draw(in: body, into: &loading)
        #expect(!loading.hits.contains { $0.value.hasPrefix("media.avatar.") })
        state.prepare(in: body, viewport: Rect(0, 0, 390, 900), at: 2, available: false)
        #expect(!state.isAnimating)
        let stale = state.installFixture(at: 1), installed = state.installFixture(at: 2)
        #expect(!stale && installed && state.imageReady)
        let coarse = state.measure(width: 300, viewportWidth: 390, coarse: true)
        var placeholder = UILibraryAvatarUploadState(imageReady: false)
        let placeholderHeight = placeholder.measure(width: 300, viewportWidth: 390, coarse: true)
        #expect(coarse == placeholderHeight && coarse > fine)
    }
    @Test func realChooseIntentAndErrorsRemainGenerationSafeAndReflowInsideBody() throws {
        var state = UILibraryAvatarUploadState()
        let h = state.measure(width: 300, viewportWidth: 390), body = Rect(20, 30, 300, h)
        state.prepare(in: body, viewport: Rect(0, 0, 390, 900), at: 0, reducedMotion: true)
        let activated = state.activate("media.avatar.choose", at: 1), effects = state.takeEffects()
        let request = try #require(
            effects.compactMap {
                if case .choose(let request) = $0 { return request }
                return nil
            }.first)
        #expect(activated && state.model.imageKey == UILibraryAvatarUploadState.fixtureRecipe.key)
        let failed = state.failChoice(request, failure: .notImage, at: 2)
        let expanded = state.measure(width: 300, viewportWidth: 390),
            nextBody = Rect(20, 30, 300, expanded)
        state.prepare(in: nextBody, viewport: Rect(0, 0, 390, 900), at: 2, reducedMotion: true)
        var drawing = DisplayList(width: 390, height: 900)
        state.draw(in: nextBody, into: &drawing)
        #expect(
            failed && expanded > h
                && drawing.hits.contains {
                    $0.value == "media.avatar.error" && $0.accessibilityOnly == true
                })
        #expect(
            state.controlID(.crop) == "media.avatar.crop"
                && state.control(for: "media.avatar.zoom") == .zoom)
        let box = try #require(state.model.presentedCropBox), before = state.model.zoom
        let wheel = state.wheel(deltaY: -1, x: box.x + 80, y: box.y + 80, at: 3),
            outside = state.wheel(deltaY: -1, x: 0, y: 0, at: 4)
        #expect(wheel && !outside && state.model.zoom > before)
    }
}
