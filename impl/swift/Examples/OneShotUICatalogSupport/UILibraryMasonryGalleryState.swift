import StingRender
import Foundation
@testable import OneShotUI

public enum UILibraryMasonryGalleryFixture {
    public static let title = "Masonry gallery"
    public static let caption =
        "Pinterest-style columns. Filter and resize to watch tiles reflow. Click to open the lightbox; on touch, swipe, pinch to zoom and swipe down to close."
    public static let categories = ["All", "Nature", "City", "Travel", "Abstract"]
    public static let authors = ["Alex Lee", "Bea Kim", "Chris Moe", "Dana Ng", "Eli Park"]
    public static let ratios = [1.25, 0.75, 1.5, 1, 1.35, 0.9, 1.6, 1.1]
    public static func recipe(index: Int, full: Bool) -> UIMediaArtwork.Recipe? {
        guard (0..<40).contains(index) else { return nil }
        let kinds: [UIMediaArtwork.Kind] = [.mountains, .sea, .city, .dunes, .abstract],
            ratio = ratios[(index * 3) % 8], width = full ? 1100 : 360
        return .init(
            kind: kinds[index % 5], width: width, height: Int((Double(width) * ratio).rounded()),
            seed: UInt32(index + 1), palette: (index * 5) % 8, quality: full ? 0.88 : 0.8)
    }
    public static func items(count: Int = 16, readyKeys: Set<String> = []) -> [UIMasonryGallery
        .Item]
    {
        let titles = ["Alpine morning", "Harbour dusk", "Rooftops", "Soft hills", "Mood board"],
            cats = ["Nature", "Nature", "City", "Travel", "Abstract"]
        return (0..<min(40, max(0, count))).compactMap { index in
            guard let thumbnail = recipe(index: index, full: false),
                let full = recipe(index: index, full: true)
            else { return nil }
            return .init(
                id: .number(Double(index)),
                thumbnailKey: readyKeys.contains(thumbnail.key) ? thumbnail.key : "",
                fullKey: full.key, title: titles[index % 5], category: cats[index % 5],
                author: authors[index % 5], likes: 20 + (index * 37) % 400,
                ratio: ratios[(index * 3) % 8])
        }
    }
}

