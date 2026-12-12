# Tree performance, 2026-11-02

## Desktop input and scrolling follow-up, November 9

A live five-second sample reproduced roughly 148% process CPU. Restored resource
panes bypassed the session notebook preparer and reconstructed conversation and
terminal layouts on every redraw. Preparation now covers every visible automatic
conversation pane, uses an independent cache per pane, and defers first parsing
off the UI actor. A visible unread-notification avatar also requested frames
indefinitely. It now pulses for three seconds on new attention, then retains its
static indicator without scheduling continuous workspace redraws.

After rebuilding and restarting the same workspace with the transport changes
below, a settled process reading at 27 seconds was 1.4% CPU. This is a point-in-time
reading, not a sustained energy-impact measurement or a scrolling frame-rate result.

Large daemon replies additionally rescanned all accumulated bytes for each pipe
chunk. Framing now searches only unscanned bytes. Conditional polling with
`knownRevision` omits unchanged snapshots at the transport boundary; legacy reads
and commands retain full snapshots. Font objects are cached, and Markdown rows
without inline code backgrounds or links skip redundant per-frame glyph-offset
measurement. Wrapped prompts retain their literal selection text.

`scripts/profiling/profile-chat-scroll.swift` exercises 220 warmed CPU layout
frames of a rich conversation. A debug-module comparison on this Mac measured
6.699 ms versus 4.667 ms median; p95 varied from 8.313 ms to 12.978 ms under
concurrent system work. These are CPU layout observations, excluding GPU work,
input delivery and presentation; they do not establish smooth scrolling at a
particular frame rate. Physical microphone input was separately confirmed by
the user, with waveform movement after about one second.

The focused 53-test run covers SVG modes and selection, restored-pane preparation,
rich text, speech, notifications, fragmented large daemon replies, conditional
polling and daemon persistence. `scripts/checks/check-svg-preview.swift` exports
the four SVG modes using the real image decoder and Metal renderer.

Measured on this Mac using generated resource trees. These numbers describe this
renderer workload; they do not establish throughput for huge model histories,
network transport or concurrent processes.

## Reproduce

`zsh scripts/dev.sh profile workspace 1000 5000 10000 100000`

The script builds optimized standalone Swift modules, generates a wide tree of
short message resources, and measures 120 scrolling frames at 1200×800. No user
workspace is modified. Before the index change, a full layout took 16.02 ms at
1,000 resources and 302.95 ms at 5,000, emitting 179 drawing commands.

| Resources | Index preparation | Row projection | Cached CPU frame p50 / p95 | Validation | Peak process RSS |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | 0.48 ms | 0.83 ms | 0.081 / 0.094 ms | 0.25 ms | 10 MiB |
| 5,000 | 1.42 ms | 3.60 ms | 0.081 / 0.124 ms | 1.53 ms | 24 MiB |
| 10,000 | 3.46 ms | 7.05 ms | 0.079 / 0.127 ms | 2.99 ms | 52 MiB |
| 100,000 | 47.26 ms | 103.19 ms | 0.080 / 0.131 ms | 42.33 ms | 355 MiB |

Peak RSS is cumulative across sizes in this benchmark process; it is not the
running application's total footprint. Each frame emitted 179 draw commands and
30 hit regions. Counts include chrome, not 100,000 offscreen row objects.

`zsh scripts/dev.sh profile metal` runs the real Metal backend using the current
compiled protocol/render modules, 100,000 short resources and 31 scrolling frames.
At 1200×800, first-frame glyph rasterization plus rendering/readback took 132.820 ms.
The next 30 frames measured 4.792 ms median and 8.220 ms p95. This includes CPU
layout, submission, GPU completion and synchronous image readback; it is not a
measurement of on-screen presentation latency or a sustained FPS guarantee.

## Architecture changes and limits

