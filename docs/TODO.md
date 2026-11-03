# Sting — live task list

Updated 2026-11-03. Checked means implemented with evidence below; pending visual checks are explicit.

## Current follow-through

- [x] Early-return pass through conversation continuation, execution-location traversal, connection choices and notification/selection handling. Guards keep the main path flat; deferred popup cleanup and redraw preserve behavior. Existing focused regression suites reused.

- [x] App-wide typed-identity pass: message roles, command IDs, UI hits/icons, provider formats/events/fields, connection choices, settings, machine addresses and notification keys. Existing wire values preserved; removed dead string-mode submission. Verification recorded in REVIEW.md.
- [x] Reviewed architecture; canonical built-in action names/titles, notification actions and resize commands now live in the protocol module. Rewrote the architecture map and recorded remaining string-dispatch/coordinator debt in REVIEW.md. One developer runner replaces five repeated compilation wrappers; scripts grouped by purpose.

- [x] Fixed the sampled command-output redraw bottleneck: clip notebook cells before drawing, prepare line offsets once and reuse unchanged output across revisions. 100k-line cached CPU layout p95 0.092 ms; live end-to-end reprofile after relaunch remains pending.
- [x] Confirmed Downloads has 21 items but zero saved children. Discovery now routes through native grant/retry handling and reports errors instead of swallowing them; directory metadata failures no longer discard all entries. Temporary-folder tests pass; real macOS permission flow after relaunch remains pending.
- [x] Shared RowSelection in notifications: Cmd/Shift click, V/range keys, Cmd+A, group r/d and scoped remappable y/n for exact pending approval keys. Stale notices cannot answer another active prompt. Physical keyboard/permission walkthrough pending.
- [x] Split-path divider dragging and remappable Cmd+Ctrl+arrows; geometry stays bounded and changes the nearest matching divider. macOS menu arrow equivalents fixed. Nested geometry tests pass; physical drag check pending.
- [x] h/Left collapses an open branch then moves to its parent; l/Right expands then enters its first visible child. Shared pure navigation rules are tested at nested levels.
- [x] Cleaned/staged the publishable source tree in local Git. Private source material, rejected design explorations, model weights, build output and generated icon intermediates are ignored; staged credential-pattern scan is clear.
- [x] Published source and assets to the new private `lambda-run/sting-swift`, separate from the collaboration repository.
- [x] Voice shortcut feedback now paints immediately, before microphone startup. Modifier events supplement the polling fallback; the timer runs during mouse tracking. Capture debounce reduced from 180 to 60 ms; timing-only debug logs distinguish microphone-ready/first-buffer delay. Signed build compiles; physical hold latency and actual microphone input still need a live check.
- [x] Shared notebook identity for renderer/runtime: fix AI-first chats switching roots when Bash starts, reuse the same backend when reopening older AI cells, and supply command context from the daemon. Real-shell/fixture-AI regression also checks nested chats keep separate environments. Typed Markdown/command/action cells remain the view projection; no dependencies added.
- [x] Give AI the missing `resource_remove` action: bounded exact-ID bulk removal, one undo, atomic validation, readable receipt and counted Ask-policy dialog. Rejects files, machines, workspace roots, running work and the active agent branch. Fixture tool-loop checks automatic execution and declined approval; live account retry pending.
- [ ] Native notebook follow-through: verify mixed shell/Markdown/AI cells in the live app; add email cells through a real mail adapter. Email is not wired yet.
- [x] Unified notebook routing: polite requests such as `ls please` go to AI; explicit commands and quoted filenames remain shell input. One chronological transcript carries the live shell's machine/directory across AI turns, including reopening a referenced reply. Real local shell plus fixture-model integration verifies command → model → command, retained cwd/environment and prior AI history. 159 tests passed; native mixed-cell preview inspected at `dist/previews/notebook.png`; signed app verified. Live provider/UI walkthrough pending.

