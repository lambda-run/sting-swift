# Local dictation

Hold **Control + Option** and speak into the focused text field. The microphone composer shows the waveform immediately, with revisable live text above it when available, including while another app is active. A small secondary-color microphone icon and device name sit below the waveform and update after route recovery. The recording composer has no buttons. Supported Sting editors show the same feedback inline instead. Release to finalize and insert the transcript once. Escape cancels. The shortcut can be enabled/disabled through **Voice: Toggle Global Control–Option Shortcut** in the command palette. There is no fixed session-duration cutoff.

Microphone setup runs on a dedicated actor without an artificial hold delay. macOS asks for microphone permission on first use. Modifier state is read from the OS every 50 ms; Sting does not install a global keystroke logger. Inserting into other applications requires Accessibility access. The first external dictation attempt requests it through macOS if missing; until enabled, the transcript opens as a Sting draft. This modifier-only shortcut can conflict with other Control–Option shortcuts; disable it in the palette when needed.

**Voice: Request Microphone Access** in the command palette asks macOS directly without requiring a held chord. The voice panel distinguishes unrequested, pending, denied and restricted permission. Enable microphone appears only before consent has been requested; denied access offers Open Settings instead of repeatedly asking macOS to reject another request. Permission transitions retain the same panel geometry and redraw before presentation. Releasing the keys does not cancel an in-flight system permission request. After granting access, hold the chord again to record. Packaging includes the audio-input entitlement and microphone usage description. The live OS consent check remains pending; unit tests do not grant microphone permission.

## Microphone and cleanup settings

Settings → Voice → Microphone offers **Automatic** and the current input devices. The list refreshes while Settings is open. A selected device is stored by its persistent Core Audio UID; it remains selected across reconnects. If that device is unavailable, Sting reports it rather than quietly recording another microphone.

Automatic resolves the system input to an AVAudioEngine in a disposable helper process. The engine retains Apple’s standard input/output configuration; it does not manually disable output I/O. An explicitly non-default input is bound before the engine starts. The earlier AVCaptureSession helper remains available for diagnostic comparisons. Before opening audio, Automatic checks the default endpoint’s activity: an inactive Bluetooth microphone falls back directly to the built-in input, so availability checks do not reclaim headphones playing on another device. An explicitly selected Bluetooth microphone is still honored. It also checks both missing callbacks and silent PCM. If the default input cannot start, it retries with the built-in microphone immediately. Input preparation does not record audio; silent-input detection happens only during a hold. If an input remains silent for 1.5 seconds, it tries the Mac's built-in microphone. This handles headphones that remain listed on the Mac after switching playback to an iPhone. The fallback stays in use across holds until the system route changes. This does not change macOS's input or output preferences. Selecting **MacBook Pro Microphone** explicitly avoids headphone handoffs altogether.

**Dictation cleanup** is off by default. When enabled, it only runs for transcripts of at least 150 whitespace-separated words. Shorter dictations are delivered directly without a model request or cleanup progress UI. **Luna Fast** uses `gpt-6-luna` with Fast processing; **Sol Ultrafast** uses `gpt-6.1-sol` with Ultrafast processing. Cleanup uses an existing OpenAI API connection or ChatGPT connection without changing the chat's selected model. It sends only the completed transcript, never audio or the surrounding editor, for the selected editing prompt. **Dictation prompt** offers **Clean up · keep my words** (the default, correcting grammar and punctuation while preserving wording and order), **Format & make concise** (trimming repetition and organizing paragraphs or lists), and **Custom instructions**. The custom instructions row opens a multiline editor with Save and Cancel; instructions are saved in settings and used only when Custom is selected. Blank custom instructions fall back to faithful cleanup. These prompt choices apply to either cleanup model and retain the 150-word threshold. During cleanup, the microphone composer streams the cumulative edited text and shows a smoothly animated progress bar and rotating spinner. Before tokens arrive, a small time-based estimate provides feedback (clearly shown as approximate); the output-length estimate then takes over smoothly. Reduced Motion uses direct updates without animation. The percentage estimates output length relative to the original transcript; it is capped at 95% until successful completion because cleanup can shorten or expand the text. Before the first output arrives, the original transcript remains visible with a loading indicator. Preview text is never inserted into the destination: only the completed result is committed. The concise prompt can organize distinct requests, observations and steps into bullets or numbered lists even when the speaker did not explicitly dictate a list, while preserving all substantive points. It preserves the original transcript if the service rejects the request, fails, returns no text, or takes longer than ten seconds. Access and usage charges depend on the connected account. No tools are supplied to this editing request.

