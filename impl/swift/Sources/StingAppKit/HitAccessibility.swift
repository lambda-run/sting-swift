import AppKit
import StingRender

@MainActor private final class HitContainer: NSAccessibilityElement {}

/// A progress indicator is readable but never an input or a focus target. It
/// deliberately has no dispatch closure, even if its transported action is set.
@MainActor private final class HitProgress: NSAccessibilityElement {
    package nonisolated override func accessibilityPerformPress() -> Bool { false }
    package nonisolated override func accessibilityPerformIncrement() -> Bool { false }
    package nonisolated override func accessibilityPerformDecrement() -> Bool { false }
    package nonisolated override func isAccessibilityFocused() -> Bool { false }
    package nonisolated override func setAccessibilityFocused(_ focused: Bool) {}
}

@MainActor
private final class HitButton: NSAccessibilityElement {
    // AX can read from outside the UI actor. Keep the frame and dispatch target
    // synchronized while retaining the same OS element across animation frames.
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var frame: NSRect
        var enabled = true
        var pressed: @MainActor @Sendable () -> Void
        init(frame: NSRect, pressed: @escaping @MainActor @Sendable () -> Void) {
            self.frame = frame
            self.pressed = pressed
        }
    }
    nonisolated private let state: State
    package init(frame: NSRect, pressed: @escaping @MainActor @Sendable () -> Void) {
        state = State(frame: frame, pressed: pressed)
        super.init()
    }
    package func update(
        frame: NSRect, enabled: Bool = true, pressed: @escaping @MainActor @Sendable () -> Void
    ) {
        state.lock.withLock {
            state.frame = frame
            state.enabled = enabled
            state.pressed = pressed
        }
    }
    package nonisolated override func accessibilityFrame() -> NSRect {
        state.lock.withLock { state.frame }
    }
    package nonisolated override func accessibilityPerformPress() -> Bool {
        guard let action = state.lock.withLock({ state.enabled ? state.pressed : nil }) else {
            return false
        }
        Task { @MainActor in action() }
        return true
    }
}

/// The GPU draws controls; the OS receives their labels, bounds and press actions.
@MainActor package class ValueSliderAccessibility: NSAccessibilityElement {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var value: UISliderValue
        var synchronizedValue: UISliderValue
        var serial: UInt64 = 0
        var change: @MainActor @Sendable (Double) -> Void
        init(_ value: UISliderValue, _ change: @escaping @MainActor @Sendable (Double) -> Void) {
            self.value = value
            self.synchronizedValue = value
            self.change = change
        }
    }
    nonisolated private let state: State
    package nonisolated var sliderValue: UISliderValue { state.lock.withLock { state.value } }
    package init(value: UISliderValue, change: @escaping @MainActor @Sendable (Double) -> Void) {
        state = State(value, change)
        super.init()
        setAccessibilityRole(.slider)
    }
    package func update(
        value: UISliderValue, label: String, change: @escaping @MainActor @Sendable (Double) -> Void
    ) {
        let displayed = state.lock.withLock {
            // An unchanged redraw must not erase adjustments still queued for the main actor.
            if state.synchronizedValue != value {
                state.value = value
                state.synchronizedValue = value
                state.serial &+= 1
            }
            state.change = change
            return state.value
        }
        setAccessibilityLabel(label)
        setAccessibilityValue(displayed.value * displayed.accessibilityScale)
        setAccessibilityMinValue(value.minimum * value.accessibilityScale)
        setAccessibilityMaxValue(value.maximum * value.accessibilityScale)
        setAccessibilityEnabled(value.maximum > value.minimum)
    }
    nonisolated private func adjust(_ steps: Double) -> Bool {
        let state = self.state
        let (value, action, serial) = state.lock.withLock {
            state.value = state.value.adjusting(by: steps)
            state.serial &+= 1
            return (state.value.value, state.change, state.serial)
        }
        Task { @MainActor in
            guard state.lock.withLock({ state.serial == serial }) else { return }
            action(value)
        }
        return true
    }
    package nonisolated override func accessibilityPerformIncrement() -> Bool { adjust(1) }
    package nonisolated override func accessibilityPerformDecrement() -> Bool { adjust(-1) }
}