- [x] Replace raw tool-result JSON with typed activity cards, clickable resource rows and explicit Raw JSON view. Operation cards report the actual running/failed operation state. Rendering/scroll hit tests pass; actual Metal preview inspected at `dist/previews/tool-result.png`.
- [x] Normal-mode `n` opens notifications; `j/k` and arrows navigate, `gg/G` move to ends, Return opens, `r` marks read, `d` dismisses, Escape or `n` closes. Registry regression passes; physical keyboard check pending.
- [x] Send authorizes user-authored input directly. Selecting an old process no longer forces shell routing; natural-language questions go to the model. AI-proposed actions still use the approval policy, with automatic simple reads allowed. Routing regressions pass; live send check pending.
- [x] After the first submission, move the same composer/editor into the transcript pane. Bash input binds to the live session, chat input to the reply branch; draft and attachments survive rehosting. Pin the displayed session while it owns the input, reserve transcript space and keep the inspector full height when creating a new output pane. Session binding/viewport regression passes; live keyboard/animation walkthrough pending.

Validation for this pass: 169 tests in 30 suites passed, including viewport bounds, nested navigation, pane resizing, filesystem discovery and notification selection. Native clipboard/drop/button checks and actual Metal glow/clipping checks passed. Notebook preview inspected; updated application built and signed. Physical keyboard/drag, real folder grant, and end-to-end reprofile after relaunch remain pending.


- [x] Counted destructive actions (for example Delete 8 messages) with separate y/n hints; actual native-rendered dialog inspected. Vim V enables row selection with j/k or arrows; Escape exits. gt accepts digits/Return, Escape cancels, and other navigation keys leave the prompt. Mode label follows real focus. Regression tests pass; live keyboard recheck pending.
- [x] Inspector toggles/close restore the prior split, ratio and pane identity while preserving edits made while hidden. Repeated and nested-layout regression tests pass. Copy Debug Report is available from the palette even in text/dialog focus; reports mode, focus, pane types and bounded workspace-key traces without file/chat contents. Live shortcut walkthrough pending.


- [x] Chat-owned Bash command sessions retain directory/exports/functions and stream a shared transcript plus individual command children. Reopening history reuses a live session; later AI replies share the chat’s shell per execution machine. Stop terminates the owned local process group. Four targeted regression scenarios and the packaged daemon IPC/restart check pass. Physical keyboard walkthrough and live remote-session check remain pending.
- [x] Explicit `i`/Shift+`i` retargets the composer without discarding authored text; passive navigation still preserves an authored draft’s destination. Conversation roots resume their latest branch, selected messages keep branch history, and Shift+`i` explicitly chooses AI mode. Native keyboard walkthrough remains pending.
- [ ] Detached daemon reconnect across app restart and full PTY terminal input. Current Bash command sessions last for the daemon lifetime; restart preserves history but does not resurrect live processes.


- [x] Enlarged STING with a sans-serif wordmark; footer inscription is centered in the window and glows blue on hover. Normal/attention/hover native-rendered previews inspected; live pointer check pending.

- [x] Model menu accumulates pixel motion and ignores zero-distance end events. Catalog refresh retains the visible scroll position. Models use provider release/creation timestamps first and descending version fallback; no release dates are invented. Regression tests pass.

- [x] Multi-delete captures all selected IDs for one group confirmation and one daemon operation. Overlapping branches and filesystem aliases are deduplicated; selected local files use Trash. One undo restores the full group and original row order. Tests cover invalid/remote selections, rollback after a failed second Trash move and exported conversation restoration; cancellation before confirmation sends no delete operation.

- [ ] Select processes to watch in the daemon and relay live status/metrics/output to app resources and notifications independently of composer visibility.

- [x] One themed model popover with discrete thinking/speed sliders, provider model list, keyboard adjustment, reset, per-model preferences and actual request parameters. Catalog capabilities take precedence over narrow documented OpenAI defaults. Unknown/Claude capabilities stay hidden; live provider acceptance still needs a user send.

