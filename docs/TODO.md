# Sting — live task list


- [x] **Headless daemon security/HITL:** private state and exports, descriptor-relative atomic Linux file saves, and joined process cleanup on frontend disconnect. Native ARM64 Linux checks passed as an unprivileged user, including 27 approval/denial/cancellation cases for commands, file edits and workspace actions. See `docs/DEPENDENCIES.md` for exact scope and remaining dependency/deployment limits.
Whole-app feature map and request audit: [FEATURE_STATUS.md](FEATURE_STATUS.md). It separates implemented code, partial capabilities, missing work and live acceptance still pending; checked historical entries below are not a substitute for those acceptance checks.

## Active acceptance queue — November 5

This queue takes precedence over older implementation notes below. A checked implementation entry does not close a later reported regression or replace a live interaction check.

- [x] **November 6 recovery — compact activity and terminal sessions:** conversation activity collapses to one updating line, expands to compact action rows, and reveals only the selected output. The Graph toggle projects the same recorded events as a tree. Tool-launched commands appear once; source output uses its own measured layout. Disclosure changes invalidate prepared layouts. The real Metal previews are in `dist/previews/activity-{collapsed,rows,output,graph}.png`.
- [x] **Terminal/control recovery:** local Bash now runs in an OS PTY; SSH requests a remote PTY. Directory, variables, functions, completion and exit status persist. `shell_start` creates an independent terminal; `command_run` accepts its resource ID; `shell_input` supplies input to an executing program. `conversation_create` creates a separate blank chat, not an autonomous child agent. Tests cover terminal detection, interactive reads with a queued command, explicit shell selection and state isolation.
- [x] **Accessibility prompt recovery:** external dictation checks trust without prompting; an explicit typing-access request prompts at most once per app session. Returning from Settings refreshes the permission notice. Packaging preserves the previous bundle's signing certificate when available.
- Verification for this recovery: **363 tests in 67 suites passed** (345 desktop/shared tests plus 18 daemon tests), with normal access for temporary Keychain, Trash, audio encoding and loopback fixtures. Actual Metal activity previews were rendered and inspected. Real microphone/external-field delivery after granting Accessibility, live SSH PTY operation, and a physical disclosure-click walkthrough remain acceptance checks. This is a line-oriented terminal display; full-screen terminal emulation and resize propagation are still pending. Agent handoff and the workspace Tube map are being developed in the separate map task.

- [x] **November 6 Flash/live interaction review:** Gemini 3.8 Flash reviewed the full map. Fixed human-readable accessibility names, removed the non-document compose round trip, restored authored floating drafts on app activation after automatic hiding, and added Jump to latest output. The signed app passed 52 focused tests and a native accessibility check; command/setting/choice names, immediate typing and output navigation were exercised live. Annotated captures and checked model findings are in `dist/reviews/flash/2026-11-06-human-qa/`. Exact timed hide/restore and physical microphone/external-target acceptance remain open.
- [ ] **Interaction follow-up:** give the global/orchestrator composer a persistent destination label; make empty-pane actions contextual. Investigate intermittent automation frame lookup for main-canvas virtual controls. Source checks ruled out several map-only Flash hypotheses; do not treat them as confirmed regressions.

- [x] **November 6 dictation recovery and spacing:** preserve recognized previews in an unsent, visibly incomplete draft if final inference fails or capture overflows. Cancellation clears recovery text. Share native/external word-boundary insertion rules. App compilation and focused voice tests are recorded with the review bundle; physical microphone/external-field acceptance remains open.
- [x] **Gemma 4 operation-map review:** `gemma-4-31b-it` completed four bounded passes covering the complete Mermaid map and nine production files after billing was funded. The [checked review](../dist/reviews/gemma/2026-11-06/checked-review.txt) separates source defects, false positives, existing implementations and proposals. Fixed swallowed transcription input errors, persistent failed-session reporting and invalid-input finalization. Independent SDK checking also found and fixed the missing timeout on the focused AX field. Fifty-four selected tests, the isolated clipboard fixture and compiled routing/type reproductions passed. Physical microphone, external app and panel-animation acceptance remain open.

- [x] **November 6 junction release correction:** re-resolve hovered handles from current layout geometry and the release pointer instead of drawing the pre-drag junction. Nineteen focused checks pass, including released sidebar/internal junction positions. Physical drag/release acceptance remains part of the geometry pass below.