/// Exact GalleryDemo adapter.350ms saves are local showcase completions; image
/// recipes are requests to an external asset owner, never work done in draw.
public struct UILibraryMasonryGalleryState: Sendable {
    public static let id = "media.masonry"
    public struct AssetRequest: Sendable, Equatable {
        public let generation: UInt64, itemID: UIImageLightbox.ID, key: String,
            recipe: UIMediaArtwork.Recipe, full: Bool, viewerGeneration: UInt64?
    }
    public enum Effect: Sendable, Equatable {
        case prepareImage(AssetRequest)
        case cancelImage(UInt64)
        case saveRequested(UIMasonryGallery.SaveRequest)
        case loadMore
        case toast(title: String, description: String, tone: UIMasonryGallery.ToastTone)
        case modal(UIImageLightbox.Effect)
    }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical, consumedHorizontal, remainderVertical, remainderHorizontal,
            containedVertical, containedHorizontal: Double
        public var handled: Bool {
            consumedVertical != 0 || consumedHorizontal != 0 || containedVertical != 0
                || containedHorizontal != 0
        }
    }
    public private(set) var model: UIMasonryGallery, height = 0.0, descriptionLines: [String] = [],
        metricRevision = 0, assetRequests: [UInt64: AssetRequest] = [:]
    public let usesLocalShowcase: Bool
    var measuredWidth = -1.0, contentY = 76.0, lastBody = Rect(0, 0, 0, 0),
        viewport = Rect(0, 0, 0, 0), readyKeys = Set<String>(), requestedKeys = Set<String>(),
        assetGeneration: UInt64 = 0, saveDeadlines: [UInt64: Double] = [:], effects: [Effect] = []
    public init() {
        model = UIMasonryGallery(
            items: UILibraryMasonryGalleryFixture.items(),
            categories: UILibraryMasonryGalleryFixture.categories, savingEnabled: true,
            loadMoreEnabled: true)
        usesLocalShowcase = true
    }
    public init(model: UIMasonryGallery, usesLocalShowcase: Bool = false) {
        self.model = model
        self.usesLocalShowcase = usesLocalShowcase
    }
    public var lastTime: Double { model.lastTime }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? {
        [model.nextDeadline, saveDeadlines.values.min()].compactMap { $0 }.min()
    }
    public var isModal: Bool { model.lightbox.isPresented }
    public var overlayPanels: [Rect] { model.lightbox.layout.map { [$0.viewport] } ?? [] }
    public var preparedImageKeys: Set<String> {
        var keys = Set(model.items.map(\.thumbnailKey).filter { !$0.isEmpty })
        if model.lightbox.fullReady, let key = model.lightbox.currentItem?.fullKey {
            keys.insert(key)
        }
        return keys
    }
    public func id(for control: UIMasonryGallery.Control) -> String {
        model.id(for: control, id: Self.id)
    }
    public func lightboxID(for control: UIImageLightbox.Control) -> String {
        model.lightbox.id(for: control, id: Self.id + ".lightbox")
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        guard isModal else { return hits }
        let p = Self.id + ".lightbox"
        return hits.filter {
            $0.value.hasPrefix(p + ".") && $0.value != lightboxID(for: .stage)
                && $0.value != lightboxID(for: .backdrop) && $0.acceptsInput
                && $0.accessibility.hidden != true
        }
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, width <= 1_000_000,
            viewportWidth >= 0
        else { return height }
        if measuredWidth != width {
            measuredWidth = width
            descriptionLines = TextTypography.chunks(
                UILibraryMasonryGalleryFixture.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        height = contentY + model.measure(width: width, coarse: coarse) + 20
        return height
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, body.height - contentY - 20))
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, lightboxViewport: Rect? = nil, at time: Double,
        available: Bool = true, reducedMotion: Bool = false, coarse: Bool = false,
        safeInsets: UIImageLightbox.Insets = .init()
    ) {
        guard time.isFinite, time >= lastTime, UIImageLightbox.valid(body),
            UIImageLightbox.valid(viewport), lightboxViewport.map(UIImageLightbox.valid) ?? true,
            [safeInsets.top, safeInsets.bottom].allSatisfy({ $0.isFinite && $0 >= 0 })
        else { return }
        lastBody = body
        self.viewport = viewport
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        model.prepare(
            id: Self.id, in: contentBounds(in: body), viewport: viewport,
            lightboxViewport: lightboxViewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse, safeInsets: safeInsets)
        if usesLocalShowcase {
            for generation in saveDeadlines.keys.sorted()
            where time >= (saveDeadlines[generation] ?? .infinity) {
                _ = model.completeSave(generation: generation, success: true, at: time)
                saveDeadlines.removeValue(forKey: generation)
            }
        }
        collect(at: time)
        requestThumbnails()
        height = contentY + model.height + 20
    }
    mutating func requestThumbnails() {
        guard usesLocalShowcase, model.available, model.visible, model.hasEntered else { return }
        for item in model.items {
            guard case .number(let value) = item.id, value >= 0, value < 40,
                value.rounded(.towardZero) == value,
                let recipe = UILibraryMasonryGalleryFixture.recipe(index: Int(value), full: false),
                !requestedKeys.contains(recipe.key)
            else { continue }
            requestedKeys.insert(recipe.key)
            assetGeneration &+= 1
            let request = AssetRequest(
                generation: assetGeneration, itemID: item.id, key: recipe.key, recipe: recipe,
                full: false, viewerGeneration: nil)
            assetRequests[request.generation] = request
            effects.append(.prepareImage(request))
        }
    }
    mutating func collect(at time: Double) {
        for effect in model.takeEffects() {
            switch effect {
            case .saveRequested(let request):
                if usesLocalShowcase { saveDeadlines[request.generation] = time + 0.35 }
                effects.append(.saveRequested(request))
            case .saveCancelled(let generation): saveDeadlines.removeValue(forKey: generation)
            case .loadMore:
                effects.append(.loadMore)
                if usesLocalShowcase {
                    let count = min(40, model.items.count + 8)
                    model.synchronizeItems(
                        UILibraryMasonryGalleryFixture.items(count: count, readyKeys: readyKeys),
                        hasMore: count < 40, at: time)
                    requestThumbnails()
                }
            case .toast(let title, let description, let tone):
                effects.append(.toast(title: title, description: description, tone: tone))
            case .lightbox(let modal):
                if case .requestImage(let image) = modal, usesLocalShowcase,
                    case .number(let value) = image.itemID, value >= 0, value < 40,
                    value.rounded(.towardZero) == value,
                    let recipe = UILibraryMasonryGalleryFixture.recipe(
                        index: Int(value), full: true)
                {
                    if readyKeys.contains(recipe.key) {
                        _ = model.completeImage(generation: image.generation, ready: true, at: time)
                    } else {
                        assetGeneration &+= 1
                        let request = AssetRequest(
                            generation: assetGeneration, itemID: image.itemID, key: recipe.key,
                            recipe: recipe, full: true, viewerGeneration: image.generation)
                        assetRequests[request.generation] = request
                        effects.append(.prepareImage(request))
                    }
                }
                if case .cancelImage(let generation) = modal {
                    for request in Array(assetRequests.values)
                    where request.viewerGeneration == generation {
                        assetRequests.removeValue(forKey: request.generation)
                        effects.append(.cancelImage(request.generation))
                    }
                }
                effects.append(.modal(modal))
            }
        }
    }
    @discardableResult public mutating func completeAsset(
        generation: UInt64, key: String, ready: Bool, at time: Double
    ) -> Bool {
        guard time.isFinite, time >= lastTime, let request = assetRequests[generation],
            request.key == key
        else { return false }
        assetRequests.removeValue(forKey: generation)
        if ready { readyKeys.insert(key) }
        if let viewer = request.viewerGeneration {
            _ = model.completeImage(generation: viewer, ready: ready, at: time)
        } else if usesLocalShowcase {
            model.synchronizeItems(
                UILibraryMasonryGalleryFixture.items(
                    count: model.items.count, readyKeys: readyKeys), hasMore: model.hasMore,
                at: time)
        }
        collect(at: time)
        return true
    }
    public mutating func synchronize(
        items: [UIMasonryGallery.Item], hasMore: Bool? = nil, at time: Double
    ) {
        guard time.isFinite, time >= lastTime else { return }
        model.synchronizeItems(items, hasMore: hasMore, at: time)
        collect(at: time)
    }
    public mutating func synchronizeSaved(_ saved: [UIImageLightbox.ID]?, at time: Double) {
        guard time.isFinite, time >= lastTime else { return }
        model.synchronizeSaved(saved, at: time)
        collect(at: time)
    }
    @discardableResult public mutating func completeSave(
        generation: UInt64, success: Bool, at time: Double
    ) -> Bool {
        guard time.isFinite, time >= lastTime else { return false }
        let handled = model.completeSave(generation: generation, success: success, at: time)
        if handled {
            saveDeadlines.removeValue(forKey: generation)
            collect(at: time)
        }
        return handled
    }
    public mutating func unmount(at time: Double) {
        guard time.isFinite, time >= lastTime else { return }
        model.unmount(at: time)
        for request in assetRequests.values { effects.append(.cancelImage(request.generation)) }
        assetRequests.removeAll()
        saveDeadlines.removeAll()
        assetGeneration &+= 1
        collect(at: time)
    }
    public mutating func takeEffects() -> [Effect] {
        collect(at: lastTime)
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard time.isFinite, time >= lastTime else { return false }
        let handled: Bool
        if let control = model.lightbox.control(for: value, id: Self.id + ".lightbox"),
            model.lightbox.isPresented
        {
            handled = model.activateLightbox(control, at: time)
        } else if let control = model.control(for: value, id: Self.id) {
            handled = model.activate(control, at: time)
        } else {
            return false
        }
        collect(at: time)
        return handled
    }
    @discardableResult public mutating func key(
        _ value: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard time.isFinite, time >= lastTime else { return false }
        let key: UIImageLightbox.Key
        switch value {
        case "Escape": key = .escape
        case "ArrowLeft", "Left": key = .left
        case "ArrowRight", "Right": key = .right
        case "+", "=": key = .plus
        case "-": key = .minus
        default: return false
        }
        let handled = model.lightboxKey(
            key, at: time, modifiers: modifiers, isEditing: isEditing, isComposing: isComposing)
        collect(at: time)
        return handled
    }
    public mutating func hover(_ value: String?, at time: Double) { model.hover(value, at: time) }
    public mutating func focus(_ value: String?, at time: Double) { model.focus(value, at: time) }
    @discardableResult public mutating func pointerDown(
        _ value: String, x: Double, y: Double, in body: Rect, at time: Double, pointerID: Int = 0,
        touch: Bool = false, button: Int = 0
    ) -> Bool {
        guard time.isFinite, time >= lastTime, x.isFinite, y.isFinite else { return false }
        if isModal, model.lightbox.layout?.stage.contains(x, y) == true,
            value == lightboxID(for: .stage) || value == lightboxID(for: .backdrop)
        {
            let target: UIImageLightbox.PointerTarget =
                model.lightbox.layout?.displayedImage.contains(x, y) == true
                ? .image : .stageBackground
            let handled = model.lightboxPointerDown(
                id: pointerID, x: x, y: y, target: target, kind: touch ? .touch : .mouse,
                button: button, at: time)
            collect(at: time)
            return handled
        }
        if !isModal, body == lastBody, let control = model.control(for: value, id: Self.id) {
            model.press(control, pressed: true, at: time)
        }
        return false  // ordinary gallery/chrome button activation stays with host
    }
    @discardableResult public mutating func pointerMove(
        x: Double, y: Double, in body: Rect, at time: Double, pointerID: Int = 0
    ) -> Bool {
        guard time.isFinite, time >= lastTime, x.isFinite, y.isFinite else { return false }
        let handled = model.lightboxPointerMove(id: pointerID, x: x, y: y, at: time)
        collect(at: time)
        return handled
    }
    public mutating func pointerUp(
        x: Double, y: Double, in body: Rect, at time: Double, pointerID: Int = 0,
        clickCount: Int = 1, cancelled: Bool = false
    ) {
        guard time.isFinite, time >= lastTime, x.isFinite, y.isFinite else { return }
        model.lightboxPointerUp(
            id: pointerID, x: x, y: y, clickCount: clickCount, at: time, cancelled: cancelled)
        model.press(nil, pressed: false, at: time)
        collect(at: time)
    }
    public mutating func cancelPointer(at time: Double) {
        guard time.isFinite, time >= lastTime else { return }
        model.cancelLightboxPointers(at: time)
        model.press(nil, pressed: false, at: time)
        collect(at: time)
    }
    public mutating func magnify(to zoom: Double, ended: Bool = false, at time: Double) {
        guard time.isFinite, time >= lastTime, zoom.isFinite else { return }
        model.lightboxPinch(to: zoom, ended: ended, at: time)
        collect(at: time)
    }
    public mutating func scrollResult(
        by delta: Double, horizontal: Double = 0, x: Double, y: Double, at time: Double
    ) -> ScrollResult {
        guard time.isFinite, time >= lastTime, [delta, horizontal, x, y].allSatisfy(\.isFinite),
            isModal, let layout = model.lightbox.layout
        else {
            return .init(
                consumedVertical: 0, consumedHorizontal: 0,
                remainderVertical: delta.isFinite ? delta : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0, containedVertical: 0,
                containedHorizontal: 0)
        }
        if layout.stage.contains(x, y), model.lightboxWheel(delta: delta, x: x, y: y, at: time) {
            collect(at: time)
            return .init(
                consumedVertical: delta, consumedHorizontal: 0, remainderVertical: 0,
                remainderHorizontal: 0, containedVertical: 0, containedHorizontal: horizontal)
        }
        let dx =
            layout.thumbnails.contains(x, y)
            ? model.scrollLightboxThumbnails(by: horizontal, at: time) : 0
        return .init(
            consumedVertical: 0, consumedHorizontal: dx, remainderVertical: 0,
            remainderHorizontal: 0, containedVertical: delta, containedHorizontal: horizontal - dx)
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body.width == measuredWidth else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [
                    StyledTextRun(
                        UILibraryMasonryGalleryFixture.title, .text, style: TextStyle(bold: true))
                ], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(focused: focused, hovered: hovered, into: &list)
    }
    public func drawOverlays(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) { model.drawLightbox(focused: focused, hovered: hovered, into: &list) }
}
