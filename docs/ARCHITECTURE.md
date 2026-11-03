# Sting architecture

Current implementation contract, November 3, 2026. Review findings and remaining debt are tracked in [REVIEW.md](REVIEW.md); features and verification are tracked in [TODO.md](TODO.md).

## Three independent structures

1. **Resource graph**: stable IDs, containment parents, typed content, references, revisions, execution identity and measured metrics. Containment is acyclic; references may cross branches. Workspaces, files, chats, processes and machines use the same graph.
2. **Pane tree**: leaves display tree, inspector or resource content; branches own split axis and ratio. More than one pane may show a resource. Closing or resizing a pane does not mutate that resource.
3. **Display list**: drawing commands, semantic colours, clipping, hit regions and selectable text geometry. This is output, not the authoritative state.

```text
providers → actor runtime → versioned snapshot → prepared index
                                               ↓
                    pane tree + focus + selection + notebook
                                               ↓
                          layout → display list → Metal
```

## Modules and ownership

| Module | Owns | Must not own |
| --- | --- | --- |
| StingProtocol | Codable resource/command values, wire envelopes, action schemas, portable conversation format | AppKit views, credentials, model instances |
| StingRuntime | WorkspaceEngine actor, execution sessions, persistence/undo, action registry, agent loop | Window state or screen coordinates |
| StingProviders | Filesystem, processes, SSH, metrics, HTTP/model translation, secure account storage | Pane layout |
| StingRender | Pane geometry, row selection, typed cells, renderers, display lists | Side effects or network access |
| StingDesktop | macOS windows/focus, native text input/access grants, Metal backend | A second authoritative workspace graph |
| StingSpeech | PCM values, waveform analysis, actor-owned Parakeet adapter | Workspace UI |
| StingDaemon | JSON-line service entry point | Desktop lifecycle logic |
| StingTranscribe | Standalone speech verification entry point | Product state |

These are Swift modules today. A Go or custom-language runtime should implement the versioned semantic wire contract, not copy Swift's ABI. WebGPU is a future renderer adapter; it is not implemented.

## One notebook, multiple cell kinds

`Notebook.Cell` projects ordered resources into Markdown, command output and typed action presentation. `SessionIdentity` resolves the shared notebook root, independently from the current reply branch or execution machine. `SessionSurface` binds the composer to that identity. The first submission docks the existing composer in the session pane; later Bash and AI turns share the notebook.

A shell session lives under its owning chat. `ProcessExecution` identifies its target machine, session and originating message. Each command has its own history cell. `BashSession` is the actor owning the actual process and its queued input; Bash retains directory, exports and functions. Selecting older history can reuse the live shell without making its output the owner of a new unrelated session. Subchats retain their own identity.

The current shell adapter uses pipes and framed completion records, not a PTY. Interactive terminal programs and detached daemon reconnect remain future work. App restart restores saved history, not live process environments. See [CONVERSATIONS.md](CONVERSATIONS.md) for the portable stored format.

## Actions and provider translation

`BuiltinAction` defines canonical built-in wire names and titles. `ActionSpec` declares validated fields and effect categories. `ActionRegistry` owns registered handlers, bounded calls, idempotence and authorization. Unknown names remain possible for future connectors. Provider-specific encoders translate our model request/history to Responses, Chat Completions or Claude Messages; the saved resource format is independent of them.

AI-generated mutations go through this registry. Typed UI requests return to the desktop and are acknowledged over the same protocol. Tool calls/results remain resources and render as activity cards; raw JSON is an explicit inspection view. Explicit user command submission and AI-proposed actions have different authorization origins. See [ACTION_PROTOCOL.md](ACTION_PROTOCOL.md).

Credentials stay outside workspace snapshots. The desktop refreshes ChatGPT credentials and passes a limited inference session to the daemon. Local keys use Keychain; remote proxy configuration is an adapter choice. Stable signing preserves macOS permission identity across local builds.

## Input, selection and notifications

`CommandRegistry` owns remappable definitions and scope. `NormalKeyState` handles counts/sequences; `RowJumpInput` handles numeric row entry. `FocusManager` prevents workspace commands from consuming text-editor input. Native text input supplies selection, composition and clipboard behaviour.

