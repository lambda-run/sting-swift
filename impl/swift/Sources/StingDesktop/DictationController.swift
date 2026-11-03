import AppKit
import StingSpeech
import StingRender
import OSLog

@MainActor
private final class DictationPanel:NSPanel {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
}

@MainActor
final class DictationController {
    private enum Phase { case idle,authorizing,starting,recording,stopping,transcribing }
    private var phase:Phase = .idle
    private let capture=MicrophoneCapture()
    private let transcriber:ParakeetTranscriber
    private let panel:DictationPanel
    private let surface:SurfaceCanvas
    private let escape=GlobalEscape()
    private var modifierTimer:Timer?
    private var localModifierMonitor:Any?
    private var globalModifierMonitor:Any?
    private let log=Logger(subsystem:"run.lambda.sting.prototype",category:"dictation")
    private var enabled=UserDefaults.standard.object(forKey:"Sting.voice.enabled") as? Bool ?? true
    private var chordHeld=false
    private var task:Task<Void,Never>?
    private var timeout:Task<Void,Never>?
    private var inputWatchdog:Task<Void,Never>?
    private var generation=0
    private var receivedAudio=false
    private var levels:[Float]=[]
    private var presentation:VoiceOverlayState = .message("Hold ⌃⌥ to speak")
    var completed:((String)->Void)?

