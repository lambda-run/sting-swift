import StingAppKit
// Isolated acceptance fixture: production desktop view + real runtime handoff.
// No production workspace, saved credentials, or network provider is opened.
import AppKit
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

private struct FixtureAgent: ModelProvider {
    let call: ActionCall
    let response: String
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: .seconds(4))
                    if request.messages.last?.role == .tool {
                        continuation.yield(.text(response))
                    } else {
                        continuation.yield(.toolCall(call))
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

@MainActor private final class TubePreview: NSObject, NSApplicationDelegate {
    var engine: WorkspaceEngine?
    var store: WorkspaceStore?
    var window: NSWindow?
    var view: MetalWorkspaceView?
    let menuRouter = MenuRouter()
    var source = ""
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                let engine = try WorkspaceEngine()
                self.engine = engine
                guard let workspace = await engine.snapshot().primaryWorkspace?.id else {
                    throw WorkspaceError.invalid("Fixture workspace missing")
                }
                guard
                    let source = try await engine.send(
                        .create(
                            parentID: workspace, title: "Builder",
                            content: .agent(provider: "builder")))
                else { throw WorkspaceError.invalid("Fixture Builder missing") }
                self.source = source
                guard
                    let reviewer = try await engine.send(
                        .create(
                            parentID: workspace, title: "Reviewer",
                            content: .agent(provider: "reviewer")))
                else { throw WorkspaceError.invalid("Fixture Reviewer missing") }
                _ = try await engine.send(
                    .create(parentID: workspace, title: "Voice", content: .agent(provider: "voice"))
                )
                guard
                    let note = try await engine.send(
                        .create(
                            parentID: workspace, title: "Routing evidence",
                            content: .note(
                                body:
                                    "The microphone keeps the focused text target. If no text target is available, Sting opens the draft window."
                            )))
                else { throw WorkspaceError.invalid("Fixture evidence missing") }
                await engine.configureModel(
                    id: "reviewer",
                    provider: FixtureAgent(
                        call: ActionCall(
                            id: "inspect-note", name: "resource_read",
                            arguments: ["resourceID": .string(note)]),
                        response:
                            "I inspected the routing evidence. Keep the focused text target; use the draft window when no text target is available."
                    ))
                await engine.configureModel(
                    id: "builder",
                    provider: FixtureAgent(
                        call: ActionCall(
                            id: "delegate-review", name: "agent_send",
                            arguments: [
                                "resourceID": .string(reviewer),
                                "text": .string(
                                    "Inspect the routing evidence and report the expected microphone behavior."
                                ),
                            ]),
                        response:
                            "Reviewer finished the evidence check. The implementation should preserve the focused text target and fall back to the draft window."
                    ))
                let settings = DesktopSettings(
                    defaults: UserDefaults(suiteName: "run.lambda.sting.tubeqa") ?? .standard)
                let fixtureDirectory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("sting-tube-qa-" + UUID().uuidString)
                try FileManager.default.createDirectory(
                    at: fixtureDirectory, withIntermediateDirectories: true)
                await settings.connect(directory: fixtureDirectory)
                settings.update {
                    $0.navigationPresentation = .tube
                    $0.appearance.theme = .paper
                }
                let store = WorkspaceStore(
                    engine: engine, workingDirectory: FileManager.default.temporaryDirectory.path,
                    settings: settings, dataDirectory: fixtureDirectory,
                    chatGPT: ChatGPTAccount(restoreCredentials: false))
                self.store = store
                let view = try MetalWorkspaceView(store: store)
                self.view = view
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 1440, height: 930),
                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                    backing: .buffered, defer: false)
                self.window = window
                window.title = "Sting · Agent map verification"
                window.contentView = view
                window.center()
                window.makeKeyAndOrderFront(nil)
                window.makeFirstResponder(view)
                NSApp.activate(ignoringOtherApps: true)
                menuRouter.install(store: store)
                let replay = NSMenuItem(
                    title: "Run agent handoff", action: #selector(run), keyEquivalent: "r")
                replay.target = self
                NSApp.mainMenu?.items.first?.submenu?.insertItem(replay, at: 0)
                try await Task.sleep(for: .milliseconds(150))
                store.selectedID = source
                run()
            } catch {
                let message = "Tube preview failed: " + String(describing: error)
                NSLog("%@", message)
                try? message.write(
                    toFile: "/private/tmp/sting-tube-qa-error.txt", atomically: true,
                    encoding: .utf8)
            }
        }
    }
    @objc func run() {
        guard let engine else { return }
        Task {
            _ = try? await engine.send(
                .send(
                    parentID: source, text: "Review the microphone routing with Reviewer",
                    providerID: "builder", approvalMode: .automatic))
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
@main private enum PreviewAgentTube {
    static func main() {
        setenv("STING_PROFILE_OFFLINE", "1", 1)
        let app = NSApplication.shared, delegate = TubePreview()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
    }
}
