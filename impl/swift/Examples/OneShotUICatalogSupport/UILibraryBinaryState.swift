import StingRender
import Foundation
@testable import OneShotUI

/// Exact CodeSection BinaryExplorerDemo, card150. Large source data is requested
/// as cancellable native CPU work; no allocation or processing in measure/draw.
public struct UILibraryBinaryState: Sendable {
    public static let id = "code.binary"
    public private(set) var model: UIBinaryView, height = 0.0, lastTime = 0.0,
        generation: UInt64 = 1, large = false, pendingFixtureGeneration: UInt64?, available = false
    public var isAnimating: Bool { model.isAnimating }
    public var isCapturing: Bool { model.isCapturing }
    public var nextDeadline: Double? { model.nextDeadline }
    public var fields: [UIBinaryHexEditor.FieldDescriptor] { model.fields }
    var effects: [UIBinaryView.Effect] = [], requestSequence: UInt64 = 0,
        lastBody = Rect(0, 0, 0, 0), lastViewport = Rect(0, 0, 0, 0), lastReduced = false,
        lastCoarse = false, contentY = 76.0, width = -1.0, viewportWidth = 0.0,
        captionLines: [String] = [], disposed = false, palette = UIBinaryPalette()
    public init() {
        model = .init(
            buffer: UILibraryBinaryFixture.small, sections: UILibraryBinaryFixture.sections,
            defaultCursor: 0x4000)
    }
    public init(model: UIBinaryView, large: Bool = false) {
        self.model = model
        self.large = large
        lastTime = model.lastTime
    }
    func accepts(_ t: Double) -> Bool {
        !disposed && t.isFinite && t >= lastTime && t >= model.lastTime
    }
    static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy(\.isFinite)
            && r.width >= 0 && r.height >= 0
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, width <= 16384, viewportWidth >= 0
        else { return height }
        if self.width != width {
            captionLines = TextTypography.chunks(
                UILibraryBinaryFixture.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        self.width = width
        self.viewportWidth = viewportWidth
        lastCoarse = coarse
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
        height =
            contentY
            + model.measuredHeight(width: width, viewportWidth: viewportWidth, coarse: coarse) + 20
        return height
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, height - contentY - 20))
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time), Self.valid(body), Self.valid(viewport), body.width <= 16384,
            body.height <= 65536
        else { return }
        lastTime = time
        lastBody = body
        lastViewport = viewport
        lastReduced = reducedMotion
        lastCoarse = coarse
        self.available = available
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        model.prepare(
            id: Self.id, in: contentBounds(in: body), viewport: viewport, at: time,
            available: available, reducedMotion: reducedMotion, coarse: coarse)
        collect()
    }
    mutating func collect() {
        generation = max(generation, model.generation)
        effects.append(contentsOf: model.takeEffects())
    }
    public mutating func takeEffects() -> [UIBinaryView.Effect] {
        collect()
        defer { effects = [] }
        return effects
    }
    public mutating func setPalette(_ palette: UIBinaryPalette, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        self.palette = palette
        model.setPalette(palette, at: time)
    }
    mutating func refresh(at time: Double) {
        guard Self.valid(lastBody) else { return }
        _ = measure(width: max(0, width), viewportWidth: viewportWidth, coarse: lastCoarse)
        model.prepare(
            id: Self.id, in: contentBounds(in: lastBody), viewport: lastViewport, at: time,
            available: available, reducedMotion: lastReduced, coarse: lastCoarse)
        collect()
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        if value == Self.id + ".large" {
            requestSequence &+= 1
            generation &+= 1
            if let pendingFixtureGeneration {
                effects.append(.cancelFixture(generation: pendingFixtureGeneration))
                self.pendingFixtureGeneration = nil
            }
            if large {
                large = false
                model.unmount(at: time)
                collect()
                model = .init(
                    buffer: UILibraryBinaryFixture.small, sections: UILibraryBinaryFixture.sections,
                    defaultCursor: 0x4000, palette: palette)
                model.adoptHostGeneration(generation, at: time)
                refresh(at: time)
            } else {
                large = true
                pendingFixtureGeneration = requestSequence
                effects.append(.prepareFixture(generation: requestSequence, megabytes: 100))
            }
            return true
        }
        let result = model.activate(value, at: time)
        collect()
        if result { refresh(at: time) }
        return result
    }
    @discardableResult public mutating func installFixture(
        generation: UInt64, model: UIBinaryView, at time: Double
    ) -> Bool {
        guard accepts(time), pendingFixtureGeneration == generation, large, model.lastTime <= time
        else { return false }
        lastTime = time
        self.model.unmount(at: time)
        collect()
        self.model = model
        self.model.adoptHostGeneration(self.generation, at: time)
        self.model.setPalette(palette, at: time)
        pendingFixtureGeneration = nil
        refresh(at: time)
        return true
    }
    @discardableResult public mutating func failFixture(generation: UInt64, at time: Double) -> Bool
    {
        guard accepts(time), pendingFixtureGeneration == generation else { return false }
        lastTime = time
        pendingFixtureGeneration = nil
        large = false
        effects.append(.announcement("Couldn’t prepare the synthetic sample"))
        return true
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false, caretAtStart: Bool = true,
        caretAtEnd: Bool = true
    ) -> Bool {
        guard accepts(time), available else { return false }
        if focused == Self.id + ".large", !isEditing, !isComposing, (key == " " || key == "Enter") {
            return activate(Self.id + ".large", at: time)
        }
        lastTime = time
        let result = model.key(
            key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
            isComposing: isComposing, caretAtStart: caretAtStart, caretAtEnd: caretAtEnd)
        collect()
        if result { refresh(at: time) }
        return result
    }
    public mutating func focus(_ value: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.focus(value, at: time)
        collect()
    }
    public mutating func updateField(
        _ value: String, text: String, isComposing: Bool = false, generation: UInt64? = nil,
        at time: Double
    ) {
        guard accepts(time) else { return }
        lastTime = time
        model.updateField(
            value, text: text, isComposing: isComposing, generation: generation, at: time)
        collect()
        refresh(at: time)
    }
    @discardableResult public mutating func commitField(
        _ value: String, backward: Bool = false, at time: Double
    ) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        let result = model.commitField(value, backward: backward, at: time)
        collect()
        refresh(at: time)
        return result
    }
    public mutating func cancelField(_ value: String, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.cancelField(value, at: time)
        collect()
    }
    public mutating func acknowledgeCopy(_ generation: UInt64, success: Bool, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.acknowledgeCopy(generation, success: success, at: time)
        collect()
    }
    @discardableResult public mutating func contextMenu(x: Double, y: Double, at time: Double)
        -> Bool
    {
        guard accepts(time), x.isFinite, y.isFinite else { return false }
        lastTime = time
        let result = model.contextMenu(x: x, y: y, at: time)
        collect()
        return result
    }
    @discardableResult public mutating func activateMenu(
        generation: UInt64, itemID: String, at time: Double
    ) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        let result = model.activateMenu(generation: generation, itemID: itemID, at: time)
        collect()
        refresh(at: time)
        return result
    }
    @discardableResult public mutating func pointerDown(
        _ value: String, x: Double, y: Double, at time: Double, shift: Bool = false,
        touch: Bool = false, button: Int = 0
    ) -> Bool {
        guard accepts(time), available, x.isFinite, y.isFinite else { return false }
        lastTime = time
        let result = model.pointerDown(
            value, x: x, y: y, at: time, shift: shift, touch: touch, button: button)
        collect()
        refresh(at: time)
        return result
    }
    @discardableResult public mutating func pointerMove(x: Double, y: Double, at time: Double)
        -> Bool
    {
        guard accepts(time), available, x.isFinite, y.isFinite else { return false }
        lastTime = time
        let result = model.pointerMove(x: x, y: y, at: time)
        collect()
        refresh(at: time)
        return result
    }
    public mutating func hover(x: Double?, y: Double?, at time: Double) {
        guard accepts(time), (x == nil || x!.isFinite), (y == nil || y!.isFinite) else { return }
        lastTime = time
        model.hover(x: x, y: y, at: time)
        collect()
    }
    public mutating func pointerUp(x: Double, y: Double, at time: Double, cancelled: Bool = false) {
        guard accepts(time), x.isFinite, y.isFinite else { return }
        lastTime = time
        model.pointerUp(x: x, y: y, at: time, cancelled: cancelled)
        collect()
        refresh(at: time)
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.cancel(at: time)
        collect()
    }
    @discardableResult public mutating func scroll(
        by dy: Double, horizontal dx: Double, x: Double, y: Double, at time: Double
    ) -> UIBinaryScrollResult {
        guard accepts(time), dy.isFinite, dx.isFinite, x.isFinite, y.isFinite else {
            return .init()
        }
        lastTime = time
        let result = model.scroll(by: dy, horizontal: dx, x: x, y: y, at: time)
        collect()
        refresh(at: time)
        return result
    }
    @discardableResult public mutating func wheelZoom(
        deltaY: Double, x: Double, y: Double, modifiers: UICompositeModifiers, at time: Double
    ) -> Bool {
        guard accepts(time), deltaY.isFinite, deltaY != 0, x.isFinite, y.isFinite else {
            return false
        }
        let result = model.wheelZoom(deltaY: deltaY, x: x, y: y, modifiers: modifiers, at: time)
        if result {
            lastTime = time
            refresh(at: time)
        }
        return result
    }
    public mutating func goTo(_ offset: Int, select: Int? = nil, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.goTo(offset, select: select, at: time)
        collect()
        refresh(at: time)
    }
    @discardableResult public mutating func overwrite(
        _ values: [(offset: Int, value: UInt8)], at time: Double
    ) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        let result = model.overwrite(values, at: time)
        collect()
        refresh(at: time)
        return result
    }
    public mutating func setQuery(
        _ text: String, mode: UIBinaryHexEditor.SearchMode? = nil, isComposing: Bool = false,
        at time: Double
    ) {
        guard accepts(time) else { return }
        lastTime = time
        model.setQuery(text, mode: mode, isComposing: isComposing, at: time)
        collect()
        refresh(at: time)
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        if let pendingFixtureGeneration {
            effects.append(.cancelFixture(generation: pendingFixtureGeneration))
        }
        pendingFixtureGeneration = nil
        requestSequence &+= 1
        generation &+= 1
        model.unmount(at: time)
        collect()
        disposed = true
        available = false
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hits.filter { hit in
            guard hit.value.hasPrefix(Self.id + "."), hit.acceptsInput,
                !hit.value.hasPrefix(Self.id + ".hex.scrollbar.")
            else { return false }
            if hit.value.hasPrefix(Self.id + ".tab.") {
                return hit.value == Self.id + ".tab." + model.tab.rawValue
            }
            if hit.value.hasPrefix(Self.id + ".map.mode.") {
                return hit.value == Self.id + ".map.mode." + model.map.mode.rawValue
            }
            if hit.value == Self.id + ".hex.le" || hit.value == Self.id + ".hex.be" {
                return hit.value == Self.id + (model.hex.littleEndian ? ".hex.le" : ".hex.be")
            }
            if hit.value.hasPrefix(Self.id + ".hex.mode.") {
                return hit.value == Self.id + ".hex.mode." + model.hex.searchMode.rawValue
            }
            return true
        }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout DisplayList
    ) {
        guard body == lastBody, !disposed else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Binary explorer", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        let toggleY = body.y + 14
        UIControls.toggle(
            "100 MB", on: large, in: Rect(body.x + max(0, body.width - 110), toggleY, 110, 28),
            state: focused == Self.id + ".large" ? .focused : .normal, action: .choose,
            value: Self.id + ".large", into: &list)
        model.draw(
            id: Self.id, in: contentBounds(in: body), focused: focused, hovered: hovered,
            nativeInputs: nativeInputs, into: &list)
    }
}