    init(modelDirectory:URL) throws {
        transcriber=ParakeetTranscriber(directory:modelDirectory)
        surface=try SurfaceCanvas(width:300,height:52)
        panel=DictationPanel(contentRect:NSRect(x:0,y:0,width:300,height:52),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque=false; panel.backgroundColor = .clear; panel.level = .floating
        panel.hasShadow=true; panel.hidesOnDeactivate=false; panel.isMovableByWindowBackground=true
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.contentView=GlassHost(surface)
        surface.compose={ [weak self] _,_ in VoiceOverlayLayout().draw(self?.presentation ?? .message("")) }
        surface.action={ [weak self] hit in
            switch hit.action {
            case "microphone.settings":NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            case "microphone.input":NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.sound?input")!)
            case "microphone.request":self?.requestMicrophoneAccess()
            default:self?.cancel()
            }
        }
        escape.pressed={ [weak self] in self?.cancel() }
        // Events provide immediate feedback. Polling remains a no-permission
        // fallback when macOS does not deliver other applications' key events.
        localModifierMonitor=NSEvent.addLocalMonitorForEvents(matching:.flagsChanged) { [weak self] event in
            let flags=event.modifierFlags
            MainActor.assumeIsolated { if self?.enabled==true { self?.changed(flags) } }
            return event
        }
        globalModifierMonitor=NSEvent.addGlobalMonitorForEvents(matching:.flagsChanged) { [weak self] event in
            let flags=event.modifierFlags.rawValue
            Task { @MainActor in if self?.enabled==true { self?.changed(NSEvent.ModifierFlags(rawValue:flags)) } }
        }
        let timer=Timer(timeInterval:0.05,repeats:true) { [weak self] _ in
            Task { @MainActor in
                guard let self,self.enabled else { return }
                self.changed(NSEvent.ModifierFlags(rawValue:UInt(CGEventSource.flagsState(.combinedSessionState).rawValue)))
            }
        }
        timer.tolerance=0.005
        RunLoop.main.add(timer,forMode:.common)
        modifierTimer=timer
    }
    isolated deinit {
        modifierTimer?.invalidate()
        if let localModifierMonitor { NSEvent.removeMonitor(localModifierMonitor) }
        if let globalModifierMonitor { NSEvent.removeMonitor(globalModifierMonitor) }
    }
    func enableGlobalShortcut() {
        enabled.toggle(); UserDefaults.standard.set(enabled,forKey:"Sting.voice.enabled")
        if !enabled { cancel() }
        present(.message(enabled ? "Voice enabled · hold ⌃⌥":"Voice shortcut disabled"))
    }
    func requestMicrophoneAccess() {
        guard phase == .idle else { return }
        phase = .authorizing; generation+=1; let session=generation
        present(.working("Waiting for permission…"))
        task=Task {
            let allowed=await capture.requestPermission()
            guard session==generation else { return }
            phase = .idle; task=nil
            present(allowed ? .message("Microphone ready · hold ⌃⌥"):.permission)
        }
    }
    private func changed(_ flags:NSEvent.ModifierFlags) {
        let held=flags.intersection([.control,.option,.shift,.command]) == [.control,.option]
        guard held != chordHeld else { return }; chordHeld=held
        if held { begin() } else { finish() }
    }
    func begin() {
        guard phase == .idle,task==nil else { return }
        generation+=1; let session=generation
        phase = .starting; receivedAudio=false; levels=[]
        let began=ProcessInfo.processInfo.systemUptime
        present(.working("Opening microphone…"))
        // Commit the first Metal frame before AVAudioEngine can occupy the main
        // thread while negotiating a cold input device.
        surface.draw()
        log.debug("Voice overlay shown for hold \(session)")
        task=Task {
            do {
                try await Task.sleep(for:.milliseconds(60))
                guard session==generation,chordHeld else { throw CancellationError() }
                try await capture.start { [weak self = self] values in
                    guard let self,session==self.generation,self.phase == .starting || self.phase == .recording else { return }
                    if !self.receivedAudio {
                        self.log.debug("First microphone samples after \(ProcessInfo.processInfo.systemUptime-began,privacy:.public)s")
                    }
                    self.receivedAudio=true; self.levels=values
                    if self.phase == .recording { self.presentation = .listening(values); self.surface.needsDisplay=true }
                }
                guard session==generation,chordHeld,!Task.isCancelled else { throw CancellationError() }
                phase = .recording; task=nil; present(.listening(levels))
                log.debug("Microphone ready after \(ProcessInfo.processInfo.systemUptime-began,privacy:.public)s")
                timeout=Task { try? await Task.sleep(for:.seconds(30)); if !Task.isCancelled,session==generation { finish() } }
                inputWatchdog=Task {
                    try? await Task.sleep(for:.seconds(3))
                    if !Task.isCancelled,session==generation,phase == .recording,!receivedAudio { finish() }
                }
            } catch {
                guard session==generation else { return }
                _=await capture.stop()
                guard session==generation else { return }
                phase = .idle; task=nil
                if error is CancellationError { hide() }
                else if (error as? MicrophoneCapture.CaptureError) == .permission { present(.permission) }
                else { present(.inputProblem("Microphone couldn't start","Check the selected input device.")) }
            }
        }
    }
    private func finish() {
        if phase == .starting { task?.cancel(); return }
        guard phase == .recording else { return }
        timeout?.cancel(); inputWatchdog?.cancel()
        phase = .stopping; present(.working("Finishing recording…"))
        let session=generation
        task=Task {
            let result=await capture.stop()
            guard session==generation,!Task.isCancelled else { return }
            switch result.health {
            case .noInput:finishWith(.inputProblem("No microphone audio received","Check the input device and try again.")); return
            case .silent:finishWith(.inputProblem("The microphone is silent","Check mute and input volume.")); return
            case .unsupportedFormat:finishWith(.inputProblem("Unsupported microphone format","Choose another input device.")); return
            case .tooShort:finishWith(.message("Hold ⌃⌥ a little longer to speak")); return
            case .ready:break
            }
            phase = .transcribing; present(.working("Transcribing…"))
            do {
                let text=try await transcriber.transcribe(result.recording)
                guard session==generation,!Task.isCancelled else { return }
                phase = .idle; task=nil
                if text.isEmpty { present(.message("No words recognized · try again")) }
                else { hide(); completed?(text) }
            } catch {
                guard session==generation else { return }
                finishWith(.message(error is CancellationError ? "Cancelled":error.localizedDescription))
            }
        }
    }
    private func finishWith(_ state:VoiceOverlayState) { phase = .idle; task=nil; present(state) }
    func cancel() {
        generation+=1; let session=generation
        task?.cancel(); timeout?.cancel(); inputWatchdog?.cancel(); phase = .stopping; hide()
        task=Task {
            _=await capture.stop()
            if session==generation { phase = .idle; task=nil }
        }
    }
    private func present(_ state:VoiceOverlayState) {
        presentation=state
        let size=state.size
        panel.setContentSize(NSSize(width:size.width,height:size.height))
        if !panel.isVisible {
            let frame=NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)})?.visibleFrame ?? NSScreen.main!.visibleFrame
            panel.setFrameOrigin(NSPoint(x:frame.midX-size.width/2,y:frame.minY+32))
        }
        panel.orderFrontRegardless(); escape.enable(); surface.needsDisplay=true
    }
    private func hide() { panel.orderOut(nil); escape.disable() }
}
