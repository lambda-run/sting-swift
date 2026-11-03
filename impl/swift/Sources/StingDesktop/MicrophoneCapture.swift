import AVFoundation
import AppKit
import StingSpeech

/// The callback copies PCM once into an ordered stream. No UI, files or inference on the audio thread.
@MainActor
final class MicrophoneCapture {
    private var engine:AVAudioEngine?
    private enum Packet:Sendable { case samples([Float]),unsupported }
    private var continuation:AsyncStream<Packet>.Continuation?
    private var collector:Task<AudioCaptureResult,Never>?
    private var installed=false
    private var generation=0
    private var permissionRequest:Task<Bool,Never>?

    func requestPermission() async -> Bool {
        if AVCaptureDevice.authorizationStatus(for:.audio) == .authorized { return true }
        if AVCaptureDevice.authorizationStatus(for:.audio) == .restricted { return false }
        if let permissionRequest { return await permissionRequest.value }
        // Keep the system request alive even when the user releases the hold chord.
        let request=Task { @MainActor in
            NSApp.activate(ignoringOtherApps:true)
            return await AVCaptureDevice.requestAccess(for:.audio)
        }
        permissionRequest=request
        let allowed=await request.value
        permissionRequest=nil
        return allowed
    }

    func start(levels:@escaping @MainActor @Sendable ([Float])->Void) async throws {
        generation += 1; let session=generation
        let allowed=await requestPermission()
        guard session==generation,!Task.isCancelled else { throw CancellationError() }
        guard allowed else { throw CaptureError.permission }
        // Recreate after consent and between recordings so device/permission changes are observed.
        let engine=AVAudioEngine(); self.engine=engine
        let input=engine.inputNode, format=input.outputFormat(forBus:0)
        guard format.sampleRate>0,format.channelCount>0 else { throw CaptureError.unavailable }
        let rate=format.sampleRate
        let (stream,continuation)=AsyncStream<Packet>.makeStream()
        self.continuation=continuation
        let began=ProcessInfo.processInfo.systemUptime
        collector=Task.detached {
            var audio:[Float]=[],envelope=AudioEnvelope(sampleRate:rate)
            var buffers=0,unsupported=0,pendingFrames=0
            let limit=Int(rate*30)
            for await chunk in stream {
                guard !Task.isCancelled else { break }
                guard case .samples(let samples)=chunk else { unsupported+=1; continue }
                buffers+=1
                let accepted=Array(samples.prefix(max(0,limit-audio.count)))
                audio.append(contentsOf:accepted); envelope.append(accepted)
                pendingFrames+=accepted.count
                if pendingFrames>=Int(rate*0.04) { pendingFrames=0; await levels(envelope.levels) }
            }
            return AudioCaptureResult(recording:PCMRecording(samples:audio,sampleRate:rate),elapsed:ProcessInfo.processInfo.systemUptime-began,receivedBuffers:buffers,unsupportedBuffers:unsupported)
        }
        input.installTap(onBus:0,bufferSize:1024,format:format) { buffer,_ in
            if let samples=PCMRecording.copyMonoSamples(from:buffer) { continuation.yield(.samples(samples)) }
            else { continuation.yield(.unsupported) }
        }
        installed=true
        do { engine.prepare(); try engine.start() }
        catch { _=await stop(); throw error }
    }
    func stop() async -> AudioCaptureResult {
        generation += 1
        if installed { engine?.inputNode.removeTap(onBus:0); installed=false }
        engine?.stop(); engine=nil; continuation?.finish(); continuation=nil
        let current=collector; collector=nil
        return await current?.value ?? AudioCaptureResult(recording:PCMRecording(samples:[],sampleRate:16_000),elapsed:0,receivedBuffers:0)
    }
    enum CaptureError:Error,LocalizedError {
        case permission,unavailable
        var errorDescription:String? { self == .permission ? "Allow microphone access in System Settings → Privacy & Security → Microphone.":"No microphone is available." }
    }
}
