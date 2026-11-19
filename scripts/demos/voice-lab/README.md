# Voice Lab

A standalone macOS 26+ comparison app. It builds the current `StingSpeech` sources into its own library and never opens Sting, changes its settings, installs global shortcuts, or inserts text into another app.

```sh
zsh scripts/demos/voice-lab/build.sh
open 'dist/Voice Lab.app'
```

Choose **Side by side**, **Apple only**, or **Parakeet only**. **Start recording** prepares every selected engine, installs missing Apple en-US speech assets, then requests microphone access and begins capture. If a selected engine fails, recording does not start. **Prepare / warm engines** explicitly preheats models without opening the microphone; use it before a warm-path measurement. Stop finalizes both engines. Cancel discards the run. Runs are limited to 120 seconds.

Apple receives small packets in the audio format negotiated with `SpeechAnalyzer` (including int16 PCM). Parakeet uses the production `LiveTranscription` and `ParakeetTranscriber`, with 200 ms offers in the optimized preset, 500 ms offers in the previous preset, and 10-second chunk commits. Capture uses a dedicated actor and retains the stopped audio graph between runs; it is a lab capture path, not the production desktop capture implementation. Both engines receive the same source audio, with stateful resampling. The waveform uses the production envelope math.

The waterfall records preparation, permission checking, microphone startup through the first buffer, capture, Apple streaming, Parakeet's initial batch wait, every Parakeet inference call, text changes, and finalization. Apple inference internals are opaque: its streaming bar is session wall time, not measured compute time. First-audio-to-text includes silence and the time required to speak a recognizable word. It does not measure per-word latency. Stop-to-final includes draining queued work. Setup begins at the Start click; asset downloads and permission prompts are not excluded. A new process is not necessarily an OS/model-cache cold start. Side-by-side execution includes resource contention; compare solo runs too.

Audio is held in bounded queues and transcription buffers, not saved to history. Export is explicit and includes transcripts and event timings. No clipboard or Accessibility access is needed. The independent app identity means macOS can ask separately for microphone permission. Signing defaults to ad hoc; set `STING_SIGN_IDENTITY` for a stable signing certificate across rebuilds.

Parakeet weights default to the checkout's `.models/parakeet-v3` (recorded in the app's plist at build time). `STING_PARAKEET_MODELS` overrides it when launching the executable directly. Apple assets are managed by the OS and may require a one-time download; recognition runs on device.

## Reproducible replay check

Use a generated speech fixture to verify both engines and export actual wall-clock events:

```sh
say -o .build/voice-lab/reference.aiff 'Sting keeps my workspace connected. We are comparing Apple speech recognition with Parakeet.'
'dist/Voice Lab.app/Contents/MacOS/VoiceLab' \
  --replay "$PWD/.build/voice-lab/reference.aiff" \
  --export "$PWD/.build/voice-lab/comparison.json" --quit
python3 scripts/demos/voice-lab/check-trace.py .build/voice-lab/comparison.json
```

Replay feeds 20 ms packets on a monotonic real-time schedule; it does not exercise physical microphone startup or permissions. `--apple-only` and `--parakeet-only` isolate engines. Automated exports occur only when `--export` is explicitly supplied. Avoid leaving a replay-launched process open for manual runs, since subsequent runs also export to that path.

## Optimization experiments

Voice Lab now defaults to **Optimized · ANE/CPU · 200 ms**: the encoder allows CPU/Neural Engine execution, while the preprocessor and decoder/joint use CPU. Core ML decides actual placement within those permitted units. The **Previous · CPU/GPU · 500 ms** preset retains the earlier adapter settings and batching for comparison. Sting now uses the optimized policy and 200 ms offers by default. Both presets are still repeated batch decoding, not streaming-native Parakeet.

The demo prewarms its selected engines when opened normally. This does not open the microphone. The first Core ML preparation can take several seconds while OS model caches are built. Faster warm inference does not eliminate cold model loading. Wait for the ready message before speaking; capture starts only after all selected engines are ready. Changing the Parakeet preset replaces that model, so prepare again before comparing warm runs. First-time installation/compilation should be measured separately from ready-path latency.

The waterfall includes **Parakeet preprocessor**, **Parakeet encoder**, and **P. decoder + joint** subspans inside each overall inference. Preprocessor timing includes allocating and filling the model's fixed input tensor. Decoder timing includes tensor validation, recurrent predictions, joint decisions, and text assembly. Waveform publication is limited to its 40 ms envelope cadence.

Run the command-line compute experiment with normal Core ML cache access, one policy at a time:

```sh
zsh scripts/demos/voice-lab/benchmarks/run.sh "$PWD/.build/voice-lab/reference.aiff" baseline
zsh scripts/demos/voice-lab/benchmarks/run.sh "$PWD/.build/voice-lab/reference.aiff" neuralEncoderCPUDecoder
zsh scripts/demos/voice-lab/benchmarks/run.sh "$PWD/.build/voice-lab/reference.aiff" automatic
```

Each process measures model loading separately, then transcribes 0.5, 0.5, 1.5, 3.0, full, and full seconds of the reference. The first prediction is distinct from the five subsequent predictions. Results include stage timing and transcript text in `.build/voice-lab/profile-<policy>.json`. Sandboxing Core ML's caches produced filesystem errors and distorted timings during investigation; those runs were excluded. `gpuEncoderCPUDecoder` is also available as an experiment.

Observed on this Mac on November 9, 2026, using the generated five-second reference (single processes, one run of each policy):

| Allowed compute policy | Model preparation | First prediction | Median of five later predictions |
| --- | ---: | ---: | ---: |
| CPU/GPU throughout | 4,526 ms | 11,297 ms | 1,097 ms |
| CPU/ANE encoder, CPU elsewhere | 17,647 ms | 145 ms | 81 ms |
| Automatic throughout | 19,323 ms | 86 ms | 71 ms |

The six transcript outputs matched across all three policies. Baseline encoder time accounted for about 1.0–1.3 seconds per warm prediction; the CPU/ANE configuration's encoder stage took about 41–45 ms. This small fixture does not establish general accuracy, device-wide superiority, hardware placement, or a cold-boot benchmark. Earlier tests and OS caches can affect later preparation times. The explicit ANE/CPU preset was chosen for the demo to exclude GPU execution and expose that alternative; automatic was slightly faster in this fixture and remains available in the profiler.

A real-time side-by-side replay with the optimized preset completed successfully: Apple produced 24 text changes, first text at 1,246 ms and finalization 218 ms after stop; Parakeet produced 18 changes, first text at 620 ms and finalization 304 ms after stop. Both final transcripts contained the complete reference sentence. These are first-audio-to-text measurements, including speech context, not sub-200-ms word latency. The validated trace is `.build/voice-lab/optimized-comparison.json` and includes 156 observed events. It is a fixture result, not a physical-microphone acceptance test.

Use `--baseline` with a CLI replay to select the original preset. The optimized policy and 200 ms offers were subsequently promoted into Sting at the user's request. Keep using solo and side-by-side runs to inspect future changes on natural speech.