- `WorkspaceIndex` builds immutable ID, child and aggregate-metric lookups once per
  snapshot. Iterative postorder aggregation and validation avoid recursive stacks
  and repeated whole-array searches. Tests cover 10,000 levels of nesting.
- `WorkspaceIndexBuilder` is an actor; snapshot preparation does not run on the UI
  actor. Structural changes invalidate row ordering, while ordinary metric updates
  reuse it. Visible rows read fresh node state and totals from the new index.
- `TreeProjection` caches flattened rows and guide endpoints. Scrolling and the
  attention pulse only build drawing commands for rows inside the viewport.
- Notification completion detection now indexes running IDs instead of performing
  a full old-snapshot lookup for every resource.

First-time expansion/filtering still projects all matching rows. Very large
structural changes can cause a visible preparation pause. Full-snapshot daemon
transport, JSON persistence, long document layout and mass concurrent process/model
streams need separate load tests; the results above do not cover them. Snapshot
deltas and background projection are the next steps if those workloads demand it.


## Command latency (2026-11-02)

Measured the packaged daemon against a temporary copy of the current 66-resource
workspace, using a no-op SSH command on the already configured a configured SSH host
host. The actual workspace and server files were not changed.

| Request | Daemon acknowledgement | Completed output/state |
| --- | --- | --- |
| Cold SSH connection | 69 ms | 1,736 ms |
| Reused SSH connection | 71 ms | 286 ms |
| Reused SSH connection | 68 ms | 297 ms |

A separate five-command local run acknowledged in 74–109 ms. These measurements
separate acceptance from connection setup/execution; they are not model-response
benchmarks. Network and server load vary. The UI previously offered no feedback
while awaiting acknowledgement; it now shows Starting immediately and protects
any edits made while the request is pending. Snapshot polling still adds up to
300 ms to asynchronous output visibility.

SSH sharing uses OpenSSH ControlMaster auto, ControlPersist 60 and a short
per-user private socket directory. Ownership, mode and path length are checked;
unusable directories fall back to ordinary SSH. Existing strict host-key and
batch-mode settings remain. No SSH configuration file is edited.


## Live scroll investigation, November 3

A three-second sample of the running app showed 1,232 of 2,253 main-thread samples
in source rendering and 821 in `expandedSelectionLine`. The notebook supplied a
full command-cell viewport even when only a few lines were visible, defeating the
source renderer's virtualisation.

The fix clips the viewport before rendering and keeps a prepared `SourceTextLayout`
for unchanged command content. Selection offsets remain in original text; hidden
lines and horizontally clipped text do not create glyph or selection work.

Reproduce with `zsh scripts/dev.sh profile notebook`. On this Mac, an optimized
100,000-line transcript over 120 scrolling frames measured **0.044 ms p50 / 0.092 ms
p95 CPU layout**, with at most 41 selectable lines per frame in an 800-point
viewport. This is cached CPU layout only, excluding initial parsing, GPU submission,
window compositing and incoming snapshot decoding. It is not a measured end-to-end
frame-rate guarantee, and the running old app has not been restarted to reprofile.

## Concurrency follow-through, November 4

The actor review's persistence, filesystem, notebook invalidation and pipe findings
are implemented. The full regression suite passed **199 tests in 36 suites**.
Coverage includes a deliberately blocked file queue while snapshots remain
readable, ordered durable commits, competing edits with conflict checks, grouped
Trash/Undo, slow pipe consumers, cancellation under write backpressure, UTF-8
framing and output drained before process exit. Existing separate-daemon persistence
and slow-discovery/independent-snapshot checks also pass.

`zsh scripts/dev.sh profile notebook` uses optimized production modules and the
actual `NotebookPreparer`, with 100,000 output lines and 120 scrolling frames:

| Measurement | Result |
| --- | ---: |
| Cold notebook preparation | 56.502 ms |
| 120 metrics-only updates | 1 total preparation; no rebuild |
| Metrics-only preparation lookup, p95 | 0.018 ms |
| Cached scrolling CPU layout, p50 / p95 | 0.041 / 0.045 ms |
| Maximum selectable output lines in one frame | 41 |

