import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static func formWorkflowBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: (162...163).map { i in
                let r = card(i, width: width, scroll: scroll)
                return (i, Rect(r.x + 20, r.y, max(0, r.width - 40), r.height))
            })
    }
}

/// Form controls keep one value owner per specimen. Editors and provider/focus
/// acknowledgments are native host work; model checks never drive the desktop.
public struct UILibraryFormWorkflowsState: GalleryOwner {
    public enum Effect: Sendable {
        case submission(UILibraryFormSubmissionState.Effect)
        case profile(UIProfileDraft.Effect)
    }
    private final class Storage: @unchecked Sendable {
        var submission: UILibraryFormSubmissionState, profile: UILibraryUnsavedForm
        var mounted = true, available = false, lastTime = 0.0, bodies: [Int: Rect] = [:],
            viewport = Rect(0, 0, 0, 0)
        init() {
            submission = UILibraryFormSubmissionState()
            profile = UILibraryUnsavedForm()
        }
        init(copying s: Storage) {
            submission = s.submission
            profile = s.profile
            mounted = s.mounted
            available = s.available
            lastTime = s.lastTime
            bodies = s.bodies
            viewport = s.viewport
        }
    }
    private var storage = Storage()
    public init() {}
    private mutating func unique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }
    public var submission: UILibraryFormSubmissionState {
        get { storage.submission }
        _modify {
            unique()
            yield &storage.submission
        }
    }
    public var profile: UILibraryUnsavedForm {
        get { storage.profile }
        _modify {
            unique()
            yield &storage.profile
        }
    }
    public var lastTime: Double {
        max(storage.lastTime, max(submission.lastTime, profile.lastTime))
    }
    public var heights: [Int: Double] { [162: submission.height, 163: profile.height] }
    public var isAnimating: Bool {
        storage.mounted && (submission.isAnimating || profile.isAnimating)
    }
    public var nextDeadline: Double? {
        storage.mounted
            ? [submission.nextDeadline, profile.nextDeadline].compactMap { $0 }.min() : nil
    }
    public var bodies: [Int: Rect] { storage.bodies }
    public var viewport: Rect { storage.viewport }
    public var overlayPanels: [Rect] {
        guard storage.mounted else { return [] }
        return
            (storage.bodies[162].map {
                submission.overlayPanels(in: $0, viewport: storage.viewport)
            } ?? []) + profile.overlayPanels
    }
    public static func owns(_ id: String) -> Bool {
        id.hasPrefix("forms.submit.") || id.hasPrefix("slider:forms.submit.")
            || id.hasPrefix("forms.profile.")
    }
    private func accepts(_ time: Double) -> Bool {
        storage.mounted && time.isFinite && time >= lastTime
    }
    public mutating func measure(_ context: GalleryMeasureContext) {
        let fullWidth = context.fullWidth, viewport = context.viewport, time = context.time,
            coarse = context.coarse
        guard accepts(time), fullWidth.isFinite, (0...16384).contains(fullWidth),
            viewport.width.isFinite
        else { return }
        unique()
        _ = submission.measure(
            width: fullWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = profile.measure(
            width: fullWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, time = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        guard accepts(time) else { return }
        unique()
        storage.lastTime = time
        storage.available = available
        storage.bodies.merge(bodies) { _, n in n }
        storage.viewport = viewport
        if let r = bodies[162] {
            submission.prepare(
                in: r, viewport: viewport, at: time, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[163] {
            profile.prepare(
                in: r, viewport: viewport, at: time, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
    }
    public mutating func takeEffects() -> [Effect] {
        let a = submission.takeEffects(), b = profile.takeEffects()
        return a.map(Effect.submission) + b.map(Effect.profile)
    }
    @discardableResult public mutating func activate(_ hit: HitRegion, at time: Double) -> Bool {
        guard accepts(time), storage.available else { return false }
        let id = hit.keyboardID ?? hit.value
        if id.hasPrefix("slider:forms.submit.hours."), let value = Double(hit.value), value.isFinite
        {
            submission.setHours(
                lower: id.hasSuffix(".lower") ? value : nil,
                upper: id.hasSuffix(".upper") ? value : nil, at: time)
            return true
        }
        return activate(id, at: time)
    }
    @discardableResult public mutating func activate(_ id: String, at time: Double) -> Bool {
        guard accepts(time), storage.available else { return false }
        if id.hasPrefix("forms.submit.") { return submission.activate(id, at: time) }
        if id.hasPrefix("forms.profile.") { return profile.activate(id, at: time) }
        return false
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), storage.available else { return false }
        if focused?.hasPrefix("forms.submit.") == true
            || focused?.hasPrefix("slider:forms.submit.") == true
        {
            return submission.key(key, id: focused, at: time, isComposing: isComposing)
        }
        if focused?.hasPrefix("forms.profile.") == true {
            return profile.key(key, focused: focused, at: time, isComposing: isComposing)
        }
        return false
    }
    public mutating func dismissOverlays(at time: Double) {
        guard accepts(time) else { return }
        submission.dismissOverlays(at: time)
        profile.dismissOverlays(at: time)
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        submission.dispose(at: time)
        profile.unmount(at: time)
        unique()
        storage.mounted = false
        storage.available = false
        storage.lastTime = time
    }
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] {
        // Keep each choice/radio group one stop; OS accessibility still gets the
        // untouched original per-item metadata and native editor relationships.
        return submission.navigationCandidates(hits).filter { h in
            !Self.owns(h.value)
                || (h.accessibility.role != .option && h.accessibility.role != .listbox)
        }.map { h in
            guard
                h.value.hasPrefix("forms.submit.contract.")
                    || h.value.hasPrefix("forms.submit.rating."), h.accessibility.role == .radio
            else { return h }
            var anchor = h
            anchor.accessibility.role = .button
            return anchor
        }
    }
    public func draw(
        _ index: Int, in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard storage.mounted else { return }
        if index == 162 {
            let editors = submission.kickoffEditors(in: body)
            submission.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                nativeDateEditors: !editors.isEmpty
                    && editors.allSatisfy { nativeInputs.contains($0.id) }, into: &list)
        }
        if index == 163 {
            profile.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                into: &list)
        }
    }
    public func drawOverlays(
        nativeInputs: Set<String> = [], focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        guard storage.mounted else { return }
        if let r = storage.bodies[162] {
            let editors = submission.kickoffEditors(in: r, timeRow: true)
            submission.drawOverlays(
                in: r, viewport: storage.viewport, focused: focused, hovered: hovered,
                nativeDateEditors: !editors.isEmpty
                    && editors.allSatisfy { nativeInputs.contains($0.id) }, into: &list)
        }
        profile.drawOverlays(viewport: storage.viewport, focused: focused, into: &list)
    }
}
