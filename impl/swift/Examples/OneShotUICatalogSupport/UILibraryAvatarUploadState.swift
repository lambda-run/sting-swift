import StingRender
import Foundation
@testable import OneShotUI

/// Exact Avatar upload specimen, MediaSection.tsx / mediaDemoAvatar at pinned
/// 83a885a. Parent prepares fixtureRecipe pixels; choosing/exporting remain real
/// native host effects. There is no upload provider or fake Choose completion.
public struct UILibraryAvatarUploadState: Sendable {
    public static let id = "media.avatar", cardIndex = 147
    public static let title = "Avatar upload",
        caption = "Pick a photo, crop it to a circle, zoom with the slider or a pinch"
    public static let fixtureRecipe = UIMediaArtwork.Recipe(
        kind: .city, width: 400, height: 400, seed: 44, palette: 2, quality: 0.82)
    public private(set) var model: UIAvatarCropper, height = 0.0, imageReady: Bool,
        metricRevision = 0
    private var captionLines: [String] = [], width = -1.0, top = 76.0, body = Rect(0, 0, 0, 0),
        viewport = Rect(0, 0, 0, 0), loadingVisible = false, reducedMotion = false, coarse = false
    public init(imageReady: Bool = true, exportEnabled: Bool = false) {
        self.imageReady = imageReady
        model = UIAvatarCropper(
            imageKey: imageReady ? Self.fixtureRecipe.key : nil, naturalWidth: imageReady ? 400 : 0,
            naturalHeight: imageReady ? 400 : 0, exportEnabled: exportEnabled)
    }
    public var lastTime: Double { model.lastTime }
    public var isCapturing: Bool { !model.activePointerIDs.isEmpty }
    public var isAnimating: Bool {
        model.isAnimating || (!imageReady && loadingVisible && !reducedMotion)
    }
    public var nextDeadline: Double? {
        [
            model.nextDeadline,
            !imageReady && loadingVisible && !reducedMotion ? lastTime + 1 / 30 : nil,
        ].compactMap { $0 }.filter(\.isFinite).min()
    }
    public var panel: Rect { Rect(body.x, body.y + top, body.width, max(0, height - top - 20)) }
    public func controlID(_ control: UIAvatarCropper.Control) -> String {
        model.id(for: control, id: Self.id)
    }
    public func control(for value: String) -> UIAvatarCropper.Control? {
        model.control(for: value, id: Self.id)
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard !model.disposed, width.isFinite, width >= 0, width <= 1_000_000,
            viewportWidth.isFinite, viewportWidth >= 0
        else { return height }
        if self.width != width {
            self.width = width
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            top = 44 + Double(max(1, captionLines.count)) * 16 + 16
            metricRevision += 1
        }
        self.coarse = coarse
        let content = model.measure(width: width, coarse: coarse)
        height = top + (imageReady ? content : (coarse ? 339 : 325)) + 20
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard !model.disposed, time.isFinite, time >= lastTime,
            [
                body.x, body.y, body.width, body.height, body.x + body.width, body.y + body.height,
                viewport.x, viewport.y, viewport.width, viewport.height,
                viewport.x + viewport.width, viewport.y + viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.width <= 1_000_000, body.height >= 0,
            viewport.width >= 0, viewport.height >= 0
        else { return }
        self.body = body
        self.viewport = viewport
        self.reducedMotion = reducedMotion
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        let readable = panel.clipped(to: viewport)
        loadingVisible = available && readable.width > 0 && readable.height > 0
        model.prepare(
            in: panel, viewport: viewport, at: time, available: available && imageReady,
            reducedMotion: reducedMotion, coarse: coarse)
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body == self.body, body.width == width else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun(Self.title, .text, style: TextStyle(bold: true))], 14, false))
        for (index, line) in captionLines.enumerated() {
            list.text(
                line, body.x, body.y + 44 + Double(index) * 16, body.width, size: 11, ink: .muted)
        }
        if imageReady {
            model.draw(id: Self.id, focused: focused, hovered: hovered, into: &list)
        } else if loadingVisible {
            UISkeleton.line(in: panel, at: reducedMotion ? 0 : lastTime, into: &list)
        }
    }
    @discardableResult public mutating func installFixture(at time: Double) -> Bool {
        guard !imageReady, model.imageKey == nil else { return false }
        let accepted = model.synchronize(
            imageKey: Self.fixtureRecipe.key, naturalWidth: 400, naturalHeight: 400, at: time)
        if accepted { imageReady = true }
        return accepted
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard imageReady, let control = control(for: value) else { return false }
        return model.activate(control, at: time)
    }
    @discardableResult public mutating func key(
        _ key: UIAvatarCropper.Key, focused: String?, shift: Bool = false,
        modifiers: UICompositeModifiers = [], at time: Double
    ) -> Bool {
        guard imageReady, let control = focused.flatMap({ self.control(for: $0) }) else {
            return false
        }
        return model.key(key, from: control, shift: shift, modifiers: modifiers, at: time)
    }
    @discardableResult public mutating func pointerDown(
        _ value: String, id: Int = 0, x: Double, y: Double, at time: Double
    ) -> Bool {
        guard imageReady, let control = control(for: value) else { return false }
        return model.pointerDown(id: id, control: control, x: x, y: y, at: time)
    }
    @discardableResult public mutating func pointerMove(
        id: Int = 0, x: Double, y: Double, at time: Double
    ) -> Bool { model.pointerMove(id: id, x: x, y: y, at: time) }
    @discardableResult public mutating func pointerUp(
        id: Int = 0, x: Double, y: Double, at time: Double, cancelled: Bool = false
    ) -> Bool { model.pointerUp(id: id, x: x, y: y, at: time, cancelled: cancelled) }
    public mutating func cancel(at time: Double) { model.cancelPointers(at: time) }
    @discardableResult public mutating func wheel(
        deltaY: Double, x: Double, y: Double, at time: Double
    ) -> Bool { model.wheel(deltaY: deltaY, x: x, y: y, at: time) }
    @discardableResult public mutating func setZoom(_ value: Double, at time: Double) -> Bool {
        model.setZoom(value, at: time)
    }
    @discardableResult public mutating func setSliderValue(_ value: Double, at time: Double) -> Bool
    { model.setSliderValue(value, at: time) }
    @discardableResult public mutating func pinchZoom(_ value: Double, at time: Double) -> Bool {
        model.pinchZoom(value, at: time)
    }
    @discardableResult public mutating func completeChoice(
        _ request: UIAvatarCropper.ChooseRequest, imageKey: String, naturalWidth: Int,
        naturalHeight: Int, at time: Double
    ) -> Bool {
        let accepted = model.completeChoice(
            request, imageKey: imageKey, naturalWidth: naturalWidth, naturalHeight: naturalHeight,
            at: time)
        if accepted { imageReady = true }
        return accepted
    }
    @discardableResult public mutating func failChoice(
        _ request: UIAvatarCropper.ChooseRequest, failure: UIAvatarCropper.Failure, at time: Double
    ) -> Bool { model.failChoice(request, failure: failure, at: time) }
    @discardableResult public mutating func cancelChoice(
        _ request: UIAvatarCropper.ChooseRequest, at time: Double
    ) -> Bool { model.cancelChoice(request, at: time) }
    public mutating func setExportEnabled(_ value: Bool, at time: Double) {
        model.setExportEnabled(value, at: time)
    }
    @discardableResult public mutating func completeExport(
        _ request: UIAvatarCropper.ExportRequest, at time: Double
    ) -> Bool { model.completeExport(request, at: time) }
    public mutating func dispose(at time: Double) { model.dispose(at: time) }
    public mutating func takeEffects() -> [UIAvatarCropper.Effect] { model.takeEffects() }
}
