import StingRender
import Foundation
@testable import OneShotUI

/// Exact CardsDemo/CARDS from pinned MediaSection.tsx, no network or image I/O.
public enum UILibraryMediaCardsFixture {
    public static let caption = "Card grid with hover lift, save, and a skeleton while loading"
    public static let recipes: [UIMediaArtwork.Recipe] = [
        .init(kind: .mountains, width: 480, height: 360, seed: 2, palette: 0),
        .init(kind: .city, width: 480, height: 360, seed: 3, palette: 4),
        .init(kind: .sea, width: 480, height: 360, seed: 5, palette: 1),
        .init(kind: .abstract, width: 480, height: 360, seed: 7, palette: 7),
    ]
    public static let contents: [UIMediaCard.Content] = [
        .init(
            imageKey: recipes[0].key, title: "Field notes from the Engadin",
            description: "A week of early starts and very cold coffee above St. Moritz.",
            tag: "Nature", duration: "12:40", date: "3 Nov · 4 min read", author: "Alex Lee"),
        .init(
            imageKey: recipes[1].key, title: "Designing for night mode",
            description: "What we learned shipping dark themes across four products.", tag: "City",
            duration: "08:15", date: "29 Oct · 6 min read", author: "Bea Kim"),
        .init(
            imageKey: recipes[2].key, title: "The quiet harbour",
            description: "Photo essay on slow mornings and working boats.", tag: "Nature",
            duration: "05:02", date: "22 Oct · 8 min read", author: "Chris Moe"),
        .init(
            imageKey: recipes[3].key, title: "Colour systems that scale",
            description: "Tokens, contrast and why your palette needs fewer colours.",
            tag: "Abstract", duration: "18:30", date: "14 Oct · 10 min read", author: "Dana Ng"),
    ]
}
public struct UILibraryMediaCardsState: Sendable {
    public static let id = "media.cards"
    public enum Effect: Sendable, Equatable { case bookmarkChange(index: Int, value: Bool) }
    public private(set) var models: [UIMediaCard] = UILibraryMediaCardsFixture.contents.enumerated()
        .map { UIMediaCard(content: $0.element, loading: true, index: $0.offset) }
    public private(set) var height = 0.0, lastTime = 0.0, metricRevision = 0, imagesReady = false,
        delayElapsed = false, seen = false
    public var artworkRecipes: [UIMediaArtwork.Recipe] { UILibraryMediaCardsFixture.recipes }
    public var isAnimating: Bool { models.contains { $0.isAnimating } }
    public var nextDeadline: Double? {
        ([gateAt.flatMap { delayElapsed ? nil : $0 + 0.9 }] + models.map(\.nextDeadline)).compactMap
        { $0 }.min()
    }
    public var loaded: Bool { imagesReady && delayElapsed }
    private var gateAt: Double?, preparedWidth = -1.0, preparedCoarse = false,
        descriptionLines: [String] = [], contentY = 76.0, frames: [Rect] = [],
        effects: [Effect] = [], lastBody = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0),
        available = false
    public init() {}
    private func accepts(_ time: Double) -> Bool {
        time.isFinite && time >= lastTime && models.allSatisfy { time >= $0.lastTime }
    }
    private static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy(\.isFinite)
            && r.width >= 0 && r.height >= 0
    }
    public func cardID(_ index: Int) -> String { Self.id + ".card.\(index)" }
    public mutating func setImagesReady(_ ready: Bool, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        imagesReady = ready
        updateLoading(at: now)
    }
    private mutating func updateLoading(at now: Double) {
        if let start = gateAt, now - start >= 0.9 { delayElapsed = true }
        for i in models.indices { models[i].setLoading(!loaded, at: now) }
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, width <= 16384, viewportWidth >= 0
        else { return height }
        if preparedWidth != width {
            descriptionLines = TextTypography.chunks(
                UILibraryMediaCardsFixture.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        preparedWidth = width
        preparedCoarse = coarse
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        let columns = max(1, Int(floor((width + 16) / 246))),
            cardWidth = max(0, (width - Double(columns - 1) * 16) / Double(columns))
        var result: [Rect] = [], y = 0.0
        for start in stride(from: 0, to: models.count, by: columns) {
            let end = min(models.count, start + columns)
            var heights: [Double] = []
            for i in start..<end {
                heights.append(models[i].measure(width: cardWidth, coarse: coarse))
            }
            let rowHeight = heights.max() ?? 0
            for i in start..<end {
                result.append(Rect(Double(i - start) * (cardWidth + 16), y, cardWidth, rowHeight))
            }
            y += rowHeight + 16
        }
        if frames.count != result.count
            || zip(frames, result).contains(where: {
                $0.0.x != $0.1.x || $0.0.y != $0.1.y || $0.0.width != $0.1.width
                    || $0.0.height != $0.1.height
            })
        {
            metricRevision += 1
        }
        frames = result
        height = contentY + max(0, y - 16) + 20
        return height
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, height - contentY - 20))
    }
    public func cardFrames(in body: Rect) -> [Rect] {
        guard body.width == preparedWidth else { return [] }
        return frames.map { Rect(body.x + $0.x, body.y + contentY + $0.y, $0.width, $0.height) }
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now), Self.valid(body), Self.valid(viewport), body.width <= 16384,
            body.height <= 65536
        else { return }
        lastTime = now
        self.viewport = viewport
        self.available = available
        lastBody = body
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        let grid = contentBounds(in: body), intersection = grid.clipped(to: viewport),
            area = grid.width * grid.height, visibleArea = intersection.width * intersection.height
        if available, !seen, area > 0, visibleArea / area >= 0.2 {
            seen = true
            gateAt = now
        }
        updateLoading(at: now)
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        let rects = cardFrames(in: body)
        for i in models.indices {
            let rect = rects[i], clipped = rect.clipped(to: viewport),
                visible = available && clipped.width > 0 && clipped.height > 0
            if !visible { models[i].hover(false, at: now) }
            models[i].prepare(
                in: rect, at: now, visible: visible, reducedMotion: reducedMotion, coarse: coarse)
        }
        collect()
    }
    private mutating func collect() {
        for i in models.indices {
            for effect in models[i].takeEffects() {
                if case .bookmarkChange(let value) = effect {
                    effects.append(.bookmarkChange(index: i, value: value))
                }
            }
        }
    }
    public mutating func takeEffects() -> [Effect] {
        collect()
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available,
            let i = models.indices.first(where: { value == cardID($0) + ".bookmark" })
        else { return false }
        let handled = models[i].activate(value, id: cardID(i), at: now)
        if handled {
            lastTime = now
            collect()
        }
        return handled
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard accepts(now), available, let focused,
            let i = models.indices.first(where: { focused == cardID($0) + ".bookmark" })
        else { return false }
        let handled = models[i].key(
            key, focused: focused, id: cardID(i), at: now, modifiers: modifiers)
        if handled {
            lastTime = now
            collect()
        }
        return handled
    }
    public mutating func synchronizeBookmark(_ value: Bool?, index: Int, at now: Double) {
        guard accepts(now), models.indices.contains(index) else { return }
        lastTime = now
        models[index].synchronize(bookmarked: value, at: now)
    }
    public mutating func pointerMoved(x: Double?, y: Double?, in body: Rect, at now: Double) {
        guard accepts(now), body == lastBody,
            (x == nil && y == nil) || (x?.isFinite == true && y?.isFinite == true)
        else { return }
        lastTime = now
        let rects = cardFrames(in: body)
        for i in models.indices {
            let hovered = available && x.map { rects[i].contains($0, y!) } == true
            models[i].hover(hovered, at: now)
        }
    }
    public mutating func hover(_ value: String?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        for i in models.indices {
            models[i].hover(available && value?.hasPrefix(cardID(i) + ".") == true, at: now)
        }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body == lastBody else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Media cards", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        let rects = cardFrames(in: body)
        for i in models.indices {
            models[i].draw(
                id: cardID(i), in: rects[i], focused: focused, hovered: hovered, into: &list)
        }
    }
}