`zsh scripts/dev.sh profile workspace 1000 10000 100000`:

| Resources | Index | Projection | Cached frame p95 | Peak process RSS |
| ---: | ---: | ---: | ---: | ---: |
| 1,000 | 0.85 ms | 1.53 ms | 0.169 ms | 10 MiB |
| 10,000 | 4.36 ms | 9.15 ms | 0.105 ms | 44 MiB |
| 100,000 | 45.41 ms | 106.90 ms | 0.086 ms | 461 MiB |

These are isolated CPU benchmarks, excluding GPU submission, window compositing,
network delay and full snapshot transfer/decoding. The resource benchmark retains
its synthetic dataset and index in one process; its RSS is not a measured desktop
app baseline. The high 100,000-resource memory/projection cost is still actionable:
full snapshots and first structural projection remain scaling limits. No claim of
smooth end-to-end 100,000-resource interaction is made. Physical typing/scrolling
with multiple live servers remains to be checked after relaunch.

## Resource-use follow-up, November 5

Measured optimized production modules with the existing isolated profiles. No
production app was launched, quit, or changed during measurement. These are
workload baselines, not an idle desktop-app memory figure or a comparison with
other products. The process inventory showed no running Sting process when the
live baseline was attempted.

### Tree and transcript

`zsh scripts/dev.sh profile workspace 1000 10000 100000`:

| Resources | Index | Row projection | Cached CPU frame p50 / p95 | Validation | Peak RSS |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | 0.41 ms | 0.75 ms | 0.079 / 0.156 ms | 0.28 ms | 10 MiB |
| 10,000 | 4.34 ms | 8.99 ms | 0.090 / 0.100 ms | 3.25 ms | 44 MiB |
| 100,000 | 44.57 ms | 97.03 ms | 0.072 / 0.081 ms | 35.10 ms | 461 MiB |

This run retained all preceding sizes in one process. A separate invocation of
the compiled profile with only 100,000 resources peaked at **416 MiB**, with
45.75 ms index preparation, 128.08 ms projection and 0.087 ms cached-frame p95.
Its total process time was 0.17 s user + 0.07 s system over 0.30 s elapsed. Every
cached frame emitted 173 draw commands and 30 hit regions, independent of the
100,000 offscreen rows. The structural preparation cost and retained-memory cost
are substantial even though viewport drawing is small.

The isolated `profile notebook` process, with 100,000 output lines, measured:

| Measurement | Result |
| --- | ---: |
| Cold preparation | 52.594 ms |
| Metrics-only updates | 120 updates; 1 total content preparation |
| Metrics-only lookup p95 | 0.019 ms |
| Cached CPU frame p50 / p95 | 0.044 / 0.048 ms |
| Maximum selectable output lines per frame | 41 |
| Peak process RSS | 26.1 MiB |

Run-to-run scheduling varies: an earlier run during other build work reached
0.286 ms cached-frame p95. Neither number measures native text editing, network
requests, GPU submission, or visual presentation latency.

### Metal and host collection

`zsh scripts/dev.sh profile metal` uses the real Metal encoder at 1200×800 with
100,000 resource nodes. The cold frame took **87.433 ms**; 30 subsequent frames
measured **1.788 ms p50 / 2.711 ms p95**. Peak process RSS was **451.2 MiB** and
total process time was 0.17 s user + 0.09 s system over 0.38 s elapsed. These
figures include synchronous image readback and the retained synthetic tree;
they are not an onscreen FPS or pure GPU-time measurement. GPU access was needed
outside the restricted harness environment; the first restricted attempt
reported Metal unavailable.

