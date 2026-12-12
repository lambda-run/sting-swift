import Foundation
import Testing
import OneShotUI
@testable import StingRender
@testable import OneShotUICatalogSupport

struct CatalogGeometryBatchTests {
    @Test func measurementWidthsMatchCardsWithoutResolvingRows() {
        for width in [420.0, 759.5, 760.0, 920.0, 1119.5, 1120.0, 1280.0, 2048.0] {
            UILibrary.withGalleryGeometryCache {
                let column = UILibrary.columnBodyWidth(width: width)
                let full = UILibrary.componentFullBodyWidth(width: width)
                #expect(UILibrary.galleryGeometryResolutionCount == 0)
                let geometry = UILibrary.geometry(width: width)
                for id in [115, 116, 117, 121, 151, 156, 160] {
                    #expect(column == max(0, geometry.card(id).width - UILibrary.cardInset * 2))
                }
                for id in [118, 119, 122, 154] {
                    #expect(full == max(0, geometry.card(id).width - UILibrary.cardInset * 2))
                }
            }
        }
    }

    @Test func frozenFrameGeometryIsScopedToItsWidthAndLifetime() {
        UILibrary.withTagsHeight(600) {
            #expect(UILibrary.frameGeometry == nil)
            UILibrary.withFrozenGalleryGeometry(width: 1280) {
                let card = UILibrary.frameGeometry?.card(111)
                #expect(card != nil && UILibrary.card(111, width: 1280) == card)
                #expect(UILibrary.card(111, width: 390).width != card?.width)
                #expect(UILibrary.card(111, width: 1280, scroll: 24).y == (card?.y ?? 0) - 24)
            }
            #expect(UILibrary.frameGeometry == nil)
        }
    }

    @Test func visibleRowsMatchFullScanAtCardEdges() {
        let height = 900.0, viewportTop = UILibrary.contentTop - 8
        for width in [390.0, 920.0, 1280.0] {
            let geometry = UILibrary.geometry(width: width)
            let cards = UILibrary.componentOrder.map { id in (id, geometry.card(id)) }
            let scrolls = cards.flatMap { _, card in
                let top = card.y - height, bottom = card.y + card.height - viewportTop
                return [top, top + 0.01, bottom, bottom + 0.01]
            }
            for scroll in scrolls {
                let expected = Set(
                    cards.compactMap { id, card in
                        card.y + card.height - scroll >= viewportTop && card.y - scroll < height
                            ? id : nil
                    })
                #expect(geometry.visibleComponents(height: height, scroll: scroll) == expected)
            }
        }
    }

    @Test func successiveScrollEventsReusePlacementUntilCardHeightsChange() {
        let cache = UILibrary.GalleryGeometryCache()
        func position(scroll: Double, tagsHeight: Double) -> (Rect, Int) {
            UILibrary.withGalleryGeometryCache(cache) {
                UILibrary.withTagsHeight(tagsHeight) {
                    let rect = UILibrary.card(111, width: 1280, scroll: scroll)
                    return (rect, UILibrary.galleryGeometryResolutionCount)
                }
            }
        }
        let first = position(scroll: 0, tagsHeight: 600)
        let moved = position(scroll: 24, tagsHeight: 600)
        #expect(first.1 == 1 && moved.1 == 1 && moved.0.y == first.0.y - 24)
        let resized = position(scroll: 24, tagsHeight: 920)
        #expect(resized.1 == 2 && resized.0.y == moved.0.y + 320)
    }

    @Test func scopedAndFallbackCachesAgreeWithAllHeightOverrides() {
        for width in [390.0, 1280.0] {
            UILibrary.$galleryTagsHeight.withValue(820) {
                UILibrary.$galleryUpgradeHeight.withValue(480) {
                    UILibrary.$galleryNavigationHeights.withValue([115: 600, 116: 400, 117: 450]) {
                        UILibrary.$galleryComponentHeights.withValue([
                            118: 520, 120: 700, 154: 640, 176: 380,
                        ]) {
                            #expect(UILibrary.galleryGeometryResolutionCount == 0)
                            let baseline = (0..<UILibrary.componentCount).map {
                                UILibrary.card($0, width: width)
                            }
                            let baselineHeight = UILibrary.contentHeight(width: width)
                            #expect(UILibrary.galleryGeometryResolutionCount == 0)
                            UILibrary.withGalleryGeometry(width: width) {
                                for index in baseline.indices {
                                    #expect(UILibrary.card(index, width: width) == baseline[index])
                                }
                                #expect(UILibrary.contentHeight(width: width) == baselineHeight)
                                #expect(UILibrary.galleryGeometryResolutionCount == 1)
                            }
                            #expect(UILibrary.galleryGeometryResolutionCount == 0)
                        }
                    }
                }
            }
        }
    }