Key release leaves a 250 ms capture tail for buffered audio and final syllables, and the final recognition window receives 250 ms of synthetic silence for right-hand context. Synthetic silence is not added to the history audio. Escape discards capture immediately. External dictation checks Accessibility access before recording; a separate Type into other apps row shows the live permission status and requests access or opens Accessibility settings. Failed field discovery or insertion keeps a draft and explains the fallback instead of silently claiming delivery.

## Ownership

```
OS modifier state → DictationController (@MainActor: UI/session generation)
                        ↓
                  MicrophoneCapture → MicrophoneInput actor → MicrophoneWorker
                                                ↓ private PCM/status pipes
                                 child --microphone-engine-helper (AVAudioEngine)
                        ↓ copied mono PCM via bounded AsyncThrowingStream
                  background collector
                        ├─ AudioEnvelope → Metal waveform
                        ├─ AudioRecordingFile actor → temporary CAF
                        └─ incremental PCM → LiveTranscription actor
                                                 ↓ serialized inference
                                         ParakeetTranscriber actor
                                                 ↓ revisable hypothesis
                                         live overlay (replacement)
                                                 ↓ final text, once
                                  original focused field / Sting draft
                                                 ↓
                              DictationHistory actor → utility I/O queue → JSON + AAC/M4A
```

The waveform shows time, not frequency. Each bar is a 40 ms RMS/peak envelope, mapped logarithmically to display height. Its math is independent of microphone buffer size. FFT is unnecessary for this view; a later frequency-spectrum renderer would be a separate implementation.

New or revised words in live dictation briefly use the active accent color, fading to their normal text color over 100 ms. Unchanged words retain their existing fade timing across updates. The effect applies to the microphone overlay (including streamed cleanup) and the inline Sting composer, and is disabled with Reduce Motion. Deleted words simply disappear. The flash never changes the transcript or its insertion behavior.

After authorization, a dedicated MicrophoneInput actor prepares the audio capture session in advance. Immediately before capture it rereads the system default input and output device IDs and replaces a prepared graph if either changed. Stopping retains the prepared session for fast reuse; recovery or a route change replaces it. Startup shows the name of the microphone being connected. The built-in fallback prepares independently alongside the default microphone without recording. An Automatic default gets a 200 ms startup budget; if it is not ready, Sting switches to the prepared fallback. The selected local/fallback device has an eight-second cold-initialization deadline; the 200 ms budget only chooses between devices. A stopped, configured capture session is retained between holds until the device or system route changes. A timed-out Automatic attempt retires its capture instance and tries the built-in input, remembering it while the system route stays unchanged. A stalled fallback or explicitly selected device reports an input error. Cancellation retires the capture instance immediately; delayed driver cleanup cannot keep the composer busy or deliver into a newer session. Startup failures retain their error in the panel and diagnostics. The compact error panel names the attempted input, offers Input settings, and offers Try again to reprepare input and return to the hold-to-speak prompt. Preparation never starts recording. Device negotiation and input startup stay off the UI actor; an external focused-field lookup is bounded to 120 ms. `copyMonoSamples` handles float32/float64/int16/int32 and both interleaved and planar channels; only copied mono values enter the collector. Start, record, stop and transcribe are separate states. A new recording cannot start while cleanup is pending, and callbacks from earlier sessions are ignored. While recording, a 250 ms watchdog checks route changes and input health. Recovery keeps the recording stream open, retries transient route failures, and bounds repeated stalls before reporting an input-device error. Empty, silent and very short captures do not load the speech model.

When a Sting composer owns focus, revisable text and the waveform appear inline in that composer. When another app has an editable text field focused, or Apple Terminal has its terminal text area focused, Sting leaves that app focused and keeps its window hidden; release inserts the final transcript. With no editable target, the microphone composer appears near the bottom of the screen at 400×88 logical points. The microphone composer is 400 points wide and grows to show up to eight lines of live text in the secondary theme color above the waveform, keeping its bottom center fixed. Longer transcripts show their most recent eight lines. Permission and input cards separate their heading, wrapped explanation and action buttons. Popup windows grow with the text-size setting, preserving their logical layout and full-resolution rendering; native checks cover 75%, 100%, 150% and 200%.