- Verification: all 282 tests in 54 suites pass; the native logo preview shows the unread count over the mark and no top-right controls. Physical microphone latency and real account/server requests remain pending.
- [x] **Latest microphone startup correction:** dedicated audio-input actor owns device negotiation/startup and reuses a stopped graph; authorized startup warms the graph alongside Parakeet. Removed the artificial hold delay and bounded external focus lookup to 120 ms. Added content-free timing diagnostics. Physical cold/warm microphone latency remains unverified.
- [x] **Notification placement:** removed the top-right bell and command-palette button. Unread count sits above the Sting mark; the brand opens the inbox. Keyboard command-palette access remains. Native attention preview inspected.
- [x] **Remote chat scope/reply correction:** freeze the initiating machine/directory and propagate it into actions; reject stale or mismatched targets instead of falling back locally. Preserve completed assistant text when final response output is empty. Real provider/server acceptance remains pending; the daemon still runs locally and uses SSH transport.
- [x] **Transcript selection implementation:** shared selectable transcript supports cross-message selection and full transcript copy; native editors retain their own text shortcuts. Physical drag/copy acceptance remains pending.
- [x] **Live dictation implementation:** the current hypothesis replaces itself against an immutable initial Sting draft/selection; finalization restores the draft, then inserts once. Inline waveform is used when a composer has focus. There is no session-duration cutoff. Bounded capture reports overflow, and an `AudioRecordingFile` actor streams private temporary CAF without retaining the full recording in memory. Preview ticks every 0.5 seconds; enabled/authorized voice warms the model in advance. Final text arrives before background history encoding. History quietly saves JSON plus optional native-bitrate AAC/M4A; it never auto-attaches a recording. Legacy CAF entries remain readable. Failed history saves retain the temporary capture.
- [ ] **Live dictation acceptance:** verify uninterrupted speech longer than 45 seconds, cancellation during inference, rapid stop/start and recording after a permission failure. Inspect JSON/M4A history after restart and cancelled capture. Check a focused Sting composer, a supported external text field, changed focus and no text field: no repeated hypothesis, exactly one final insertion, a populated fallback draft when needed, and no automatically attached audio. Actual Metal compact-overlay/inline-voice previews were inspected November 5; the physical microphone, selection/focus and live-centering checks are underway, not yet accepted. Warm reference inference suggests roughly 0.9 seconds to a first partial; this is not a measured physical-input guarantee.
- [ ] **Long-speech boundary quality:** check words spoken across segment boundaries; replace fixed cuts with silence-aware or overlapping segmentation if they lose/repeat words. The bounded inference backlog must report an actual overload without pretending the completed transcript contains all speech.
- [ ] **Established chat stays in its pane:** pressing `i`/Shift+`i` on an existing chat/reply must focus its embedded input immediately, with no floating composer flash. Send command → AI → command, revisit an old reply, and verify the correct branch, machine, working directory and live shell are retained. The transcript must stop scrolling at its last content, and the input must share the pane's material.
- [x] **Composer content geometry:** `ComposerContentLayout` shares one coordinate system for attachment chips, suggestions, status and editor bounds, including docked input. Regression coverage checks that these regions do not overlap. `SessionLayout` adds a centered draggable transcript/input grip and remembers input height per pane.
- Native isolated check, November 5: an established chat opened its embedded composer, and the inline waveform rendered in its toolbar. The check exposed a live attributed-text alias during dictation finalization; the original draft now takes an immutable copy. Automated pointer dragging was unavailable, so the separator's physical drag acceptance remains open.
- [ ] **Composer interaction redesign:** supporting actions left and settings/send right; secondary labels reveal on hover or keyboard focus, remain visible while their menu is open, and collapse without shifting the text editor. Use separate opaque anchored popovers, first-line icon/check alignment, broad pill sliders, visible focus and reduced-motion behavior. Exercise mouse capture outside a slider and keyboard adjustment; the composer must not resize when a menu opens.
- [x] **Composer toolbar geometry:** text, attachment and toolbar share a 24 pt leading guide; supporting controls and send use 40 pt targets with centered 20 pt icons and an 8 pt gap. Compact/expanded geometry is checked at narrow and wide widths. The screenshot annotation records the source measurements; live visual acceptance remains below.
- [ ] **App-wide spacing and sizing acceptance:** compare composer, settings, popovers, notifications and pane headers at narrow/wide sizes, both display scales and light/dark/glass themes. Consolidate repeated spacing into the owning component metrics and verify icon centers, content guides and consistent interactive targets. Do not treat the toolbar correction as completing the whole-app audit.
- [x] **Shared popup chrome and palette guides:** auxiliary windows share a 24 pt title inset and 16 pt close glyph in a 40 pt target; command palette heading, search, results and footer share one text guide. Remaining per-component discrepancies are recorded in [the spacing review](reviews/2026-11-05-spacing.md); live visual acceptance remains open.
- [x] **Compact option menus and form guides:** single-line choices use 40 pt rows and detailed choices use 52 pt rows through shared draw/scroll/reveal geometry. Settings and connection status align to the 24 pt content guide. Source and geometry checks passed; live appearance acceptance remains open.
- [x] **Notification and compact-surface spacing:** notification drawing, scrolling and keyboard reveal share named geometry; resize clamps the final row and clipped dismiss buttons lose their hit targets. Metadata/footer use 10 pt text. Ninety-eight isolated native checks passed. Voice notice icons align with headings, actions share insets, and toasts measure actual font width.
- [x] **Settings focus and shared sliders:** redraw no longer reattaches the active native editor; literal text input stays separate from hjkl navigation. Compact glass and stepped model sliders share geometry with 40 pt hit targets. An isolated native harness verified all 13 metric-slot rows, boundaries and focus preservation.
- [x] **Pane-header geometry:** drawing and pointer routing use `PaneHeaderLayout` for title, drag and close areas; close targets never overlap the drag area. Regression checks cover fractional origins and narrow/wide panes. Physical drag/rounding acceptance remains below.
- [x] **Optional FPS overlay:** command palette → `Debug: Toggle FPS Counter`. Shows submitted frames/second and average CPU frame preparation time; not GPU or display presentation time. Disabled by default; enabled mode schedules redraws for measurement.
- [x] **Independent spacing settings:** Window padding (`outerPadding`) and Pane spacing (`paneGap`) are separate typed settings; Cmd+K search aliases expose padding, gaps and gutters.
- [ ] **Pane geometry regression pass:** center junction handles in the visible gutter, keep one owner/hit target per junction, and preserve the grab offset while all touching dividers move. Verify small/large gaps, sidebar resizing, independent window/pane rounding, Cmd+B/Cmd+Shift+B, pane close/reopen, and uneven split layouts without clipping or duplicate grips.
- [ ] **Sidebar placement:** persisted Left/Right docking and the `Move Sidebar to Other Side` command are implemented, with geometry/junction regression coverage. Verify a live drag, resize and restart on each side after the workspace-view integration. Arbitrary sidebar docking as a `PaneTree` leaf remains open; the current sidebar is a separate reserved strip.
- [ ] **Popup first frame:** glass surfaces now lay out and request their lower-window backdrop before presentation, with a cancellable, bounded warmup instead of waiting for the housekeeping timer. Verify a cold command-palette opening over another Sting window, repeated opening and immediate Escape. Native fallback remains necessary when capture is denied or startup exceeds the warmup deadline.
- [ ] **Settings live round trip:** with General, Glass and JSON editors open, change a value by dragging, keyboard and external file edit; every view and the JSON must agree after save and restart. Check conflict/error feedback and no alpha jump when opening a popover. Keep Toggle Glass as the quick action and Glass settings as the detailed editor; aliases must not produce duplicate palette rows.
- [ ] **Dynamic observations through the real AI:** ask for an SSH GPU sparkline and a workspace token/TPS rollup; verify a real `column_set` call, a running collector or authoritative metric, visible samples and errors, and matching units/provenance. Current numeric collectors and definitions exist; an open structured observation schema, precise currencies, container/VM views and richer rollups remain separate work below.
- [ ] **Readable workspace coordinator:** refactor `MetalWorkspaceView` into named responsibilities/helpers, hoist repeated UI/wire literals to their owning constants/types, and preserve edit/focus/scroll/composer/pane behavior. Review the resulting diff and run focused regressions before treating cleanup as complete.