A temporary optimized probe called the actual `MacMetrics` actor six times,
one second apart. Calls without a listening-port scan took **1.6–12.7 ms**;
the two calls that also ran the existing `lsof` collector took **53–138 ms**.
The process peaked at **8.4 MiB**, using 0.04 s user + 0.07 s system over
6.08 s elapsed. This short probe includes waits and collector subprocess work;
it does not establish steady-state app CPU or energy use. The slow port scan is
already off the UI actor and runs every fifth sample.

### Concrete idle-work fix and remaining limits

The desktop's Metal view is paused between invalidations, but identical daemon
snapshots were still forwarded every 300 ms. Each one made the desktop rebuild
its index and invalidate the window. The client now forwards a snapshot only
when its revision advances. Successful unchanged replies still clear transport
errors and return their requested data. Engine metrics, output, edits and host
requests increment the revision, so their changes remain visible.

A real-daemon regression runs with monitoring disabled, waits through unchanged
polls, creates a resource, then waits through another poll. It expects exactly
the initial revision and the new revision. This tests the actual pipe/client
path rather than a duplicate copy of the condition. The reduction is in repeated
indexing and UI invalidation; JSON replies are still transmitted and decoded.
The focused daemon, concurrency and asynchronous pipe checks passed: **12 tests
in 3 suites**. The callback-listener test needed loopback access; the first
restricted run was blocked by the environment, then the same checks passed with
that access available.

The next resource-use priorities are snapshot deltas or revision-aware replies,
large-tree structural preparation and text-texture cache churn while metrics
change. Glass adds a separate screen-capture/GPU-filter workload at up to 60 fps
per distinct backdrop layer. That workload and active dictation still need a
live-app measurement; the offscreen Metal profile does not exercise either.

Glass now keeps captured frames on the GPU: a CVMetalTextureCache imports the
capture IOSurface, an MPSImageGaussianBlur compute pass applies the radius, and
a CAMetalLayer presents the completed texture. No CGImage conversion or CPU
readback occurs in the live path. Capture is capped at 60 fps. A display link
runs at the display refresh rate in common run-loop modes, repositions the
retained full-display layer, and flushes changed crop transactions while AppKit
tracks a window drag. This requires neither another capture nor foreground
content invalidation. One in-flight filter and a newest-frame-only channel
bound the work; radius changes replace pending work instead of queuing filters.

The November 6 build and native checks passed. `dev.sh check backdrop` exercises
zero-radius copying, progressively softer Gaussian edges, full opacity including
display edges, and the IOSurface-to-Metal path. `dev.sh check glass` exercises
Reset/slider feedback and moves a window in both axes while pumping only the
event-tracking run loop, without another capture frame. These checks verify
correctness and scheduling, not end-to-end drag latency or power consumption.

A native drag on November 6 exposed a different bottleneck: across a 3.29-second
trace, the Window Server changed the window position about **102 times/sec**,
while AppKit's cached `NSWindow.frame` and the backdrop changed only **9.4
times/sec**. Raising the display-link frequency could not correct stale input.
During a mouse drag the backdrop now queries public Window Server metadata for
its own window, converts that position into AppKit coordinates, and preserves
the view's inset. It continues using live coordinates after release until
AppKit catches up. Idle windows do not perform these metadata queries.
`dev.sh check backdrop-drag` exercises the actual `performDrag` handoff with a
synthetic texture and reports measured position-update rates; the earlier
`setFrameOrigin` check does not reproduce that handoff. In a second native drag
with the correction, the backdrop updated **100.3 times/sec** while Window
Server updated **96.8 times/sec** and AppKit still updated **10.0 times/sec**.
The separately sampled update counts can differ slightly because each reads
positions at a different instant. The first trace's p95 crop-origin error was
81.4 points; the corrected trace's was 0 points. These are isolated native-drag
measurements with a retained synthetic texture, not a full capture/power profile.



## Dictation latency and history encoding, November 5

The integrated regression run passed **260 tests in 47 suites**
(`/tmp/sting-integrated-nov5.log`). The physical installed-app input/drag checks
are in progress and are not included in this result.

