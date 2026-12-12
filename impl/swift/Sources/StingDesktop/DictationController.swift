import StingAppKit
import OneShotUI
import AppKit
@preconcurrency import ApplicationServices
import Carbon.HIToolbox
import StingProtocol
import StingSpeech
import StingRender
import OSLog
import QuartzCore

private enum DictationCopy {
    static let microphoneReady = "Microphone ready · hold ⌃⌥"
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
    private var shortcutInput = DictationShortcutState()
    private var shortcutState = DictationGestureState()
    private var pendingStop: Task<Void, Never>?
    private var shortcutPresentation: Task<Void, Never>?
    private var awaitsDictationHold = false
    private var meetingTranscriptReady = false
    private var meetingCaption: [String] = []
    private var savedMeetingURL: URL?
    private let transcriptionModels: URL
    private var liveMeeting: LiveMeetingAnalysis?
    private var meetingContinuation: (url: URL, entry: DictationHistory.Entry)?
    private var meetingPreviewUnavailable = false
    private var meetingSpeakerAnalysisFailed = false
    private var lastMeetingCheckpoint = 0
    private var resumeTask: Task<Void, Never>?
    private var meetingID: UUID?
    private var meetingCreated = Date()
    private var liveReport: SpeakerDiarization?
    private var liveNames: [SpeakerIdentity] = []
    private var liveNaming: Task<Void, Never>?
    private var lastNameAttempt = -Double.infinity
    private var livePublish: Task<Void, Never>?
    private var livePublishDirty = false
    private var capturedSeconds = 0.0
    private var lastMeetingWaveformUpdate = 0.0
    private var openingAudio = PCMRecording(samples: [], sampleRate: 16_000)
    private var activeMeeting: MeetingTranscriptController?
    private var meetingWindows: [UUID: MeetingTranscriptController] = [:]
    private var restorationTask: Task<Void, Never>?
    private var meetingLoadTasks: [UUID: Task<Void, Never>] = [:]
    private var finalizingLiveMeetings: [URL: Double] = [:]
    private var meetingLibrary: MeetingLibraryController?
    var publishMeeting: ((URL, DictationHistory.Entry) async throws -> Void)?
    var publishMeetingCapture: ((String, MeetingCaptureDisplay?) -> Void)?
    var prepareComposer: (() -> Void)?
    var openMeetingView: ((String, Bool) -> Bool)?
    var guessSpeakerNames: ((String) async throws -> String)?
    private var phase: Phase { sessionState.phase }
    private var generation: Int { sessionState.generation }
    private var capture = MicrophoneCapture()
    private var startupFallback: (route: [UInt32], uid: String)?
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
    private var localShortcutMonitor: Any?
    private var globalShortcutMonitor: Any?
    private var lastShortcutKeyDownCount: UInt32?
    private static let conflictingModifiers: NSEvent.ModifierFlags = [.command, .shift, .function]
    private let log = Logger(subsystem: "run.lambda.sting.prototype", category: "dictation")
    private var enabled: Bool { DesktopSettings.shared.value.voiceEnabled }
    private var chordHeld: Bool { shortcutState.isHeld }
    private var terminating = false
    private var hasRequestedTypingAccess = false
    private var lastTypingAccessCheck = -Double.infinity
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

