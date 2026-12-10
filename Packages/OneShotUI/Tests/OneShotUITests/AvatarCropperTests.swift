import Foundation
import Testing
@testable import OneShotUI

struct AvatarCropperTests {
    private func ready(
        width: Int = 400, height: Int = 400, zoom: Double = 1.2, export: Bool = false
    ) -> UIAvatarCropper {
        var model = UIAvatarCropper(
            imageKey: "photo", naturalWidth: width, naturalHeight: height, defaultZoom: zoom,
            exportEnabled: export)
        model.prepare(
            in: Rect(20, 30, 600, 500), viewport: Rect(0, 0, 1000, 1000), at: 0, reducedMotion: true
        )
        _ = model.takeEffects()
        return model
    }
    private func canonical<T: Encodable>(_ value: T) throws -> Data {
        return try canonicalTestJSON(value)
    }
    private struct Snapshot: Encodable {
        let image: String?, width, height: Int, zoom: Double, offset, visibleOffset: UIChartVertex,
            error: String?, time: Double, imageGeneration, cropGeneration, revision: UInt64,
            deadline: Double?, choice: UInt64?, export: UInt64?, pointers: [Int],
            points: [Int: UIChartVertex], dragging, pinching, visible, disposed: Bool, effects: Int,
            geometry: Int, commands: [DrawCommand]
    }
    private func snapshot(_ m: UIAvatarCropper) throws -> Data {
        var drawing = DrawingList<ControlAction>(width: 1000, height: 1000)
        m.draw(into: &drawing)
        return try canonical(
            Snapshot(
                image: m.imageKey, width: m.naturalWidth, height: m.naturalHeight, zoom: m.zoom,
                offset: m.offset, visibleOffset: m.visibleOffset, error: m.errorMessage,
                time: m.lastTime, imageGeneration: m.imageGeneration,
                cropGeneration: m.cropGeneration, revision: m.contentRevision,
                deadline: m.exportDeadline, choice: m.pendingChoice?.generation,
                export: m.pendingExport?.generation, pointers: m.activePointerIDs, points: m.points,
                dragging: m.isDragging, pinching: m.isPinching, visible: m.visible,
                disposed: m.disposed, effects: m.effects.count, geometry: m.geometryRevision,
                commands: drawing.commands))
    }
    @Test func defaultTransformAndOriginalPixelExportMatchSourceCanvasMath() throws {
        let m = ready(), g = try #require(m.layout), d = try #require(m.cropDescriptor)
        #expect(g.cropBox.width == 160 && g.circle.width == 140 && g.cropBox.x == 20)
        #expect(m.zoom == 1.2 && abs(m.imageScale - 0.48) < 1e-12 && m.imageSize.width == 192)
        #expect(
            abs(d.sourceRect.x - 54.16666666666666) < 1e-10
                && abs(d.sourceRect.width - 291.6666666666667) < 1e-10)
        #expect(
            d.imageKey == "photo" && d.naturalWidth == 400 && d.outputPixels == 256
                && d.circularMask)
        let output = Rect(0, 0, 256, 256), image = try #require(d.imageRect(in: output))
        #expect(
            abs(image.width - 192 * 256 / 140) < 1e-9
                && abs(image.x - (128 - image.width / 2)) < 1e-9)
    }
    @Test func extremeAspectRatiosAndEveryClampEdgeStillCoverOriginalPixelRegion() throws {
        for (w, h) in [(1, 16384), (16384, 1), (4000, 100), (100, 4000), (400, 400)] {
            var m = ready(width: w, height: h)
            for zoom in [1.0, 1.2, 3.0] {
                _ = m.setZoom(zoom, at: m.lastTime + 1)
                for (dx, dy) in [(-1e20, -1e20), (1e20, 1e20), (-1e20, 1e20), (1e20, -1e20)] {
                    _ = m.pan(byX: dx, y: dy, at: m.lastTime + 1)
                    let d = try #require(m.cropDescriptor), r = d.sourceRect
                    #expect(
                        r.x >= 0 && r.y >= 0 && r.x + r.width <= Double(w) + 1e-9
                            && r.y + r.height <= Double(h) + 1e-9)
                    #expect(r.width == r.height && r.width > 0 && r.width.isFinite)
                }
            }
        }
    }
    @Test func shrinkingZoomClampsOnlyVisibleOffsetAndRestoresLatentSourceOffset() {
        var m = ready(zoom: 3)
        _ = m.pan(byX: 1000, y: 0, at: 1)
        #expect(abs(m.offset.x - 170) < 1e-10 && abs(m.visibleOffset.x - 170) < 1e-10)
        _ = m.setZoom(1, at: 2)
        #expect(abs(m.offset.x - 170) < 1e-10 && abs(m.visibleOffset.x - 10) < 1e-10)
        _ = m.setZoom(3, at: 3)
        #expect(abs(m.offset.x - 170) < 1e-10 && abs(m.visibleOffset.x - 170) < 1e-10)
        _ = m.setZoom(1, at: 4)
        _ = m.key(.left, at: 5)
        #expect(m.offset.x == 4 && m.visibleOffset.x == 4)  // physical keyboard starts from clamped o.
    }
    @Test func keyboardSliderWheelAndHalfUpMultiplierRetainDistinctSourceSteps() throws {
        var m = ready()
        _ = m.key(.right, at: 1)
        _ = m.key(.down, shift: true, at: 2)
        #expect(m.offset.x == 6 && m.offset.y == 20)
        _ = m.key(.zoomIn, at: 3)
        #expect(abs(m.zoom - 1.3) < 1e-12)
        _ = m.setZoom(1.2, at: 4)
        let box = try #require(m.presentedCropBox)
        let wheel = m.wheel(deltaY: -1, x: box.x + 80, y: box.y + 80, at: 5)
        #expect(
            wheel && abs(m.zoom - 1.272) < 1e-12 && abs(m.sliderValue.value - 1.27) < 1e-12
                && m.zoomLabel == "1.3×")
        _ = m.wheel(deltaY: 0, x: box.x + 80, y: box.y + 80, at: 6)
        #expect(abs(m.zoom - 1.2) < 1e-12)
        _ = m.setSliderValue(1.234, at: 7)
        #expect(abs(m.zoom - 1.23) < 1e-12)
        _ = m.setZoom(1.25, at: 8)
        #expect(m.zoomLabel == "1.3×")
        _ = m.key(.home, from: .zoom, at: 9)
        #expect(m.zoom == 1)
        _ = m.key(.end, from: .zoom, at: 10)
        #expect(m.zoom == 3)
        let before = try snapshot(m), reserved = m.key(.left, modifiers: .option, at: 11)
        let observedSnapshot0 = try snapshot(m)
        #expect(!reserved && observedSnapshot0 == before)
    }
    @Test func twoPointerPinchSupersedesPanAndRemainingFingerDoesNotResumeIt() throws {
        var m = ready()
        let box = try #require(m.presentedCropBox), x = box.x, y = box.y
        let down = m.pointerDown(id: 1, x: x + 60, y: y + 60, at: 1),
            move = m.pointerMove(id: 1, x: x + 80, y: y + 60, at: 2)
        let second = m.pointerDown(id: 2, x: x + 100, y: y + 60, at: 3),
            pinch = m.pointerMove(id: 2, x: x + 120, y: y + 60, at: 4)
        #expect(
            down && move && second && pinch && m.offset.x == 20 && abs(m.zoom - 2.4) < 1e-12
                && m.isPinching)
        let up = m.pointerUp(id: 2, x: x + 120, y: y + 60, at: 5), offset = m.offset, zoom = m.zoom
        let remaining = m.pointerMove(id: 1, x: x + 110, y: y + 60, at: 6)
        #expect(
            up && remaining && !m.isPinching && !m.isDragging && m.offset == offset
                && m.zoom == zoom && m.activePointerIDs == [1])
        m.cancelPointers(at: 7)
        #expect(m.activePointerIDs.isEmpty)
        let effects = m.takeEffects()
        #expect(
            effects.contains(.capturePointer(id: 1, captured: false))
                && effects.contains(.capturePointer(id: 2, captured: false)))
    }
    @Test func cancellationAndFinalUpDoNotInventPanMovementAndSliderUsesSameBounds() throws {
        var m = ready()
        let g = try #require(m.layout), box = g.cropBox
        _ = m.pointerDown(id: 1, x: box.x + 40, y: box.y + 40, at: 1)
        _ = m.pointerUp(id: 1, x: box.x + 90, y: box.y + 90, at: 2)
        #expect(m.offset == .init(0, 0))
        let down = m.pointerDown(
            id: 2, control: .zoom, x: g.slider.track.x + g.slider.track.width,
            y: g.slider.track.y + 3, at: 3)
        #expect(down && m.zoom == 3 && m.activePointerIDs == [2])
        _ = m.pointerMove(id: 2, x: g.slider.track.x - 100, y: g.slider.track.y, at: 4)
        #expect(m.zoom == 1)
        m.advance(at: 5, visible: false)
        #expect(m.activePointerIDs.isEmpty && !m.isDragging)
    }
    @Test func chooserGenerationsRejectStaleMetadataAndSuccessResetsZoomAndOffset() throws {
        var m = ready()
        _ = m.setZoom(2.5, at: 1)
        _ = m.pan(byX: 40, y: 30, at: 2)
        let choiceResult1 = m.choose(at: 3)
        let choiceResult2 = m.choose(at: 4)
        let old = try #require(choiceResult1), new = try #require(choiceResult2),
            before = try snapshot(m)
        let stale = m.completeChoice(
            old, imageKey: "old", naturalWidth: 800, naturalHeight: 400, at: 5)
        let observedSnapshot3 = try snapshot(m)
        #expect(!stale && observedSnapshot3 == before)
        let accepted = m.completeChoice(
            new, imageKey: "new", naturalWidth: 800, naturalHeight: 400, at: 5)
        #expect(
            accepted && m.imageKey == "new" && m.zoom == 1.2 && m.offset == .init(0, 0)
                && m.pendingChoice == nil)
        let effects = m.takeEffects()
        #expect(effects.contains(.cancelChoose(old)))
        let choiceResult4 = m.choose(at: 6)
        let request = try #require(choiceResult4),
            failed = m.failChoice(request, failure: .unreadable, at: 7)
        #expect(
            failed && m.imageKey == "new"
                && m.errorMessage == "That file couldn’t be read as an image.")
        let choiceResult5 = m.choose(at: 8)
        let next = try #require(choiceResult5), cancelled = m.cancelChoice(next, at: 9)
        #expect(cancelled && m.errorMessage != nil && m.imageKey == "new")
    }
    @Test func headerValidationUsesSourceDecimalMessagesInclusiveCapsAndSafeLargeIntegers() {
        #expect(
            UIAvatarCropper.validateSelection(
                isImage: false, byteCount: 1, pixelWidth: 1, pixelHeight: 1)?.message
                == "Choose an image file (JPEG, PNG, WebP…).")
        #expect(
            UIAvatarCropper.validateSelection(
                isImage: true, byteCount: 15 * 1024 * 1024 + 1, pixelWidth: 1, pixelHeight: 1)?
                .message == "That photo is 15.7 MB; the limit is 15.7 MB.")
        #expect(
            UIAvatarCropper.validateSelection(
                isImage: true, byteCount: 15 * 1024 * 1024, pixelWidth: 10000, pixelHeight: 4000)
                == nil)
        #expect(
            UIAvatarCropper.validateSelection(
                isImage: true, byteCount: 0, pixelWidth: 16385, pixelHeight: 1)?.message
                == "That photo is 16385 × 1 px; the limit is 40 megapixels.")
        #expect(
            UIAvatarCropper.validateSelection(
                isImage: true, byteCount: 0, pixelWidth: Int.max, pixelHeight: Int.max) != nil)
        #expect(
            UIAvatarCropper.validateSelection(
                isImage: true, byteCount: -1, pixelWidth: 1, pixelHeight: 1) == .unreadable)
    }
    @Test func sourceReplacementResetsOffsetPreservesZoomAndDoesNotClearAnExistingError() throws {
        var m = ready()
        let choiceResult6 = m.choose(at: 1)
        let request = try #require(choiceResult6)
        _ = m.failChoice(request, failure: .notImage, at: 2)
        _ = m.setZoom(2, at: 3)
        _ = m.pan(byX: 50, y: 20, at: 4)
        let accepted = m.synchronize(
            imageKey: "replacement", naturalWidth: 800, naturalHeight: 400, at: 5)
        #expect(accepted && m.zoom == 2 && m.offset == .init(0, 0) && m.errorMessage != nil)
    }
    @Test func exportDebouncesQuietGeometryAndRejectsStaleCompletionsIncludingOffscreen() throws {
        var m = ready(export: true)
        #expect(m.exportDeadline == 0.25)
        m.advance(at: 0.2, visible: true)
        _ = m.setZoom(1.5, at: 0.2)
        #expect(m.exportDeadline == 0.45)
        m.advance(at: 0.3, visible: true)
        #expect(m.pendingExport == nil)
        m.advance(at: 0.45, visible: false)
        let first = try #require(m.pendingExport)
        let effects = m.takeEffects()
        #expect(
            effects.filter {
                if case .export = $0 { return true }
                return false
            }.count == 1)
        _ = m.pan(byX: 4, y: 0, at: 0.5)
        #expect(m.pendingExport == nil && m.exportDeadline == 0.75)
        let before = try snapshot(m), stale = m.completeExport(first, at: 0.6)
        let observedSnapshot7 = try snapshot(m)
        #expect(!stale && observedSnapshot7 == before)
        m.advance(at: 0.75, visible: false)
        let second = try #require(m.pendingExport)
        #expect(
            second.generation != first.generation && second.cropGeneration != first.cropGeneration
                && second.descriptor == m.cropDescriptor)
        let completed = m.completeExport(second, at: 0.8)
        #expect(completed && m.pendingExport == nil)
    }
    @Test func noConsumerDoesNoExportWorkAndDisableDisposeCancelOwnedRequests() throws {
        var m = ready()
        _ = m.setZoom(2, at: 1)
        m.advance(at: 10, visible: true)
        #expect(m.exportDeadline == nil && m.pendingExport == nil)
        m.setExportEnabled(true, at: 11)
        m.advance(at: 11.25, visible: true)
        let export = try #require(m.pendingExport)
        m.setExportEnabled(false, at: 12)
        let cancelled = m.takeEffects()
        #expect(cancelled.contains(.cancelExport(export)))
        let choiceResult8 = m.choose(at: 13)
        let choice = try #require(choiceResult8)
        m.dispose(at: 14)
        let disposal = m.takeEffects()
        #expect(disposal.contains(.cancelChoose(choice)) && m.disposed && m.nextDeadline == nil)
        let before = try snapshot(m),
            late = m.completeChoice(
                choice, imageKey: "late", naturalWidth: 100, naturalHeight: 100, at: 15)
        let observedSnapshot9 = try snapshot(m)
        #expect(!late && observedSnapshot9 == before)
    }
    @Test func staleNaNAndOverflowingGestureInputsLeaveCompleteSnapshotUnchanged() throws {
        var m = ready(export: true)
        let box = try #require(m.presentedCropBox)
        _ = m.pointerDown(id: 1, x: box.x + 40, y: box.y + 40, at: 1)
        _ = m.pointerDown(id: 2, x: box.x + 80, y: box.y + 40, at: 1)
        let before = try snapshot(m), nan = m.pointerMove(id: 1, x: .nan, y: 20, at: 2),
            stale = m.setZoom(3, at: 0),
            bad = m.wheel(deltaY: .infinity, x: box.x + 80, y: box.y + 80, at: 2)
        let observedSnapshot10 = try snapshot(m)
        #expect(!nan && !stale && !bad && observedSnapshot10 == before)
        let huge = m.pointerMove(id: 1, x: Double.greatestFiniteMagnitude, y: box.y + 40, at: 2)
        #expect(huge)
        let after = try snapshot(m),
            overflow = m.pointerMove(
                id: 2, x: -Double.greatestFiniteMagnitude, y: box.y + 40, at: 3)
        let observedSnapshot11 = try snapshot(m)
        #expect(!overflow && observedSnapshot11 == after)
    }
    @Test func measuredLayoutCachesOriginTranslationAndSourcePreviewBacking() throws {
        var m = ready()
        let revision = m.geometryRevision, h = m.measure(width: 600), again = m.measure(width: 600)
        #expect(h == again && m.geometryRevision == revision)
        m.prepare(
            in: Rect(50, 70, 600, 500), viewport: Rect(0, 0, 1000, 1000), at: 1, reducedMotion: true
        )
        let g = try #require(m.layout)
        #expect(g.cropBox.x == 50 && g.cropBox.y >= 70 && g.previews.map(\.width) == [48, 32, 22])
        var list = DrawingList<ControlAction>(width: 1000, height: 1000)
        m.draw(id: "avatar", into: &list)
        let layers = list.commands.compactMap {
            if case .layer(let layer) = $0 { return layer }
            return nil
        }
        #expect(
            layers.count == 3
                && layers.allSatisfy {
                    $0.width == 96 && $0.height == 96 && $0.id == "avatar.preview"
                        && $0.revision == m.contentRevision
                })
        #expect(list.hits.first { $0.value == "avatar.zoom" }?.slider?.step == 0.01)
        #expect(
            list.hits.contains {
                $0.accessibilityLabel == "48 px preview" && $0.accessibilityOnly == true
            })
        var second = DrawingList<ControlAction>(width: 1000, height: 1000)
        m.draw(id: "avatar", into: &second)
        #expect(try canonical(list) == canonical(second))
        let fine = m.measure(width: 300), coarse = m.measure(width: 300, coarse: true)
        #expect(!g.stacked && fine == 325 && coarse == 339)
    }
    @Test func previewCacheIdentityUsesActualGeometryAndImageAcrossNewModels() throws {
        let a = ready(zoom: 1.2), same = ready(zoom: 1.2), b = ready(zoom: 2),
            other = ready(width: 800, height: 400)
        #expect(
            a.cropGeneration == 1 && b.cropGeneration == 1
                && a.contentRevision == same.contentRevision
                && a.contentRevision != b.contentRevision
                && a.contentRevision != other.contentRevision)
        var changed = a
        let revision = a.contentRevision
        _ = changed.pan(byX: 10, y: 0, at: 1)
        #expect(changed.contentRevision != revision)
        changed.advance(at: 2, visible: true, reducedMotion: true)
        #expect(changed.contentRevision != revision)
        let value = changed.contentRevision
        changed.advance(at: 3, visible: true, reducedMotion: true)
        #expect(changed.contentRevision == value)
    }
    @Test func acceptedNewImageRunsOnlyFiniteSourceScaleEntranceAndReducedMotionSettles() throws {
        var m = ready()
        m.advance(at: 1, visible: true, reducedMotion: false)
        let choiceResult12 = m.choose(at: 1)
        let request = try #require(choiceResult12),
            accepted = m.completeChoice(
                request, imageKey: "new", naturalWidth: 500, naturalHeight: 500, at: 1)
        #expect(accepted && m.isAnimating && m.presentationScale == 0.96)
        m.advance(at: 1.35, visible: true, reducedMotion: false)
        #expect(!m.isAnimating && m.presentationScale == 1)
        let choiceResult13 = m.choose(at: 2)
        let second = try #require(choiceResult13)
        _ = m.completeChoice(second, imageKey: "new2", naturalWidth: 400, naturalHeight: 400, at: 2)
        m.advance(at: 2.01, visible: true, reducedMotion: true)
        #expect(!m.isAnimating && m.presentationScale == 1)
    }
}
