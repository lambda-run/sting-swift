import AVFoundation
import Speech

/// Explicit, on-device dictation. Text remains a draft until the user sends it.
@MainActor
final class MobileDictation {
    var onText: ((String) -> Void)?
    var onState: ((Bool) -> Void)?
    var onError: ((String) -> Void)?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var starting = false
    private var tapInstalled = false
    private(set) var recording = false

    func toggle(initialText: String) {
        if recording || starting {
            stop()
            return
        }
        starting = true
        generation += 1
        let current = generation
        Task {
            let speechAllowed = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization {
                    continuation.resume(returning: $0 == .authorized)
                }
            }
            let micAllowed =
                speechAllowed ? await AVCaptureDevice.requestAccess(for: .audio) : false
            guard current == generation else { return }
            starting = false
            guard speechAllowed && micAllowed else {
                onError?(
                    "Allow Microphone and Speech Recognition in iPhone Settings to dictate a message."
                )
                return
            }
            guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable,
                recognizer.supportsOnDeviceRecognition
            else {
                onError?(
                    "On-device dictation is unavailable for this language. You can still use the keyboard’s dictation control."
                )
                return
            }
            do {
                try start(recognizer: recognizer, initialText: initialText, generation: current)
            } catch {
                stop()
                onError?(error.localizedDescription)
            }
        }
    }
    private func start(recognizer: SFSpeechRecognizer, initialText: String, generation current: Int)
        throws
    {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        self.request = request
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(
                domain: "Sting.Dictation", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "No microphone input is available."])
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        tapInstalled = true
        let prefix = initialText.trimmingCharacters(in: .whitespacesAndNewlines)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let words = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            let failure = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, current == self.generation else { return }
                if let words { self.onText?(prefix.isEmpty ? words : prefix + " " + words) }
                if final || failure != nil {
                    self.stop()
                    if let failure { self.onError?(failure) }
                }
            }
        }
        engine.prepare()
        try engine.start()
        recording = true
        onState?(true)
    }
    func stop() {
        generation += 1
        starting = false
        engine.stop()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        let wasRecording = recording
        recording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if wasRecording { onState?(false) }
    }
}