@MainActor
package final class HitAccessibility {
    package init() {}
    private struct ControlKey: Hashable {
        let action: HitAction
        let value: String
    }
    private struct ElementKey: Hashable {
        let control: ControlKey
        let occurrence: Int
    }
    private var buttons: [ElementKey: NSAccessibilityElement] = [:]
    @MainActor private final class NativeInputBinding {
        weak var field: NSTextField?
        let help, label: String?, links: [Any]?, expanded: Bool
        init(_ field: NSTextField) {
            self.field = field
            help = field.accessibilityHelp()
            label = field.accessibilityLabel()
            links = field.accessibilityLinkedUIElements()
            expanded = field.isAccessibilityExpanded()
        }
        func restore() {
            field?.setAccessibilityHelp(help)
            field?.setAccessibilityLabel(label)
            field?.setAccessibilityLinkedUIElements(links)
            field?.setAccessibilityExpanded(expanded)
        }
    }
    private var nativeInputs: [ObjectIdentifier: NativeInputBinding] = [:]
    /// AppKit has no direct DOM busy/activedescendant/set-size attributes.
    /// Retain those in transport and expose useful native help/relationships,
    /// without changing text, selected values, responder or AX focus.
    private func help(_ hit: HitRegion) -> String? {
        var parts = [hit.accessibility.help].compactMap { $0 }.filter { !$0.isEmpty }
        if hit.accessibility.busy == true {
            parts.append(
                hit.accessibility.role == .alertDialog
                    ? "Waiting for confirmation." : "Loading results.")
        }
        if hit.accessibility.multiselectable == true { parts.append("Multiple selection.") }
        if let shortcuts = hit.accessibility.keyShortcuts, !shortcuts.isEmpty {
            parts.append("Keyboard: " + shortcuts + ".")
        }
        if let position = hit.accessibility.positionInSet, position > 0,
            let size = hit.accessibility.setSize, size >= position
        {
            parts.append("Result \(position) of \(size).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
    private func updateNativeInputs(
        in view: NSView, hits: [HitRegion], elements: [String: NSAccessibilityElement]
    ) {
        var fields: [String: NSTextField] = [:]
        @MainActor func visit(_ parent: NSView) {
            guard !parent.isHidden else { return }
            if let field = parent as? NSTextField {
                let id = field.accessibilityIdentifier()
                if !id.isEmpty { fields[id] = field }
            }
            for child in parent.subviews { visit(child) }
        }
        visit(view)
        var retained = Set<ObjectIdentifier>()
        for hit in hits where hit.accessibility.role == .combobox {
            guard let field = fields[hit.value] else { continue }
            let id = ObjectIdentifier(field)
            let binding = nativeInputs[id] ?? NativeInputBinding(field)
            nativeInputs[id] = binding
            retained.insert(id)
            let controlled = hit.accessibility.controlsID.flatMap { elements[$0] },
                active = hit.accessibility.activeDescendantID.flatMap { elements[$0] }
            var links: [Any] = binding.links ?? []
            if let controlled { links.append(controlled) }
            if let active { links.append(active) }
            field.setAccessibilityLinkedUIElements(links.isEmpty ? nil : links)
            field.setAccessibilityExpanded(hit.accessibility.expanded ?? false)
            field.setAccessibilityLabel(hit.accessibility.label ?? binding.label)
            var guidance = [help(hit) ?? binding.help].compactMap { $0 }
            if let active, let label = active.accessibilityLabel() {
                guidance.append("Active result: " + label + ".")
            }
            field.setAccessibilityHelp(guidance.isEmpty ? nil : guidance.joined(separator: " "))
        }
        for id in Array(nativeInputs.keys) where !retained.contains(id) {
            nativeInputs[id]?.restore()
            nativeInputs.removeValue(forKey: id)
        }
    }
    package func update(
        view: NSView, hits: [HitRegion], perform: @escaping @MainActor @Sendable (HitRegion) -> Void
    ) {
        guard let window = view.window else { return }
        let labels: [HitAction: String] = [
            .composerHistory: "Message history", .attach: "Add context", .route: "Input mode",
            .approval: "Approval mode", .model: "Model connection", .send: "Send message",
            .close: "Close composer", .closePane: "Close pane", .focusPane: "Pane",
            .select: "Resource", .windowClose: "Close window", .choose: "Choose option",
            .choice: "Choose option", .copyText: "Copy code", .openLink: "Open link",
            .playVideo: "Play video", .playAudio: "Play audio", .openMedia: "Open attachment",
            .audioPlayback: "Play recording",
        ]
        var linkFrames: [String: Rect] = [:]
        for hit in hits where hit.action == .openLink && hit.accessibility.hidden != true {
            guard let id = hit.keyboardID else { continue }
            if let old = linkFrames[id] {
                let left = min(old.x, hit.rect.x), top = min(old.y, hit.rect.y)
                linkFrames[id] = Rect(
                    left, top, max(old.x + old.width, hit.rect.x + hit.rect.width) - left,
                    max(old.y + old.height, hit.rect.y + hit.rect.height) - top)
            } else {
                linkFrames[id] = hit.rect
            }
        }
        var active: [ElementKey: NSAccessibilityElement] = [:],
            children: [Any] = view.subviews.filter { !$0.isHidden },
            occurrences: [ControlKey: Int] = [:]
        var containers: [String: NSAccessibilityElement] = [:],
            nested: [String: [NSAccessibilityElement]] = [:],
            elements: [String: NSAccessibilityElement] = [:]
        var metadata: [String: HitRegion] = [:], options: [(HitRegion, NSAccessibilityElement)] = []
        for hit in hits where metadata[hit.value] == nil { metadata[hit.value] = hit }
        @MainActor func register(_ element: NSAccessibilityElement, _ hit: HitRegion) {
            if elements[hit.value] == nil { elements[hit.value] = element }
            if hit.accessibility.role == .option { options.append((hit, element)) }
            if let parent = hit.accessibility.parentID {
                nested[parent, default: []].append(element)
            } else {
                children.append(element)
            }
            if [.tree, .group, .toolbar, .radioGroup, .listbox, .dialog, .alertDialog].contains(
                hit.accessibility.role)
            {
                containers[hit.value] = element
                element.setAccessibilityChildren([])
                if hit.accessibility.role == .tree { element.setAccessibilityRows([]) }
            }
        }
        for hit in hits where hit.accessibility.hidden != true {
            let logicalValue: String
            if hit.slider != nil, let id = hit.keyboardID {
                logicalValue = id
            } else if hit.action == .seekAudio {
                logicalValue =
                    hit.value.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                    .dropFirst().first.map(String.init) ?? hit.value
            } else if hit.action == .openLink, let id = hit.keyboardID {
                logicalValue = id
            } else {
                logicalValue = hit.value
            }
            let key = ControlKey(action: hit.action, value: logicalValue)
            let occurrence = occurrences[key, default: 0]
            occurrences[key] = occurrence + 1
            // One logical route has many narrow pointer hit regions, but should
            // be a single stop for keyboard and assistive navigation.
            if hit.action == .tubeRoute, occurrence > 0 { continue }
            if hit.action == .openLink, hit.keyboardID != nil, occurrence > 0 { continue }
            let id = ElementKey(control: key, occurrence: occurrence)
            let bounds = hit.keyboardID.flatMap { linkFrames[$0] } ?? hit.rect
            let frame = window.convertToScreen(
                view.convert(
                    NSRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height),
                    to: nil))
            if hit.accessibility.role == .progressbar {
                let progress = (buttons[id] as? HitProgress) ?? HitProgress()
                progress.setAccessibilityRole(.progressIndicator)
                progress.setAccessibilityLabel(hit.accessibility.label)
                progress.setAccessibilityIdentifier(hit.value)
                progress.setAccessibilityValue(
                    hit.accessibility.value.flatMap { $0.isFinite ? NSNumber(value: $0) : nil })
                progress.setAccessibilityMinValue(
                    hit.accessibility.minimum.flatMap { $0.isFinite ? NSNumber(value: $0) : nil })
                progress.setAccessibilityMaxValue(
                    hit.accessibility.maximum.flatMap { $0.isFinite ? NSNumber(value: $0) : nil })
                progress.setAccessibilityEnabled(hit.accessibility.enabled ?? true)
                progress.setAccessibilityHelp(help(hit))
                progress.setAccessibilityParent(view)
                progress.setAccessibilityFrame(frame)
                active[id] = progress
                register(progress, hit)
                continue
            }
            if hit.accessibility.enabled == false, hit.slider != nil || hit.action == .seekAudio {
                // Retain disabled slider semantics without exposing adjustment
                // actions through a cached, previously interactive element.
                let slider = NSAccessibilityElement()
                slider.setAccessibilityRole(.slider)
                slider.setAccessibilityEnabled(false)
                if hit.accessibility.role == .separator { slider.setAccessibilityRole(.splitter) }
                slider.setAccessibilityOrientation(
                    hit.accessibility.orientation == .vertical
                        ? .vertical
                        : hit.accessibility.orientation == .horizontal ? .horizontal : .unknown)
                slider.setAccessibilityValueDescription(hit.accessibility.valueDescription)
                slider.setAccessibilityLabel(hit.accessibility.label ?? "Value")
                if let value = hit.slider {
                    slider.setAccessibilityValue(value.value * value.accessibilityScale)
                    slider.setAccessibilityMinValue(value.minimum * value.accessibilityScale)
                    slider.setAccessibilityMaxValue(value.maximum * value.accessibilityScale)
                } else if let value = Double(hit.value.split(separator: "\n").first ?? "") {
                    slider.setAccessibilityValue(value * 100)
                    slider.setAccessibilityMinValue(0)
                    slider.setAccessibilityMaxValue(100)
                }
                slider.setAccessibilityParent(view)
                slider.setAccessibilityFrame(frame)
                active[id] = slider
                register(slider, hit)
                continue
            }
            if let value = hit.slider {
                let change: @MainActor @Sendable (Double) -> Void = { next in
                    var edited = hit
                    edited.value = String(next)
                    edited.slider = value.setting(next)
                    perform(edited)
                }
                let slider =
                    (buttons[id] as? ValueSliderAccessibility)
                    ?? ValueSliderAccessibility(value: value, change: change)
                slider.update(
                    value: value, label: hit.accessibility.label ?? "Value", change: change)
                slider.setAccessibilityRole(
                    hit.accessibility.role == .separator ? .splitter : .slider)
                slider.setAccessibilityOrientation(
                    hit.accessibility.orientation == .vertical
                        ? .vertical
                        : hit.accessibility.orientation == .horizontal ? .horizontal : .unknown)
                slider.setAccessibilityValueDescription(hit.accessibility.valueDescription)
                slider.setAccessibilityHelp(help(hit))
                slider.setAccessibilityParent(view)
                slider.setAccessibilityFrame(frame)
                active[id] = slider
                register(slider, hit)
                continue
            }
            if hit.action == .seekAudio {
                let fields = hit.value.split(
                    separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                if fields.count == 2, let progress = Double(fields[0]) {
                    let source = String(fields[1])
                    let change: @MainActor @Sendable (Double) -> Void = { next in
                        perform(HitRegion(hit.rect, .seekAudio, "\(next)\n\(source)"))
                    }
                    let slider =
                        (buttons[id] as? AudioSeekAccessibility)
                        ?? AudioSeekAccessibility(progress: progress, change: change)
                    slider.update(
                        progress: progress, label: hit.accessibility.label ?? "Audio position",
                        change: change)
                    slider.setAccessibilityParent(view)
                    slider.setAccessibilityFrame(frame)
                    active[id] = slider
                    register(slider, hit)
                }
                continue
            }
            if hit.action == .executionStatus || hit.action == .feedbackStatus
                || hit.accessibility.role == .staticText
            {
                let status = NSAccessibilityElement()
                status.setAccessibilityRole(.staticText)
                status.setAccessibilityLabel(
                    hit.accessibility.label
                        ?? (hit.action == .executionStatus ? "Execution target" : "Status"))
                status.setAccessibilityValue(hit.accessibility.role == .staticText ? nil : hit.value)
                status.setAccessibilityParent(view)
                status.setAccessibilityFrame(frame)
                active[id] = status
                register(status, hit)
                continue
            }
            if hit.accessibility.role == .listbox || hit.accessibility.role == .combobox
                || ([.group, .toolbar, .radioGroup, .dialog, .alertDialog].contains(
                    hit.accessibility.role) && hit.accessibility.only == true)
            {
                let container = (buttons[id] as? HitContainer) ?? HitContainer()
                let role: NSAccessibility.Role
                switch hit.accessibility.role {
                case .listbox: role = .list
                case .combobox: role = .comboBox
                case .toolbar: role = .toolbar
                case .radioGroup: role = .radioGroup
                default: role = .group
                }
                container.setAccessibilityRole(role)
                container.setAccessibilityLabel(hit.accessibility.label)
                let dialog =
                    hit.accessibility.role == .dialog || hit.accessibility.role == .alertDialog
                container.setAccessibilitySubrole(dialog ? .dialog : nil)
                container.setAccessibilityModal(hit.accessibility.modal ?? false)
                container.setAccessibilityIdentifier(hit.value)
                container.setAccessibilityExpanded(hit.accessibility.expanded ?? false)
                container.setAccessibilityHelp(help(hit))
                container.setAccessibilityParent(view)
                container.setAccessibilitySelectedChildren(nil)
                container.setAccessibilityEnabled(hit.accessibility.enabled ?? true)
                container.setAccessibilityFrame(frame)
                active[id] = container
                register(container, hit)
                continue
            }
            let button = (buttons[id] as? HitButton) ?? HitButton(frame: frame) { perform(hit) }
            button.update(frame: frame, enabled: hit.accessibility.enabled != false) { perform(hit) }
            let role: NSAccessibility.Role
            switch hit.accessibility.role {
            case .tree: role = .outline
            case .row: role = .row
            case .option: role = .row
            case .group: role = .group
            case .checkbox: role = .checkBox
            case .radio: role = .radioButton
            case .tab: role = .radioButton
            case .menuItem: role = .menuItem
            case .popup: role = .popUpButton
            case .link: role = .link
            default: role = hit.action == .openLink ? .link : .button
            }
            let isDisclosure =
                hit.accessibility.expanded != nil && hit.accessibility.role != .row
                && hit.accessibility.role != .popup
            button.setAccessibilityRole(isDisclosure ? .disclosureTriangle : role)
            button.setAccessibilityDisclosureLevel(hit.accessibility.level ?? 0)
            button.setAccessibilitySelected(
                hit.accessibility.role == .row || hit.accessibility.role == .option
                    ? (hit.accessibility.checked ?? false) : false)
            button.setAccessibilityIdentifier(hit.value)
            button.setAccessibilityIndex(max(1, hit.accessibility.positionInSet ?? 1) - 1)
            button.setAccessibilityExpanded(hit.accessibility.expanded ?? false)
            let subrole: NSAccessibility.Subrole? =
                hit.accessibility.role == .tab
                ? .tabButtonSubrole : (hit.accessibility.role == .toggleButton ? .toggle : nil)
            button.setAccessibilitySubrole(subrole)
            button.setAccessibilityURL(hit.accessibility.url.flatMap(URL.init(string:)))
            if hit.accessibility.role == .toggleButton {
                button.setAccessibilityValue(hit.accessibility.pressed.map { NSNumber(value: $0) })
            } else if hit.action == .openLink {
                button.setAccessibilityValue(hit.value)
            } else if hit.accessibility.role == .option {
                button.setAccessibilityValue(nil)
            } else {
                button.setAccessibilityValue(hit.accessibility.checked.map { NSNumber(value: $0) })
            }
            button.setAccessibilityEnabled(hit.accessibility.enabled ?? true)
            button.setAccessibilityHelp(help(hit))
            let privatePayload = [.copyText, .playVideo, .playAudio, .audioPlayback, .seekAudio]
                .contains(hit.action)
            let label =
                hit.action == .seekAudio
                ? "Seek audio" : (labels[hit.action] ?? hit.action.rawValue)
            button.setAccessibilityLabel(
                hit.accessibility.label
                    ?? (label + (hit.value.isEmpty || privatePayload ? "" : " · " + hit.value)))
            button.setAccessibilityParent(view)
            button.setAccessibilityFrame(frame)
            active[id] = button
            register(button, hit)
        }
        for (id, rows) in nested {
            if let parent = containers[id] {
                parent.setAccessibilityChildren(rows)
                if parent.accessibilityRole() == .outline {
                    parent.setAccessibilityRows(rows)
                    parent.setAccessibilitySelectedRows(
                        rows.filter { $0.isAccessibilitySelected() })
                }
                for row in rows { row.setAccessibilityParent(parent) }
            } else {
                children.append(contentsOf: rows)
            }
        }
        for (id, container) in containers where metadata[id]?.accessibility.role == .listbox {
            let selected = options.filter { hit, _ in
                guard hit.accessibility.checked == true else { return false }
                var parent = hit.accessibility.parentID, visited = Set<String>()
                while let value = parent, visited.insert(value).inserted {
                    if value == id { return true }
                    parent = metadata[value]?.accessibility.parentID
                }
                return false
            }.map { $0.1 }
            container.setAccessibilitySelectedChildren(selected)
        }
        updateNativeInputs(in: view, hits: hits, elements: elements)
        buttons = active
        view.setAccessibilityRole(.group)
        view.setAccessibilityChildren(children)
    }
}