    @Test func placementDrawingAndNavigationShareOneHeightResolution() {
        let width = 1280.0, height = 1000.0
        let state = UILibraryState()
        UILibrary.withComponentHeights(state: state) {
            UILibrary.withNavigationHeights(state: state) {
                UILibrary.withTagsHeight(600) {
                    UILibrary.withUpgradeHeight(400) {
                        UILibrary.withGalleryGeometry(width: width) {
                            let initial = UILibrary.galleryGeometryResolutionCount
                            #expect(initial == 1)
                            let frames = (0..<UILibrary.componentCount).map {
                                UILibrary.card($0, width: width)
                            }
                            let scroll = UILibrary.navigationScrollTarget(
                                120, width: width, height: height)
                            _ = UILibrary.navigationSelection(
                                state, width: width, height: height, scroll: scroll)
                            var presentation = UILibraryPresentation()
                            presentation.reduceMotion = true
                            _ = UILibrary.draw(
                                state: state, width: width, height: height, scroll: scroll,
                                presentation: presentation)
                            for index in frames.indices {
                                let shifted = UILibrary.card(index, width: width, scroll: scroll)
                                #expect(
                                    shifted.x == frames[index].x
                                        && shifted.y == frames[index].y - scroll)
                                #expect(
                                    shifted.width == frames[index].width
                                        && shifted.height == frames[index].height)
                            }
                            #expect(
                                UILibrary.contentHeight(width: width) > frames.map {
                                    $0.y + $0.height
                                }.max()!)
                            let final = UILibrary.galleryGeometryResolutionCount
                            #expect(final == initial)
                        }
                    }
                }
            }
        }
    }

    @Test func rawNestedTaskLocalOverridesAndWidthsHaveExactCacheKeys() {
        UILibrary.withTagsHeight(600) {
            UILibrary.withGalleryGeometry(width: 1280) {
                let outer = UILibrary.card(111, width: 1280)
                let initial = UILibrary.galleryGeometryResolutionCount
                UILibrary.$galleryTagsHeight.withValue(1000) {
                    #expect(abs(UILibrary.card(111, width: 1280).y - outer.y - 400) < 0.001)
                    #expect(
                        UILibrary.galleryGeometryResolutionCount == initial + 1)
                    // Repeated reads in the exact same nested context add no work.
                    _ = UILibrary.navigationSelection(
                        UILibraryState(), width: 1280, height: 1000, scroll: 0)
                    #expect(
                        UILibrary.galleryGeometryResolutionCount == initial + 1)
                }
                #expect(UILibrary.card(111, width: 1280) == outer)
                #expect(UILibrary.galleryGeometryResolutionCount == initial + 1)
                let narrow = UILibrary.card(111, width: 390)
                #expect(narrow.width != outer.width)
                #expect(UILibrary.galleryGeometryResolutionCount == initial + 2)
                #expect(UILibrary.card(111, width: 1280) == outer)
                #expect(UILibrary.galleryGeometryResolutionCount == initial + 2)
            }
        }
    }

    @Test func componentHeightOverrideMovesActualRowAndRestoresItsOuterSnapshot() {
        let width = 1280.0
        UILibrary.withGalleryGeometry(width: width) {
            let outer = (0..<UILibrary.componentCount).map { UILibrary.card($0, width: width) }
            let sibling =
                outer.indices.filter { $0 != 120 && outer[$0].y == outer[120].y }.map {
                    outer[$0].height
                }.max() ?? 0
            let expanded = max(outer[120].height, sibling) + 400
            UILibrary.$galleryComponentHeights.withValue([120: expanded]) {
                let changed = UILibrary.card(120, width: width)
                #expect(changed.height == expanded && changed.y == outer[120].y)
                let delta = max(expanded, sibling) - max(outer[120].height, sibling)
                #expect(abs(UILibrary.card(118, width: width).y - outer[118].y - delta) < 0.001)
                let work = UILibrary.galleryGeometryResolutionCount
                for index in outer.indices { _ = UILibrary.card(index, width: width) }
                #expect(
                    UILibrary.galleryGeometryResolutionCount == work)
            }
            #expect(UILibrary.card(120, width: width) == outer[120])
            #expect(UILibrary.card(118, width: width) == outer[118])
        }
    }

    @Test func upgradeAndNavigationOverridesAlsoInvalidateTheirExactSnapshots() {
        UILibrary.withGalleryGeometry(width: 1280) {
            let upgrade = UILibrary.card(112, width: 1280), tabs = UILibrary.card(115, width: 1280)
            let initial = UILibrary.galleryGeometryResolutionCount
            UILibrary.$galleryUpgradeHeight.withValue(upgrade.height + 300) {
                #expect(UILibrary.card(112, width: 1280).height == upgrade.height + 300)
                #expect(UILibrary.galleryGeometryResolutionCount == initial + 1)
            }
            UILibrary.$galleryNavigationHeights.withValue([115: tabs.height + 400]) {
                #expect(UILibrary.card(115, width: 1280).height == tabs.height + 400)
                #expect(UILibrary.galleryGeometryResolutionCount == initial + 2)
            }
            #expect(UILibrary.card(112, width: 1280) == upgrade)
            #expect(UILibrary.card(115, width: 1280) == tabs)
            #expect(UILibrary.galleryGeometryResolutionCount == initial + 2)
        }
    }

    @Test func childTasksSharingAnInheritedCacheKeepIndependentAnimatedContexts() async {
        let tasks = UILibrary.withTagsHeight(600) {
            UILibrary.withGalleryGeometry(width: 1280) {
                [600.0, 1000.0].map { height in
                    Task {
                        await UILibrary.$galleryTagsHeight.withValue(height) {
                            await Task.yield()
                            return UILibrary.card(111, width: 1280).y
                        }
                    }
                }
            }
        }
        let first = await tasks[0].value, second = await tasks[1].value
        #expect(abs(second - first - 400) < 0.001)
    }
}
