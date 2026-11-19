import StingAppKit
import AppKit
import StingRender

/// The production task form consumes the same native textarea and feedback
/// components as the library. Submission captures the objective once.
@MainActor final class TaskStartWindow: SurfaceWindowController {
    private let connection: String
    private let context: String
    private let submit: @MainActor (String) async throws -> Void
    private let failed: @MainActor (Error) -> Void
    private var objective: FormTextArea!
    private var starting = false
    private var invalid = false
    private var feedback = "Describe an outcome. Tool actions follow your approval setting."
    private var tone = UIControls.Tone.information
    private var closed = false
    init(
        connection: String, context: String,
        failed: @escaping @MainActor (Error) -> Void = { _ in },
        submit: @escaping @MainActor (String) async throws -> Void
    ) throws {
        self.connection = connection
        self.context = context
        self.submit = submit
        self.failed = failed
        try super.init(title: "Start a task", width: 600, height: 540)
        objective = FormTextArea(
            in: surface, label: "Task objective", placeholder: "What should the team accomplish?")
        objective.changed = { [weak self] in
            guard let self else { return }
            self.invalid = false
            self.tone = .information
            self.feedback = "⌘ Return starts the task. Return adds a new line."
            self.invalidate()
        }
        objective.focusChanged = { [weak self] in self?.invalidate() }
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
    required init?(coder: NSCoder) { fatalError("Use init(connection:context:submit:)") }
    override func showWindow(_ sender: Any?) {
        closed = false
        super.showWindow(sender)
        window?.makeFirstResponder(objective.textView)
    }
    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        list.commands.append(
            .styledText(
                Rect(24, 64, width - 48, 30),
                [StyledTextRun("Describe the outcome", .text, style: TextStyle(bold: true))], 20,
                false))
        list.text("Coordinator → Builder → Reviewer", 24, 99, width - 48, size: 12, ink: .muted)
        let connectionBox = Rect(24, 128, width - 48, 44)
        list.commands.append(.rounded(connectionBox, 8, .raised))
        list.text("Connection", 36, 141, 78, size: 11, ink: .muted)
        list.text(connection, 122, 139, width - 158, size: 13)
        list.hits.append(
            HitRegion(
                connectionBox, .feedbackStatus, connection, accessibilityLabel: "Task connection"))
        let area = Rect(24, 190, width - 48, max(200, height - 340))
        let layout = UIControls.textArea(
            "Task objective", text: objective.text, placeholder: "What should the team accomplish?",
            help: "Context: " + context,
            limit: 32_768, in: area,
            state: starting ? .disabled : (objective.focused ? .focused : .normal),
            invalid: invalid, nativeEditor: true, into: &list)
        objective.place(in: layout.editor, enabled: !starting)
        list.hits.append(
            HitRegion(
                layout.help, .feedbackStatus, "Context: " + context,
                accessibilityLabel: "Task context"))
        UIControls.inlineFeedback(
            feedback, tone: tone, loading: starting, at: ProcessInfo.processInfo.systemUptime,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            in: Rect(24, height - 136, width - 48, 56), into: &list)
        button(
            &list, Rect(width - 268, height - 60, 94, 36), starting ? "Close" : "Cancel", .cancel)
        button(
            &list, Rect(width - 162, height - 60, 138, 36), starting ? "Starting…" : "Start task",
            .taskNew, primary: true, loading: starting)
    }
    override func handle(_ hit: HitRegion) {
        if hit.action == .cancel { close() } else if hit.action == .taskNew { begin() }
    }
    private func begin() {
        guard !starting else { return }
        let text = objective.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 32_768 else {
            invalid = true
            tone = .danger
            feedback =
                text.isEmpty
                ? "Describe the outcome you want before starting."
                : "Shorten the objective to 32,768 bytes or fewer."
            window?.makeFirstResponder(objective.textView)
            invalidate()
            return
        }
        starting = true
        invalid = false
        tone = .information
        feedback = "Starting your task. You can close this window while it finishes."
        invalidate()
        Task {
            do {
                try await submit(text)
                starting = false
                if !closed { close() }
            } catch {
                starting = false
                tone = .danger
                feedback = "Couldn’t start the task. " + error.localizedDescription
                if closed { failed(error) } else { invalidate() }
            }
        }
    }
    override func windowWillClose(_ notification: Notification) {
        closed = true
        super.windowWillClose(notification)
    }
}
