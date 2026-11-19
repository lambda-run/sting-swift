import StingAppKit
import OneShotUI
import AppKit
@preconcurrency import ApplicationServices
import StingSpeech
import StingRender
import OSLog
import QuartzCore

private enum DictationCopy {
    static let microphoneReady = "Microphone ready · hold ⌃⌥"
    static let typingReady = "Typing in other apps is ready"
}

@MainActor
private final class DictationPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class DictationController {
    private typealias Phase = DictationSessionState.Phase
    private var sessionState = DictationSessionState()
    private var shortcutState = DictationGestureState()
    private var pendingStop: Task<Void, Never>?
    private let transcriptionModels: URL
    private var liveMeeting: LiveMeetingAnalysis?
    private var meetingID: UUID?
    private var meetingCreated = Date()
    private var liveReport: SpeakerDiarization?
    private var liveNames: [SpeakerIdentity] = []
    private var liveNaming: Task<Void, Never>?
    private var lastNameAttempt = -Double.infinity
    private var livePublish: Task<Void, Never>?
    private var capturedSeconds = 0.0
    private var openingAudio = PCMRecording(samples: [], sampleRate: 16_000)
    private var activeMeeting: MeetingTranscriptController?
    private var meetingWindows: [UUID: MeetingTranscriptController] = [:]
    private var restorationTask: Task<Void, Never>?
    private var meetingLoadTasks: [UUID: Task<Void, Never>] = [:]
    private var meetingLibrary: MeetingLibraryController?
    var publishMeeting: ((URL, DictationHistory.Entry) async throws -> Void)?
    var prepareComposer: (() -> Void)?
    var openMeetingView: ((String) -> Void)?
    var guessSpeakerNames: ((String) async throws -> String)?
    private var phase: Phase { sessionState.phase }
    private var generation: Int { sessionState.generation }
    private var capture = MicrophoneCapture()
    private var startupFallback: (route: [UInt32], uid: String)?
    private var preparedFallback: (uid: String, capture: MicrophoneCapture)?
    private var fallbackPreparation: Task<Void, Never>?
    private let transcriber: ParakeetTranscriber
    private let history: DictationHistory
    private let diarization: DictationDiarization
    private var live: LiveTranscription?
    private var transcript = ""
    private var destination: DictationDestination?
    private let panel: DictationPanel
    private let surface: SurfaceCanvas
    private let escape = GlobalEscape()
    private var modifierTimer: Timer?
    private var localModifierMonitor: Any?
    private var globalModifierMonitor: Any?
    private let log = Logger(subsystem: "run.lambda.sting.prototype", category: "dictation")
    private var enabled: Bool { DesktopSettings.shared.value.voiceEnabled }
    private var chordHeld: Bool { shortcutState.isHeld }
    private var terminating = false
    private var hasRequestedTypingAccess = false
    private var activationObserver: NSObjectProtocol?
    private var task: Task<Void, Never>?
    private var inputWatchdog: Task<Void, Never>?
    private var receivedAudio = false
    private var transcriptionFailedDuringStart = false
    private var levels: [Float] = []
    private var inputName: String?
    private var recordingBegan: Double?
    private var lastClockSecond = -1
    private var presentation: VoiceOverlayState = .message("Hold ⌃⌥ to speak")
    private var cleanupAnimation = VoiceCleanupAnimation()
    private var transcriptFlash = UITextChangeFlash()
    var completed: ((String) -> Void)?
    var cleanup:
        (
            (String, VoiceCleanupMode, @escaping @Sendable (String) async -> Void) async throws ->
                String
        )?
    var notice: ((String) -> Void)?
    var inputSettings: (() -> Void)?
    var historyFailed: ((String) -> Void)?
    private var preparation: Task<Void, Never>?

