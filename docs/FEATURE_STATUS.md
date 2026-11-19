# Sting — feature map and request audit

Reviewed November 5, 2026 against the current source, regression tests and recorded verification. This maps product capabilities, not Git branches. It deliberately separates implemented code from a working interaction in the installed app.

**I — Implemented:** source and regression evidence exist. **P — Partial:** a useful slice exists, but the requested capability has material limits. **U — Unverified:** implementation exists, but a reported interaction still needs a physical/live check. **M — Missing:** not implemented. A parent category can contain several statuses.

Latest recovery verification (November 6): **363 tests across 67 suites passed**, including compact activity disclosures, terminal input, queued-command isolation and independent shell selection. Actual Metal list/output/graph previews were inspected. Accessibility grant recognition, physical disclosure clicks and remote PTY behavior still need live acceptance.

Previous recorded verification: **282 tests across 54 suites passed**; 98 isolated native notification checks and a Settings/slider input harness also passed. The latest pass adds actor-owned microphone startup, logo-only notification access, scoped SSH action targets, completed-response recovery and whole-transcript selection. The spacing pass covers composer, popup chrome, menus, settings, notifications, voice notices and pane headers. The installed Parakeet reference transcription plus live finalization check previously passed in **7.683 seconds**. These are not proof of microphone input, smooth physical dragging, production-provider replies or sustained multi-server responsiveness. Physical installed-app checks remain separate; see [active acceptance queue](TODO.md#active-acceptance-queue--november-5).

```mermaid
flowchart LR
  app["STING · native smart workspace"]
  app --> core["Core / concurrency"]
  app --> resources["Resources / files / SSH"]
  app --> panes["Panes / window layout"]
  app --> appearance["Themes / settings"]
  app --> notebook["Composer / notebook"]
  app --> models["AI / connectors / actions"]
  app --> voice["Voice"]
  app --> input["Navigation / notifications"]
  app --> metrics["Dynamic observations"]
  app --> delivery["Performance / delivery"]

  core --> c1["I · Typed resource graph, wire protocol, actors"]
  core --> c2["I · Separate runtime, providers, renderer, desktop"]
  core --> c3["P · Daemon: local child process; no reconnect"]
  core --> c4["P · Constants and semantic cleanup ongoing"]
  resources --> r1["I · Real Home + / + configurable roots"]
  resources --> r2["I · Lazy SSH directories + read-only previews"]
  resources --> r3["I · Local text/hex editing, Trash, grouped undo"]
  resources --> r4["U · Real permission prompts, discovery refresh"]
  panes --> p1["I · Tree/content/inspector split layout"]
  panes --> p2["U · Drag, resize, junctions, close/restore"]
  panes --> p3["P · Sidebar left/right; not arbitrary pane docking"]
  appearance --> a1["I · Dark/light palettes; separate glass material"]
  appearance --> a2["U · Blur/opacity, rounding, spacing across surfaces"]
  appearance --> a3["I · Versioned JSON, typed registry, live sync"]
  appearance --> a4["M · Nested inline palette settings / plugin loader"]
  notebook --> n1["I · Shared chat + shell identity and typed cells"]
  notebook --> n2["U · Established chat uses embedded composer"]
  notebook --> n3["I · Context chips, selection/copy, basic source views"]
  notebook --> n4["P · Markdown, plots, provider-neutral exports"]
  models --> m1["I · ChatGPT, OpenAI-compatible, Claude adapters"]
  models --> m2["I · OpenRouter/custom endpoints + advertised controls"]
  models --> m3["I · Typed tool registry, approvals, activity cards"]
  models --> m4["U · Live account/tool completion and saved login"]
  voice --> v1["I · Own Parakeet adapter + waveform + partials"]
  voice --> v2["I · Quiet JSON + AAC history; inline audio view"]
  voice --> v3["U · Long physical speech + target insertion"]
  voice --> v4["P · Batch segments; retention policy missing"]
  input --> i1["I · Scoped focus, remappable commands, Vim tree keys"]
  input --> i2["I · Tree/inbox multiselect, counted delete, y/n"]
  input --> i3["U · Global Esc/voice, real key and drag walkthrough"]
  input --> i4["M · Full Vim editor and remaining motion proposals"]
  metrics --> d1["I · Headerless per-row slots + adaptive units"]
  metrics --> d2["P · AI-defined numeric collectors, sums, sparklines"]
  metrics --> d3["U · Live SSH GPU / TPS / token rollup requests"]
  metrics --> d4["M · Rich observations / independent process watches"]
  delivery --> q1["I · Native macOS crypto; pinned Swift Crypto for Linux; signed app"]
  delivery --> q2["I · Viewport rendering + isolated scale profiles"]
  delivery --> q3["P · Private repo configured; release/push audit separate"]
  delivery --> q4["U · Live multi-server load / memory baseline"]

  classDef implemented fill:#163d32,color:#d9f3e5,stroke:#4eaa87
  classDef partial fill:#493d1f,color:#fff0bb,stroke:#c8a24f
  classDef unverified fill:#23384e,color:#dfecff,stroke:#6e9dcb
  classDef missing fill:#463039,color:#f5dce4,stroke:#b2778d
  class c1,c2,r1,r2,r3,p1,a1,a3,n1,n3,m1,m2,m3,v1,v2,i1,i2,d1,q1,q2 implemented
  class c3,c4,p3,n4,v4,d2,q3 partial
  class r4,p2,a2,n2,m4,v3,i3,d3,q4 unverified
  class a4,i4,d4 missing
```

## November 7 layout and tabs update

The desktop now stores view tabs within generic panes. Workspace, Open views, Tasks, Navigation, Inspector and resource views share the same transferable tab type. Native drag sessions can move tabs between panes and windows or create detached native windows; per-window layouts are persisted. Physical pointer acceptance remains separate from regression coverage. Horizontal and vertical strips and the Open views navigator reference the same tab identities. Tab strips stay visible; the former collapse controls are removed, including for older saved layouts. Single-click browsing reuses a preview; explicit opening keeps a tab. Tabs can be reordered or moved between resource panes without changing resource ownership. Pane positions, active tabs, orientation, per-tab scroll offsets and per-navigator view choices are persisted, with migration from single-resource pane snapshots. Workspace, Open views and Tasks are independent navigator modes. Closing a tab does not delete its resource. Native editor close protection still applies when switching away from unsaved edits.

This supersedes the reserved-sidebar and missing-tab descriptions below: the sidebar is an ordinary movable pane, and AI pane arrangement uses acknowledged, atomic requests. Regression and renderer checks cover these implementations; a full physical keyboard/pointer walkthrough remains separate.

## What each branch really supports

| Area | Current implementation and evidence | Remaining boundary / request |
| --- | --- | --- |
| Native foundation | Custom display lists and Metal drawing, Core Text shaping, AppKit for OS windows/input/accessibility. No SwiftUI or web renderer in the app. Modules and dependencies are explicit in [Package.swift](../Package.swift); [architecture](ARCHITECTURE.md) describes the boundaries. | Go/another runtime or WebGPU/Linux renderer is an architectural replacement point, not an implemented backend. OS-level AppKit services are intentional dependencies. |
| Concurrency | `WorkspaceEngine`, persistence, index preparation, notebook preparation, speech and collectors use actors; descriptor adapters handle nonblocking pipes. [ActorIOTests](../impl/swift/Tests/StingTests/ActorIOTests.swift), [DaemonConcurrencyTests](../impl/swift/Tests/StingTests/DaemonConcurrencyTests.swift), [AsyncPipeTests](../impl/swift/Tests/StingTests/AsyncPipeTests.swift). | Actors do not automatically make blocking work safe. Startup migration, large snapshot decode/projection and visible Markdown work remain profiling targets. Multi-server physical scrolling is not signed off. |
| Resource graph | Workspaces, machines, directories, chats, messages, processes and artifacts share parent/child identities. Discovery is real; mock example resources are no longer the runtime foundation. [Messages](../impl/swift/Sources/StingProtocol/Messages.swift), [DiscoveryTests](../impl/swift/Tests/StingTests/DiscoveryTests.swift). | A machine is an aggregate resource, not literally `/`. Expand its `/` child for the disk root. Projects are shortcuts and can coexist with filesystem entries. |
| Local browsing | Configurable `filesystem.json`, Home and `/`, lazy expansion, hidden-file visibility, refresh/reconciliation, explicit failures. [ResourceDiscovery](../impl/swift/Sources/StingProviders/ResourceDiscovery.swift), [LocalBrowsingConfiguration](../impl/swift/Sources/StingProviders/LocalBrowsingConfiguration.swift). | A stale/cancelled/denied listing must not look like a successful empty directory. Recheck the user's Downloads/root case with actual access grants. Root-config changes currently require relaunch. |
| SSH browsing | Existing OpenSSH configuration discovery, grouped SSH hosts, remote Home and `/`, lazy nested listing, origin-preserving text previews. [SSHFilesTests](../impl/swift/Tests/StingTests/SSHFilesTests.swift); recorded real-server listing in [TODO](TODO.md). | No remote text/hex save or remote Trash. A successful `printf` is connection evidence only; it is not directory discovery or health monitoring. Agent requests still need a real discovery/collector action. |
| Editing and removal | `i` edits supported local text or hex; text encoding detection, conflict-checked writes, grouped removal, local macOS Trash, bounded semantic undo, counted dialogs and y/n. [EditingTests](../impl/swift/Tests/StingTests/EditingTests.swift), [MultiDeleteTests](../impl/swift/Tests/StingTests/MultiDeleteTests.swift), [UndoAndFileTests](../impl/swift/Tests/StingTests/UndoAndFileTests.swift). | 4 MiB edit limit; hex is byte replacement, not insert/delete. Undo is in-memory, not restart-persistent. Case-variant physical-path deduplication remains a known deletion edge case. Physical `i`/focus/permission flow needs regression acceptance. |
| Panes | Split tree/content/inspector, full-height default inspector, identity-preserving close/restore and rearrangement, keyboard resize, shared divider and intersection handling. [GlassThemeTests](../impl/swift/Tests/StingTests/GlassThemeTests.swift), [WorkspaceInteractionTests](../impl/swift/Tests/StingTests/WorkspaceInteractionTests.swift). | Independent outer padding/inter-pane gaps and centered session-divider resizing have integrated regression coverage; physical uniformity and junction drag acceptance remain pending. Sidebar has persisted left/right placement and width, but is a reserved strip, not an arbitrary `PaneTree` leaf. Animated interaction quality still needs the installed-app walkthrough. |
| Appearance | Sting, Gruvbox, Mirage, Atom Dark, Light and Paper palettes. Glass is independent of the palette. Separate window/pane rounding, pane gap, sidebar width/side, tint and Gaussian background blur, with independent outer window padding and inter-pane gaps. [AppearanceSettings](../impl/swift/Sources/StingRender/AppearanceSettings.swift), [GlassThemeTests](../impl/swift/Tests/StingTests/GlassThemeTests.swift). | No claim that final glass aesthetics are approved. Capture permission gives adjustable blur; without it there is a native fixed-frost fallback. First-frame popup/material consistency remains a live acceptance item. |
| Branding | Transparent insignia, theme-colored mark/wordmark, blue attention glow, notification count at the bell rather than after STING, footer inscription with aspect-preserving layout and hover glow. [AvatarRenderer](../impl/swift/Sources/StingRender/AvatarRenderer.swift), [WorkspaceChrome](../impl/swift/Sources/StingRender/WorkspaceChrome.swift), [NotificationAndVisibilityTests](../impl/swift/Tests/StingTests/NotificationAndVisibilityTests.swift). | Verify the final inscription remains readable at narrow widths and across themes; rendering an outlined font asset does not itself verify the linguistic transcription. Visual refinement is separate from notification behavior. |
| Settings | Feature-owned typed descriptors generate grouped controls. One versioned `settings.json`, actor writes, external-edit observation, validation, conflict handling and migration. [SettingsTests](../impl/swift/Tests/StingTests/SettingsTests.swift), [SettingDefinitionTests](../impl/swift/Tests/StingTests/SettingDefinitionTests.swift), [settings audit](SETTINGS-AUDIT.md). | Full nested command-palette settings with inline sliders are missing. This registry is not an executable plugin system. Keyboard Apply is intentionally separate from JSON Save. End-to-end simultaneous UI/JSON/slider edits still need live acceptance. |
| Composer and context | `@` context, attachments, drop previews, draft ownership, route/approval/model controls, scoped focus, global fallback and auto-hide. New compact icon-first toolbar has reveal easing and shared hit geometry. `ComposerContentLayout` unifies chips, suggestions and text bounds so docked attachments do not overlap text. [ComposerToolbarTests](../impl/swift/Tests/StingTests/ComposerToolbarTests.swift), [ComposerDraftTests](../impl/swift/Tests/StingTests/ComposerDraftTests.swift). | Latest hover/focus/menu/slider behavior needs physical acceptance. Existing authored text must never be silently retargeted; an empty draft may follow selection. Drag/drop polish and global Escape have code coverage, not universal OS-input verification. |
| Smart notebook | Typed command/Markdown/action cells render one chronological session. Compact disclosures and the activity tree use the same recorded events. A chat shares a persistent Bash context per machine; AI outputs and spawned commands retain the selected conversation branch. Embedded composer reuses the input editor. Outputs can be pinned above the scrolling chat or opened in a separate pane. User pins and dismissals persist; `chat_pin` allows one automatic AI pin per conversation and respects user choices. Visible terminal dimensions propagate to local/SSH PTYs, delivering SIGWINCH; dedicated output panes take precedence over previews. [ChatPinTests](../impl/swift/Tests/StingTests/ChatPinTests.swift), [ShellSessionTests](../impl/swift/Tests/StingTests/ShellSessionTests.swift), [SessionLayoutTests](../impl/swift/Tests/StingTests/SessionLayoutTests.swift). | User-reported floating composer on established chats remains open until reproduced/fixed/accepted live. Terminal output supports basic cursor redraw/erase operations, rather than a complete terminal emulator. SSH resizing still needs live acceptance. Environment survives only while its daemon is alive. History does not resurrect an old process. |
| Routing | Automatic command/text routing, explicit shell/model choice, selected execution machine/cwd, natural-language `ls please` routed to AI, direct user command authorization. [CommandLocationTests](../impl/swift/Tests/StingTests/CommandLocationTests.swift), [ShellSessionTests](../impl/swift/Tests/StingTests/ShellSessionTests.swift). | Automatic intent detection remains heuristic and can be ambiguous; explicit mode must stay available. Confirm command → AI → command in the installed app, including global `Esc Esc`, old replies, remote home and retained shell variables. |
| Text and charts | Select/copy preview text, line-numbered source views with basic syntax highlighting, image view, local hex, explicit `.chart.json` line/scatter/bar plots, native sparklines. [SourceTextTests](../impl/swift/Tests/StingTests/SourceTextTests.swift), [RenderTests](../impl/swift/Tests/StingTests/RenderTests.swift), [view limits](VIEWS_AND_FILES.md). | Markdown is a limited line/prefix parser, not CommonMark: inline emphasis/links/tables and source-range fidelity need work. Plots are not gnuplot/Chart.js equivalents: zoom, inspection, streaming chart series and more types are missing. No real email cells. |
| Providers and models | ChatGPT account flow, OpenAI Chat Completions/Responses, Anthropic Messages, custom and OpenRouter endpoint presets; streamed text, tools and reported usage. Provider-advertised thinking/speed controls, timestamp/version model ordering, scroll accumulation. [ProxyTests](../impl/swift/Tests/StingTests/ProxyTests.swift), [InferenceOptionsTests](../impl/swift/Tests/StingTests/InferenceOptionsTests.swift), [ModelMenuTests](../impl/swift/Tests/StingTests/ModelMenuTests.swift). | Native image/audio/email model payloads are missing; a local attachment is not proof the provider received multimodal content. Claude thinking/speed are not advertised by this adapter. Live saved-login/restart and tool completion require actual account acceptance. |
| Tool protocol | Typed names/fields/schema, canonical registry, execution policy, bounded results, cancellation, UI acknowledgements and readable activity cards. Includes list/read/discover/rename/remove, file edit, command run, SSH connect, open UI and configure/remove column. [BuiltinAction](../impl/swift/Sources/StingProtocol/BuiltinAction.swift), [ToolCallingTests](../impl/swift/Tests/StingTests/ToolCallingTests.swift), [ActionTests](../impl/swift/Tests/StingTests/ActionTests.swift). | Empty replies now fail visibly instead of claiming success. Real model choice to call the right tool is not proven by fixture tests. No general third-party connector/plugin loader or protocol for arbitrary injected UI code. |
| Dynamic slots | Headerless row-specific metrics, automatic unit scaling/separators, aligned slots. Open column IDs/units, metric/subtree sources, bounded numeric script collectors, unit-matched sums, measured sparkline history. [LiveColumnsTests](../impl/swift/Tests/StingTests/LiveColumnsTests.swift), [ComputedColumn](../impl/swift/Sources/StingProtocol/ComputedColumn.swift). | AI-authored numeric collection is implemented; richer observation records, precise money, container/VM schemas, timestamp-aware reducers and deduplicated authoritative rollups are not. Restarted collectors intentionally pause. Independent process watch/relay is missing. |
| Voice | Own CoreML Parakeet adapter, time-domain waveform, revisable partial text, no fixed session-duration stop, explicit bounded-overflow error, quiet private JSON/native AAC-M4A history, inline local audio playback for explicitly attached audio, 0.5-second preview ticks and authorized model warmup. Final text is delivered before history encoding; recording never auto-attaches. [LiveTranscriptionTests](../impl/swift/Tests/StingTests/LiveTranscriptionTests.swift), [SpeechTests](../impl/swift/Tests/StingTests/SpeechTests.swift), [voice details](VOICE.md). | Live preview uses repeated batch recognition with fixed 10-second commits, not a true incremental decoder. Long-speech boundary accuracy, physical capture/start latency and external insertion need checks. AAC compression is implemented with a native-selected bitrate; retention and orphan reconciliation are missing. Warm reference inference suggests around 0.9 seconds for the first partial; physical capture latency is unverified. |
| Keyboard and notifications | Remappable scoped commands, counts, h/j/k/l, gg/G, gt row prompt, V row selection, Cmd+B/Shift+Cmd+B. Shared multiselect model for tree/inbox; normal `n`, move/open/read/dismiss/approve/decline; themed attention mark/toasts. [CommandTests](../impl/swift/Tests/StingTests/CommandTests.swift), [TreeSelectionTests](../impl/swift/Tests/StingTests/TreeSelectionTests.swift), [NotificationController](../impl/swift/Sources/StingDesktop/NotificationController.swift). | Full Vim text editing is missing. Proposed half-page, center-row, yank, marks and extra folds remain proposals in [Vim table](VIM_MAPPING.md). Physical focus-leak/gt/gg/notification hotkey acceptance is still required. |
| Persistence and deployment | Versioned graph, portable conversation folders, private credential store, standalone `stingd` target, signed local bundle and repeatable dev entrypoint. Configured remote is `https://github.com/lambda-run/sting-swift.git`. [conversation format](CONVERSATIONS.md), [dependencies](DEPENDENCIES.md), [dev entrypoint](../scripts/dev.sh). | A configured remote is not evidence the latest working tree was pushed or the remote remains private. Conversation exports are snapshots; import/live folder round-trip is missing. Detached reconnect, remote daemon installation/service lifecycle and alternative backend are not complete. |
| Scale and code quality | Cached viewport projection, off-main index/notebook preparation, bounded pipes/history, source-only security and concurrency reviews. Latest isolated resource/notebook profiles are recorded in [performance](PERFORMANCE.md). | No production end-to-end 100k-resource claim. Large structural projection/full snapshots remain costs. Magic strings and dense coordinator code are reduced, not eliminated; filesystem-origin literals and UI text still exist. Focused Gemini Markdown review was blocked by HTTP 402; it did not return a review. |

## First acceptance passes to finish

1. **One coherent session:** reopen a prior chat, type in its embedded input, run `ls`, ask a follow-up, then `cd`/`pwd`; verify one branch and shell, no popup duplication and no blank-scroll tail.
2. **One coherent surface system:** drag both sliders, change the same JSON externally, open the palette, resize/swap panes and junctions on either sidebar side; verify saved values, equal gutters, no first-frame alpha jump and no duplicate handles.
3. **One real observation request:** ask the connected model for an SSH GPU sparkline and a scoped token/TPS total. Inspect actual action calls, data provenance, sampling errors and stopped collectors rather than treating assistant prose as completion.
4. **One long voice interaction:** speak past 45 seconds, cross a segment boundary, cancel mid-inference and retry; verify no duplicated hypotheses, live centering, exactly one final insertion, audio/history cleanup, no auto-attachment, and useful fallback when the target changes.
5. **One real file permission cycle:** open Downloads and `/`, edit a permitted file, save through a folder grant, return to the original tree row, multi-delete temporary files and undo. Use temporary items, not user project content, for deletion checks.

The app is a working prototype with substantial implemented foundations. The remaining work is chiefly interaction acceptance and several clear architectural expansions; the green nodes above must not hide the blue or missing ones.
