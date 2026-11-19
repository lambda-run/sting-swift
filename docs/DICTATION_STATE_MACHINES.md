# Dictation state-machine audit

Scope: microphone permission, shortcut input, capture, transcription, cleanup, and insertion. This is not an audit of unrelated application features.

| Machine | Owner | States / transitions | Invariant |
| --- | --- | --- | --- |
| Shortcut | `DictationShortcutState` | Released → held → pending release → released | All three event sources sample current physical flags. Duplicate/stale samples do not create a new gesture; release needs 80 ms confirmation. |
| User session | `DictationSessionState` | Idle → starting → recording → stopping → transcribing → optional cleaning → delivering → idle; authorization and cancellation are separate paths | Every async result belongs to a generation. Release during startup requests finalization, not cancellation. Only explicit cancellation invalidates the destination. |
| Microphone permission | `MicrophoneCapture` | Not requested → system prompt → authorized / denied / restricted | Only authorized sessions attempt capture. The native helper can independently report a permissions failure. |
| Model preparation | `ParakeetTranscriber` / controller preparation task | Unloaded → loaded → warmed | Model objects stay on their actor; preparation does not start recording. |
| Input route | `MicrophoneInput` | Unconfigured → prepared → running → stopped; route change → retire → prepare | Default input is resolved at use. A replacement waits for retired resources; unavailable wireless input can fall back to built-in input. |
| Native helper | `MicrophoneWorker` | Launch → prepared reply → start reply / samples → stop reply → release / bounded emergency exit | One pending command, generation-filtered replies, bounded waits, orderly EOF release before forced termination. |
| Capture stream | `MicrophoneCapture` | Open → collecting → draining → result / discarded / overflow | Stop detaches its own collector before awaiting native stop. An old stop cannot steal a newer session's stream. |
| Recognition | `LiveTranscription` | Accepting → finishing → finished; cancelled / failed | Preview replacement is distinct from final text. Audio chunks commit once. Failures preserve available recognized text in a draft. |
| Cleanup | Controller / `DictationTextCleanup` | Skipped for short text → streaming → complete / original-text fallback | Cleanup has its own session phase; partial output is never pasted. |
| Destination | `DictationDestination` / `DictationPaste` | Captured → preview → restored → paste attempted → confirmed / draft fallback | Exactly one attempted external paste. Reacquire only before an attempt; preserve newer clipboard contents. |
| History | `DictationHistory` | Stage audio → finalize audio → publish JSON / discard | Saving history does not block text delivery or replace a newer session. |

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> starting: press
    starting --> starting: release / remember stop request
    starting --> recording: microphone ready
    recording --> stopping: release or remembered request
    stopping --> transcribing: capture drained
    transcribing --> cleaning: cleanup needed
    transcribing --> delivering: direct text
    cleaning --> delivering: cleaned or original text
    delivering --> idle: insertion confirmed or draft preserved
```

Cancellation invalidates the generation from any active phase. Invalid and stale transitions are rejected by the session state type.

## Defects addressed

- Delayed global modifier events previously competed with local events and polling. They could create additional press/release transitions. All sources now sample live flags, deduplicate through one shortcut state, and confirm release.
- Releasing during `starting` previously called `cancel()`, dropping the original target and any collected audio. It now queues a stop and finalizes after startup acknowledges.
- Capture stop previously read and cleared shared stream/collector properties after awaiting the input actor. It now detaches the current resources before the await.
- The old overlay could remain on its last recording/connecting presentation while final transcription ran. Stopping and transcription now have explicit progress presentations; waiting uses a spinner instead of a flat waveform that resembles active capture.
- Cleanup and delivery previously shared the transcribing phase. They are now explicit transitions with generation checks.

## Validation and limits

`DictationSessionStateTests` exercises release during startup, stale completions after cancellation, ordered cleanup/delivery, and duplicate/stale/transient shortcut samples. Existing live-transcription and insertion tests cover transcript retention and one-time delivery. Hardware-only stress results do not establish correctness of the controller, shortcut, or external editor.

The native CoreAudio start stall remains a separate observed failure. These state fixes must not be described as proof that its underlying system trigger is solved. Actual external editor compatibility still requires a live check.

## Diarization

Parakeet provides transcription. Speaker attribution is a separate stage. NVIDIA's [Nemotron 3 Diarization model](https://huggingface.co/nvidia/Nemotron-3-Diarization) supports streaming/offline speaker segments for up to eight speakers. Optional post-delivery analysis now runs in `sting-diarize`, saves speaker intervals and separately recognized segment text in history, and preserves the original inserted transcript. See [Voice](VOICE.md#speaker-diarization) for setup and limitations. It is not part of the low-latency insertion path.
