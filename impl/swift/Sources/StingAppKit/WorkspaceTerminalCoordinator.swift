import Foundation
import StingProtocol
import StingRender

@MainActor
package final class WorkspaceTerminalCoordinator {
    private struct Session: Sendable {
        let id: UUID
        let size: TerminalSize
        let resize: Task<Void, Never>
    }
    private var sessions: [String: Session] = [:]
    private let resizeDelay: Duration

    package init(resizeDelay: Duration = .milliseconds(150)) {
        self.resizeDelay = resizeDelay
    }

    package func update(
        _ owners: [String: TerminalViewport],
        resize: @escaping @MainActor (String, TerminalSize) async throws -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) {
        for id in Array(sessions.keys) where owners[id] == nil {
            sessions.removeValue(forKey: id)?.resize.cancel()
        }
        for (id, viewport) in owners {
            let size = viewport.size
            guard sessions[id]?.size != size else { continue }
            sessions[id]?.resize.cancel()
            let requestID = UUID()
            let delay = resizeDelay
            let task = Task { [weak self] in
                do {
                    try await Task.sleep(for: delay)
                    try Task.checkCancellation()
                    try await resize(id, size)
                } catch {
                    guard let self, self.sessions[id]?.id == requestID else { return }
                    // Failed requests must not suppress a retry at the same size.
                    // An older completion must never clear its replacement.
                    self.sessions.removeValue(forKey: id)
                    guard !(error is CancellationError), !Task.isCancelled else { return }
                    onFailure(error)
                }
            }
            sessions[id] = Session(id: requestID, size: size, resize: task)
        }
    }

    package func cancel() {
        for session in sessions.values { session.resize.cancel() }
        sessions.removeAll()
    }

    deinit {
        for session in sessions.values { session.resize.cancel() }
    }
}