Our Parakeet adapter uses Core ML directly: preprocessor → encoder → recurrent decoder/joint decision. Decoder state stays inside the actor. Capture copies samples into an ordered `AsyncThrowingStream`, which avoids sending AVAudioPCMBuffer objects between executors. The queue holds at most 256 packets; overflow finishes the stream with an explicit failure and prevents delivery of a truncated recording as a successful transcript. The capture callback does no rendering, model inference, disk I/O or network I/O.

The default compute policy allows CPU/Neural Engine execution for `Encoder_v2` and CPU execution for the preprocessor, decoder and joint decision. Core ML chooses actual placement within those allowed units. This replaces the previous CPU/GPU policy, whose encoder dominated measured latency on this Mac. Voice Lab retains the previous policy for comparison and can record per-stage timing; production profiling is off by default.

The background collector sends PCM incrementally to `AudioRecordingFile`, an actor that writes a private temporary CAF file. The collector retains only a one-second health sample and pending preview audio, rather than the entire session. The recording file and live transcription have separate lifetimes: release closes capture, drains inference and then delivers the final transcript. History encoding runs separately from the UI: native AVFoundation reads bounded PCM chunks and writes AAC into an M4A container on a serial utility queue. The temporary capture CAF remains available until encoding succeeds. Cancellation discards the temporary recording and prevents final insertion. A history recording is not automatically attached to a message.

## Model assets

### Hands-free meeting recording

Hold Control–Option for ordinary dictation. Release keeps the microphone recording
for 600 ms to catch the end of the sentence. Press the chord again within 350 ms
of release to latch the same recording into **meeting mode**; releasing the keys
then leaves recording running. A later chord press or **Stop recording** ends
meeting mode with the same 600 ms tail. Escape cancels. A transient release under
20 ms is treated as key bounce, and a later press during the tail resumes normal
hold-to-talk without enabling meeting mode.

Startup restoration and background speaker/title updates synchronize saved meetings without
opening a tab, selecting a chat, or activating a window. Only starting a recording or
explicitly opening a saved meeting presents its conversation. Closing a meeting keeps it
closed when later analysis or naming results arrive; Quit cancels pending meeting opens.

Meeting mode uses the existing Sting workspace conversation view. Saved meetings
contain one message per speaker turn, with a participant header, timestamp range,
and the existing audio attachment player underneath. Each player uses a local
clip containing only that turn. The conversation updates as speaker analysis and
title/name suggestions complete; it does not create a separate transcript window. It does not paste into the
previously focused external app. After stopping, Sting saves the original transcript and audio,
then runs local Nemotron speaker analysis regardless of the ordinary dictation
speaker setting. The recording overlay shows elapsed time; speaker labels are pending until
local analysis after Stop. The helper publishes timestamped speaker intervals
before rerecognizing their text, so labels become visible while that pass runs.
The workspace conversation shows timestamp ranges and speaker turns. Use the shared chat text selection and copy controls. The history JSON and original
audio remain the source of truth. Use
**Workspace → Meetings…** to browse saved recordings in columns: Title, Speakers,
Duration, Recorded, and Status. Open a row to view the transcript and edit its title
and names. Titles initially use the opening transcript words; model suggestions can
refine them. Confirmed titles survive later model passes.

After local analysis, meeting mode requests a title and speaker-name suggestions
from the currently selected connected model, using only the speaker-labeled
transcript text. No audio is uploaded. Without a connected model, the local transcript still works.
Suggested titles and names are saved as metadata. Names
remain guesses (shown with `?`) with confidence and evidence; evidence and confidence remain in the saved JSON. Click a speaker header to edit and confirm their name across all turns.
Clearing a name restores its guess or generic speaker label. Edits are persisted in
history JSON, and later suggestion passes preserve confirmed names. Unknown voices
remain numbered; speaker IDs are scoped to one recording. Model failures do not
remove the saved transcript or local diarization. Existing JSON remains readable.

### Speaker diarization