- [x] Tree multi-selection: Cmd-click toggles, Shift-click and remappable Shift+J/K/arrow range extension, Cmd+A, Cmd+C, selected count and grouped context drags. Group reparenting preserves branches and undoes once. Pure selection/runtime tests and native pasteboard checks pass; physical pointer walkthrough pending. Bulk deletion now shares the same captured selection and group undo.
- [x] Move the full Tengwar inscription into a single-line footer engraving, aspect fitted with no stretching. Dark/light/paper native previews inspected; compact sidebar spacing restored.
- [x] Automatic approval allows AI-proposed simple reads on the selected machine. Ask mode and AI-proposed shell composition, substitutions, redirection and clock-setting arguments request approval. Explicitly user-entered commands are authorized by Send. Regression coverage added.
- [x] Floating composer, native input, mentions, chips, suggestions and anchored popovers now use app theme roles. Immediate Starting feedback disables duplicate submission; a draft revision protects typing/attachments made during acknowledgement. Physical composer walkthrough pending.
- [x] Measured actual daemon/SSH submission on a temporary workspace copy. SSH acknowledgement 68–71 ms; cold completion 1,736 ms; subsequent shared-connection completions 286/297 ms. Private OpenSSH control sockets reuse connections for 60 seconds. No guaranteed remote latency; see PERFORMANCE.md.

- [x] Replace the abbreviated Tengwar name with the full Sindarin blade inscription, preserving aspect ratio and using two centered clauses. Native workspace preview inspected; uses Ariador calligraphy rather than an exact prop facsimile.
- [x] Audit command/settings duplicates. Enable Glass and Edit Keyboard Shortcuts remain hidden compatibility aliases; palette toggles expose current state, and appearance commands work while typing. See `SETTINGS-AUDIT.md`.
- [x] Profile large resource trees and remove repeated scans: cached indexing/projection, background actor preparation and iterative validation. 100k-resource cached CPU layout p95 0.131 ms; native Metal plus readback p95 8.220 ms. Peak benchmark RSS 355 MiB; full limits and reproduction in `PERFORMANCE.md`.
- [x] Fix SSH `ls` inheriting the Mac's working directory. Nearest-machine directory resolution and safe remote-home expansion pass tests; read-only check on the reported server returned `/home/ubuntu` and a successful listing. Global submission no longer injects `@ls` into the next draft.
- [x] Center shared dialog-button labels, including Mark all read. Native glyph bounds are within one point of the target center; disabled buttons retain no hit region.

- [x] Increase default Glass opacity after live feedback: panes now composite to roughly 86% opacity, with full-opacity text. Palette commands adjust/reset opacity; the choice persists independently of theme and blur. 124 tests passed; native-rendered preview measured 85.9% opacity and was inspected. Signed build packaged.

- [x] Select/copy text in source/Markdown/chat/process previews, with text drag selection kept separate from tree resource dragging; paste stays in editable fields. Core Text hit-testing checks cover drag, word/line selection and tab-preserving copy; physical pointer check pending.
- [x] Improve context drag/drop: whole-composer target, valid-payload feedback, readable drag previews, visible attachment results and wrapping chips. Tree drops reparent virtual resources through undo, reject cycles/physical-file moves, and link external files. Physical drag feedback/hover check pending.
- [x] Add the full Sindarin blade inscription beneath STING, packaged as outlined SVG/transparent PNG with font attribution. Native-rendered normal and attention previews inspected.
- [x] Expose Home and startup-volume roots in the real filesystem tree; add persisted Show Hidden Files (`⌘⇧.`). Lazy filesystem projections retain separate identities from project shortcuts. Discovery/filter tests pass.
- [x] Fix `Esc Esc` → `i` → `ls`: global drafts no longer inject `@workspace` or force model routing. Added empty-context/shell regression coverage; physical key-sequence check pending.