### Still open beyond this pass

- [ ] Nested appearance settings in the command palette, including inline adjustable controls. The current typed registry generates grouped settings, but it is not an executable Swift/Lua plugin loader.
- [ ] Dictation history retention: AAC/M4A compression is implemented; define a retention/size policy, expose cleanup controls and reconcile orphan history/temporary captures after interrupted or failed cleanup. Preserve explicitly referenced recordings.
- [ ] Watch selected processes independently of the composer and relay status/output/metrics into resources and notifications.
- [ ] Full PTY interaction and reconnecting a detached daemon after app restart. Saved shell history alone cannot restore a terminated process or environment.
- [ ] Email cells through a real mail adapter and native multimodal provider payloads.
- [ ] Markdown inline parsing, measured layout/selection fidelity and cached drawing; remote file editing/hex/Trash remain unavailable.

### Chat pane and missing reply follow-through

- [x] Embed composer into the existing pane material, with compact input and one shared transcript/input layout. `SessionLayout` owns the boundary; the docked editor adds no second material layer.
- [x] Clamp transcript scrolling to content height on scroll, resize and streaming updates; follow new output only when already at the end.
- [x] Reject empty model turns as a visible failure, retain the user's request and recover completed-output text when a provider omits text deltas. Saved evidence: the SSH stats request returned an empty assistant turn with no action calls; it was incorrectly marked complete. Existing empty replies now show an explicit missing-reply message.
- [x] Validate mixed tool/text continuation and empty provider responses. 225 tests in 39 suites passed; signed build packaged.
- [ ] Live visual check of the compact embedded input and physical scroll-to-end behavior. The Mac was locked during the attempted desktop check; production workspace was not relaunched.