Enable **Settings → Voice → Identify speakers in recordings** to enrich saved
dictations after text delivery. It is off by default. Install the pinned local
weights with `python3 scripts/models/fetch-nemotron.py` and build normally;
`scripts/build.sh` bundles the `sting-diarize` helper. `STING_NEMOTRON_MODELS`
overrides `.models/nemotron-3`. The installer verifies file sizes and published
LFS SHA-256 or Git blob hashes. It can reuse the earlier experiment with
`--cache .build/nemotron-trial/models --offline`.

The helper uses Nemotron 3 fast32 with CPU/Neural Engine allowed, then Parakeet
with its GPU encoder / CPU decoder policy to transcribe each detected speaker
interval without waiting on Neural Engine compilation. It reads saved 16 kHz audio in
bounded chunks. No audio is uploaded and no model is downloaded by the app.
Core ML chooses actual hardware placement. Jobs run serially in a disposable
process, with at most three queued/running recordings and a ten-minute job
deadline. Shutdown cancels the queue and terminates the active helper.

History JSON retains the original `text` and adds optional `diarization` with
`status` (`pending`, `complete`, `failed`), `segments`, and an optional `error`.
Meeting entries also store `meeting` metadata with fallback, suggested, and
confirmed titles. Optional `diarization.identities` records keep suggested names,
confidence, evidence segment indices, and confirmed names separate from speaker IDs.
Each segment has a zero-based `speaker`, `start`/`end` seconds and separately
recognized `text`. Speaker 0 is displayed conceptually as Speaker 1. Indices
are local to a recording; they are not identities learned from spoken names.
Overlapping intervals are preserved, but rerecognizing mixed speech does not
separate overlapping voices. The labels are estimates and are not substituted
into the text inserted into another app. Missing models, queue limits and
inference failures are recorded explicitly; the original transcript survives.
Old history without this field remains readable. Late results cannot recreate
deleted history entries. Interrupted application runs can leave `pending`
metadata; there is no automatic retry of old recordings.

`python3 scripts/models/fetch-parakeet.py` installs the pinned FluidInference conversion of NVIDIA Parakeet TDT v3 into `.models/parakeet-v3`. The dictation adapter uses Core ML directly; the separate diarization helper links the pinned FluidAudio runtime with the Diarizer trait. Downloads are revision-pinned and large LFS files checked against their published SHA-256. The application accepts `STING_PARAKEET_MODELS` as a model-directory override; this checkout's app in `dist/` otherwise resolves the sibling `.models` directory. Weights are not bundled into the app.

The installer selects `Encoder_v2` (the corrected int8 export), Preprocessor, Decoder, JointDecision and the vocabulary. About 631 MB on disk. Source: https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml/tree/7dd20fe6b1797d35f5e3307e8b1732d9a178edfe . The model card's metadata declares CC-BY-4.0; its prose also mentions Apache 2.0. Preserve attribution and resolve that inconsistency before redistributing weights. The original model is NVIDIA's `nvidia/parakeet-tdt-0.6b-v3`.

## Validation and limitations