- [x] Hide the floating composer on app switch; give recent typing an eight-second grace period, cancel that timer on return, and preserve draft/target. Pure timing tests pass; physical Cmd+Tab check pending.
- [x] Persistent bounded notification inbox for background completions/failures, errors, connections and approval requests. Unread count appears beside STING, in the header and Dock; queue supports opening, dismissing and marking read, and resolving approval notices.
- [x] Match the engraved Latin STING wordmark to the insignia ink; both turn blue for attention, with a smaller Tengwar inscription on the second line.

- [x] Spacing/typography pass: shared workspace dimensions, compact branding/navigation, quieter pane outlines, aligned header controls, uncluttered inspector, responsive metric-slot capacity and ellipsized names. Native Metal-rendered dark/light/paper previews reviewed against real saved workspace data.
- [x] Replace oversized Input Settings pill with a compact text/chevron action; narrower microphone error surface. Native-rendered warning preview inspected.
- [x] Add offscreen image export through the actual Metal encoder and a local preview script; no image-generation or rendering dependency.

- [x] Add opaque Light and Paper palettes, native light appearance and contrast/persistence tests.
- [x] Fix rounded-pane seams: clip contents in the Metal fragment shader, inset dividers away from corners, preserve nested clips. Actual GPU pixel checks pass for corners, antialiasing and the existing glow.
- [x] Move main-window close/minimize/maximize controls into the custom app header; remove the native title bar. Header drag/double-click zoom and unsaved-document close checks use the window adapter. Live control check pending.

- [x] Correct Glass semantics: real background transparency independent of Light/Dark/Paper palettes; optional background blur is off by default. Foregrounds remain opaque. Legacy frost-theme preferences migrate to their underlying palette with glass retained. Offscreen alpha is measured; live background-window appearance check remains pending.

- [x] Wire model tool calls through the shared actor registry and daemon host requests: complete-call parsing, bounded rounds, scope validation before/after approval, cancellation, typed UI acknowledgement and persisted calls/results. All three API formats pass fixtures and actual-daemon loopback tests; live account/UI checks remain below.
- [x] Add OpenRouter and custom connection choices; expose Chat Completions, Responses and Claude Messages explicitly. No extra package dependency; live OpenRouter authentication/inference remains unverified.
- [ ] Live check: model-requested file edit/command approval and `ui_open` pane presentation, including cancellation from the native approval window.

- [x] Compact voice strip (300×52 points while recording/transcribing); waveform only during capture, explicit no-input/silent/too-short feedback, fresh audio engine after authorization, float/integer and interleaved PCM support. Model and format tests pass; fresh live microphone check pending.
- [x] Confirmation-only `y`/`n` bindings, remappable in keyboard settings; Escape cancels. Compact deletion card separates item name/count from consequences and shows the undo hint.
- [x] Glass compositing now clears the native window/Metal backing, removes opaque row fills and applies to the floating composer. Reduce Transparency is respected and reported; live visual check pending.
- [x] Stop daemon Keychain requests: desktop owns login/refresh, daemon receives expiring inference grants in memory. Regression tests check grant expiry and absence of tokens from saved workspaces/replies; live approval-dialog check pending restart.
- [x] Group real SSH hosts automatically under a metadata-backed SSH collection; preserve IDs, renamed hosts, existing chats and renamed groups. No empty SSH group when no hosts exist.
- [x] Style the local sign-in callback with Sting branding and a Return to Sting action; strip sensitive URL parameters, disable caching and show accurate received/declined/invalid states.
- [x] Automatic composer reference follows the selected resource while the draft contains only generated context; authored text/manual mentions/attachments freeze the draft and its destination. Added regression coverage; live UI recheck pending.
- [x] Remove `Seed.swift` and fixed-ID routing/default folders. Actual machine discovery and content-based routing; backed-up migration preserves existing resources and renamed user folders. Tested against a copy of the user's 51-resource workspace: 46 actual resources retained, five old groups removed.
- [x] Replace avatar circle with a pulsing alpha-blurred insignia glow; Reduce Motion retains a steady glow. Actual Metal shader passes the offscreen pixel check.
- [x] Dedicated source-text preview with line numbers, whitespace preservation, consistent line spacing and theme-aware basic syntax highlighting; Markdown remains separate.
- [ ] Live check: native microphone request from palette/voice panel and successful file save after granting access. Explicit request button, signed audio-input entitlement, nested permission-error handling and actionable retry UI are implemented.

