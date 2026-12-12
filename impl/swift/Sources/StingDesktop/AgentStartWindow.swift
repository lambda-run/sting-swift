import OneShotUIAppKit
import AppKit
import StingAppKit
import StingProtocol
import StingRender

@MainActor final class AgentStartWindow: SurfaceWindowController, NSTextFieldDelegate {
    private let name = NSTextField()
    private var objective: NativeTextArea!
    private let scope: String
    private let connection: String
    private let submit: @MainActor (UUID, String, String?) async throws -> Void
    private let failed: @MainActor (Error) -> Void
    private var requestID = UUID()
    private var submitting = false
    private var closed = false
    private var failure: String?

    override var isDialog: Bool { true }
    private var objectiveText: String? {
        let value = objective.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    init(
        scope: String, connection: String, failed: @escaping @MainActor (Error) -> Void,
        submit: @escaping @MainActor (UUID, String, String?) async throws -> Void
    ) throws {
        self.scope = scope
        self.connection = connection
        self.failed = failed
        self.submit = submit
        try super.init(title: "New Agent", width: 560, height: 474)
        textInput(name, placeholder: "Agent name")
        name.delegate = self
        name.setAccessibilityLabel("Agent name")
        objective = NativeTextArea(
            in: surface, id: "agent.objective", label: "First objective", placeholder: "What should this agent do first?")
        objective.changed = { [weak self] in self?.changed() }
        objective.focusChanged = { [weak self] _ in self?.invalidate() }
        objective.submit = { [weak self] in self?.begin() }
        objective.dismiss = { [weak self] in self?.close() }
        surface.keyEquivalentAction = { [weak self] event in
            guard event.keyCode == 36,
                event.modifierFlags.intersection([.command, .control, .option]) == .command
            else { return false }
            self?.begin()
            return true
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(scope:connection:failed:submit:)") }

    override func showWindow(_ sender: Any?) {
        closed = false
        super.showWindow(sender)
        if !submitting { window?.makeFirstResponder(name) }
    }

    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        let bodyWidth = width - 48
        for (index, pair) in [("Scope", scope), ("Connection", connection)].enumerated() {
            let y = 63 + Double(index) * 25
            list.text(pair.0, 24, y, 75, size: 12, ink: .muted)
            list.text(pair.1, 103, y, width - 127, size: 13)
            list.hits.append(
                HitRegion(Rect(24, y, bodyWidth, 22), .feedbackStatus, pair.1,
                          accessibility: .init(label: pair.0 + " " + pair.1)))
        }
        let field = UIControls.labeledField(
            "Agent name", text: name.stringValue, in: Rect(24, 128, bodyWidth, 70),
            state: submitting ? .disabled : (name.currentEditor() != nil ? .focused : .normal),
            nativeEditor: true, into: &list)
        name.frame = NSRect(x: field.editor.x, y: field.editor.y, width: field.editor.width, height: field.editor.height)
        let layout = UIControls.textArea(
            "First objective (optional)", text: objective.text, placeholder: "What should this agent do first?",
            help: "An objective queues one run. Leave it blank to create an idle agent.",
            limit: AgentSpawn.objectiveByteLimit, in: Rect(24, 203, bodyWidth, height - 327),
            state: submitting ? .disabled : (objective.focused ? .focused : .normal),
            nativeEditor: true, into: &list)
        objective.enabled = !submitting
        objective.textView.isSelectable = !submitting
        objective.place(layout.editor, font: 13,
            ink: DesktopAppearance.shared.value.theme.resolve(submitting ? .muted : .text), hidden: false)
        UIControls.inlineFeedback(
            failure ?? (submitting ? "Creating the agent…" : "⌘ Return submits."),
            tone: failure == nil ? .information : .danger, loading: submitting,
            at: ProcessInfo.processInfo.systemUptime,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            in: Rect(24, height - 106, bodyWidth, 44), into: &list)
        let title = objectiveText == nil ? "Create agent" : "Create & run"
        button(&list, Rect(width - 258, height - 53, 92, 34), "Cancel", .cancel, enabled: !submitting)
        button(&list, Rect(width - 153, height - 53, 129, 34), title, .apply, primary: true,
               enabled: !submitting, loading: submitting)
    }

    override func handle(_ hit: HitRegion) {
        guard !submitting else { return }
        if hit.action == .apply { begin() } else if hit.action == .cancel { close() }
    }

    func controlTextDidChange(_ notification: Notification) { changed() }
    func controlTextDidBeginEditing(_ notification: Notification) { invalidate() }
    func controlTextDidEndEditing(_ notification: Notification) { invalidate() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.insertTab(_:))
            || command == #selector(NSResponder.insertNewline(_:))
        {
            window?.makeFirstResponder(objective.textView)
            return true
        }
        if command == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        return false
    }

    private func changed() {
        guard !submitting else { return }
        requestID = UUID()
        failure = nil
        invalidate()
    }

    private func begin() {
        guard !submitting else { return }
        let title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = objectiveText
        guard !title.isEmpty, title.count <= AgentSpawn.nameLimit else {
            failure = "Enter an agent name of up to \(AgentSpawn.nameLimit) characters."
            window?.makeFirstResponder(name)
            invalidate()
            return
        }
        guard (text?.utf8.count ?? 0) <= AgentSpawn.objectiveByteLimit else {
            failure = "Shorten the first objective to \(AgentSpawn.objectiveByteLimit) bytes or fewer."
            window?.makeFirstResponder(objective.textView)
            invalidate()
            return
        }
        submitting = true
        name.isEnabled = false
        failure = nil
        invalidate()
        let id = requestID
        Task {
            defer {
                submitting = false
                name.isEnabled = true
            }
            do {
                try await submit(id, title, text)
                if !closed { close() }
            } catch {
                failure = error.localizedDescription
                if closed { failed(error) } else { surface.needsDisplay = true }
            }
        }
    }

    override func windowWillClose(_ notification: Notification) {
        closed = true
        super.windowWillClose(notification)
    }
}