- `zsh scripts/dev.sh check dictation-paste` checks Terminal target classification, terminal echo confirmation, secure/read-only exclusions, control-character filtering, both focus guards, delayed clipboard restoration with multiple items/formats, back-to-back dictation, preservation of newer user copies and dispatch failure. It uses a private native pasteboard and an injected event sender; it does not establish live compatibility with any external app. The November 6 regression checks and three existing dictation insertion tests pass; the desktop automation tool blocks direct Terminal interaction, so physical Terminal acceptance remains pending.
- Our CLI transcribed a generated recording of “Sting keeps my workspace connected.” exactly on this Mac.
- Unit tests cover fixed-time waveform bins, silence, invalid samples, resampling and missing weights.
- Opt-in integration test: set `STING_TEST_MODELS` and `STING_TEST_AUDIO`, then `make test`.
- CLI: `sting-transcribe MODEL_DIRECTORY AUDIO_FILE` uses the same adapter as the application.
- Preview audio is offered every 0.2 seconds, subject to inference speed. When the global shortcut is enabled and microphone access is already authorized, model loading, a warmup run and stopped input-graph preparation begin in advance. The uncommitted hypothesis replaces itself; committed 10-second chunks are consumed once. This is repeated batch inference, not a streaming-native decoder. Words crossing chunk boundaries may still be clipped; overlap/stitching remains TODO.
- A 120-second unprocessed-audio backlog limit bounds memory and reports failure instead of silently dropping samples. It is not a recording time limit. The Parakeet adapter itself also processes long input in bounded model windows.
- If final inference fails or capture overflows after a preview was recognized, the latest recognized words are recovered into an unsent Sting draft. The notice explains that the draft may be incomplete; partial text is never inserted into the original target as a successful final transcript. Escape discards recovery text, and a failed session with no recognized words does not invent a draft. These recovery paths still need a physical microphone walkthrough.
- Irrecoverable transcription input errors now stop capture instead of leaving it listening until key release. A failure during startup is handled as soon as startup completes. Failed sessions report the same error on later audio offers; invalid/resampling input cannot silently disappear from a successful final transcript. Preview inference may still retry transient failures; the physical overload/recovery interaction remains to be accepted.
- Native and external insertion share `DictationInsertion` word-boundary and punctuation handling. Dictating between existing words adds the needed separators instead of joining words together; replacing a selection still replaces that selection once. External app compatibility remains a live acceptance check.
- First model load may take time while Core ML compiles; prewarming moves that work ahead of dictation when permission is already granted. In the November 9 Voice Lab compute experiment on this Mac, the previous CPU/GPU policy took 1,097 ms median across five warm predictions and the CPU/Neural Engine encoder policy took 81 ms, with matching transcripts at all six tested audio lengths. Initial preparation took 17.6 seconds for the latter policy in that experiment; cache state affects startup. A real-time optimized replay produced first text at 620 ms and finalized 304 ms after stop. A subsequent physical-microphone screenshot showed first text at 496 ms. These are fixture/demo observations, not guaranteed word latency or a complete production microphone acceptance test. Details and reproduction commands are in `scripts/demos/voice-lab/README.md`. The waveform stays visible and the session can cancel between inference steps; a single Core ML prediction cannot be interrupted midway.
- The model is resident after first use. Lazy unloading/memory-pressure handling remains TODO.
- The destination is captured before showing the overlay. Final text replaces the selection in that editable field if it still has focus. If no insertion was attempted and the target is unavailable, Sting reacquires the current editable field and tries it before opening a draft. An attempted but unconfirmed paste is never repeated, avoiding duplicate text. Frontmost-application identity determines focus, including chat clients such as Codex and ChatGPT. A focused chat text area may accept keyboard Paste even without writable AXValue/AXSelectedText, so those attributes are not required for the known chat clients. Secure fields, explicit AXReadOnly=true, and non-text web containers stay excluded. Delivery-time reacquisition gets a 500 ms Accessibility messaging limit, while initial capture keeps its 120 ms limit. External editors receive a targeted Command-V, and success requires their Accessibility value to confirm the complete replacement, allowing whitespace normalization or a new complete occurrence when the editor changes surrounding text. Partial pastes and text already present do not count as delivery. Apple Terminal is a separate target: its text area represents the terminal screen, so neither a writable Accessibility value nor an editor selection range is required. Terminal receives the transcript through targeted Command-V without deriving word spacing from scrollback; success requires newly echoed text. Line breaks and control characters become spaces, and Sting never sends Return. Secure fields, disabled controls, ordinary read-only documents and Secure Keyboard Entry remain excluded. Paste temporarily puts the transcript on the clipboard and restores all saved items/formats after confirmed delivery or a three-second timeout, preserving any newer user copy. A failed delivery or changed focus opens the transcript as a Sting draft; posting the event alone is not treated as success. Terminal echo checks are conservative and may fall back when wrapping or scrollback changes prevent confirmation. Compatibility still needs a live check in the intended app. Partial hypotheses do not mutate another application. A focused Sting composer previews against an immutable copy of its initial draft and selection: each new hypothesis replaces that preview. At release/cancel, the original draft is restored; finalization then inserts the completed utterance exactly once. If focus or draft identity changes, preview stops.
- Completed transcripts are written once to `~/Library/Application Support/Sting/dictation/<UUID>.json` (or the selected data directory). Files carry schema version, ID, creation time, duration, final text and an optional `audioFile` basename. New companion recordings use native AAC in `<UUID>.m4a`, with AVFoundation selecting a supported bitrate rather than a fixed bitrate; they preserve the capture sample rate and channel count. Final text is delivered before asynchronous history encoding, so saving a recording does not block the next utterance. History is saved quietly and is never automatically attached to a chat. CAF is temporary capture storage, not the new history format. Existing JSON entries referencing CAF remain readable. `DictationHistory.audioURL(for:)` resolves either format from metadata; callers must not guess an extension. `discardAudio` can explicitly remove a companion while preserving its transcript. The history directory uses 0700 permissions and JSON/audio files use 0600.
- AAC is encoded to a hidden staging file and finalized before it is renamed; JSON is published last. Failed encoding removes staged output. Cancellation is checked between chunks and at commit, and cancellation racing completion removes the undelivered entry and companion. Discard operations tolerate already-removed audio/entries. A history-write failure is reported, and the caller retains responsibility for its temporary capture. Cleanup can still fail at the filesystem boundary; retention limits and startup orphan-file reconciliation remain TODO.
- Eleven focused history/live-transcription checks pass. Regression cases cover hypothesis replacement, 35-second sessions, cancellation, backlog failure, private transcript history and companion-audio survival after temporary-file removal. A two-second 16 kHz recording decodes to 32,000 frames and its M4A occupies 26,539 bytes; this single fixture does not establish a fixed bitrate. History tests inspect the AAC format, decode the saved recording to check duration and signal, compare encoded size against PCM, and cover legacy CAF metadata, idempotent discard and failed/cancelled save cleanup. These checks do not establish physical microphone quality, external-field insertion or the complete permission/rapid-restart flow. Those still require an unlocked desktop check, including uninterrupted speech longer than 45 seconds and words spoken across 10-second chunk boundaries.