- [ ] User check of protected-Desktop save after native folder grant. Typed permission RPC, persistent bookmarks and daemon grant handoff are implemented and tested with temporary files.

- [ ] Microphone capture after permission: user has now clicked Allow, but reported a flat waveform/no speech. Capture lifecycle and sample conversion were corrected in this pass; verify actual speech and moving bars after reopening.
- [ ] Visually recheck `i` after fixes: floating chat now hides before editing, existing editors switch correctly, UTF-16 is recognized, and failed file opens no longer become chat. Large text and binary/save/undo regression tests pass; native UI control is unavailable for the final visual check.
- [ ] Finish visual checks for anchored input-mode/model/approval popovers, drag/drop context chips and background Escape.
- [ ] Test a complete live ChatGPT inference through the daemon. Saved login/catalog returned nine models and the selected model survives restart; this is not yet a full inference check.
- [x] Collapse footer into a slim mode/location line; remove engineering labels and persistent shortcut tutorial text.
- [ ] Check all approval entry points: shell, remote commands, model sends and file saves.

## Completed foundation and recent changes

- [x] Custom Metal renderer; OS windows, text/IME and native services at adapter boundaries. No SwiftUI/Combine.
- [x] Unified tree includes real workspaces, machines, projects, files, processes and conversations. Seeded examples migrated out with backup and real descendants preserved.
- [x] Actor runtime with separate protocol, provider, runtime, render and desktop modules; packaged app talks to a separate stdio daemon.
- [x] Headless daemon discovery/edit/command transport and restart persistence test.
- [x] Central command registry and JSON remapping; counted navigation, `gg`, `G`, `gt`, search, Cmd+B sidebar and Cmd+Shift+B inspector.
- [x] Text-file/note editing with external-change protection in runtime.
- [x] Animated split panes and standalone custom-chrome resource windows. Tree, inspector and resource panes share split/focus/close behavior. Closing removes the pane and reclaims space. Chart label replaced by icon.
- [x] Local project/SSH-config discovery and measured machine counters. No automatic remote login.
- [x] Row-specific metric slots without shared headers; dynamic SI units and grouped counts; per-resource overrides and sorting.
- [x] Slots use shared horizontal anchors and right-justified readings. Different row slot counts no longer change spacing.
- [x] Parent/child guides leave a gap around disclosure icons; icons replace font arrows. Regression test covers intersections.
- [x] Sidebar quick views filter matching resources while retaining ancestors.
- [x] Themes: Sting, Gruvbox, Ayu Mirage, Atom Dark; glass/rounded preferences.
- [x] Shared focus routing prevents Cmd+Delete from deleting a resource while editing text. UI check passed previously.
- [x] ChatGPT OAuth, explicit model selection sent to daemon, secure Keychain connection persistence, success feedback and close-on-save.
- [x] Custom connection/settings windows with close, Escape, dragging and Cmd+W.
- [x] Floating composer with stable `@` resource references, file/resource context, visible approval choice and automatic/explicit shell/model routing.
- [x] No-selection/background composer routes to workspace orchestrator conversation.
- [x] Global Escape has one owner stack so only the topmost transient surface handles it.
- [x] Transparent SVG/PNG Sting insignia, native rounded Dock icon, theme tint and blue attention state; pulse respects reduced motion.
- [x] Own Core ML Parakeet adapter, pinned/checksummed weights, CLI, AVFoundation capture and custom time-domain waveform. Reference recording transcribed exactly.
- [x] Dependency ledger: zero third-party Swift packages; model weight dependency and OS audio/inference boundaries documented.

