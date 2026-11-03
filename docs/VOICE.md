# Local dictation

Hold **Control + Option**, speak, then release. Sting shows a small floating waveform and inserts the transcript into the composer as a draft. Escape or the close icon cancels. The shortcut can be enabled/disabled through **Voice: Toggle Global Control–Option Shortcut** in the command palette. The current recording limit is 30 seconds.

The microphone is opened only after the chord has been held for 180 ms. macOS asks for microphone permission on first use. Modifier state is read from the OS every 50 ms; Sting does not install a global keystroke logger or request Accessibility access for dictation. This modifier-only shortcut can conflict with other Control–Option shortcuts; disable it in the palette when needed.

**Voice: Request Microphone Access** in the command palette asks macOS directly without requiring a held chord. The voice error panel also has Request Access and Open Settings actions. Releasing the keys does not cancel an in-flight system permission request. If macOS has already denied access, it may require a change in Privacy & Security instead of showing another prompt. Packaging includes the audio-input entitlement and microphone usage description. The live OS consent check remains pending; unit tests do not grant microphone permission.

## Ownership

```
OS modifier state → DictationController (@MainActor)
                        ↓
                  MicrophoneCapture (AVAudioEngine)
                        ↓ ordered, copied mono PCM buffers
                  AudioEnvelope (40 ms RMS/peak bins)
                        ↓                       ↓
                  custom Metal waveform    PCMRecording
                                                ↓
                                    SpeechTranscribing protocol
                                                ↓
                                    ParakeetTranscriber actor
                                                ↓
                                    editable composer draft
```

The waveform shows time, not frequency. Each bar is a 40 ms RMS/peak envelope, mapped logarithmically to display height. Its math is independent of microphone buffer size. FFT is unnecessary for this view; a later frequency-spectrum renderer would be a separate implementation.

The capture engine is created after authorization and recreated for each session. `copyMonoSamples` handles float32/float64/int16/int32 and both interleaved and planar channels; only copied mono values enter the collector. Start, record, stop and transcribe are separate states. A new recording cannot start while cleanup is pending, and callbacks from earlier sessions are ignored. If no buffers arrive within three seconds, capture stops with an input-device error. Empty, silent and very short captures do not load the speech model.

The regular voice surface is 300×52 points, near the bottom of the screen. Twenty real level bars appear during capture; transcription is a compact status line, without a fake waveform. Input and permission errors expand only enough to expose their recovery action.

Our Parakeet adapter uses Core ML directly: preprocessor → encoder → recurrent decoder/joint decision. Decoder state stays inside the actor. Capture copies samples into an ordered AsyncStream, which avoids sending AVAudioPCMBuffer objects between executors. The capture callback does no rendering, model inference, disk I/O or network I/O.

## Model assets

`python3 scripts/models/fetch-parakeet.py` installs the pinned FluidInference conversion of NVIDIA Parakeet TDT v3 into `.models/parakeet-v3`. No FluidAudio code/package is linked. Downloads are revision-pinned and large LFS files checked against their published SHA-256. The application accepts `STING_PARAKEET_MODELS` as a model-directory override; this checkout's app in `dist/` otherwise resolves the sibling `.models` directory. Weights are not bundled into the app.

The installer selects `Encoder_v2` (the corrected int8 export), Preprocessor, Decoder, JointDecision and the vocabulary. About 631 MB on disk. Source: https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml/tree/7dd20fe6b1797d35f5e3307e8b1732d9a178edfe . The model card's metadata declares CC-BY-4.0; its prose also mentions Apache 2.0. Preserve attribution and resolve that inconsistency before redistributing weights. The original model is NVIDIA's `nvidia/parakeet-tdt-0.6b-v3`.

## Validation and limitations

- Our CLI transcribed a generated recording of “Sting keeps my workspace connected.” exactly on this Mac.
- Unit tests cover fixed-time waveform bins, silence, invalid samples, resampling and missing weights.
- Opt-in integration test: set `STING_TEST_MODELS` and `STING_TEST_AUDIO`, then `make test`.
- CLI: `sting-transcribe MODEL_DIRECTORY AUDIO_FILE` uses the same adapter as the application.
- Greedy batch decoding, not live partial transcripts. Two independent 15-second chunks support the 30-second limit; a word spanning the boundary may be clipped. Overlapping chunks/stitching and longer sessions remain TODO.
- First model load may take time while Core ML compiles. The UI displays a transcribing state and can cancel between inference steps; a single Core ML prediction cannot be interrupted midway.
- The model is resident after first use. Lazy unloading/memory-pressure handling remains TODO.
- Current destination is Sting's draft composer, not typing into arbitrary applications.