Startup diagnostics record hold-to-overlay, microphone-ready and first-sample timing without recording audio contents. The November 5 actor/startup changes still require physical cold/warm microphone measurements; model inference timing does not establish capture startup latency.

Closing the composer saves its text and attachment references to local message history and clears the draft. Use History in the composer or press Up Arrow in an empty composer to restore a previous message; repeated Up at the start walks older entries. Successfully submitted messages are also saved. Background hiding preserves an active draft.

The November 9 native-capture comparison reproduced a stalled AudioOutputUnitStart on the built-in microphone, even though initialization completed in 0.2 seconds. AVCaptureSession delivered audio successfully on the same device. Production now uses an explicitly selected capture-session input and copies PCM from its serial delegate queue. A production-bridge capture check started in 1.44 seconds, received 47 buffers and stopped cleanly; audio was discarded. This verifies built-in capture, not the complete AirPods/iPhone handoff.

Microphone diagnostics now record each native stage: device resolution, input creation, session configuration, start-running, first PCM buffer, runtime error and stop. Controller logs include the hold ID, attempted device, elapsed startup time and whether samples reached the UI before a timeout. No transcript or audio samples are logged. The November 9 failure log is exported to `dist/diagnostics/microphone-2026-11-09.log`; earlier success in a standalone capture probe does not establish that the in-app startup issue is resolved.

The first instrumented in-app failure showed device resolution taking 3.72 seconds and configuration completing at 3.85 seconds, after the old two-second watchdog had already cancelled the hold. The selected-device deadline now allows cold discovery to finish, and successful holds retain their prepared session.

Cancellation invalidates the capture stream immediately and queues teardown on the same microphone actor. Same-device retries wait for that teardown instead of creating overlapping native capture sessions. Different-device fallback remains independent. This addresses the overlapping retry pattern seen in the November 9 logs; microphone recovery after that system-level stall still requires live verification.

## End-to-end microphone lifecycle review

The user-session and shortcut state audit is maintained in [DICTATION_STATE_MACHINES.md](DICTATION_STATE_MACHINES.md). It documents transition ownership, release-during-startup behavior, collector isolation and delivery invariants.

Normal shortcut release keeps capture open for 250 ms before stopping. The native stop path keeps accepting PCM until the capture session has stopped and its delegate queue has drained; only then does it reject later callbacks and acknowledge stop. The parent closes the transcription stream after that acknowledgement. Previously the accepting flag was cleared before draining, silently dropping the final queued buffers despite the release delay. `zsh scripts/dev.sh check microphone-tail` exercises both in-flight and queued PCM through the real native delegate; it fails with the former stop order and passes with the corrected order. Escape/cancellation still discards immediately.

The freeze sample in `dist/diagnostics/microphone-ui-freeze.sample.txt` shows the main thread blocked in AVCaptureSession’s termination observer while a background thread waits inside native audio startup. Moving native calls to an actor did not isolate that framework-owned shutdown path.

