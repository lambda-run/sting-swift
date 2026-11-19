import StingAppKit
import OneShotUIAppKit
import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Native text fields for the portable settings page. This host shares the
/// catalog's event routing and never creates a window or an event monitor.
@MainActor final class UILibrarySettingsHost {
    typealias Hooks = UILibraryContainerHost.Hooks
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks
    private var fields: [String: NativeTextInput] = [:]
    private var generations: [String: UInt64] = [:]
    private var available = false, removed = false, placing = false
    private var deferred = Set<String>(), pendingFocus: String?
    private var viewport = Rect(0, 0, 0, 0)
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
    }
    static func owns(_ id: String) -> Bool { id.hasPrefix("pages.settings.") }
    var nativeViews: [NSView] { fields.values.map(\.field) }
    var nativeInputIDs: Set<String> { Set(fields.filter { !$0.value.field.isHidden }.map(\.key)) }
    private func time() -> Double { max(hooks.read().lastTime, hooks.clock()) }
    private func publish(_ proposed: UILibraryContainerPortsState) {
        hooks.write(proposed)
        hooks.invalidate()
    }
    func synchronize(viewport: Rect, at now: Double, available: Bool, resolveInk: (Ink) -> Ink) {
        guard !removed, let canvas else { return }
        self.viewport = viewport
        self.available = available
        placing = true
        let descriptors = hooks.read().settings.fields
        let ids = Set(descriptors.map(\.id))
        if !available || pendingFocus.map({ !ids.contains($0) }) == true { pendingFocus = nil }
        for id in Array(fields.keys) where !ids.contains(id) {
            capture(id, blur: true)
            fields[id]?.remove()
            capture(id, blur: true)
            fields[id] = nil
            generations[id] = nil
        }
        for d in descriptors {
            if generations[d.id] != d.generation {
                capture(d.id, blur: true)
                fields[d.id]?.remove()
                capture(d.id, blur: true)
                fields[d.id] = nil
                generations[d.id] = d.generation
            }
            if fields[d.id] == nil {
                let input = NativeTextInput(
                    in: canvas, id: d.id, label: d.label, placeholder: d.placeholder, value: d.text)
                fields[d.id] = input
                input.changed = { [weak self] in self?.changed(d.id) }
                input.selectionChanged = input.changed
                input.focusChanged = { [weak self] on in self?.focusChanged(d.id, on: on) }
                input.command = { [weak self] selector in self?.command(selector, id: d.id) ?? false
                }
            }
            guard let input = fields[d.id] else { continue }
            input.synchronize(d.text, selection: d.selection, placeholder: d.placeholder)
            let rect = Rect(
                d.rect.x + 8, d.rect.y + (d.rect.height - 20.8) / 2, max(0, d.rect.width - 16), 20.8
            )
            let hidden =
                !available || !viewport.contains(rect, tolerance: 0.01) || d.opacity <= 0.001
            if hidden, input.focused { capture(d.id, blur: true) }
            input.place(rect, font: 13, alpha: d.opacity, ink: resolveInk(.text), hidden: hidden)
        }
        placing = false
        let pending = deferred
        deferred = []
        for id in pending {
            if fields[id]?.focused == true {
                capture(id, blur: false)
                acknowledge(id)
            } else {
                capture(id, blur: true)
                if hooks.focusedID() == id { hooks.setFocused(nil) }
            }
        }
        if let id = pendingFocus, let input = fields[id], !input.field.isHidden {
            input.focus()
            if input.focused {
                pendingFocus = nil
                acknowledge(id)
            }
        }
    }
    private func changed(_ id: String) {
        if placing {
            deferred.insert(id)
            return
        }
        capture(id, blur: false)
    }
    private func capture(_ id: String, blur: Bool) {
        guard !removed, let input = fields[id], let generation = generations[id] else { return }
        let now = time()
        var state = hooks.read()
        _ = state.settings.updateField(
            id: id, text: input.text, selection: input.selection, isComposing: input.isComposing,
            generation: generation, at: now)
        if blur, !input.isComposing { _ = state.settings.blurField(id, at: now) }
        publish(state)
    }
    private func acknowledge(_ id: String) {
        guard fields[id]?.focused == true else { return }
        hooks.setFocused(id)
        var state = hooks.read()
        state.settings.focus(id, at: time())
        hooks.write(state)
    }
    private func focusChanged(_ id: String, on: Bool) {
        if placing {
            deferred.insert(id)
            return
        }
        if on {
            acknowledge(id)
        } else {
            capture(id, blur: true)
            if hooks.focusedID() == id { hooks.setFocused(nil) }
        }
    }
    @discardableResult func focus(_ id: String) -> Bool {
        guard !removed, available else { return false }
        guard let d = hooks.read().settings.fields.first(where: { $0.id == id }) else {
            return false
        }
        pendingFocus = id
        hooks.reveal(d.rect)
        if let input = fields[id], !input.field.isHidden {
            input.focus()
            if input.focused {
                pendingFocus = nil
                acknowledge(id)
            }
        }
        hooks.invalidate()
        return true
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        let id = hit.keyboardID ?? hit.value
        guard Self.owns(id), available, !removed else { return false }
        if hooks.read().settings.fields.contains(where: { $0.id == id }) { return focus(id) }
        return false
    }
    private func command(_ selector: Selector, id: String) -> Bool {
        guard let input = fields[id], !input.isComposing else { return false }
        if selector == #selector(NSResponder.insertTab(_:))
            || selector == #selector(NSResponder.insertBacktab(_:))
        {
            capture(id, blur: true)
            hooks.navigate(selector == #selector(NSResponder.insertBacktab(_:)))
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            capture(id, blur: false)
            var state = hooks.read()
            _ = state.settings.commitField(id, at: time())
            publish(state)
            return true
        }
        return false
    }
    func cancelPendingFocus(toward id: String?) { if pendingFocus != id { pendingFocus = nil } }
    func prepareForAction(toward id: String?) -> Bool {
        cancelPendingFocus(toward: id)
        for (key, input) in fields where input.focused && key != id {
            guard !input.isComposing else { return false }
            capture(key, blur: true)
        }
        return true
    }
    func remove(at now: Double) {
        guard !removed else { return }
        for id in Array(fields.keys) {
            capture(id, blur: true)
            fields[id]?.remove()
            capture(id, blur: true)
        }
        fields = [:]
        generations = [:]
        pendingFocus = nil
        removed = true
        available = false
    }
}