### Current appearance and pane pass

- [x] Additive popup glass: match the full window/panel tint; include lower Sting windows in popup backdrops while excluding self/higher layers. Isolated native 50% over 50% check passed (maximum RGB deviation 0.035, two active capture layers).
- [x] Sidebar/footer share pane fill, border and corner policy with uniform gutters and no overlapping tint rectangles.
- [x] Shared intersection handles resize all touching splits, including sidebar T-junctions. Captured original geometry preserves grab offset; one handle per intersection.
- [x] Theme accent for insignia/wordmark; blue glow remains the attention indicator. Themed toast surface and composer/popover glass. Leading header drag slot stays reserved when hidden. Final validation: 220 tests in 38 suites passed; native layered-popup and controls previews inspected; signed bundle verified. Physical junction dragging remains to be exercised in the installed app.

- [x] Replace blur crossfade with actual Gaussian radius; newest-frame capture/filter actor per backdrop layer, fixed native fallback without capture permission. Edge transition measurements: 0/7/31/125 pixels for radii 0/2/10/40, with opacity unchanged.
- [x] Independent Rounded windows / Rounded panes settings; consistent fill, border and clipping radii.
- [x] Initial shared outer/inter-pane gutter geometry counted split width once. Superseded by independent Window padding / Pane spacing in the active queue; physical uniformity checks remain pending.
- [x] Persisted sidebar width via drag. Pane header drag and directional keyboard swaps preserve pane identity/content.
- [x] Hover handles owned once by each split/sidebar boundary, plus pane header grips. Only one hovered target is rendered.
- [x] Typed feature-owned settings registry generates grouped General controls; keeps existing settings.json and actor persistence.
- [ ] Nested command-palette settings with inline sliders and hjkl adjustment. Current General settings are grouped; detailed Glass window retains continuous sliders.
- [ ] Physical walkthrough of pane dragging, resizing, and screen-capture consent on the installed app. Validation: 218 regression tests passed; final 25 focused checks passed. Native isolated screenshots verify 2/40 px blur and one divider handle; signed bundle verified.


Updated 2026-11-05. Checked means implemented with evidence below; pending visual checks are explicit.

## Current follow-through

- [x] Unify non-secret app preferences in versioned `settings.json`. Migrate UserDefaults/keymap once; observe external edits, refresh open controls and menu bindings, preserve independent draft changes, reject conflicts/invalid fields, repair invalid JSON explicitly, and flush ordered actor writes at exit. General/Keyboard/JSON now share one store; JSON Save does not need another Apply. Full native regression: 209 tests; isolated integration covers 40 rapid writes, file → UI, repair and restart. [Settings audit](SETTINGS-AUDIT.md).
- [x] Check glass tint with the production Metal renderer: requested 8/28/50/95% matches rendered alpha within 8-bit rounding. Tint-alpha checks retained. The original Blur mix implementation was superseded by real Gaussian backdrop filtering (see current pass). Perceived whole-window transparency still needs visual judgment.