A separate optimized probe of the installed Parakeet adapter measured model load
plus warmup at **8.5845 seconds**, followed by these predictions on prefixes of
the same reference speech recording (`/tmp/sting-voice-warm-timing.log`):

| Audio duration | Warm inference | Recognized text |
| ---: | ---: | --- |
| 0.5 s | 0.4116 s | Stinky |
| 1.0 s | 0.4211 s | Sting keeps my work. |
| 1.5 s | 0.4253 s | Sting keeps my workspace connected. |
| 1.8819 s | 0.4246 s | Sting keeps my workspace connected. |

Short partial hypotheses can be wrong and are replaced, not appended. The
preview tick is now 0.5 seconds; adding the measured inference time suggests
roughly **0.9 seconds** for a first warm hypothesis. This estimate excludes
microphone startup, input-device buffering, scheduling and UI presentation.
It is not an instant-response claim or a physical end-to-end measurement.
Model preparation starts when voice is enabled and microphone access is already
authorized. Cold first use can still include compilation/loading latency.

The decoder reads Float tensors directly to avoid repeated scalar boxing on
that path. It still performs repeated batch predictions and commits 10-second
segments. Cross-boundary speech quality and sustained concurrent inference must
be checked separately; this probe does not validate either.

Final text is delivered before background history encoding. The actor-owned
recording path streams temporary CAF and encodes native AAC/M4A using bounded
PCM chunks on a utility queue. AVFoundation selects the supported bitrate; no
fixed 64-kbit/s assumption is made. Eleven focused history/live-transcription
checks passed, including a two-second 16-kHz fixture decoded to **32,000 frames**
with **26,539 bytes** of M4A. This is one duration/signal fixture, not a general
compression ratio. History does not auto-attach audio to a message. Legacy CAF
history remains readable; temporary capture is retained if saving fails.
Retention and orphan-file reconciliation remain outstanding.

## Window frame counter and blur pipeline

**Settings → Appearance → Show window FPS** offers None, Simple (FPS only), and
Graph (timings and frame-time history) in one segmented switch.
The View menu offers the same three-position selector. The HUD sits at the top
right of workspace windows and stays out of popovers and auxiliary panels, with the five-second graph directly below its readings. The graph refreshes five times per second. Each
time bin shows the longest interval between actual drawable presentations for
that canvas. A captured backdrop adds a separate crop interval series. The
horizontal guides mark 8.3 ms at 120 Hz and 16.7 ms at 60 Hz. Event-driven views
can legitimately have long intervals when idle.

**Debug: Toggle FPS Counter** shows one second of measurements for each visible
Metal canvas. UI is the outer canvas. Content is an embedded canvas such as Model
Accounts. FPS counts drawable presentations with a nonzero Metal presentation
timestamp. CPU averages layout and command encoding in milliseconds. GPU averages
completed command-buffer execution in milliseconds. An idle canvas shows “idle”.
The HUD refreshes independently of either canvas.

On macOS with the WindowServer radius setter, adjustable window blur goes directly
to the compositor. The HUD displays **Blur · WindowServer**. Sting sets the radius
when it changes and clears it when the view detaches or switches back to native
material. The following capture stages apply when the compositor call is
unavailable or rejected and screen capture is authorized.

| Stage | Work and measurement |
| --- | --- |
| ScreenCaptureKit | The display filter excludes Sting except for eligible windows below a layered popup. Capture FPS counts valid source buffers. The denominator is the selected ceiling. |
| Filter | One consumer imports the newest pending IOSurface and runs the Gaussian blur on Metal. Incoming frames replace the pending sample while the GPU is busy. Filter FPS counts completed passes. Filter GPU time uses Metal command-buffer timestamps. |
| Window | Each subscribed window keeps its newest filtered texture. Its presenter acquires a drawable, samples the latest matching texture, and submits a copy. |
| Presentation | Blur FPS counts drawables presented for that window. Lag averages the time from the source frame’s Window Server timestamp to the drawable’s Metal presentation timestamp. Frames missing the source timestamp contribute only to FPS. |
| Movement | A display link updates the crop of the retained display layer during movement. Crop counts changes to layer placement per second. Dragging over a static desktop can produce many crop changes from a single captured frame. |
| Foreground | AppKit updates window and child geometry. Each dirty Metal canvas composes in logical points and encodes to its own backing-pixel drawable. The compositor combines the foreground and backdrop. |