    init(modelDirectory: URL, historyDirectory: URL) throws {
        transcriptionModels = modelDirectory
        transcriber = ParakeetTranscriber(directory: modelDirectory)
        history = DictationHistory(directory: historyDirectory)
        diarization = DictationDiarization(transcriptionModels: modelDirectory)
        surface = try SurfaceCanvas(width: 300, height: 52)
        panel = DictationPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 52),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = GlassHost(surface, layered: true, scalesWindow: true)
        DesktopSettings.shared.observe(self) { [weak self] in
            guard let self else { return }
            if self.enabled { self.prepareModel() }
            else if self.sessionState.mode == .dictation { self.cancel() }
        }
        surface.compose = { [weak self] _, _ in
            self?.composeOverlay() ?? VoiceOverlayLayout().draw(.message(""))
        }
        surface.action = { [weak self] hit in
            switch hit.action {
            case .microphoneSettings:
                NSWorkspace.shared.open(
                    URL(
                        string:
                            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
                    )!)
            case .microphoneInput: self?.inputSettings?()
            case .microphoneRequest: self?.requestMicrophoneAccess()
            case .microphoneRetry:
                self?.cancel()
                self?.prepareModel()
                self?.present(.message("Hold ⌃⌥ to try again"))
            case .accessibilitySettings: self?.openTypingSettings()
            case .send: self?.scheduleFinish()
            default: self?.cancel()
            }
        }
        escape.pressed = { [weak self] in self?.cancel() }
        // Events provide immediate feedback. Polling remains a no-permission
        // fallback when macOS does not deliver other applications' key events.
        localModifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) {
            [weak self] event in
            MainActor.assumeIsolated { if self?.enabled == true { self?.sampleShortcut() } }
            return event
        }
        globalModifierMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) {
            [weak self] event in
            Task { @MainActor in if self?.enabled == true { self?.sampleShortcut() } }
        }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.enabled { self.sampleShortcut() }
                self.updateRecordingClock()
            }
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        modifierTimer = timer
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshTypingAccess() }
        }
        prepareModel()
    }
    /// Resume interrupted local analysis and make saved meetings discoverable
    /// in the workspace after an app update/restart.
    func restoreMeetings() {
        guard !terminating, restorationTask == nil else { return }
        restorationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.restorationTask = nil }
            guard let records = try? await history.meetings(), !terminating, !Task.isCancelled else { return }
            for record in records.prefix(20).reversed() {
                guard !terminating, !Task.isCancelled else { return }
                try? await publishMeeting?(record.url, record.entry)
            }
            guard !terminating, !Task.isCancelled, let recent = records.first else { return }
            // Recovery updates saved data only. Restoring a recording is not a
            // request to open its tab or activate a window.
            if recent.entry.diarization?.status == .pending
                || recent.entry.diarization?.error == "Speaker analysis cancelled." {
                openSavedMeeting(recent.url, resumeAnalysis: true, show: false)
            } else if recent.entry.diarization?.status == .complete,
                      recent.entry.diarization?.identities == nil {
                openSavedMeeting(recent.url, suggestNames: true, show: false)
            }
        }
    }
    isolated deinit {
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        modifierTimer?.invalidate()
        if let localModifierMonitor { NSEvent.removeMonitor(localModifierMonitor) }
        if let globalModifierMonitor { NSEvent.removeMonitor(globalModifierMonitor) }
    }
    private func prepareModel() {
        guard enabled, phase == .idle, capture.authorization == .authorized, preparation == nil
        else { return }
        preparation = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            async let inputPreparation: Void = prepareInput()
            do { try await transcriber.warmUp() } catch {
                log.error(
                    "Voice model preparation failed: \(error.localizedDescription, privacy: .public)"
                )
            }
            await inputPreparation
            preparation = nil
        }
    }
    private func prepareInput() async {
        prepareFallbackInput()
        do {
            try await capture.prepare(deviceUID: DesktopSettings.shared.value.voiceInputDeviceUID)
        } catch {
            log.error(
                "Voice input preparation failed: \(error.localizedDescription, privacy: .public)")
        }
    }
    private func prepareFallbackInput() {
        guard DesktopSettings.shared.value.voiceInputDeviceUID.isEmpty,
            let builtIn = MicrophoneDevices.available().first(where: \.isBuiltIn),
            builtIn.id != MicrophoneDevices.defaultRouteSignature()?.first,
            preparedFallback?.uid != builtIn.uid
        else { return }
        let standby = MicrophoneCapture()
        preparedFallback = (builtIn.uid, standby)
        fallbackPreparation = Task { [weak self] in
            do { try await standby.prepare(deviceUID: builtIn.uid) } catch {
                self?.log.notice(
                    "Standby microphone preparation failed: \(error.localizedDescription,privacy:.public)"
                )
            }
        }
    }
    func openMeetingTranscript() {
        if meetingLibrary == nil {
            let library = MeetingLibraryController(history: history)
            library.openMeeting = { [weak self] url in self?.openSavedMeeting(url) }
            library.startMeeting = { [weak self] in self?.startMeeting() }
            meetingLibrary = library
        }
        meetingLibrary?.showMeetings()
    }

    private func openSavedMeeting(_ url: URL, resumeAnalysis: Bool = false, suggestNames: Bool = false, show: Bool = true) {
        guard !terminating else { return }
        let requestID = UUID()
        meetingLoadTasks[requestID] = Task { [weak self] in
            guard let self else { return }
            defer { meetingLoadTasks[requestID] = nil }
            do {
                let entry = try await history.readEntry(url)
                guard !terminating, !Task.isCancelled else { return }
                let meeting = MeetingTranscriptController()
                meeting.notice = notice
                meeting.openView = openMeetingView
                let windowID = UUID()
                meetingWindows[windowID] = meeting
                meeting.onClose = { [weak self, weak meeting] in
                    meeting?.cancelNaming()
                    self?.meetingWindows[windowID] = nil
                }
                meeting.onSavedChange = { [weak self] url, entry in
                    try await self?.publishMeeting?(url, entry)
                }
                meeting.inferNames = { [weak self] json in
                    guard let infer = self?.guessSpeakerNames else { throw CancellationError() }
                    return try await infer(json)
                }
                meeting.saved(entry: url, history: history, text: entry.text, metadata: entry.meeting)
                if let result = entry.diarization { meeting.display(result) }
                else { meeting.showFailure("Saved transcript · no speaker analysis available") }
                try await publishMeeting?(url, entry)
                guard !terminating, !Task.isCancelled else { return }
                if show { meeting.present(resourceID: "meeting:" + entry.id.uuidString) }
                if suggestNames { meeting.suggestNames() }
                if resumeAnalysis {
                    await diarization.enqueue(entry: url, history: history) { [weak self] result in
                        meeting.display(result)
                        Task { [weak self] in
                            guard let self, let saved = try? await history.readEntry(url) else { return }
                            try? await publishMeeting?(url, saved)
                        }
                        if result.status == .complete { meeting.suggestNames() }
                    }
                }
            } catch { notice?("Could not open transcript: \(error.localizedDescription)") }
        }
    }

    func enableGlobalShortcut() {
        DesktopSettings.shared.update { $0.voiceEnabled.toggle() }
        if !enabled, sessionState.mode == .dictation { cancel() }
        present(.message(enabled ? "Voice enabled · hold ⌃⌥" : "Voice shortcut disabled"))
    }
    func requestMicrophoneAccess() {
        guard phase == .idle else { return }
        switch capture.authorization {
        case .authorized:
            prepareModel()
            present(.message(DictationCopy.microphoneReady))
            return
        case .denied:
            present(.permissionDenied)
            return
        case .restricted:
            present(.permissionRestricted)
            return
        case .notRequested: break
        }
        guard let session = sessionState.begin(authorizing: true) else { return }
        present(.permissionPending)
        task = Task {
            let allowed = await capture.requestPermission()
            guard session == generation else { return }
            sessionState.end(session: generation)
            task = nil
            if allowed {
                prepareModel()
                present(.message(DictationCopy.microphoneReady))
            } else {
                presentPermission()
            }
        }
    }
    func requestTypingAccess() {
        guard phase == .idle else { return }
        guard !AXIsProcessTrusted() else {
            openTypingSettings()
            return
        }
        if !hasRequestedTypingAccess {
            hasRequestedTypingAccess = true
            AXIsProcessTrustedWithOptions(
                [
                    kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
                ] as CFDictionary)
        } else {
            openTypingSettings()
        }
        present(.accessibilityPermission)
    }
    private func openTypingSettings() {
        NSWorkspace.shared.open(
            URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        )
    }
    private func refreshTypingAccess() {
        guard phase == .idle, case .accessibilityPermission = presentation, AXIsProcessTrusted()
        else { return }
        present(.message(DictationCopy.typingReady))
    }
    private func presentPermission() {
        switch capture.authorization {
        case .notRequested: present(.permission)
        case .denied: present(.permissionDenied)
        case .restricted: present(.permissionRestricted)
        case .authorized: present(.message(DictationCopy.microphoneReady))
        }
    }
    private func sampleShortcut() {
        let flags = NSEvent.ModifierFlags(
            rawValue: UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))
        let held =
            flags.intersection([.control, .option, .shift, .command]) == [.control, .option]
        guard phase == .idle || phase == .starting || phase == .recording else {
            _ = shortcutState.sample(held: held, at: ProcessInfo.processInfo.systemUptime)
            shortcutState.end()
            return
        }
        guard let action = shortcutState.sample(held: held, at: ProcessInfo.processInfo.systemUptime)
        else { return }
        switch action {
        case .begin:
            begin()
            if phase == .idle { shortcutState.end() }
        case .release: scheduleFinish()
        case .resume:
            pendingStop?.cancel()
            pendingStop = nil
            if phase == .recording { present(.transcript(transcript, levels)) }
        case .latch:
            pendingStop?.cancel()
            pendingStop = nil
            guard sessionState.selectMeeting(session: generation) else { return }
            destination?.endPreview()
            destination = nil
            attachMeetingToCurrentCapture()
            present(.transcript(transcript, levels))
        case .stop: scheduleFinish()
        }
    }

    func startMeeting() {
        guard phase == .idle else {
            notice?("Finish the current recording before starting a meeting.")
            return
        }
        begin(mode: .meeting)
        guard phase == .starting else { return }
        shortcutState.startLatched()
        attachMeetingToCurrentCapture()
        present(.transcript(transcript, levels))
    }

    private func attachMeetingToCurrentCapture() {
        let meeting = MeetingTranscriptController()
        meeting.notice = notice
        meeting.openView = openMeetingView
        activeMeeting = meeting
        beginLiveMeeting()
        let windowID = UUID()
        meetingWindows[windowID] = meeting
        meeting.onStop = { [weak self, weak meeting] in
            guard let self, self.activeMeeting === meeting else { return }
            self.scheduleFinish()
        }
        meeting.onClose = { [weak self, weak meeting] in
            meeting?.cancelNaming()
            self?.meetingWindows[windowID] = nil
        }
        meeting.onSavedChange = { [weak self] url, entry in
            try await self?.publishMeeting?(url, entry)
        }
        meeting.inferNames = { [weak self] json in
            guard let infer = self?.guessSpeakerNames else { throw CancellationError() }
            return try await infer(json)
        }
    }

    func stopRecording() { scheduleFinish() }

    /// Keep accepting real audio until the release tail has elapsed. A second
    /// press can cancel this task without rewinding the transcription lifecycle.
    private func scheduleFinish() {
        guard phase == .starting || phase == .recording, pendingStop == nil else { return }
        let session = generation
        present(.working("Finishing recording…"))
        pendingStop = Task { [weak self] in
            do { try await Task.sleep(for: DictationGestureState.tailDelay) } catch { return }
            guard let self, generation == session, !Task.isCancelled else { return }
            pendingStop = nil
            finish()
        }
    }
    private func updateRecordingClock() {
        guard phase == .recording, let recordingBegan else { return }
        let second = Int(max(0, ProcessInfo.processInfo.systemUptime - recordingBegan))
        guard second != lastClockSecond else { return }
        lastClockSecond = second
        surface.draw()
    }
    func begin(mode: DictationSessionState.Mode = .dictation, deviceUID: String? = nil) {
        guard !terminating, phase == .idle, task == nil else { return }
        if capture.authorization != .authorized {
            requestMicrophoneAccess()
            return
        }
        if mode == .dictation, NSApp.isActive, !DictationDestination.hasVisibleComposer {
            prepareComposer?()
        }
        let target = mode == .dictation ? DictationDestination() : nil
        log.notice(
            "Voice target captured: mode=\(mode.rawValue), editable=\(target?.hasEditableTarget ?? false), external=\(target?.isExternalTextTarget ?? false); \(target?.externalCaptureProblem ?? "",privacy:.public)"
        )
        let configuredUID = DesktopSettings.shared.value.voiceInputDeviceUID
        let route = MicrophoneDevices.defaultRouteSignature()
        if startupFallback?.route != route { startupFallback = nil }
        let requestedUID =
            deviceUID ?? (configuredUID.isEmpty ? startupFallback?.uid : nil) ?? configuredUID
        if requestedUID.isEmpty { prepareFallbackInput() }
        let devices = MicrophoneDevices.available()
        let device =
            requestedUID.isEmpty
            ? MicrophoneDevices.automaticInput(in: devices, defaultID: route?.first ?? 0)
            : devices.first { $0.uid == requestedUID }
        let began = ProcessInfo.processInfo.systemUptime
        openingAudio = PCMRecording(samples: [], sampleRate: 16_000)
        capturedSeconds = 0
        meetingID = nil
        guard let session = sessionState.begin(mode: mode) else { return }
        recordingBegan = nil
        lastClockSecond = -1
        receivedAudio = false
        levels = []
        transcript = ""
        inputName = device?.name
        transcriptionFailedDuringStart = false
        destination = target
        let live = LiveTranscription(transcriber: transcriber) { [weak self] text in
            await self?.updateTranscript(text, session: session)
        }
        self.live = live
        // present() draws immediately; avoid a second synchronous render
        // before the microphone startup task can run.
        present(.connecting(device?.name))
        log.notice(
            "Dictation hold \(session): connecting to device \(device?.id ?? 0) after \(ProcessInfo.processInfo.systemUptime-began,privacy:.public)s"
        )
        inputWatchdog = Task { [weak self] in
            // The short budget chooses between devices; it is not a failure
            // deadline for the selected local mic. Cold AVFoundation device
            // discovery can take several seconds before capture can start.
            let deadline: Duration =
                requestedUID.isEmpty && device?.isBuiltIn != true ? .milliseconds(200) : .seconds(8)
            do { try await Task.sleep(for: deadline) } catch { return }
            guard let self, session == generation, phase == .starting else { return }
            log.error(
                "Dictation hold \(session): startup timeout after \(ProcessInfo.processInfo.systemUptime-began,privacy:.public)s; received audio: \(self.receivedAudio)"
            )
            let fallback =
                requestedUID.isEmpty
                ? MicrophoneDevices.available().first(where: { $0.isBuiltIn && $0.id != device?.id }
                ) : nil
            let standby = preparedFallback
            let ongoingMeeting = activeMeeting
            let ongoingMode = sessionState.mode
            let ongoingMeetingID = meetingID
            let ongoingMeetingCreated = meetingCreated
            let gesture = shortcutState
            let wasFinishing = pendingStop != nil
            cancel(retireCapture: fallback != nil)
            if chordHeld || ongoingMeeting != nil || wasFinishing, let fallback {
                if let route { startupFallback = (route, fallback.uid) }
                if standby?.uid == fallback.uid, let standby {
                    capture = standby.capture
                    preparedFallback = nil
                    fallbackPreparation = nil
                }
                begin(mode: ongoingMode, deviceUID: fallback.uid)
                if phase == .starting {
                    shortcutState = gesture
                    activeMeeting = ongoingMeeting
                    if ongoingMeeting != nil {
                        destination?.endPreview()
                        destination = nil
                        beginLiveMeeting(id: ongoingMeetingID ?? UUID(), createdAt: ongoingMeetingCreated)
                    }
                    if wasFinishing { scheduleFinish() }
                }
            } else {
                inputName = device?.name
                present(
                    .inputProblem(
                        "Microphone isn't responding",
                        "Choose another microphone in Input settings and try again."))
            }
        }
        task = Task {
            do {
                await Task.yield()
                guard session == generation, !Task.isCancelled else { throw CancellationError() }
                try await capture.start(
                    deviceUID: requestedUID,
                    levels: { [weak self = self] values in
                        guard let self, session == self.generation,
                            self.phase == .starting || self.phase == .recording
                        else { return }
                        if !self.receivedAudio {
                            self.log.notice(
                                "Dictation hold \(session): first UI audio levels after \(ProcessInfo.processInfo.systemUptime-began,privacy:.public)s"
                            )
                        }
                        self.receivedAudio = true
                        self.levels = values
                        if self.phase == .recording, self.pendingStop == nil {
                            self.present(
                                self.transcript.isEmpty
                                    ? .listening(values) : .transcript(self.transcript, values))
                        }
                    },
                    snapshot: { [weak self = self] audio in
                        await self?.offerMeetingAudio(audio, session: session)
                        do { try await live.offer(audio) } catch {
                            await self?.transcriptionInputDidFail(session: session)
                        }
                    })
                guard session == generation, !Task.isCancelled else { throw CancellationError() }
                inputName = await capture.inputName
                guard session == generation, !Task.isCancelled else { throw CancellationError() }
                inputWatchdog?.cancel()
                guard sessionState.advance(to: .recording, session: session) else { return }
                recordingBegan = ProcessInfo.processInfo.systemUptime
                task = nil
                present(transcript.isEmpty ? .listening(levels) : .transcript(transcript, levels))
                if transcriptionFailedDuringStart || sessionState.stopRequested {
                    finish()
                    return
                }
                log.debug(
                    "Microphone ready after \(ProcessInfo.processInfo.systemUptime-began,privacy:.public)s"
                )
                inputWatchdog = Task {
                    while !Task.isCancelled, session == generation, phase == .recording {
                        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                        guard !Task.isCancelled, session == generation, phase == .recording else {
                            return
                        }
                        do {
                            try await capture.checkInput()
                            let name = await capture.inputName
                            guard session == generation, phase == .recording else { return }
                            if inputName != name {
                                inputName = name
                                present(
                                    transcript.isEmpty
                                        ? .listening(levels) : .transcript(transcript, levels))
                            }
                        } catch {
                            finish(interrupted: true)
                            return
                        }
                    }
                }
            } catch {
                guard session == generation else { return }
                _ = await capture.stop(discard: true)
                guard session == generation else { return }
                await live.cancel()
                guard session == generation else { return }
                self.live = nil
                destination?.endPreview()
                destination = nil
                pendingStop?.cancel()
                pendingStop = nil
                shortcutState.end()
                activeMeeting?.showFailure("Microphone could not start: \(error.localizedDescription)")
                activeMeeting = nil
                cancelMeetingAnalysis()
                sessionState.end(session: generation)
                task = nil
                if error is CancellationError {
                    hide()
                } else if (error as? MicrophoneCapture.CaptureError) == .permission {
                    presentPermission()
                } else {
                    log.error(
                        "Microphone startup failed: \(error.localizedDescription,privacy:.public)")
                    present(.inputProblem("Microphone couldn't start", error.localizedDescription))
                }
            }
        }
    }
    private func transcriptionInputDidFail(session: Int) {
        guard session == generation else { return }
        switch phase {
        case .starting: transcriptionFailedDuringStart = true
        case .recording: finish()
        case .idle, .authorizing, .stopping, .transcribing, .cleaning, .delivering: break
        }
    }

    private func finish(interrupted: Bool = false) {
        pendingStop?.cancel()
        pendingStop = nil
        shortcutState.end()
        guard sessionState.requestStop() else { return }
        let meeting = activeMeeting
        let isMeeting = sessionState.mode == .meeting
        let analysis = liveMeeting
        let savedMeetingID = meetingID
        let savedReport = liveReport
        liveNaming?.cancel()
        liveNaming = nil
        livePublish?.cancel()
        livePublish = nil
        inputWatchdog?.cancel()
        let session = generation
        log.notice("Dictation session \(session): stopping; interrupted \(interrupted)")
        present(.working("Finishing recording…"))
        let cleanupMode = DesktopSettings.shared.value.voiceCleanup
        let identifySpeakers = isMeeting || DesktopSettings.shared.value.voiceDiarization
        task = Task {
            guard session == generation, !Task.isCancelled else { return }
            var analysisTransferred = false
            defer {
                if !analysisTransferred { Task { await analysis?.cancel() } }
            }
            let result = await capture.stop()
            liveMeeting = nil
            var removeCapture = true
            defer {
                if removeCapture, let url = result.audioURL {
                    Task.detached { try? FileManager.default.removeItem(at: url) }
                }
            }
            guard session == generation, !Task.isCancelled else { return }
            switch result.health {
            case .overflow:
                await finishRecovering(
                    .message("Audio capture fell behind · try again"), session: session)
                return
            case .noInput:
                finishWith(
                    .inputProblem(
                        "No microphone audio received", "Check the input device and try again."))
                return
            case .silent:
                finishWith(
                    .inputProblem(
                        "No microphone audio detected",
                        "The input may be muted or unavailable. Check the selected microphone."))
                return
            case .unsupportedFormat:
                finishWith(
                    .inputProblem("Unsupported microphone format", "Choose another input device."))
                return
            case .tooShort:
                finishWith(.message("Hold ⌃⌥ a little longer to speak"))
                return
            case .ready: break
            }
            guard let live else {
                finishWith(.message("Transcription could not start"))
                return
            }
            guard sessionState.advance(to: .transcribing, session: session) else { return }
            log.notice(
                "Dictation session \(session): transcribing; buffers \(result.receivedBuffers)")
            present(.working("Transcribing…"))
            do {
                var text = try await live.finish()
                guard session == generation, !Task.isCancelled else { return }
                guard !text.isEmpty else {
                    finishWith(.message("No words recognized · try again"))
                    return
                }
                if !isMeeting, cleanupMode.shouldClean(text), !interrupted, let cleanup {
                    let original = text
                    guard sessionState.advance(to: .cleaning, session: session) else { return }
                    log.notice("Dictation session \(session): cleaning")
                    present(.cleaning(original: original, partial: "", progress: 0))
                    do {
                        text = try await cleanup(text, cleanupMode) { [weak self = self] partial in
                            await self?.updateCleanup(partial, original: original, session: session)
                        }
                        guard session == generation, !Task.isCancelled else { return }
                        present(.cleaning(original: original, partial: text, progress: 1))
                    } catch is CancellationError { throw CancellationError() } catch {
                        log.notice(
                            "Dictation cleanup failed: \(error.localizedDescription, privacy: .public)"
                        )
                        notice?("Cleanup unavailable. Kept your original transcription.")
                    }
                    guard session == generation, !Task.isCancelled else { return }
                }
                // Restore the captured draft, then commit this utterance once.
                // History encoding is independent and must not delay typing or the next hold.
                guard sessionState.advance(to: .delivering, session: session) else { return }
                log.notice("Dictation session \(session): delivering \(text.count) characters")
                let target = destination
                target?.endPreview()
                self.live = nil
                present(.working(interrupted ? "Keeping recognized words…" : "Inserting text…"))
                if isMeeting {
                    hide()
                    activeMeeting = nil
                } else {
                    var deliveryTarget = target
                    var delivered = interrupted ? false : await target?.insert(text) == true
                    if !interrupted, !delivered, target?.insertionAttempted != true,
                        target?.isComposer != true {
                        let current = DictationDestination(accessibilityTimeout: 0.5)
                        if current.hasEditableTarget {
                            deliveryTarget = current
                            delivered = await current.insert(text)
                        }
                    }
                    guard session == generation, !Task.isCancelled else { return }
                    destination = nil
                    hide()
                    if !delivered {
                        completed?(text)
                        if !interrupted, deliveryTarget?.isExternalTextTarget == true {
                            notice?("Couldn’t insert into the original field. Your text is kept in a Sting draft.")
                        } else if !interrupted, let problem = deliveryTarget?.externalCaptureProblem {
                            notice?(problem)
                        }
                    }
                    if interrupted {
                        present(.inputProblem("Microphone disconnected",
                            "Captured words were kept in a draft. Try again."))
                    }
                }
                sessionState.end(session: generation)
                task = nil
                do {
                    let entry = try await history.save(
                        text: text, duration: result.elapsed, audioURL: result.audioURL, isMeeting: isMeeting, id: savedMeetingID ?? UUID())
                    meeting?.saved(entry: entry, history: history, text: text)
                    if isMeeting, let report = savedReport {
                        try? await history.setDiarization(report, for: entry)
                    }
                    if isMeeting, let saved = try? await history.readEntry(entry) {
                        do {
                            try await publishMeeting?(entry, saved)
                            if !terminating, !Task.isCancelled {
                                meeting?.present(resourceID: "meeting:" + saved.id.uuidString)
                            }
                        }
                        catch { notice?("Meeting saved; workspace update failed: \(error.localizedDescription)") }
                    }
                    if let analysis {
                        analysisTransferred = true
                        let history = self.history
                        Task { [weak self = self] in
                            let report = await analysis.finish()
                            if let report, report.status == .complete {
                                try? await history.setDiarization(report, for: entry)
                                meeting?.display(report)
                                if let saved = try? await history.readEntry(entry) {
                                    try? await self?.publishMeeting?(entry, saved)
                                }
                                meeting?.suggestNames()
                            } else {
                                await self?.diarization.enqueue(entry: entry, history: history) { [weak self] report in
                                    meeting?.display(report)
                                    Task { [weak self] in
                                        if let saved = try? await history.readEntry(entry) {
                                            try? await self?.publishMeeting?(entry, saved)
                                        }
                                    }
                                    if report.status == .complete { meeting?.suggestNames() }
                                }
                            }
                        }
                    } else if identifySpeakers {
                        await diarization.enqueue(entry: entry, history: history) { [weak self = self] result in
                            meeting?.display(result)
                            Task { [weak self] in
                                guard let self, meeting != nil,
                                      let saved = try? await self.history.readEntry(entry) else { return }
                                try? await self.publishMeeting?(entry, saved)
                            }
                            if result.status == .complete { meeting?.suggestNames() }
                        }
                    }
                } catch {
                    log.error("Could not save dictation history: \(error.localizedDescription,privacy:.public)")
                    removeCapture = false
                    if let meeting {
                        meeting.showFailure("Could not save recording. Copy the transcript to keep it.")
                    } else {
                        historyFailed?("The transcript was inserted, but its recording could not be saved.")
                    }
                }

            } catch {
                guard session == generation else { return }
                if error is CancellationError {
                    finishWith(.message("Cancelled"))
                } else {
                    await finishRecovering(.message(error.localizedDescription), session: session)
                }
            }
        }
    }

    private func finishRecovering(_ failure: VoiceOverlayState, session: Int) async {
        let text = await live?.recoverableText
        guard session == generation, !Task.isCancelled else { return }
        guard let text else {
            finishWith(failure)
            return
        }
        // Partial recognition belongs in an unsent draft, never in the original
        // target as if finalization had succeeded. Restore inline previews first.
        finishWith(
            .inputProblem(
                "Dictation interrupted",
                "Recognized words were kept in a draft. It may be incomplete."))
        completed?(text)
    }

    private func beginLiveMeeting(id: UUID = UUID(), createdAt: Date = Date()) {
        meetingID = id
        meetingCreated = createdAt
        liveReport = nil
        liveNames = []
        lastNameAttempt = -Double.infinity
        let analysis = LiveMeetingAnalysis()
        liveMeeting = analysis
        let initial = openingAudio
        let models = ProcessInfo.processInfo.environment["STING_NEMOTRON_MODELS"].map { URL(fileURLWithPath: $0) }
            ?? transcriptionModels.deletingLastPathComponent().appendingPathComponent("nemotron-3")
        Task { [weak self] in
            guard let self, self.liveMeeting === analysis else { return }
            do {
                try await analysis.offer(initial)
                try await analysis.start(models: models, transcriptionModels: transcriptionModels) { [weak self] report in
                    guard let self, self.meetingID == id, self.liveMeeting === analysis else { return }
                    var report = report
                    report.identities = self.liveNames.filter { identity in
                        report.segments.contains { $0.speaker == identity.speaker }
                    }
                    self.liveReport = report
                    self.publishLiveMeeting()
                    self.suggestLiveNames(id: id)
                }
            } catch { notice?("Live speaker analysis unavailable; it will retry after Stop.") }
        }
        publishLiveMeeting()
    }
    private func offerMeetingAudio(_ audio: PCMRecording, session: Int) async {
        guard session == generation else { return }
        capturedSeconds += audio.duration
        if let liveMeeting { try? await liveMeeting.offer(audio) }
        else if openingAudio.samples.count < 16_000,
                let audio = try? audio.resampled(to: 16_000) {
            openingAudio.samples.append(contentsOf: audio.samples)
        }
    }
    private func suggestLiveNames(id: UUID) {
        guard let report = liveReport, !report.segments.isEmpty,
              report.segments.contains(where: { $0.text?.isEmpty == false }),
              let infer = guessSpeakerNames, liveNaming == nil,
              capturedSeconds - lastNameAttempt >= 20 else { return }
        lastNameAttempt = capturedSeconds
        liveNaming = Task { [weak self] in
            guard let self else { return }
            defer { if meetingID == id { liveNaming = nil } }
            do {
                let json = try await infer(report.namingInput())
                guard meetingID == id, liveMeeting != nil, !Task.isCancelled else { return }
                liveNames = try report.decodingSuggestions(json)
                liveReport?.identities = liveNames
                publishLiveMeeting()
            } catch { /* Live labels remain numbered if naming is unavailable. */ }
        }
    }

    private func publishLiveMeeting() {
        guard activeMeeting != nil, let id = meetingID, livePublish == nil else { return }
        livePublish = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self else { return }
            guard meetingID == id, activeMeeting != nil, liveMeeting != nil else { return }
            livePublish = nil
            var metadata = MeetingMetadata(transcript: transcript)
            metadata.isRecording = true
            metadata.capturedSeconds = capturedSeconds
            let entry = DictationHistory.Entry(version: 1, id: id, createdAt: meetingCreated,
                duration: capturedSeconds, text: transcript, audioFile: nil,
                diarization: liveReport, meeting: metadata)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString + ".json")
            do {
                try await publishMeeting?(url, entry)
                guard meetingID == id, activeMeeting != nil else { return }
                activeMeeting?.present(resourceID: "meeting:" + id.uuidString)
            } catch { notice?("Could not update meeting: \(error.localizedDescription)") }
        }
    }

    private func updateTranscript(_ text: String, session: Int) {
        guard session == generation,
            [Phase.starting, .recording, .stopping, .transcribing].contains(phase)
        else { return }
        transcript = text
        publishLiveMeeting()
        if phase == .recording, pendingStop == nil { present(.transcript(text, levels)) }
    }
    private func updateCleanup(_ partial: String, original: String, session: Int) {
        guard session == generation, phase == .cleaning, !Task.isCancelled else { return }
        present(
            .cleaning(
                original: original, partial: partial,
                progress: VoiceCleanupProgress.estimate(original: original, partial: partial)))
    }
    private func finishWith(_ state: VoiceOverlayState) {
        pendingStop?.cancel()
        pendingStop = nil
        shortcutState.end()
        activeMeeting?.showFailure("Recording ended before the meeting could be saved. Copy any text to keep it.")
        activeMeeting = nil
        cancelMeetingAnalysis()
        let previous = live
        live = nil
        destination?.endPreview()
        destination = nil
        Task { await previous?.cancel() }
        sessionState.end(session: generation)
        task = nil
        present(state)
    }
    func cancel(retireCapture: Bool = false) {
        log.notice(
            "Dictation session \(self.generation): cancelled from \(self.phase.rawValue,privacy:.public)"
        )
        pendingStop?.cancel()
        pendingStop = nil
        shortcutState.end()
        activeMeeting?.showFailure("Recording cancelled. This meeting was not saved.")
        activeMeeting = nil
        cancelMeetingAnalysis()
        sessionState.cancel()
        task?.cancel()
        inputWatchdog?.cancel()
        hide()
        // Different-device fallback may proceed independently. Same-device
        // retries reuse the capture and wait for its pending teardown.
        let retired = capture
        retired.discard()
        if retireCapture { capture = MicrophoneCapture() }
        let previous = live
        live = nil
        destination?.endPreview()
        destination = nil
        sessionState.end(session: generation)
        task = nil
        Task {
            await previous?.cancel()
        }
    }
    func cancelPendingMeetingOpens() {
        for load in meetingLoadTasks.values { load.cancel() }
        meetingLoadTasks.removeAll()
    }
    func shutdown() async {
        terminating = true
        restorationTask?.cancel()
        restorationTask = nil
        cancelPendingMeetingOpens()
        for meeting in Array(meetingWindows.values) { meeting.cancelNaming() }
        preparation?.cancel()
        fallbackPreparation?.cancel()
        cancel()
        await capture.shutdown()
        await preparedFallback?.capture.shutdown()
        await diarization.shutdown()
    }
    private func cancelMeetingAnalysis() {
        let analysis = liveMeeting
        liveMeeting = nil
        meetingID = nil
        liveNaming?.cancel()
        liveNaming = nil
        livePublish?.cancel()
        livePublish = nil
        Task { await analysis?.cancel() }
    }
    private func present(_ state: VoiceOverlayState) {
        let text: String
        switch state {
        case .transcript(let value, _): text = value
        case .cleaning(let original, let partial, _): text = partial.isEmpty ? original : partial
        default: text = ""
        }
        transcriptFlash.update(text, at: CACurrentMediaTime(),
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        presentation = state
        if sessionState.mode == .dictation, destination?.keepsInlinePresentation == true {
            switch state {
            case .listening(let values), .transcript(_, let values):
                _ = destination?.preview(transcript, levels: values)
            case .cleaning(let original, let partial, _):
                _ = destination?.preview(partial.isEmpty ? original : partial, levels: [])
            default: break
            }
            panel.orderOut(nil)
            escape.enable()
            return
        }
        switch state {
        case .listening(let values), .transcript(_, let values):
            if sessionState.mode == .dictation, pendingStop == nil, destination?.preview(transcript, levels: values) == true {
                panel.orderOut(nil)
                escape.enable()
                return
            }
        default: destination?.endPreview()
        }
        let size = state.size
        let oldFrame = panel.frame
        let wasVisible = panel.isVisible
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (panel.contentView as? GlassHost)?.setLogicalContentSize(
            NSSize(width: size.width, height: size.height))
        panel.contentView?.layoutSubtreeIfNeeded()
        CATransaction.commit()
        let physical = panel.frame.size
        if wasVisible {
            panel.setFrameOrigin(NSPoint(x: oldFrame.midX - physical.width / 2, y: oldFrame.minY))
        } else {
            let frame =
                NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?
                .visibleFrame ?? NSScreen.main!.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - physical.width / 2, y: frame.minY + 32))
        }
        panel.orderFrontRegardless()
        escape.enable()
        surface.needsDisplay = true
        surface.draw()
    }
    private func composeOverlay() -> DisplayList {
        var state = presentation
        if case .cleaning(let original, let partial, let progress) = state {
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let value = cleanupAnimation.value(
                progress: progress, at: CACurrentMediaTime(), reduceMotion: reduced)
            state = .cleaning(original: original, partial: partial, progress: value)
            if !reduced, value < 1 { surface.requestAnimationFrame() }
        } else {
            cleanupAnimation.reset()
        }
        let elapsed: Double?
        if phase == .recording, let recordingBegan {
            elapsed = max(0, ProcessInfo.processInfo.systemUptime - recordingBegan)
        } else {
            elapsed = nil
        }
        let now = CACurrentMediaTime()
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        transcriptFlash.update(transcriptFlash.text, at: now, reducedMotion: reduced)
        if !transcriptFlash.highlights(at: now).isEmpty { surface.requestAnimationFrame() }
        let theme = DesktopAppearance.shared.value.theme
        var list = VoiceOverlayLayout().draw(
            state, inputName: inputName, elapsedSeconds: elapsed,
            textFlash: transcriptFlash, time: now,
            transcriptInk: theme.resolve(.muted), accentInk: theme.resolve(.accent))
        if phase == .starting || phase == .recording,
            sessionState.mode == .meeting || shortcutState.isLatched {
            let title = sessionState.mode == .meeting ? "Meeting" : "Dictation · tap ⌃⌥ to finish"
            list.text(title, 20, 4, 240, size: 10, ink: .accent)
            UIControls.button("Stop", in: Rect(300, 2, 60, 24), variant: .ghost,
                              action: .send, into: &list)
        }
        surface.prepareImagePreviews(&list)
        return list
    }
    private func hide() {
        panel.orderOut(nil)
        escape.disable()
    }
}