- [x] Persistent Developer ID signing for app and daemon; system signature verification passed. Existing grants may require a one-time approval after changing identity.
- [x] Composer title and Chat text removed; target appears as a removable leading @reference, excluded from shell command text.
- [x] Chat-specific delete confirmation with Cancel / Delete chat and only relevant consequences.
- [x] Canonical conversation.json exports with nested folders, IDs/branches/context references, stable names and external-edit detection. Recovery snapshots retained.
- [x] Separate text request translations for Responses, Chat Completions and Claude Messages.

- [x] `dd` normal-mode deletion; real local files use macOS Trash; workspace create/rename/move/remove and text/binary saves support undo. Native text/hex editing has its own undo routing.
- [x] Remove inferred “Tokens by resource” chart and its toggle. Explicit chart data only.
- [x] Hex view/edit/save (whole files up to 4 MiB; larger files are bounded previews), guarded against external changes.
- [x] Shared view kinds: automatic, text, Markdown, image, hex, chart.
- [x] Filtered tree expansion now respects manual collapse; glyphs reflect actual state.
- [x] Explicit Connect SSH Machine action performs a real remote hostname/OS check; natural-language chat is not treated as connection evidence.

## Remaining product/architecture work

- [ ] Conversation JSON round-trip import/file watching; current files are portable exports, not a second live source of truth.

- [ ] Optional Vim editing within text inputs (Insert by default; Esc Normal; second Esc close; preserve native clipboard shortcuts).
- [ ] Cmd+P quick-open and Shift+Cmd+P alternate palette binding.
- [x] Shared ActionRegistry connected to OpenAI/Claude-compatible tool-call loops and the daemon approval/UI-event protocol; verified with fixture streams and the real daemon, not live external inference.
- [ ] Images/audio/files as native multimodal model payloads; structured output and configurable reasoning controls. Tool calls/results and provider continuation state are implemented.
- [ ] Model-assisted slot recommendations; deterministic formatting and local slot rules are in place.
- [ ] Voice: overlapping long-audio chunks, streaming partial transcripts, model unloading/memory-pressure handling, input-device chooser, configurable hold chord.
- [ ] Accessible tree rows, full tab traversal/focus rings/tooltips for every custom control.
- [ ] Resizable pane dividers, persisted layouts and richer chart interaction. Explicit JSON line/bar/scatter plots and a common view-kind registry are now implemented.
- [ ] Linux daemon port and other-language implementations with common conformance tests.
- [ ] Remote daemon transport, remote metrics, process-tree supervision and PTY support.
- [ ] Full reconnect/refresh/error coverage for both provider adapters.
- [ ] Supplied theme MP4 remains undecoded by the available OS video decoder.

## Evidence

- Latest run: 148 tests in 27 suites passed, including index equivalence, 10k-deep traversal, settings alias compatibility, proportions, SSH command locations and shell quoting. `scripts/dev.sh check interactions` separately passed native Core Text hit testing, word/line selection, original-text preservation, macOS drag payload/deduplication and button centering checks. The preceding 101-test run also exercised the actual installed Parakeet model/reference recording. Other coverage includes selection offsets/Unicode, hidden files, global shell routing, cycle-safe drops, Glass opacity, contrast, pane geometry, audio formats, credentials, callback HTML, migration, daemon restart, Keychain and OAuth-loopback fixtures.
- Tool-loop evidence: nine actual-daemon/HTTP checks (allow, deny, cancel × Responses, Chat Completions, Claude), plus streamed argument assembly, native continuation replay, scope revalidation, UI acknowledgement and persisted history tests. No external model accounts used.
- Real reference audio: “Sting keeps my workspace connected.” → exact same transcription.
- Fresh app screenshot confirmed transparent themed mark, shared metric anchors, header-free slots and clear disclosure icons.
- Build/release packaging passes. Final microphone and remaining interaction checks are tracked above rather than marked complete.