### Profile a drag in the running app

Launch the Release app from Terminal with `STING_PROFILE_BLUR_DRAG=1 dist/Sting.app/Contents/MacOS/Sting`.
Drag a header steadily for three seconds. At release, stderr prints millisecond
display-link gaps and the observed position changes per second for WindowServer
and AppKit. For an A/B run, relaunch with `STING_PROFILE_BLUR_DRAG=capture` and
the same adjustable radius. With screen capture authorized, the line also reports
crop changes, the p95 difference between the sampled layer origin and the expected
origin in screen points, and the trailing second of capture/filter/presentation
measurements. Position samples share a main-thread display link. A long sampling
gap can hide movement between observations. The crop measurement compares layer
geometry, while blur lag measures presentation of new captured pixels.

## Desktop launch profile, November 6

The packaged app now supports `STING_PROFILE_STARTUP=1`. Fixed-name timings cover
process entry, AppKit readiness, settings, daemon startup, export validation,
snapshot receipt/indexing, view construction, window ordering, and Metal frame
presentation callbacks. No conversation contents, paths, credentials or prompts
are included in trace events. Presentation callbacks measure delivery after GPU
presentation, not physical display response time.

Reproduce from an unlocked macOS desktop:

```sh
make build
python3 scripts/profiling/profile-startup.py \
  --workspace "$HOME/Library/Application Support/Sting/workspace.json" \
  --runs 5 --output .build/profiling/startup.json
```

The script creates private disposable copies of state, settings and chat exports.
Provider reconnection, file-access grant restoration and automatic discovery are
disabled for these runs; Keychain account loading and voice initialization remain
in the app launch path. It ends each isolated app after a workspace frame is
presented and its daemon has been shut down. It never opens the live workspace for
writing. These are fresh processes with warm OS caches, not cold-boot or network
measurements. Runs were taken while other desktop work was active.

Measured with the same 547-resource, approximately 800-KiB saved workspace:

| Measurement, median | Original debug (3 runs) | Indexed exports/shared graphics/deferred voice, debug (5 runs) | Final release (5 runs) |
| --- | ---: | ---: | ---: |
| First presented frame from process spawn | 552 ms | 463 ms | 418 ms |
| First presented workspace frame from process spawn | 1,231 ms | 608 ms | 512 ms |
| Chat export validation/generation interval | 784 ms | 9.5 ms | 5.0 ms |

The final release also receives and indexes snapshots outside the UI actor while
the window is being constructed. Only publishing UI state runs on the main actor.
The original-versus-intermediate debug comparison keeps compiler optimization
constant; the final column combines code changes and release compilation.

The first launch of the newly built final binary took **1,334 ms** to present the
workspace; the next four took **488–554 ms**. This is not yet an instant-launch
result. First-use graphics setup remains significant: view construction took
roughly 140–180 ms on repeat launches and 542 ms in the first run. Precompiled
shaders and further first-frame work should be measured next. The optional Metal
compiler component is absent on this development host; it was not downloaded or
added as a runtime dependency.

Changes retain private-file checks, export conflict detection, ordered state
delivery and daemon-owned approvals. One immutable set of GPU pipelines and the
white texture is shared per device; per-window content caches remain independent.
Voice setup starts after first presentation or when explicitly requested. Normal
macOS packaging now defaults to release; `make debug` remains available.