    init(modelDirectory: URL, historyDirectory: URL) throws {
        transcriptionModels = modelDirectory
        transcriber = ParakeetTranscriber(directory: modelDirectory, idleTimeout: .seconds(60))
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
            guard let self, !self.enabled else { return }
            self.shortcutInput.discardPending()
            self.lastShortcutKeyDownCount = nil
            if self.phase != .idle, self.sessionState.mode == .dictation { self.cancel() }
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
                self?.present(.message("Hold ⌃⌥ to try again"))
            case .accessibilitySettings: self?.openTypingSettings()
            case .accessibilityCheck: self?.refreshTypingAccess(force: true)
            case .send: self?.scheduleFinish()
            case .meetingOpenTranscript: self?.openOverlayTranscript()
            case .cancel where self?.savedMeetingURL != nil:
                self?.savedMeetingURL = nil
                self?.hide()
            default: self?.cancel()
            }
        }
        escape.pressed = { [weak self] in
            guard let self, sessionState.mode != .meeting || phase == .idle else { return }
            cancel()
        }
        // Polling also checks for keyboard activity when global events are unavailable.
        let shortcutEvents: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        localShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: shortcutEvents) {
            [weak self] event in
            MainActor.assumeIsolated { self?.sampleShortcut(event: event) }
            return event
        }
        globalShortcutMonitor = NSEvent.addGlobalMonitorForEvents(matching: shortcutEvents) {
            [weak self] event in
            MainActor.assumeIsolated { self?.sampleShortcut(event: event) }
        }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.sampleShortcut()
                self.updateRecordingClock()
                self.refreshTypingAccess()
            }
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        modifierTimer = timer
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshTypingAccess(force: true) }
        }
    }
    /// Restore saved history against the loaded workspace once per launch.
    func restoreMeetingsIfNeeded(index: WorkspaceIndex) {
        guard !terminating, restorationTask == nil else { return }
        restorationTask = Task { [weak self] in
            guard let self else { return }
            guard let records = try? await history.meetings(), !terminating, !Task.isCancelled else { return }
            for record in MeetingConversation.restorationRecords(records, index: index) {
                guard !terminating, !Task.isCancelled else { return }
                try? await publishSavedMeeting(record.url, record.entry)
            }
        }
    }
    isolated deinit {
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        modifierTimer?.invalidate()
        if let localShortcutMonitor { NSEvent.removeMonitor(localShortcutMonitor) }
        if let globalShortcutMonitor { NSEvent.removeMonitor(globalShortcutMonitor) }
    }
    func openMeetingTranscript() {
        if meetingLibrary == nil {
            let library = MeetingLibraryController(history: history)
            library.openMeeting = { [weak self] url in self?.openSavedMeeting(url) }
            library.rerunDiarization = { [weak self] url in self?.rerunMeetingDiarization(url) }
            library.startMeeting = { [weak self] in self?.startMeeting() }
            library.resumeMeeting = { [weak self] in self?.resumeMeeting($0) }
            meetingLibrary = library
        }
        meetingLibrary?.showMeetings()
    }

    func rerunMeetingDiarization(_ url: URL) {
        let entryURL = url.standardizedFileURL
        Task { [weak self] in
            guard let self, !terminating else { return }
            do {
                let entry = try await history.readEntry(entryURL)
                guard !terminating else { return }
                guard entry.meeting != nil, entry.meeting?.isRecording != true else {
                    notice?("Speaker diarization can be rerun on a saved meeting.")
                    return
                }
                guard finalizingLiveMeetings[entryURL] == nil else {
                    notice?("Speaker analysis is already in progress for this meeting.")
                    return
                }
                if await diarization.enqueue(entry: entryURL, history: history, rerun: true,
                    matchingDuration: entry.duration, completion: { [weak self] result in
                    guard let self, !terminating else { return }
                    guard result.status == .complete else {
                        notice?(result.error ?? "Speaker analysis failed.")
                        return
                    }
                    do {
                        let updated = try await history.readEntry(entryURL)
                        try await publishSavedMeeting(entryURL, updated)
                        notice?("Speaker diarization updated.")
                    } catch {
                        notice?("Speaker analysis saved. Could not refresh the transcript. " + error.localizedDescription)
                    }
                }) {
                    notice?("Rerunning speaker diarization…")
                }
            } catch { notice?("Could not read the saved meeting. " + error.localizedDescription) }
        }
    }

    private func openSavedMeeting(_ url: URL, fromOverlay: Bool = false) {
        guard !terminating else { return }
        let requestID = UUID()
        meetingLoadTasks[requestID] = Task { [weak self] in
            guard let self else { return }
            defer { meetingLoadTasks[requestID] = nil }
            do {
                let entry = try await history.readEntry(url)
                guard !terminating, !Task.isCancelled else { return }
                let resource = "meeting:" + entry.id.uuidString
                let allowLive = meetingID == entry.id
                if openMeetingView?(resource, allowLive) != true {
                    try await publishSavedMeeting(url, entry)
                    guard !terminating, !Task.isCancelled,
                        openMeetingView?(resource, allowLive) == true
                    else { return }
                }
                if fromOverlay, phase == .idle, savedMeetingURL == url {
                    savedMeetingURL = nil
                    hide()
                } else if !fromOverlay {
                    meetingLibrary?.close()
                }
            } catch { notice?("Could not open transcript: \(error.localizedDescription)") }
        }
    }

    private func openOverlayTranscript() {
        if let meetingID, phase == .recording, meetingTranscriptReady {
            _ = openMeetingView?("meeting:" + meetingID.uuidString, true)
        } else if phase == .idle, let savedMeetingURL {
            openSavedMeeting(savedMeetingURL, fromOverlay: true)
        }
    }

    func enableGlobalShortcut() {
        DesktopSettings.shared.update { $0.voiceEnabled.toggle() }
        if !enabled, sessionState.mode == .dictation { cancel() }
        let message = enabled ? "Voice enabled · hold ⌃⌥" : "Voice shortcut disabled"
        if sessionState.mode == .meeting, phase != .idle { notice?(message) }
        else { present(.message(message)) }
    }
    func requestMicrophoneAccess(onGranted: (() -> Void)? = nil) {
        guard phase == .idle else { return }
        switch capture.authorization {
        case .authorized:
            if let onGranted { onGranted() }
            else { present(.message(DictationCopy.microphoneReady)) }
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
                if let onGranted { onGranted() }
                else { present(.message(DictationCopy.microphoneReady)) }
            } else {
                presentPermission()
            }
        }
    }
    func requestTypingAccess() {
        guard phase == .idle else { return }
        let access = DictationTypingPermissions.status
        if access != .ready {
            if hasRequestedTypingAccess {
                openTypingSettings()
            } else {
                hasRequestedTypingAccess = true
                DictationTypingPermissions.request(access)
            }
        }
        present(.accessibilityPermission(DictationTypingPermissions.status))
    }
    private func openTypingSettings() {
        NSWorkspace.shared.open(
            URL(
                string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        )
    }
    private func refreshTypingAccess(force: Bool = false) {
        guard phase == .idle, panel.isVisible,
            case .accessibilityPermission(let displayed, let draftKept) = presentation
        else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastTypingAccessCheck >= 1 else { return }
        lastTypingAccessCheck = now
        let access = DictationTypingPermissions.status
        if force || access != displayed {
            present(.accessibilityPermission(access, draftKept: draftKept))
        }
    }
    private func presentPermission() {
        switch capture.authorization {
        case .notRequested: present(.permission)
        case .denied: present(.permissionDenied)
        case .restricted: present(.permissionRestricted)
        case .authorized: present(.message(DictationCopy.microphoneReady))
        }
    }
    private var acceptsShortcut: Bool {
        phase == .idle || phase == .starting || phase == .recording
    }
    private func sampleShortcut(event: NSEvent? = nil) {
        guard enabled, !terminating else { return }
        let flags = NSEvent.ModifierFlags(
            rawValue: UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))
        let chordHeld = flags.contains([.control, .option])
        let keyDownCount = chordHeld || shortcutInput.hasPendingPress
            ? CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown) : nil
        let keyDownSinceLastSample = lastShortcutKeyDownCount != nil && keyDownCount != nil
            && lastShortcutKeyDownCount != keyDownCount
        lastShortcutKeyDownCount = keyDownCount
        let conflictingEvent = event.map {
            $0.type == .keyDown || $0.keyCode == UInt16(kVK_CapsLock)
                || !$0.modifierFlags.intersection(Self.conflictingModifiers).isEmpty
        } ?? false
        let transitions = shortcutInput.sample(
            chordHeld: chordHeld,
            extraModifierHeld: !flags.intersection(Self.conflictingModifiers).isEmpty,
            otherKeyPressed: conflictingEvent || keyDownSinceLastSample || !acceptsShortcut,
            at: ProcessInfo.processInfo.systemUptime)
        for transition in transitions { applyShortcut(transition) }
    }
    private func applyShortcut(_ transition: DictationShortcutState.Transition) {
        let action = shortcutState.sample(held: transition.held, at: transition.time)
        guard acceptsShortcut else {
            shortcutState.end()
            return
        }
        guard let action else { return }
        switch action {
        case .begin:
            awaitsDictationHold = true
            begin()
            if phase == .starting { revealDictationAfterHold() }
            else { clearShortcutPresentation() }
            if phase == .idle { shortcutState.end() }
        case .release: scheduleFinish()
        case .resume:
            pendingStop?.cancel()
            pendingStop = nil
            if awaitsDictationHold { revealDictationAfterHold() }
            if phase == .recording { present(.transcript(transcript, levels)) }
        case .latch:
            pendingStop?.cancel()
            pendingStop = nil
            guard sessionState.selectMeeting(session: generation) else { return }
            clearShortcutPresentation()
            destination?.endPreview()
            destination = nil
            attachMeetingToCurrentCapture()
            if phase == .starting { present(.connecting(inputName)) }
            else { present(.transcript(transcript, levels)) }
        case .stop: scheduleFinish()
        }
    }

    private func revealDictationAfterHold() {
        shortcutPresentation?.cancel()
        let session = generation
        shortcutPresentation = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(DictationGestureState.doubleTapWindow)) } catch { return }
            guard let self, session == generation, awaitsDictationHold, chordHeld,
                sessionState.mode == .dictation, phase == .starting || phase == .recording
            else { return }
            clearShortcutPresentation()
            if destination?.hasEditableTarget != true, NSApp.isActive, !DictationDestination.hasVisibleComposer {
                prepareComposer?()
                destination = DictationDestination()
            }
            present(presentation)
        }
    }

    private func clearShortcutPresentation() {
        shortcutPresentation?.cancel()
        shortcutPresentation = nil
        awaitsDictationHold = false
    }

    func startMeeting() { startMeeting(continuing: nil) }

    func resumeMeeting(_ url: URL) {
        resumeMeeting { [history] in (url, try await history.readEntry(url)) }
    }

    func resumeInterruptedMeeting(_ entry: DictationHistory.Entry) {
        resumeMeeting { [history] in try await history.restoreInterruptedMeeting(entry) }
    }

    private func resumeMeeting(
        load: @escaping @Sendable () async throws -> (URL, DictationHistory.Entry)
    ) {
        guard !terminating, resumeTask == nil else { return }
        guard phase == .idle else {
            notice?("Finish the current recording before resuming this meeting.")
            return
        }
        let session = generation
        resumeTask = Task { [weak self] in
            guard let self else { return }
            defer { resumeTask = nil }
            do {
                let (url, entry) = try await load()
                guard !terminating, !Task.isCancelled else { return }
                guard entry.meeting != nil, entry.meeting?.isRecording != true else {
                    notice?("Only a saved meeting can be resumed.")
                    return
                }
                guard session == generation, phase == .idle else {
                    notice?("Finish the current recording before resuming this meeting.")
                    return
                }
                startMeeting(continuing: (url, entry))
            } catch { notice?("Could not resume this meeting. " + error.localizedDescription) }
        }
    }

    private func startMeeting(continuing previous: (url: URL, entry: DictationHistory.Entry)?) {
        guard phase == .idle else {
            notice?("Finish the current recording before starting a meeting.")
            return
        }
        guard capture.authorization == .authorized else {
            requestMicrophoneAccess { [weak self] in self?.startMeeting(continuing: previous) }
            return
        }
        begin(mode: .meeting)
        guard phase == .starting else { return }
        meetingContinuation = previous
        shortcutState.startLatched()
        attachMeetingToCurrentCapture()
    }

    private func attachMeetingToCurrentCapture() {
        let meeting = MeetingTranscriptController()
        meeting.notice = notice
        activeMeeting = meeting
        meetingCaption = MeetingOverlay.captionLines(transcript)
        beginLiveMeeting(id: meetingContinuation?.entry.id ?? UUID(),
                         createdAt: meetingContinuation?.entry.createdAt ?? Date())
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
            try await self?.publishSavedMeeting(url, entry)
        }
        meeting.inferNames = { [weak self] json in
            guard let infer = self?.guessSpeakerNames else { throw CancellationError() }
            return try await infer(json)
        }
    }

    func stopRecording() { scheduleFinish() }

    func stopMeeting(id: String) {
        guard meetingID?.uuidString == id else { return }
        scheduleFinish()
    }

    /// Keep accepting real audio until the release tail has elapsed. A second
    /// press can cancel this task without rewinding the transcription lifecycle.
    private func scheduleFinish() {
        guard phase == .starting || phase == .recording, pendingStop == nil else { return }
        let session = generation
        let tail = sessionState.mode.captureTail
        present(.working("Finishing recording…"))
        pendingStop = Task { [weak self] in
            do { try await Task.sleep(for: tail) } catch { return }
            // A chord pressed during the tail can still resume this recording.
            while self?.sessionState.mode == .dictation, self?.shortcutInput.hasPendingPress == true {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            guard let self, generation == session, !Task.isCancelled else { return }
            pendingStop = nil
            finish()
        }
    }
    private func updateRecordingClock() {
        guard phase == .recording, panel.isVisible, let recordingBegan else { return }
        let second = Int(max(0, ProcessInfo.processInfo.systemUptime - recordingBegan))
        guard second != lastClockSecond else { return }
        lastClockSecond = second
        if sessionState.mode == .meeting { surface.needsDisplay = true }
        else { surface.draw() }
    }
    func begin(mode: DictationSessionState.Mode = .dictation, deviceUID: String? = nil) {
        guard !terminating, phase == .idle, task == nil else { return }
        if capture.authorization != .authorized {
            requestMicrophoneAccess()
            return
        }
        if mode == .dictation, !awaitsDictationHold, NSApp.isActive, !DictationDestination.hasVisibleComposer {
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
        let devices = MicrophoneDevices.available()
        let device =
            requestedUID.isEmpty
            ? MicrophoneDevices.automaticInput(in: devices, defaultID: route?.first ?? 0)
            : devices.first { $0.uid == requestedUID }
        let began = ProcessInfo.processInfo.systemUptime
        if awaitsDictationHold { hide() }
        savedMeetingURL = nil
        meetingTranscriptReady = false
        meetingCaption = []
        openingAudio = PCMRecording(samples: [], sampleRate: 16_000)
        capturedSeconds = 0
        lastMeetingWaveformUpdate = 0
        meetingID = nil
        meetingContinuation = nil
        meetingPreviewUnavailable = false
        meetingSpeakerAnalysisFailed = false
        lastMeetingCheckpoint = 0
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
            let canSwitchFromBluetooth = requestedUID.isEmpty && device?.isBluetooth == true
                && devices.contains(where: \.isBuiltIn)
            let deadline: Duration = canSwitchFromBluetooth ? .milliseconds(200) : .seconds(8)
            do { try await Task.sleep(for: deadline) } catch { return }
            guard let self, session == generation, phase == .starting else { return }
            log.error(
                "Dictation hold \(session): startup timeout after \(ProcessInfo.processInfo.systemUptime-began,privacy:.public)s; received audio: \(self.receivedAudio)"
            )
            let fallback =
                requestedUID.isEmpty
                ? MicrophoneDevices.available().first(where: { $0.isBuiltIn && $0.id != device?.id }
                ) : nil
            let ongoingMeeting = activeMeeting
            let ongoingMode = sessionState.mode
            let ongoingMeetingID = meetingID
            let ongoingMeetingCreated = meetingCreated
            let previous = meetingContinuation
            let input = shortcutInput
            let gesture = shortcutState
            let wasFinishing = pendingStop != nil
            let deferred = awaitsDictationHold
            cancel(retireCapture: fallback != nil, retrying: fallback != nil)
            if chordHeld || ongoingMeeting != nil || wasFinishing, let fallback {
                if let route { startupFallback = (route, fallback.uid) }
                awaitsDictationHold = deferred
                begin(mode: ongoingMode, deviceUID: fallback.uid)
                if phase == .starting {
                    shortcutInput = input
                    shortcutState = gesture
                    activeMeeting = ongoingMeeting
                    meetingContinuation = previous
                    if ongoingMeeting != nil {
                        destination?.endPreview()
                        destination = nil
                        beginLiveMeeting(id: ongoingMeetingID ?? UUID(), createdAt: ongoingMeetingCreated)
                    }
                    if deferred, chordHeld { revealDictationAfterHold() }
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
                            if self.meetingID != nil, self.sessionState.mode == .meeting {
                                let now = ProcessInfo.processInfo.systemUptime
                                if now - self.lastMeetingWaveformUpdate >= 1.0 / 12 {
                                    self.lastMeetingWaveformUpdate = now
                                    self.showMeetingCapture(.recording(levels: Array(values.suffix(8)),
                                        transcriptionDelayed: self.meetingPreviewUnavailable || self.meetingSpeakerAnalysisFailed))
                                }
                            } else {
                                self.present(self.transcript.isEmpty
                                    ? .listening(values) : .transcript(self.transcript, values))
                            }
                        }
                    },
                    snapshot: { [weak self = self] audio in
                        guard await self?.offerMeetingAudio(audio, session: session) == true else { return }
                        do {
                            try await live.offer(audio)
                        } catch {
                            await self?.transcriptionInputDidFail(session: session, error: error)
                        }
                    },
                    previewDelayed: { [weak self = self] in
                        guard let self, session == generation, phase == .recording else { return }
                        if isCapturingMeeting { logMeeting("preview_deferred") }
                        notice?("Still recording. Transcription will resume when you stop.")
                    },
                    preservePartialAudio: true,
                    stopOnStorageFailure: { [weak self = self] in
                        guard let self, session == generation else { return false }
                        return sessionState.mode == .meeting
                    },
                    captureFailed: { [weak self = self] issue in
                        guard let self, session == generation, sessionState.mode == .meeting else { return }
                        finish(interrupted: true, issue: issue)
                    })
                guard session == generation, !Task.isCancelled else { throw CancellationError() }
                inputName = await capture.inputName
                guard session == generation, !Task.isCancelled else { throw CancellationError() }
                inputWatchdog?.cancel()
                guard sessionState.advance(to: .recording, session: session) else { return }
                recordingBegan = ProcessInfo.processInfo.systemUptime
                task = nil
                if isCapturingMeeting {
                    logMeeting("capture_started")
                    showMeetingCapture(.recording(levels: levels))
                }
                present(transcript.isEmpty ? .listening(levels) : .transcript(transcript, levels))
                publishLiveMeeting()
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
                            guard session == generation, phase == .recording, !Task.isCancelled else { return }
                            if isCapturingMeeting { logMeeting("input_recovery_exhausted", error: error) }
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
                shortcutInput.discardPending()
                shortcutState.end()
                if isCapturingMeeting { logMeeting("capture_start_failed", error: error) }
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
    private func transcriptionInputDidFail(session: Int, error: any Error) {
        guard session == generation else { return }
        if sessionState.mode == .meeting {
            guard !meetingPreviewUnavailable else { return }
            meetingPreviewUnavailable = true
            logMeeting("live_transcription_paused", error: error)
            if phase == .recording {
                showMeetingCapture(.recording(levels: levels, transcriptionDelayed: true))
                if pendingStop == nil { present(.transcript(transcript, levels)) }
            }
            publishLiveMeeting()
            notice?("Live transcription paused. Meeting audio is still recording.")
            return
        }
        switch phase {
        case .starting: transcriptionFailedDuringStart = true
        case .recording: finish()
        case .idle, .authorizing, .stopping, .transcribing, .cleaning, .delivering: break
        }
    }

    private func finish(interrupted: Bool = false, issue: String? = nil) {
        clearShortcutPresentation()
        pendingStop?.cancel()
        pendingStop = nil
        shortcutInput.discardPending()
        shortcutState.end()
        guard sessionState.requestStop() else { return }
        let isMeeting = sessionState.mode == .meeting
        if isMeeting {
            logMeeting(interrupted ? "capture_interrupted" : "stop_requested")
            showMeetingCapture(.saving)
        }
        let analysis = liveMeeting
        liveNaming?.cancel()
        liveNaming = nil
        livePublish?.cancel()
        livePublish = nil
        inputWatchdog?.cancel()
        let session = generation
        log.notice("Dictation session \(session): stopping; interrupted \(interrupted)")
        present(.working("Finishing recording…"))
        let cleanupMode = DesktopSettings.shared.value.voiceCleanup
        let identifySpeakers = DesktopSettings.shared.value.voiceDiarization
        task = Task {
            guard session == generation, !Task.isCancelled else { return }
            let result = await capture.stop()
            guard session == generation, !Task.isCancelled else {
                await analysis?.cancel()
                if let url = result.audioURL { try? FileManager.default.removeItem(at: url) }
                return
            }
            liveMeeting = nil
            if isMeeting {
                await finishMeeting(result, analysis: analysis, session: session, interrupted: interrupted,
                                    issue: issue)
                return
            }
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
                if cleanupMode.shouldClean(text), !interrupted, let cleanup {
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
                var typingAccess: DictationTypingAccess?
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
                    if !interrupted, deliveryTarget?.blockedTypingAccess != nil {
                        typingAccess = DictationTypingPermissions.status
                    } else if !interrupted, deliveryTarget?.isExternalTextTarget == true {
                        let access = DictationTypingPermissions.status
                        if access == .ready {
                            notice?("Couldn’t insert into the original field. Your text is kept in a Sting draft.")
                        } else {
                            typingAccess = access
                        }
                    } else if !interrupted, let problem = deliveryTarget?.externalCaptureProblem {
                        notice?(problem)
                    }
                }
                if interrupted {
                    present(.inputProblem("Microphone disconnected",
                        "Captured words were kept in a draft. Try again."))
                }
                sessionState.end(session: generation)
                task = nil
                if let typingAccess {
                    present(.accessibilityPermission(typingAccess, draftKept: true))
                }
                do {
                    let entry = try await history.save(
                        text: text, duration: result.elapsed, audioURL: result.audioURL)
                    if identifySpeakers { await diarization.enqueue(entry: entry, history: history) }
                } catch {
                    log.error("Could not save dictation history: \(error.localizedDescription,privacy:.public)")
                    removeCapture = false
                    historyFailed?("The transcript was inserted, but its recording could not be saved.")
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

    private func finishMeeting(_ result: AudioCaptureResult, analysis: LiveMeetingAnalysis?, session: Int,
                               interrupted: Bool, issue: String?) async {
        var analysisTransferred = false
        var removeCapture = true
        defer {
            if !analysisTransferred { Task { await analysis?.cancel() } }
            if removeCapture, let audio = result.audioURL { try? FileManager.default.removeItem(at: audio) }
        }
        guard let id = meetingID, let meeting = activeMeeting, let live,
              sessionState.advance(to: .transcribing, session: session) else { return }
        let previous = meetingContinuation
        let createdAt = meetingCreated
        let duration = capturedSeconds
        let report = liveReport
        present(.working("Saving recording…"))
        let text: String
        do { text = try await live.finish() }
        catch {
            logMeeting("transcription_finalization_failed", error: error)
            text = await live.recoverableText ?? transcript
        }
        guard session == generation, !Task.isCancelled,
              sessionState.advance(to: .delivering, session: session) else { return }
        self.live = nil
        let reason = issue ?? (result.overflowed ? "Audio capture fell behind."
            : interrupted ? "The microphone stopped responding." : nil)
        let recordingIssue: String?
        if let reason {
            recordingIssue = reason + " Select Resume recording to continue."
        } else if result.audioURL == nil {
            recordingIssue = "No audio was saved for the last recording."
        } else if text.isEmpty, duration > 0 {
            recordingIssue = "No words were recognized. The audio was saved."
        } else {
            recordingIssue = nil
        }
        do {
            let url: URL
            let continuedFrom: DictationHistory.Entry?
            let offset: Double
            let saved: DictationHistory.Entry
            if let previous, duration > 0, result.audioURL != nil || !text.isEmpty {
                let appended = try await history.appendMeeting(
                    at: previous.url, text: text, duration: duration, audio: result.audioURL,
                    report: report, issue: recordingIssue)
                url = previous.url
                continuedFrom = appended.previous
                offset = appended.offset
                saved = appended.saved
            } else if let previous {
                await restoreMeetingAfterRecording(previous)
                guard session == generation, !Task.isCancelled else { return }
                endMeetingRecording(session: session)
                notice?(recordingIssue ?? "No new audio was recorded. Select Resume recording to try again.")
                return
            } else {
                url = try await history.save(text: text, duration: duration, audioURL: result.audioURL,
                    isMeeting: true, id: id, createdAt: createdAt, recordingIssue: recordingIssue)
                if let report { try? await history.setDiarization(report, for: url) }
                continuedFrom = nil
                offset = 0
                saved = try await history.readEntry(url)
            }
            guard session == generation, !Task.isCancelled else { return }
            meeting.saved(entry: url, history: history, text: text)
            logMeeting("recording_saved")
            let entryKey = url.standardizedFileURL
            if analysis != nil { finalizingLiveMeetings[entryKey] = saved.duration }
            do {
                try await publishMeeting?(url, saved)
            } catch { notice?("Meeting saved. Could not update the workspace. " + error.localizedDescription) }
            guard session == generation, !Task.isCancelled else {
                finalizingLiveMeetings[entryKey] = nil
                return
            }
            endMeetingRecording(session: session, savedURL: url)
            if let recordingIssue { notice?(recordingIssue) }
            analysisTransferred = true
            finalizeMeetingAnalysis(analysis, meeting: meeting, url: url, duration: saved.duration,
                                    continuedFrom: continuedFrom, offset: offset)
        } catch {
            guard session == generation, !Task.isCancelled else { return }
            log.error("Could not save meeting history: \(error.localizedDescription,privacy:.public)")
            removeCapture = false
            if let previous { await restoreMeetingAfterRecording(previous) }
            guard session == generation else { return }
            endMeetingRecording(session: session)
            notice?("Could not save this recording. " + error.localizedDescription)
        }
    }

    private func finalizeMeetingAnalysis(_ analysis: LiveMeetingAnalysis?, meeting: MeetingTranscriptController,
                                         url: URL, duration: Double,
                                         continuedFrom previous: DictationHistory.Entry?, offset: Double) {
        guard let analysis else { return }
        Task { [weak self] in
            guard let self else { await analysis.cancel(); return }
            let key = url.standardizedFileURL
            defer {
                if finalizingLiveMeetings[key] == duration { finalizingLiveMeetings[key] = nil }
            }
            let report = await analysis.finish { [weak self] progress in
                guard let self, progress.status == .pending else { return }
                try? await updateMeetingAnalysis(progress, url: url, duration: duration,
                                                 continuedFrom: previous, offset: offset)
            }
            if let report, report.status == .complete {
                do {
                    try await updateMeetingAnalysis(report, url: url, duration: duration,
                                                    continuedFrom: previous, offset: offset)
                    if previous == nil {
                        meeting.display(report)
                        meeting.suggestNames()
                    }
                } catch is CancellationError {
                    // A newer recording superseded this analysis.
                } catch { notice?("Could not update the meeting transcript. " + error.localizedDescription) }
            } else if previous == nil {
                await diarization.enqueue(entry: url, history: history, matchingDuration: duration) { [weak self] report in
                    guard let self, let saved = try? await history.readEntry(url), saved.duration == duration else { return }
                    try? await publishSavedMeeting(url, saved)
                    if report.status == .complete {
                        meeting.display(report)
                        meeting.suggestNames()
                    }
                }
            }
        }
    }

    private func updateMeetingAnalysis(_ report: SpeakerDiarization, url: URL, duration: Double,
                                       continuedFrom previous: DictationHistory.Entry?, offset: Double) async throws {
        let combined = previous?.continuedReport(with: report, offset: offset) ?? report
        try await history.setDiarization(combined, for: url, matchingDuration: duration, preserveNames: previous != nil)
        let saved = try await history.readEntry(url)
        guard saved.duration == duration else { return }
        try await publishSavedMeeting(url, saved)
    }

    private func publishSavedMeeting(_ url: URL, _ entry: DictationHistory.Entry) async throws {
        guard !terminating, activeMeeting == nil || meetingID != entry.id else { return }
        try await publishMeeting?(url, entry)
    }

    private func restoreMeetingAfterRecording(_ previous: (url: URL, entry: DictationHistory.Entry)) async {
        guard !terminating else { return }
        let saved = (try? await history.readEntry(previous.url)) ?? previous.entry
        try? await publishMeeting?(previous.url, saved)
    }

    private func endMeetingRecording(session: Int, savedURL: URL? = nil) {
        activeMeeting = nil
        meetingContinuation = nil
        showMeetingCapture(nil)
        meetingID = nil
        sessionState.end(session: session)
        task = nil
        if let savedURL, !terminating {
            savedMeetingURL = savedURL
            present(.meeting(.saved))
        } else {
            hide()
        }
    }

    private func beginLiveMeeting(id: UUID = UUID(), createdAt: Date = Date()) {
        meetingID = id
        meetingCreated = createdAt
        showMeetingCapture(phase == .recording ? .recording(levels: levels) : .starting)
        logMeeting("capture_requested")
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
                try await analysis.start(models: models, transcriptionModels: transcriptionModels, failure: { [weak self] in
                    guard let self, self.meetingID == id, self.liveMeeting === analysis else { return }
                    self.meetingAnalysisDidFail()
                }) { [weak self] report in
                    guard let self, self.meetingID == id, self.liveMeeting === analysis else { return }
                    var report = report
                    report.identities = self.liveNames.filter { identity in
                        report.segments.contains { $0.speaker == identity.speaker }
                    }
                    self.liveReport = report
                    if self.transcript.isEmpty || self.meetingPreviewUnavailable {
                        self.updateMeetingCaption()
                        if self.phase == .recording, self.pendingStop == nil {
                            self.present(.transcript(self.transcript, self.levels))
                        }
                    }
                    self.publishLiveMeeting()
                    self.suggestLiveNames(id: id)
                }
            } catch {
                guard self.liveMeeting === analysis else { return }
                logMeeting("speaker_analysis_start_failed", error: error)
                meetingAnalysisDidFail()
                await analysis.cancel()
            }
        }
        publishLiveMeeting()
    }
    private func offerMeetingAudio(_ audio: PCMRecording, session: Int) async -> Bool {
        guard session == generation else { return false }
        guard isCapturingMeeting else { return true }
        capturedSeconds += audio.duration
        let checkpoint = Int(capturedSeconds / 30)
        if checkpoint > lastMeetingCheckpoint {
            lastMeetingCheckpoint = checkpoint
            logMeeting("capture_checkpoint")
        }
        if let liveMeeting, !meetingSpeakerAnalysisFailed {
            do { try await liveMeeting.offer(audio) }
            catch {
                logMeeting("speaker_spool_write_failed", error: error)
                meetingAnalysisDidFail()
            }
        } else if liveMeeting == nil, openingAudio.samples.count < 16_000,
                let audio = try? audio.resampled(to: 16_000) {
            openingAudio.samples.append(contentsOf: audio.samples)
        }
        return !meetingPreviewUnavailable
    }
    private var isCapturingMeeting: Bool { sessionState.mode == .meeting && meetingID != nil }

    private func showMeetingCapture(_ display: MeetingCaptureDisplay?) {
        guard let meetingID else { return }
        publishMeetingCapture?(meetingID.uuidString, display)
    }

    private func logMeeting(_ event: String, error: (any Error)? = nil) {
        let session = generation, phase = phase.rawValue
        let captured = Int(capturedSeconds), analyzed = Int(liveReport?.timing?.audioSeconds ?? 0)
        let failure = error.map { error in
            let code = error as NSError
            return "\(code.domain):\(code.code)"
        } ?? "-"
        log.notice("Meeting session \(session): \(event, privacy: .public) phase=\(phase, privacy: .public) captured_s=\(captured) analyzed_s=\(analyzed) error=\(failure, privacy: .public)")
    }

    private func meetingAnalysisDidFail() {
        guard !meetingSpeakerAnalysisFailed else { return }
        meetingSpeakerAnalysisFailed = true
        if phase == .recording {
            showMeetingCapture(.recording(levels: levels, transcriptionDelayed: true))
            if pendingStop == nil { present(.transcript(transcript, levels)) }
            publishLiveMeeting()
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
        guard phase == .recording, activeMeeting != nil, let id = meetingID else { return }
        livePublishDirty = true
        guard livePublish == nil else { return }
        let session = generation
        livePublish = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self else { return }
            guard session == generation, phase == .recording, meetingID == id, activeMeeting != nil else { return }
            livePublishDirty = false
            defer {
                if session == generation, phase == .recording, meetingID == id {
                    livePublish = nil
                    if livePublishDirty { publishLiveMeeting() }
                }
            }
            let previous = meetingContinuation
            var entry = previous?.entry.continuing(text: transcript, duration: capturedSeconds,
                offset: previous?.entry.duration ?? 0, report: liveReport)
                ?? DictationHistory.Entry(id: id, createdAt: meetingCreated, duration: capturedSeconds,
                    text: transcript, diarization: liveReport, meeting: MeetingMetadata(transcript: ""))
            entry.meeting?.isRecording = true
            entry.meeting?.capturedSeconds = capturedSeconds + (previous?.entry.duration ?? 0)
            if meetingPreviewUnavailable || meetingSpeakerAnalysisFailed {
                entry.meeting?.recordingIssue = "Live transcription delayed. Meeting audio is still recording."
            }
            let url = previous?.url
                ?? FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString + ".json")
            do {
                try await publishMeeting?(url, entry)
                guard session == generation, phase == .recording, meetingID == id else { return }
                if !meetingTranscriptReady {
                    meetingTranscriptReady = true
                    if pendingStop == nil { present(.transcript(transcript, levels)) }
                }
            } catch {
                if !Task.isCancelled, session == generation, phase == .recording {
                    logMeeting("live_projection_failed", error: error)
                }
            }
        }
    }

    private func updateMeetingCaption() {
        var caption = transcript
        if transcript.isEmpty || meetingPreviewUnavailable,
            let latest = liveReport?.segments.reversed().lazy.compactMap(\.text).first(where: { !$0.isEmpty })
        {
            caption = latest
        }
        meetingCaption = MeetingOverlay.captionLines(caption)
    }

    private func updateTranscript(_ text: String, session: Int) {
        guard session == generation,
            [Phase.starting, .recording, .stopping, .transcribing].contains(phase)
        else { return }
        transcript = text
        if sessionState.mode == .meeting { updateMeetingCaption() }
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
        clearShortcutPresentation()
        pendingStop?.cancel()
        pendingStop = nil
        shortcutInput.discardPending()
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
    func cancel(retireCapture: Bool = false, retrying: Bool = false) {
        clearShortcutPresentation()
        savedMeetingURL = nil
        log.notice(
            "Dictation session \(self.generation): cancelled from \(self.phase.rawValue,privacy:.public)"
        )
        pendingStop?.cancel()
        pendingStop = nil
        shortcutInput.discardPending()
        shortcutState.end()
        if !retrying { activeMeeting?.showFailure("Recording cancelled.") }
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
        resumeTask?.cancel()
        restorationTask?.cancel()
        restorationTask = nil
        cancelPendingMeetingOpens()
        for meeting in Array(meetingWindows.values) { meeting.cancelNaming() }
        if isCapturingMeeting {
            finish()
            // A stop during startup is queued until the microphone acknowledges
            // capture. It can spin up the separate save task before returning.
            await task?.value
            await task?.value
        } else {
            cancel()
        }
        await capture.shutdown()
        await diarization.shutdown()
    }
    private func cancelMeetingAnalysis() {
        let analysis = liveMeeting
        liveMeeting = nil
        showMeetingCapture(nil)
        meetingID = nil
        meetingContinuation = nil
        liveNaming?.cancel()
        liveNaming = nil
        livePublish?.cancel()
        livePublish = nil
        Task { await analysis?.cancel() }
    }
    private func overlayState(for state: VoiceOverlayState) -> VoiceOverlayState {
        guard sessionState.mode == .meeting else { return state }
        switch state {
        case .connecting: return .meeting(.connecting)
        case .working: return .meeting(.saving)
        case .listening, .transcript:
            return .meeting(.recording(lines: meetingCaption, canOpenTranscript: meetingTranscriptReady,
                delayed: meetingPreviewUnavailable || meetingSpeakerAnalysisFailed))
        default: return state
        }
    }

    private func present(_ requested: VoiceOverlayState) {
        let state = overlayState(for: requested)
        let previous = presentation
        presentation = state
        if awaitsDictationHold, sessionState.mode == .dictation, phase == .starting || phase == .recording {
            return
        }
        if panel.isVisible, case .meeting(let overlay) = state,
            case .meeting(let oldOverlay) = previous, oldOverlay.size == overlay.size
        {
            if overlay != oldOverlay {
                if overlay == .saved { escape.enable() }
                else if oldOverlay == .saved { escape.disable() }
                surface.needsDisplay = true
            }
            return
        }
        let text: String
        switch state {
        case .transcript(let value, _): text = value
        case .cleaning(let original, let partial, _): text = partial.isEmpty ? original : partial
        default: text = ""
        }
        transcriptFlash.update(text, at: CACurrentMediaTime(),
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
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
        if sessionState.mode == .meeting, phase != .idle { escape.disable() }
        else { escape.enable() }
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
        surface.prepareImagePreviews(&list)
        return list
    }
    private func hide() {
        panel.orderOut(nil)
        escape.disable()
    }
}