- [x] Add separate Blur and Opacity sliders in the existing Glass control window. Preserve off-center thumb grabs, capture one slider until mouse release, ignore drags started elsewhere, and repaint during tracking. Tab switches control; arrows and Shift+arrows adjust. Both amounts persist; old blur toggles remain compatible. Fourteen focused checks and isolated native drag/persistence/keyboard checks passed, including 40 repeated drags. Interactive surfaces reject native background-window dragging. The original native frost blend is superseded by the current Gaussian-radius path.
- [x] Replace the focus-dependent full-window Glass effect with an explicitly active native frosted backdrop. Keeps the saved tint untouched when auxiliary windows open; no focus spoofing or private API. The standalone focus harness could not obtain a key window in this execution context; the failed harness was removed. Visual comparison of the material after relaunch remains pending.

- [x] Glass opacity slider: `⌘K → Glass: Adjust Opacity…` opens a custom-rendered continuous control with live preview across windows, 1% arrow steps (Shift: 10%), Reset and Escape/Cmd+W close. Drag changes persist on release/close; keyboard changes persist immediately. Twelve focused checks passed; isolated native input check passed drag-outside-track, release persistence, arrow adjustment, Reset and Escape. Dark/light slider previews inspected through the production Metal backend; paper preview also rendered. Full glass aesthetic refinement remains open below.