Validation: 32 focused conversation, tool-action and daemon-security tests passed,
including nested/implicit chat boundaries and external-edit protection. The native
settings/Metal check passed migration, 40 ordered edits, preview/save, file-to-UI
updates, recovery, restart, and opacity rendering. Evidence is in the ignored
`.build/profiling/startup-{baseline-debug,optimized-debug,final-release}.json` files.

## Live FPS investigation, November 9

A three-second native `sample` of the running signed release app showed repeated
fallback transcript rendering (`RendererRegistry.drawNatural` → `Notebook.draw`,
`Notebook.height` → `MarkdownLayout`/Core Text) dominating main-thread work. The
process snapshot showed one Sting instance, about 71% CPU. Chrome and WindowServer
were also busy; this is evidence of concurrent load, not proof they caused Sting's
low FPS. The original sample is `/tmp/sting-fps-sample.txt`.

Two changes address the measured work:

- Notebook measurement, selection and drawing reuse a bounded Markdown layout
  cache keyed by source, width and document/transcript/prompt style (128 entries,
  with the existing 8 MiB retained-source limit).
- FPS visibility no longer schedules full-window rendering. GlassHost owns a
  small native label refreshed once per second, and its timer cleans itself up.
  The label can report 0 FPS while content is idle. View → Show FPS Counters and
  the Appearance setting toggle it. Reported CPU preparation/encoding time now
  excludes waiting to acquire a Metal drawable.

The new `scripts/profiling/profile-transcript-redraw.swift` reproduces an unchanged
20-message resource transcript for 41 redraws. Both baseline and changed runs used
unoptimized StingRender libraries and the same optimized harness. The app and
other desktop processes were still running; these are isolated CPU-path results,
not measured release-app FPS or GPU presentation latency.

| Unchanged rich transcript | Before | After |
| --- | ---: | ---: |
| Warm redraw median | 122.868 ms | 6.964 ms |
| Warm redraw p95 | 130.956 ms | 16.680 ms |
| Drawing commands across 41 frames | 4,335 | 4,335 |
| Selectable characters in initial frame | 6,419 | 6,419 |

Cold redraws remained around 184–188 ms in these unoptimized runs. The fix targets
repeated work; it does not establish a first-open performance improvement. Warm
median improvement is about 18×. Live post-relaunch FPS is still to be measured.

Validation: 19 FrameStatistics, MarkdownRendering and RichChatRendering tests
passed. The native Glass check passed, including a 1.2-second HUD-update interval
with zero content redraws, slider/native/adaptive persistence, popup GPU readiness,
and retained-backdrop dragging. The release app was rebuilt and signed.

## Workspace tree memory, November 29

The running desktop process sampled at 313–326 MiB of physical footprint. Its secondary Sting process used about 7 MiB and the daemon sampled at 30–43 MiB. These measurements used macOS process accounting on the existing processes. Allocation-level inspection and a headless Metal device were unavailable.

The CPU-only tree benchmark used three fresh processes per case. Each process loaded a snapshot, indexed it, prepared a tree, and rendered 120 frames at 1200 × 800. The table gives median physical footprint immediately after the last frame.

| Workload | Before | After |
|---|---:|---:|
| Saved workspace, 1,803 nodes, 6 visible rows | 17.28 MiB | 17.22 MiB |
| Expanded tree, 10,000 children | 72.39 MiB | 26.13 MiB |
| Expanded tree, 50,000 children | 371.91 MiB | 161.53 MiB |

Tree traversal now queues integer positions and stores resource IDs and depths in each projected row. The workspace index reads leaf metrics from the snapshot and allocates aggregate metrics only for branches. The number of draw commands and hit regions matched in each before/after case. The collapsed workspace difference is within measurement noise.

Run the compiled headless harness in a fresh process for each size. Pass a resource count, or pass `--workspace PATH` to read a saved workspace without starting the desktop. The harness reports physical footprint at each stage and peak RSS separately.
