import AppKit
import StingAppKit
import StingProtocol

extension WorkspaceStore {
    func showChangeHistory(in window: NSWindow?) {
        guard let view = (window ?? NSApp.mainWindow)?.contentView else { return }
        let entries = snapshot.changeHistory ?? []
        guard !entries.isEmpty else {
            announce("No recorded workspace changes yet")
            return
        }
        let choices = entries.map { change in
            let date = change.date.formatted(date: .abbreviated, time: .shortened)
            let action = change.undone ? (change.canRedo ? "Redo" : "Undone") : "Undo"
            let detail = [change.author, date, change.detail].filter { !$0.isEmpty }.joined(separator: " · ")
            return PopoverChoice(title: action + "  ·  " + change.title, detail: detail,
                                 enabled: !change.undone || change.canRedo, value: change.id.uuidString)
        }
        historyChooser?.close()
        let width = min(620, max(300, view.bounds.width - 32))
        do {
            historyChooser = try ChoicePopover(
                title: "Workspace History", choices: choices, width: width,
                searchable: true, visibleRows: 9, choose: { [weak self] index in
                    guard let self, entries.indices.contains(index) else { return }
                    let change = entries[index]
                    let action = change.undone ? "Redo" : "Undo"
                    Task {
                        guard await self.approve(title: action + " this change?",
                            message: [change.title, choices[index].detail].joined(separator: "\n"),
                            confirmLabel: action) else { return }
                        self.undoChange(.workspace, redo: change.undone, changeID: change.id)
                    }
                }, dismissed: { [weak self] in self?.historyChooser = nil })
            let y = view.isFlipped ? view.bounds.minY + 48 : view.bounds.maxY - 48
            historyChooser?.show(below: NSRect(x: view.bounds.midX - width / 2, y: y,
                                               width: width, height: 1), in: view)
        } catch { self.error = error.localizedDescription }
    }
}
