# Local dictation

Hold **Control + Option** and speak into the focused text field. Sting waits 200 ms before starting so other shortcuts can take precedence. Another key press during that window cancels the pending action, even if you have already released Control and Option. The microphone composer shows the waveform once recording starts, with revisable live text above it when available, including while another app is active. A small secondary-color microphone icon and device name sit below the waveform and update after route recovery. The recording composer has no buttons. Supported Sting editors show the same feedback inline instead. Release to finalize and insert the transcript once. Escape cancels. The shortcut can be enabled/disabled through **Voice: Toggle Global Control–Option Shortcut** in the command palette. There is no fixed session-duration cutoff.

Microphone setup runs on a dedicated actor. macOS asks for microphone permission on first use. Sting checks modifier state every 50 ms and uses keyboard events and the system key-press count to cancel pending shortcuts. The shortcut uses no typed characters. Inserting into other apps requires Accessibility and permission to send typing events. If access is missing, the transcript opens as a Sting draft and the dictation pop-up offers **Open Settings** and **Check Access**.

**Voice: Request Microphone Access** in the command palette asks macOS directly without requiring a held chord. The voice panel distinguishes unrequested, pending, denied and restricted permission. Enable microphone appears only before consent has been requested; denied access offers Open Settings instead of repeatedly asking macOS to reject another request. Permission transitions retain the same panel geometry and redraw before presentation. Releasing the keys does not cancel an in-flight system permission request. After granting access, hold the chord again to record. Packaging includes the audio-input entitlement and microphone usage description. The live OS consent check remains pending; unit tests do not grant microphone permission.

## Microphone and cleanup settings

Settings → Voice → Microphone offers **Automatic** and the current input devices. The list refreshes while Settings is open. A selected device is stored by its persistent Core Audio UID; it remains selected across reconnects. If that device is unavailable, Sting reports it rather than quietly recording another microphone.

Automatic resolves the system input to an AVAudioEngine in a disposable helper process. The engine retains Apple’s standard input/output configuration; it does not manually disable output I/O. An explicitly non-default input is bound before the engine starts. The earlier AVCaptureSession helper remains available for diagnostic comparisons. Before opening audio, Automatic checks the default endpoint’s activity: an inactive Bluetooth microphone falls back directly to the built-in input, so availability checks do not reclaim headphones playing on another device. An explicitly selected Bluetooth microphone is still honored. It also checks both missing callbacks and silent PCM. If the default input cannot start, it retries with the built-in microphone immediately. Input preparation does not record audio; silent-input detection happens only during a hold. If an input remains silent for 1.5 seconds, it tries the Mac's built-in microphone. This handles headphones that remain listed on the Mac after switching playback to an iPhone. The fallback stays in use across holds until the system route changes. This does not change macOS's input or output preferences. Selecting **MacBook Pro Microphone** explicitly avoids headphone handoffs altogether.

**Dictation cleanup** is off by default. When enabled, it only runs for transcripts of at least 150 whitespace-separated words. Shorter dictations are delivered directly without a model request or cleanup progress UI. **Luna Fast** uses `gpt-6-luna` with Fast processing; **Sol Ultrafast** uses `gpt-6.1-sol` with Ultrafast processing. Cleanup uses an existing OpenAI API connection or ChatGPT connection without changing the chat's selected model. It sends only the completed transcript, never audio or the surrounding editor, for the selected editing prompt. **Dictation prompt** offers **Clean up · keep my words** (the default, correcting grammar and punctuation while preserving wording and order), **Format & make concise** (trimming repetition and organizing paragraphs or lists), and **Custom instructions**. The custom instructions row opens a multiline editor with Save and Cancel; instructions are saved in settings and used only when Custom is selected. Blank custom instructions fall back to faithful cleanup. These prompt choices apply to either cleanup model and retain the 150-word threshold. During cleanup, the microphone composer streams the cumulative edited text and shows a smoothly animated progress bar and rotating spinner. Before tokens arrive, a small time-based estimate provides feedback (clearly shown as approximate); the output-length estimate then takes over smoothly. Reduced Motion uses direct updates without animation. The percentage estimates output length relative to the original transcript; it is capped at 95% until successful completion because cleanup can shorten or expand the text. Before the first output arrives, the original transcript remains visible with a loading indicator. Preview text is never inserted into the destination: only the completed result is committed. The concise prompt can organize distinct requests, observations and steps into bullets or numbered lists even when the speaker did not explicitly dictate a list, while preserving all substantive points. It preserves the original transcript if the service rejects the request, fails, returns no text, or takes longer than ten seconds. Access and usage charges depend on the connected account. No tools are supplied to this editing request.

Key release keeps capturing real audio for one second to catch final syllables. The final recognition window receives 250 ms of synthetic silence for right-hand context, including when the recording ends at a full chunk boundary. History audio contains only the recorded sound. Escape discards capture immediately. External dictation checks both permissions before capturing the target and again before inserting. **Type into other apps** in settings opens the permission pop-up and can request access. The pop-up refreshes while visible. Failed field discovery or insertion keeps a draft and reports the issue.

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
for one second to catch the end of the sentence. Press the chord again within 350 ms
of release to latch the same recording into **meeting mode**; releasing the keys
then leaves recording running. A later chord press or **Stop recording** ends
meeting mode with a 600 ms tail. Escape cancels ordinary dictation. A transient release under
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
and names. **Resume recording** in the transcript or the Meetings list appends audio
and text to the same meeting. If the microphone stops responding, Sting saves the
captured portion and shows why the recording ended. Live transcription can fall behind
while audio keeps recording. Titles initially use the opening transcript words; model suggestions can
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

## Validation and limits

- Run `sting-transcribe MODEL_DIRECTORY AUDIO_FILE` to exercise the same
  transcription adapter as the app. Set `STING_TEST_MODELS` and
  `STING_TEST_AUDIO` to enable the model integration tests.
- Run `zsh scripts/dev.sh check dictation-paste` for isolated insertion tests.
  Microphone capture and delivery to another app require a physical check.
- Live dictation uses repeated inference on bounded audio chunks. Audio at
  chunk boundaries may need extra review. The 120-second backlog limit applies
  to unprocessed audio.
- Sting releases the dictation model after 60 seconds without inference.
  Loading the model can add latency after idle.
- When finalization fails after a partial transcript, Sting can recover the
  recognized words into an unsent draft. A failed external paste can also fall
  back to a Sting draft. Escape cancels dictation.
- Completed transcripts are stored under `dictation/` within Sting’s data
  directory. Companion recordings use AAC in M4A files. Existing CAF
  recordings remain readable.

The [dictation state machines](DICTATION_STATE_MACHINES.md) describe lifecycle
and delivery behavior. The [archived voice notes](archive/VOICE-2026-12-04.md)
include the microphone investigations and historical measurements.

### Cleanup timeouts

Cleanup stops after three seconds without initial text, two seconds without
another text chunk, or eight seconds total. If cleanup fails, Sting keeps the
original transcript for delivery.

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