- [ ] Finish visual refinement of Glass against [Tanmay M — glass card over greenery](https://dribbble.com/shots/26176217-Glass-Card-UI-Inspired-By-Liquid-Glass) and [Ufinity — glass sidebar](https://dribbble.com/shots/26138509--Liquid-Glass-Effect-Sidebar-UI). Implemented: blur defaults on, focus-stable native frosted material, reduced default tint, compensated window/pane alpha and softer pane corners. Text/icons stay opaque; explicit saved blur/opacity choices survive. The first native preview was rejected as too opaque; revised native preview launched but desktop inspection timed out. Recheck the revised appearance over nature and text-heavy windows before calling this visually finished. Keep palette/material independent and avoid duplicate Glass commands.
- [x] Microphone consent distinguishes unrequested, pending, denied and restricted states. Keep permission-panel geometry stable, lay out/redraw the Metal surface before presenting, and offer Settings when macOS cannot prompt again. Actual OS consent and microphone input still need a live check.
- [x] Bounded concurrent daemon requests prevent a slow SSH discovery request from serially blocking snapshots. Polling retries transient errors instead of permanently stopping. Captured editor selection/scroll is restored on close.
- [x] Configurable filesystem roots in `filesystem.json`; default Home and `/` expose actual directories. Normal-mode `r` and `⌘R` refresh discovery and reconcile vanished provider entries while retaining saved chats. Ranked shortcut table: [Vim mappings](VIM_MAPPING.md).
- [x] First dynamic-column slice: persisted definitions, built-in/subtree metrics, unit-matched sums and bounded local/SSH numeric collectors; real sampled sparklines. `column_set`, `column_remove` and `resource_discover` are available to AI tools. Restored collectors remain paused until explicitly configured again; end-to-end live AI/UI checks remain pending.
- [x] Concurrency review follow-through: ordered persistence off the graph actor, local filesystem work off UI/state actors, and notebook invalidation independent of metric-only updates. A mutation gate retains Save/Delete/Undo ordering across I/O waits; results and policy are revalidated before application. [Component audit](reviews/2026-11-04-concurrency.md).
- [x] Replace blocking process/session/daemon pipe loops with bounded, nonblocking descriptor adapters. Verify partial reads, slow consumers, cancellation, broken pipes, split UTF-8 and output-before-exit. No third-party dependency added.
- Validation for concurrency follow-through: all 199 tests in 36 suites passed, including native temporary-file Trash/Undo and separate-daemon persistence. Optimized 100,000-line notebook preparation: 56.5 ms cold, metric-update p95 0.018 ms with no rebuild, cached scrolling layout p95 0.045 ms. The 100,000-resource profile reached 461 MiB; this is not an end-to-end UI performance guarantee. [Profile details](PERFORMANCE.md#concurrency-follow-through-november-4).
- Packaged `dist/Sting.app` with the existing signing identity and verified its nested signatures. The packaged daemon answered 40 correlated snapshot requests and shut down cleanly at input EOF. Relaunch and physical UI walkthrough remain user-controlled to preserve open drafts.
- [ ] Live multi-server scrolling/editing/cancellation walkthrough; incremental snapshot transport and content indexing if measured larger workloads require it. Startup migration, small settings writes and visible Markdown drawing remain synchronous work to monitor.
- Validation on November 4: 57 targeted tests across 10 suites passed; final voice-only rerun passed all 7 tests. Permission/pending/denied previews rendered through the production Metal backend and inspected for clipping. Signed `dist/Sting.app` rebuilt. Actual macOS consent, microphone capture and physical keyboard walkthrough remain pending.

- [x] Restore canonical local Home/disk entries to their machine when older saved state put them under an SSH host; prevent moving those filesystem roots across machines. Regression reproduces the misplaced `/` entry and compares its children with the real Mac root directory. SSH listing program now lives in `SSHFileCommands.listDirectory` at the top of its owning file. Twelve discovery/SSH checks passed.
- [x] Remove the unread-count suffix beside the STING wordmark. Attention color/glow remains; the unread count now sits above the Sting mark and in the inbox. The top-right bell was removed in the latest pass.
- [x] Centralize discovery ID namespaces/digest framing, filesystem conventions, project discovery policy, SSH config directives and transport options. Markdown prefixes now have one typed interpretation shared by drawing and measurement. Existing persisted discovery IDs are preserved; no dependency added.
- [x] Remote filesystem browsing via the existing OpenSSH adapter: host expansion exposes Home and /; lazy nested listings preserve filenames, hidden state and explicit machine origin. Read-only text previews never fall back to local paths; remote editing/hex/Trash are rejected. Real arxiv.gg check: 47 home entries and 83 entries in its arxiv directory. Regression checks include host/projection identity, failure framing and local-path protection.
- Validation: all 42 selected tests across discovery, remote browsing, shell sessions, actions, typed boundaries and rendering passed after consolidation. Packaged with the existing signing identity; no dependencies added.
- [ ] Complete focused Gemini Markdown review: source-only request prepared, but the service returned HTTP 402 Payment Required and no review. Independent findings and next steps are in [Markdown assessment](reviews/2026-11-03-markdown.md). Inline parsing, measured layout caching and source-range selection remain unfinished.

- [x] Code-only Gemini security/correctness review: 19 files / 2,208 lines, separate system prompt, no incident report or chat context. Independently checked all five findings; recorded false positives and the conditional filesystem issue in [security review](reviews/2026-11-03-security.md).
- [x] Keep shell command IDs out of executable framing syntax: quote as printf data, reject reserved/framing IDs. Actual Bash regression verifies quotes/placeholders cannot execute extra commands and the next queued command still completes. Eight shell-session tests passed.
- [x] Expand dense RemovalSelection into named graph-root, traversal and physical-path phases with early guards. Preserve selection/undo order and behavior. All 34 selected deletion, native Trash, undo and action tests passed.
- [x] Fix SourceTextRenderer's invalid range on a padding-only clipped notebook viewport. Two regressions plus existing render/interaction checks: 21 tests passed. Recorded the 18-file UI review and remaining normalization work in [UI review](reviews/2026-11-03-ui.md). Signed app rebuilt using the existing Developer ID; live scrolling walkthrough remains pending.
- [ ] Extend the working numeric-column slice to an open observation schema and source registry: precise currencies, typed units and structured collector output. [Architecture and boundaries](ARCHITECTURE.md#dynamic-observations-and-rollups--first-slice-and-target).
- [ ] Structured collectors and views for containers, VMs and services; incremental sampling and source provenance beyond the current single finite-number script result.
- [ ] Field-specific incremental rollups with source deduplication, units, time windows and provenance: sums, weighted means, distinct sets and authoritative aggregates. No blind addition of host/process metrics or mixed currencies.
- [ ] Fix physical Trash planning for case-variant paths on case-insensitive volumes using platform-aware identity without following symlinks into their targets. Temporary-file reproduction confirmed two planned paths for a parent and its case-variant descendant; current rollback prevents claiming the failed group was removed.
- [ ] UI review follow-through: Markdown layout/selection and tab expansion, popover Tab/arrow coverage, contextual close-control geometry and tiny-pane interaction. No speculative GlassHost leak fix.

- [x] Follow-up Gemini duplication/antipattern pass on five revised files (495 lines): both reported concerns disproved with compiled reproductions; no speculative rewrite. Saved reusable evidence-based review prompt in [follow-up review](reviews/2026-11-03-followup.md).

- [x] Gemini 3.8 Flash review of seven files / 528 lines, including common AI-code antipatterns; independently reproduced findings and rejected false positives. See [review](reviews/2026-11-03-gemini.md).
- [x] Fix scope-aware automatic shortcuts: normal mode excludes count digits and overlapping sequence prefixes; remapping preserves existing generated bindings where available. Explicit ambiguous mappings are rejected; automatic assignment remains supported.
- [x] Bound execution-session continuation traversal: one iterative visited set stops cyclic sessionID references and preserves the original target. Cycle and 1,000-link history regressions pass.
- [x] Share typed KeyChord/KeySequence parsing for registry validation and event input; normalize aliases before prefix matching. Consolidate latest-message traversal and reuse a single WorkspaceIndex for continuation. 40 focused tests in seven suites passed; signed app rebuilt with the existing Developer ID.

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
- [ ] Voice follow-through: segment-boundary quality, model unloading/memory-pressure handling, input-device chooser and configurable hold chord. Live partials/history are tracked in the active queue above.
- [ ] Accessible tree rows, full tab traversal/focus rings/tooltips for every custom control.
- [ ] Richer chart interaction; explicit JSON line/bar/scatter plots and a common view-kind registry exist. Pane resizing/persistence are implemented; physical geometry regressions are tracked in the active queue above.
- [ ] Linux daemon port and other-language implementations with common conformance tests.
- [ ] Remote daemon transport, remote metrics, process-tree supervision and full-screen terminal emulation.
- [ ] Full reconnect/refresh/error coverage for both provider adapters.
- [ ] Supplied theme MP4 remains undecoded by the available OS video decoder.

## Evidence

- Latest integrated verification, November 5: **260 tests in 47 suites passed** (`/tmp/sting-integrated-nov5.log`). This includes composer content geometry, session input resizing, settings search and speech/history regressions. Physical installed-app acceptance is still underway.
- Warm voice probe (`/tmp/sting-voice-warm-timing.log`): load + warmup **8.5845 s**; 0.5 / 1.0 / 1.5 / 1.8819-second reference inputs inferred in **0.4116 / 0.4211 / 0.4253 / 0.4246 s**. The 0.5-second preview tick plus inference suggests roughly **0.9 s** warm first-partial latency; not an actual microphone end-to-end measurement. Eleven focused speech/history checks passed, including native AAC round-trip (32,000 decoded frames for two seconds at 16 kHz, 26,539 encoded bytes).

- Earlier full run, November 5: **241 tests in 42 suites passed**, including temporary Keychain, macOS Trash and loopback checks run with the required expanded permissions. This is regression evidence, not a physical microphone/keyboard/drag walkthrough.
- November 5 opt-in speech integration: the **installed Parakeet model and reference recording passed**, including the live-finalization path, in **7.683 seconds**. Actual Metal previews of **notebook inline voice** and the **compact voice overlay** were rendered and inspected. These checks do not establish continuous real microphone quality or external-app insertion.
- Earlier baseline: 148 tests in 27 suites passed, including index equivalence, 10k-deep traversal, settings alias compatibility, proportions, SSH command locations and shell quoting. `scripts/dev.sh check interactions` separately passed native Core Text hit testing, word/line selection, original-text preservation, macOS drag payload/deduplication and button centering checks. The preceding 101-test run also exercised the actual installed Parakeet model/reference recording. Other coverage includes selection offsets/Unicode, hidden files, global shell routing, cycle-safe drops, Glass opacity, contrast, pane geometry, audio formats, credentials, callback HTML, migration, daemon restart, Keychain and OAuth-loopback fixtures.
- Tool-loop evidence: nine actual-daemon/HTTP checks (allow, deny, cancel × Responses, Chat Completions, Claude), plus streamed argument assembly, native continuation replay, scope revalidation, UI acknowledgement and persisted history tests. No external model accounts used.
- Real reference audio: “Sting keeps my workspace connected.” → exact same transcription.
- Fresh app screenshot confirmed transparent themed mark, shared metric anchors, header-free slots and clear disclosure icons.
- Build/release packaging passes. Final microphone and remaining interaction checks are tracked above rather than marked complete.