`RowSelection` owns selected IDs, focus and range anchor. Tree and notifications share it. V enables row range selection; Shift extends and Cmd toggles. Tree h/Left collapses an open branch, otherwise selects its parent. l/Right expands a closed branch, otherwise enters its first displayed child.

`NotificationInbox` is bounded and saved separately from workspace content. Notifications refer to exact resources or approval keys. `NotificationAction` owns scoped shortcuts. Selected groups can be read, dismissed or answered, and only still-pending approvals can be answered. Unread count drives attention indication. Opening stale history cannot authorize the currently active prompt.

`ComposerDraftContext` owns auto-injected references. An empty generated draft can follow selection; authored text, manual references and attachments preserve the chosen destination. The global orchestrator has no artificial workspace mention. `ComposerVisibility` handles recent typing and delayed hiding independently of message content.

## Panes and rendering

`PaneTree` owns split geometry. `PaneDivider` uses a path through that tree to identify a drag target. Fractions are bounded; keyboard resizing moves the nearest divider on the requested axis. `PaneAttachment` restores hidden inspector panes alongside surviving siblings instead of restoring a stale whole-window snapshot. `PaneMotion` interpolates structural and keyboard changes; dragging follows the pointer directly.

`WorkspaceStyle` defines shared geometry. `WorkspaceIndex` and tree projections avoid repeated graph scans in a frame. `SourceTextLayout` prepares line offsets once per changed command output. Notebook cells are clipped to the visible viewport before producing selection or glyph geometry; full original text remains available for copy. Large source highlighting and Markdown layout still need more caching, as detailed in the review.

`Ink` roles resolve through the chosen theme. Glass is independent from palette: non-opaque native host and Metal surfaces allow background windows through, with optional native blur and bounded opacity. Foreground text stays opaque. Rounded clipping applies to nested pane content and hit regions. Reduce Motion and Reduce Transparency are respected.

Our insignia is transparent artwork; attention applies an alpha-based blue glow, without a circular badge. The footer's inscription is aspect-fitted and glows on hover. Font/artwork provenance is in `assets/brand` and [DEPENDENCIES.md](DEPENDENCIES.md).

## Files and platform access

Filesystem browsing is lazy, including Home and the startup volume. Hidden-file visibility is a view preference. Directory nodes are projections, distinct from project shortcuts. Discovery errors surface through `WorkspaceStore.discover`; denied access offers a native folder chooser and retries through a transferred grant. A failed read must not be presented as an empty directory.

Undo belongs to semantic resource operations. Multi-delete deduplicates overlapping branches and filesystem aliases, preflights local Trash moves and rolls back partial failure. The editor keeps its own local undo. Moving a pane or dismissing a notification never deletes a file.

## Verification and tooling

`make test` covers protocol, runtime and pure rendering/selection behaviour. `scripts/dev.sh` runs native checks, previews and optimized profiles using the real modules. See [PERFORMANCE.md](PERFORMANCE.md) for measurements and their limits. Native preview scripts do not change application preferences or the active workspace.

The root contains build entry points, source/config/assets, specifications and documentation. Generated output stays in ignored `.build`, `.models` and `dist`; private research stays in ignored `.private`. None belongs in the published source repository.

## Identity ownership

Prefer guard clauses for missing prerequisites and early `continue` for skipped loop entries, leaving the main path flat. Keep short optional side effects as `if` statements. Preserve cleanup and notifications with `defer` when introducing early exits; do not turn a local branch into an exit from the entire operation.

Use `MessageRole` across stored messages, conversation exports and model turns. Translate its raw value only while serializing. `ProviderFormat` is the portable format identity; the model adapter aliases it as `ProxyStyle`.

`CommandID` and `MachineAddress` are open typed values, because plugins and SSH hosts are not a fixed list. `HitAction` and `IconName` are closed render vocabularies shared by producers and consumers. A display title is never a dispatch key. `NoticeKey` owns approval/operation deduplication; `PreferenceKey` owns persistent setting keys. Existing raw JSON values remain unchanged.

Provider JSON fields/events belong to `StingProviders`, action argument fields to `StingProtocol`, and macOS interface IDs to `StingDesktop`. Do not move unrelated strings into one global constants file. The audit and intentional boundary literals are documented in [REVIEW.md](REVIEW.md).
