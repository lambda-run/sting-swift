import StingAppKit
// Production task UI and runtime with local delayed providers; no saved workspace or credentials.
import AppKit
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

private struct FixtureTeam: ModelProvider {
    let note: String
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: .seconds(3))
                    let system = request.messages.filter { $0.role == .system }.map(\.content)
                        .joined(separator: "\n")
                    if system.contains("You are the Coordinator") {
                        let calls = request.messages.flatMap(\.toolCalls)
                        if calls.count < 2 {
                            let role = calls.isEmpty ? "Builder" : "Reviewer"
                            guard
                                let line = system.components(separatedBy: "\n").first(where: {
                                    $0.hasPrefix(role + ": ")
                                })
                            else { throw WorkspaceError.invalid("Fixture roster missing") }
                            continuation.yield(
                                .toolCall(
                                    ActionCall(
                                        id: "delegate-\(calls.count)", name: "agent_send",
                                        arguments: [
                                            "resourceID": .string(
                                                String(line.dropFirst(role.count + 2))),
                                            "text": .string(
                                                "Inspect the routing evidence and report your findings."
                                            ),
                                        ])))
                        } else {
                            continuation.yield(
                                .text(
                                    "The Builder inspected the routing evidence and the Reviewer independently checked it.\n\nThe expected duration is $t=\\frac{d}{v}$. The uncertainty is:\n\n$$\n\\sigma=\\sqrt{\\frac{1}{n}\\sum_{i=1}^{n}(x_i-\\mu)^2}\n$$\n\nFor a quadratic model:\n\n\\[x=\\frac{-b\\pm\\sqrt{b^2-4ac}}{2a}\\]\n\nA measured result, with a preserved source for copying."
                                ))
                        }
                    } else if request.messages.last?.role != .tool {
                        continuation.yield(
                            .toolCall(
                                ActionCall(
                                    id: "inspect", name: "resource_read",
                                    arguments: ["resourceID": .string(note)])))
                    } else {
                        continuation.yield(
                            .text(
                                "I inspected the actual routing note. Keep the focused text target; open a draft when no text target is available."
                            ))
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
@MainActor private final class TaskPreview: NSObject, NSApplicationDelegate {
    var engine: WorkspaceEngine?
    var store: WorkspaceStore?
    var window: NSWindow?
    var view: MetalWorkspaceView?
    let router = MenuRouter()
    var workspace = ""
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                let engine = try WorkspaceEngine()
                self.engine = engine
                guard let workspace = await engine.snapshot().primaryWorkspace?.id else {
                    throw WorkspaceError.invalid("Missing fixture workspace")
                }
                self.workspace = workspace
                guard
                    let note = try await engine.send(
                        .create(
                            parentID: workspace, title: "Routing evidence",
                            content: .note(
                                body:
                                    "Keep the focused text target. Open a draft when no text target is available."
                            )))
                else { throw WorkspaceError.invalid("Missing fixture evidence") }
                await engine.configureModel(
                    id: "Local test team", provider: FixtureTeam(note: note))
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
                    "sting-task-qa-" + UUID().uuidString)
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true)
                let settings = DesktopSettings(
                    defaults: UserDefaults(suiteName: "run.lambda.sting.tubeqa") ?? .standard)
                await settings.connect(directory: directory)
                settings.update { $0.navigationPresentation = .tube }
                let store = WorkspaceStore(
                    engine: engine, workingDirectory: directory.path, settings: settings,
                    dataDirectory: directory, chatGPT: ChatGPTAccount(restoreCredentials: false))
                self.store = store
                let view = try MetalWorkspaceView(store: store)
                self.view = view
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 1440, height: 930),
                    styleMask: [.titled, .closable, .resizable, .miniaturizable],
                    backing: .buffered, defer: false)
                self.window = window
                window.title = "Sting · Task flow verification"
                window.contentView = view
                window.center()
                window.makeKeyAndOrderFront(nil)
                window.makeFirstResponder(view)
                router.install(store: store)
                let item = NSMenuItem(
                    title: "Start local verification task", action: #selector(start),
                    keyEquivalent: "r")
                item.target = self
                NSApp.mainMenu?.items.first?.submenu?.insertItem(item, at: 0)
                NSApp.activate(ignoringOtherApps: true)
                try await Task.sleep(for: .milliseconds(150))
                start()
            } catch {
                try? String(describing: error).write(
                    toFile: "/private/tmp/sting-task-qa-error.txt", atomically: true,
                    encoding: .utf8)
            }
        }
    }
    @objc func start() {
        guard let engine, let store else { return }
        Task {
            if let task = try? await engine.send(
                .startTask(
                    parentID: workspace,
                    objective: "Review microphone routing and explain the timing equations",
                    providerID: "Local test team"))
            {
                store.activeTaskID = task
                store.selectedID = task
                store.onTaskSelected?()
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
@main private enum PreviewTaskFlow {
    static func main() {
        setenv("STING_PROFILE_OFFLINE", "1", 1)
        let app = NSApplication.shared, delegate = TaskPreview()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
    }
}