Native capture runs through the private `--microphone-engine-helper` entry point of the signed Sting executable. It loads no workspace or model and creates no windows. The main app exchanges bounded binary status/PCM messages over private pipes; it never creates an AVCaptureSession. Preparation and startup have cancellable deadlines. Stop drains queued audio and waits at most 750 ms. Helper retirement closes its command pipe and keeps draining output while the native owner stops and releases the session; only a helper still running after one second is force-terminated. A same-worker retry waits for that retirement, and application termination awaits capture shutdown. Implicit worker destruction uses the same release path. Generation checks reject stale replies, and parent exit allows one second for orderly EOF cleanup before its emergency exit.

`MicrophoneWireTests` checks fragmented messages, payload bounds and malformed frames. `scripts/checks/check-microphone-worker.swift` exercises the production worker against fake child processes: normal capture/reuse, a cancelled hung startup, a hung shutdown and unexpected child exit. These checks validate isolation/recovery; physical capture, headphone switching and external insertion remain separate acceptance checks.

After the November 9 audio-service reset, the signed helper passed a physical MacBook Pro microphone test: preparation took 502 ms, first startup completed at 672 ms, 18,944 samples arrived, stop took 11 ms, and warm restart took 55 ms. The worker shut down cleanly and the updated GUI reopened with a separate prepared helper. This verifies physical capture/start/stop/reuse after reset; it does not yet establish headphone handoff, long-running stability, or external text insertion.

The subsequent recurrence is not resolved by helper isolation. `dist/diagnostics/microphone-native-start-stall.sample.txt` captures the helper waiting in `HALB_IOThread::StartAndWaitForState` beneath `AudioDeviceStart`, and `microphone-recurrence.log` records both failed starts and successful external insertion. Standalone capture also timed out after the GUI had quit. Another audio-service reset restored twelve consecutive capture/stop cycles and four more cycles after a fresh helper waited idle for fifteen seconds. This establishes temporary recovery, not a lasting fix for the native startup stall.

The follow-up lifecycle audit found forced termination on healthy helper retirement and bundle replacement while a parent process was still running. Retirement now releases normally before its bounded emergency fallback, including implicit destruction; the installer asks the existing app to quit and waits for its helpers before swapping bundles. If the app does not finish quitting, installation stops without replacing it. This avoids an old parent launching a newly signed helper from the replacement path. During hot replacement, native logs reported AVFoundation error -11852 (microphone authorization denied); a clean relaunch cleared that rejection without restarting the audio service.

For bounded automatic reproduction, run `python3 scripts/checks/stress-microphone.py --device-id DEVICE_ID --seconds 180`. It uses the installed signed helper without rebuilding or opening a workspace. Each cycle covers capture, stop, idle reuse, overlapping clients, handoff, cancellation during startup, orderly release and fresh restart. Audio frames are counted and immediately discarded. The runner stops on the first failed startup, missing audio, malformed reply or failed release; it also stops at the time/cycle limit, on Ctrl-C, when its reported STOP file appears, or when the installed executable changes. It captures live helper thread samples and recent audio-service logs before failed-helper cleanup. Only processes it launched are terminated; it never restarts the system audio service. `--self-test` validates the runner's failure and stop paths without opening a microphone. The test exercises native capture, not ChatGPT's internal dictation implementation.

Add `--start-timeout 1.5` to stop and capture a slow startup before the normal five-second threshold. Each run writes its own `report.json` with operation timings, counts and a completion reason. Existing reports are never overwritten. To stop an active run, press Ctrl-C or create the reported `STOP` file. A time-limit stop is not reported as an audio failure.

`scripts/checks/check-microphone-lifecycle.swift` is an opt-in physical test: twenty seconds of capture, fifteen seconds idle, warm reuse, and ten start/cancel/retire/fresh-start cycles. It passed on the updated release path without an audio-service restart. The fake-worker check also verifies that explicit shutdown and dropping a worker reach its EOF cleanup instead of force-killing it, while genuinely hung children remain bounded. Forty short abort/restart probes against the old path did not reproduce the original global stall; these changes fix concrete lifecycle defects but do not establish the sole cause of every observed native stall.

### Shared-audio startup investigation

