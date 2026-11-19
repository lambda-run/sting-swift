import Foundation
import StingSpeech

/// Meeting workflow only. Its window uses the shared conversation renderer
/// and composer, so AI requests remain in the meeting's conversation.
@MainActor
final class MeetingTranscriptController {
    private var entry: URL?
    private var history: DictationHistory?
    private var result: SpeakerDiarization?
    private var nameTask: Task<Void, Never>?
    var onStop: (() -> Void)?
    var onClose: (() -> Void)?
    var onSavedChange: ((URL, DictationHistory.Entry) async throws -> Void)?
    var inferNames: ((String) async throws -> String)?
    var notice: ((String) -> Void)?
    var openView: ((String) -> Void)?
    private var presented = false
    func present(resourceID: String) {
        guard !presented else { return }
        presented = true
        openView?(resourceID)
    }

    func saved(entry: URL, history: DictationHistory, text: String, metadata: MeetingMetadata? = nil) {
        self.entry = entry
        self.history = history
    }
    func display(_ result: SpeakerDiarization) { self.result = result }
    func showFailure(_ message: String) { notice?(message) }
    func suggestNames() {
        guard nameTask == nil, let result, result.status == .complete,
              let entry, let history, let inferNames else { return }
        nameTask = Task { [weak self] in
            guard let self else { return }
            defer { nameTask = nil }
            do {
                let json = try await inferNames(result.namingInput())
                try Task.checkCancellation()
                let suggestions = try result.decodingSuggestions(json)
                let title = try result.decodingMeetingTitle(json)
                self.result = try await history.setSpeakerSuggestions(suggestions, title: title, for: entry)
                let saved = try await history.readEntry(entry)
                try await onSavedChange?(entry, saved)
            } catch is CancellationError {
                // Closing the view or quitting is not a naming failure.
            } catch { notice?("Meeting saved. Name suggestions unavailable: \(error.localizedDescription)") }
        }
    }
    func cancelNaming() { nameTask?.cancel() }
}
