import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    func recordDebug(_ event: String) { diagnostics.record(event) }

    func recordScrollDebug(_ event: String) {
        diagnostics.recordScroll(event) { [weak self] in self?.scrollDebugReport() }
    }
    private func scrollDebugReport() -> String {
        let executable = Bundle.main.executableURL
        let modified = executable.flatMap {
            try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        let panes = canvas.panes.leaves.enumerated().map { position, pane in
            let viewport = motion.current[pane.id].map {
                sessionLayout(for: pane.id, in: $0).transcript
            }
            let maximum = viewport.flatMap { viewport in
                canvas.notebook(for: pane).map {
                    $0.scrollOffset(.greatestFiniteMagnitude, in: viewport)
                }
            }
            return
                "pane=\(position+1) content=\(pane.content.rawValue) view=\(pane.view.rawValue) prepared=\(canvas.notebook(for:pane) != nil) stored=\(canvas.paneScroll[pane.id] ?? 0) saved=\(pane.activeTab?.scroll ?? 0) maximum=\(maximum.map(String.init(describing:)) ?? "n/a")"
        }
        return """
            Scroll diagnostics: pane-bounded-v2
            Executable: \(executable?.path ?? "unknown")
            Built: \(modified?.description ?? "unknown")
            Log: \(diagnostics.logURL.path)
            \(panes.joined(separator:"\n"))
            \(diagnostics.scrollEvents.joined(separator:"\n"))
            """
    }
    func debugReport() -> String {
        let responder =
            NSApp.keyWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        let mode =
            canvas.normalMode ? (store.treeSelection.visualRows ? "visual" : "normal") : "insert"
        let paneTypes = canvas.panes.leaves.map { $0.content.rawValue }.joined(separator: ", ")
        return """
            Sting interaction report
            Time: \(ISO8601DateFormatter().string(from:Date()))
            Focus: \(responder); context: \(FocusManager.context)
            Mode: \(mode); pending: \(normalKeys.pending); row jump: \(rowJump.digits ?? "inactive")
            Composer focused: \(floating?.ownsKeyboard ?? false)
            Document editor: \(documentEditor != nil); hex editor: \(hexEditor != nil)
            Panes: \(paneTypes); inspector shown: \(store.showInspector)
            Resources: \(store.snapshot.nodes.count); selected: \(store.selectedIDs.count)
            Frame counter enabled: \(showsFPS); \(diagnostics.statistics.label)
            \(scrollDebugReport())
            Recent workspace keys/commands (no document or chat text):
            \(diagnostics.events.joined(separator:"\n"))
            """
    }
}