On November 9, a read-only `coreaudiod` sample captured `HALS_IOContext_Legacy_Impl::BlockStartOnTapStart` waiting on a tap. Failed microphone helpers were waiting inside hardware start before PCM reached Parakeet. This points to shared audio startup, but does not prove tap ownership or which client caused it. Public Core Audio inventory cannot enumerate another client's private tap. A `system-audio-spectrum` client was present; correlation is not causation.

Both capture-session and experimental audio-engine helpers reproduced a stall after 30 seconds prepared idle. The experimental engine now also permits comparison with normal AVAudioEngine HAL flags and automatic graph preparation, matching Voice Lab more closely. After recovery, both normal-engine and production capture-session comparisons passed five starts with two 30-second idle waits. Those passing comparisons alone did not establish a backend fix. A subsequent actual Sting shortcut attempt stalled for eight seconds using AVCaptureSession; immediately afterward the standard AVAudioEngine helper passed five starts (maximum 201.4 ms) without an audio-service restart. Production now uses the standard engine path, retaining isolation and bounded cancellation. This is a tested mitigation whose cross-app root cause remains under investigation. Evidence and comparison results: `dist/diagnostics/audio-tap-investigation/README.md` and adjacent `*-idle` / `*-comparison` reports. No audio-service restart was performed.

`MicrophoneWorker` now automatically samples its owned helper when a start takes more than one second. Sampling is cancelled when startup completes; it never samples or terminates another app. Files are stored under `~/Library/Application Support/Sting/diagnostics/microphone/` and contain stacks rather than speech. The native callback-draining regression, worker cancellation/EOF lifecycle check, and stress-runner self tests pass.

Non-default microphone binding configures the engine's HAL unit for input-only IO before setting `CurrentDevice`. This allows a selected input-only device (including the built-in microphone when another input is the system default) to bind without requiring an output stream. The default-input path retains AVAudioEngine's normal flags. The headless `microphone-startup` check covers property order, untouched default routing, and failure propagation at each configuration step; physical non-default capture still requires separate acceptance testing. This addresses device binding, not the separate shared-audio startup stall. The ordering follows Apple's [HAL input setup](https://developer.apple.com/library/archive/technotes/tn2091/).

Apple references: [AVAudioEngine.start](https://developer.apple.com/documentation/avfaudio/avaudioengine/start()) starts hardware via input/output nodes and automatically prepares after stop; [Core Audio taps](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps) capture outgoing process audio. These process taps are distinct from an AVAudioNode recording tap.

### Cleanup latency bounds

Luna Fast cleanup now explicitly uses reasoning effort `none`; Sol Ultrafast retains `low`. On a synthetic transcript, the live Luna comparison measured 1.880 s to first text / 4.215 s completion with low effort, and 1.559 s / 3.780 s with none. These are individual measurements, not guaranteed latency.

Cleanup abandons a response after three seconds without first visible text, two seconds without another visible text chunk, or eight seconds total. Status/usage messages do not keep it alive. Partial output never replaces the original transcript: failure still uses the existing original-text insertion path. Eleven cleanup tests cover these boundaries and cancellation. See `dist/diagnostics/cleanup-latency/README.md`.

### Live meeting latency and continuous playback

Meeting mode publishes the ongoing transcript into its workspace conversation
while recording. A persistent `sting-diarize --live` helper consumes 16 kHz mono
Float32 audio through a disk-backed queue, retaining its Nemotron speaker state.
Speaker labels remain provisional; name inference runs at most once per 20 seconds
of captured audio when new recognized turns are available. Final analysis uses
the same stream and saves the result with the recording's stable ID.

The fast32 preset has 2.88 seconds of acoustic lookahead (2.56 seconds of new audio
per model call). UI publishing is coalesced at 300 ms and helper output checked at
100 ms. These are configuration values, not an end-to-end latency guarantee.
Model loading, transcription, input backlog, and provider naming latency add to
that delay. The meeting status message displays measured model-load, diarization,
transcription and elapsed times, update count, processing/audio ratio, and current
seconds behind capture. The same timing fields are retained in the JSON.

Clicking Play on a meeting turn plays that clip and then subsequent turns in
conversation order. Pause pauses the sequence; closing the window stops it.
Overlapping recorded turns remain mixed recordings; sequential playback can repeat
the overlapped interval. Meeting audio cards use a compact waveform row without
repeating the speaker name. Durations below ten seconds include tenths instead
of truncating sub-second clips to `0:00`.
