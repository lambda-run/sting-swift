import Foundation
import Testing
import OneShotUI
@testable import StingRender

struct MediaArtworkCacheTests {
    @Test func sourceSeaHasSkyAtTopAndOceanAtBottomInPreparedImageRowOrder() throws {
        var cache = UIMediaArtworkCache()
        let recipe = UIMediaArtwork.Recipe(kind: .sea, width: 80, height: 60, seed: 5, palette: 1)
        let prepared = cache.prepare(recipe), pixels = try #require(prepared)
        let bytes = [UInt8](pixels.bytes), top = 0, bottom = (pixels.height - 1) * pixels.width * 4
        // Deliberately asymmetric: an accidental CGContext/CGImage row flip
        // changes a light sky pixel into a dark ocean pixel at the texture top.
        #expect(pixels.width == 80 && pixels.height == 60 && bytes.count == 80 * 60 * 4)
        #expect(bytes[top] > 180 && bytes[top + 1] > 180 && bytes[top + 2] > 180)
        #expect(bytes[bottom] < 40 && bytes[bottom + 1] < 120 && bytes[bottom + 2] < 160)
        #expect(stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 255 })
    }
    @Test func opaqueTerrainBottomRowsHaveNoInternalStripSeams() throws {
        for kind in [UIMediaArtwork.Kind.mountains, .dunes] {
            var cache = UIMediaArtworkCache()
            let
                result = cache.prepare(
                    .init(kind: kind, width: 130, height: 93, seed: 2, palette: 0)),
                pixels = try #require(result), bytes = [UInt8](pixels.bytes),
                row = (pixels.height - 2) * pixels.width * 4
            // Source final layer covers every bottom pixel with palette[4].
            // Filling separate antialiased quads leaves lighter boundary seams.
            for x in 1..<(pixels.width - 1) {
                let offset = row + x * 4
                #expect(
                    abs(Int(bytes[offset]) - 30) <= 1 && abs(Int(bytes[offset + 1]) - 41) <= 1
                        && abs(Int(bytes[offset + 2]) - 59) <= 1 && bytes[offset + 3] == 255)
            }
        }
    }
    @Test func immutableRecipeCacheDoesNoCommandOrRasterWorkOnWarmPrepare() throws {
        var cache = UIMediaArtworkCache()
        let recipe = UIMediaArtwork.Recipe(
            kind: .city, width: 400, height: 400, seed: 44, palette: 2)
        let cold = cache.prepare(recipe), first = try #require(cold),
            prepared = cache.preparationCount, commands = cache.commandPreparationCount
        let warm = cache.prepare(recipe), second = try #require(warm)
        #expect(
            first.bytes == second.bytes && cache.preparationCount == prepared
                && cache.commandPreparationCount == commands)
        #expect(
            cache.pixels(forKey: recipe.key)?.bytes == first.bytes && cache.cachedCount == 1
                && cache.cachedBytes == 400 * 400 * 4)
    }
    @Test func countAndByteBoundsEvictLeastRecentWithoutSharedGlobalOwnership() {
        var cache = UIMediaArtworkCache(maximumBytes: 32 * 32 * 4 * 2, maximumCount: 2),
            copy = cache
        let a = UIMediaArtwork.Recipe(kind: .abstract, width: 32, height: 32, seed: 1, palette: 0),
            b = UIMediaArtwork.Recipe(kind: .abstract, width: 32, height: 32, seed: 2, palette: 0),
            c = UIMediaArtwork.Recipe(kind: .abstract, width: 32, height: 32, seed: 3, palette: 0)
        let first = cache.prepare(a), second = cache.prepare(b), warm = cache.prepare(a),
            third = cache.prepare(c)
        #expect(first != nil && second != nil && warm != nil && third != nil)
        #expect(
            cache.cachedCount == 2 && cache.cachedBytes == 32 * 32 * 4 * 2
                && cache.pixels(forKey: a.key) != nil && cache.pixels(forKey: b.key) == nil)
        #expect(copy.cachedCount == 0)
        let separate = copy.prepare(b)
        #expect(separate != nil && copy.cachedCount == 1 && cache.cachedCount == 2)
        let invalid = cache.prepare(.init(kind: .sea, width: 4097, height: 1, seed: 1, palette: 0))
        #expect(invalid == nil && cache.cachedCount == 2)
    }
}
