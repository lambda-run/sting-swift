import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct MediaPortsGalleryTests {
    private func prepare(
        _ state: inout UILibraryState, width: Double, index: Int, at time: Double = 0
    ) -> Double {
        let viewport = Rect(0, UILibrary.contentTop - 8, width, 2600 - UILibrary.contentTop + 8)
        let column = UILibrary.card(147, width: width).width - 40
        state.mediaPorts.measure(
            .init(
                fullWidth: UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40,
                columnWidth: column,
                viewport: viewport))
        return UILibrary.withComponentHeights(state: state) {
            let scroll = UILibrary.navigationScrollTarget(index, width: width, height: 2600)
            state.mediaPorts.prepare(
                .init(
                    bodies: UILibrary.mediaPortBodies(width: width, scroll: scroll),
                    viewport: viewport,
                    overlayViewport: Rect(0, 0, width, 2600),
                    at: time,
                    reducedMotion: true))
            return scroll
        }
    }

    @Test func mediaRowsUseSourceWidthsStableIDsAndSharedHeightSnapshots() throws {
        #expect(
            Array(UILibrary.componentTitles[145...147]) == [
                "Masonry gallery", "Media cards", "Avatar upload",
            ])
        #expect(Set(UILibrary.componentOrder) == Set(0..<UILibrary.componentCount))
        let group = try #require(UILibrary.navigationGroups.first { $0.id == "media" })
        #expect(group.items.map(\.target) == [17, 105, 99, 145, 146, 16, 158, 147])
        for width in [390.0, 1280] {
            var state = UILibraryState()
            _ = prepare(&state, width: width, index: 145)
            UILibrary.withComponentHeights(state: state) {
                for index in 145...146 {
                    let card = UILibrary.card(index, width: width)
                    #expect(card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
                    #expect(card.height == state.mediaPorts.heights[index])
                }
                #expect(UILibrary.card(147, width: width).height == state.mediaPorts.avatar.height)
                if width == 1280 {
                    #expect(
                        UILibrary.card(147, width: width).width
                            < UILibrary.card(146, width: width).width)
                }
            }
        }
    }

    @Test func offscreenMediaDoesNotStartImageJobsAndAcknowledgmentDoesNotMutateCopies() throws {
        var ports = UILibraryMediaPortsState()
        let viewport = Rect(0, 144, 1280, 1500)
        ports.measure(
            .init(
                fullWidth: 944,
                columnWidth: 440,
                viewport: viewport))
        var bodies = Dictionary(
            uniqueKeysWithValues: (145...147).map {
                ($0, Rect(268, 20_000, ($0 == 147 ? 440 : 944), ports.heights[$0] ?? 0))
            })
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        let offscreenEffects = ports.takeEffects()
        #expect(offscreenEffects.isEmpty)
        bodies[145] = Rect(268, 164, 944, ports.masonry.height)
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 1,
                reducedMotion: true))
        let effects = ports.takeEffects()
        let requests = effects.compactMap { effect -> UILibraryMasonryGalleryState.AssetRequest? in
            if case .masonry(.prepareImage(let request)) = effect { return request }
            return nil
        }
        let request = try #require(requests.first)
        let copy = ports
        let accepted = ports.masonry.completeAsset(
            generation: request.generation, key: request.key, ready: true, at: 2)
        #expect(accepted)
        #expect(ports.masonry.model.items.contains { $0.thumbnailKey == request.key })
        #expect(!copy.masonry.model.items.contains { $0.thumbnailKey == request.key })
    }

    @Test func viewerOwnsFullWindowHitsAndKeyboardNavigationAboveFixedHeader() throws {
        var state = UILibraryState()
        let width = 1280.0, scroll = prepare(&state, width: width, index: 145)
        let value = state.mediaPorts.masonry.id(for: .open(.number(0)))
        let opened = state.mediaPorts.activate(value, at: 1)
        #expect(opened && state.mediaPorts.isModal)
        let bodies = UILibrary.withComponentHeights(state: state) {
            UILibrary.mediaPortBodies(width: width, scroll: scroll)
        }
        state.mediaPorts.prepare(
            .init(
                bodies: bodies,
                viewport: Rect(0, 144, width, 2456),
                overlayViewport: Rect(0, 0, width, 2600),
                at: 2,
                reducedMotion: true))
        var presentation = UILibraryPresentation()
        presentation.hintTime = 2
        presentation.time = 2
        presentation.reduceMotion = true
        let list = UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(
                state: state, width: width, height: 2600, scroll: scroll, presentation: presentation
            )
        }
        let geometry = try #require(state.mediaPorts.masonry.model.lightbox.layout)
        #expect(geometry.viewport == Rect(0, 0, width, 2600))
        #expect(
            !list.hits.isEmpty
                && list.hits.allSatisfy { $0.value.hasPrefix("media.masonry.lightbox") })
        let candidates = state.mediaPorts.navigationCandidates(hits: list.hits)
        #expect(
            candidates.contains { $0.value == state.mediaPorts.masonry.lightboxID(for: .close) })
        #expect(
            !candidates.contains { $0.value.hasSuffix(".stage") || $0.value.hasSuffix(".backdrop") }
        )
        #expect(UIDrawingLayer.inspect(list.commands) != nil)
        _ = try JSONEncoder().encode(list)
    }

    @Test func childEffectsSurviveCopyOnWriteCollectionForChooserCaptureAndBookmark() throws {
        var ports = UILibraryMediaPortsState()
        let viewport = Rect(0, 0, 1280, 5000)
        ports.avatar = UILibraryAvatarUploadState(imageReady: true)
        ports.measure(
            .init(
                fullWidth: 944,
                columnWidth: 440,
                viewport: viewport))
        let bodies = [
            146: Rect(20, 20, 944, ports.cards.height),
            147: Rect(20, 3000, 440, ports.avatar.height),
        ]
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        ports.cards.setImagesReady(true, at: 0)
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 1,
                reducedMotion: true))
        _ = ports.takeEffects()
        let untouched = ports
        let chosen = ports.activate(ports.avatar.controlID(.choose), at: 2)
        let chooseEffects = ports.takeEffects()
        #expect(
            chosen
                && chooseEffects.contains {
                    if case .avatar(.choose) = $0 { return true }
                    return false
                })
        let box = try #require(ports.avatar.model.presentedCropBox)
        let pressed = ports.avatar.pointerDown(
            ports.avatar.controlID(.crop), x: box.x + 80, y: box.y + 80, at: 3)
        let captureEffects = ports.takeEffects()
        #expect(
            pressed
                && captureEffects.contains {
                    if case .avatar(.capturePointer(_, true)) = $0 { return true }
                    return false
                })
        let bookmarked = ports.activate(ports.cards.cardID(0) + ".bookmark", at: 4)
        let bookmarkEffects = ports.takeEffects()
        #expect(
            bookmarked
                && bookmarkEffects.contains {
                    if case .cards(.bookmarkChange(index: 0, value: true)) = $0 { return true }
                    return false
                })
        var copy = untouched
        let untouchedEffects = copy.takeEffects()
        #expect(
            untouchedEffects.isEmpty && copy.avatar.model.pendingChoice == nil
                && !copy.avatar.isCapturing)
    }
}
