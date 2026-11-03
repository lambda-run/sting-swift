# Tree performance, 2026-11-02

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
