# Sting architecture

This guide describes Sting’s implementation and module boundaries. See the [backlog](TODO.md) for open work.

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

## Concurrency and durable state

`WorkspaceEngine` remains the single graph owner. Its `MutationGate` serializes user mutations across suspension points: Save, Delete and Undo cannot overtake each other while filesystem work is outstanding. Snapshot reads, sampled metrics and streamed output can still progress. Prepared file/discovery results are checked against current resource identity before application; action authorization is revalidated after acquiring mutation ownership.

`WorkspacePersistence` owns a serial revisioned commit queue. Routine queued updates can coalesce, while explicit mutations receive an awaited barrier receipt, including conversation archive paths required by Undo. Shutdown flushes the final snapshot. Persistence errors are surfaced in workspace state. Foundation filesystem operations run on a bounded serial utility queue through `FileIO`, rather than occupying the graph or UI actor. Local document conflict checks and native Trash operations retain their existing semantics. Initial store loading/migration is still synchronous during daemon startup; small desktop preference writes also remain synchronous.

`AsyncPipeReader` and `AsyncPipeWriter` are the lowest OS boundary: nonblocking descriptors with Dispatch readiness sources, demand-driven reads, FIFO bounded writes, cancellation and EOF handling. Process/session actors still own lifecycle and protocol state. The daemon consumes bounded UTF-8 lines and correlates concurrent requests by ID. The two pipe adapters use narrowly scoped `@unchecked Sendable`; mutable state is confined to their private serial queues.

`NotebookPreparer` prepares immutable cell measurements away from `MainActor`. Its cache key follows content, status, action presentation and width; unrelated metrics do not rebuild it. Native focus, editing and Metal submission stay on `MainActor`. Visible Markdown drawing and full-snapshot decoding still warrant profiling under heavier workloads; these changes do not imply every render operation is off-main.

## One notebook, multiple cell kinds

`Notebook.Cell` projects ordered resources into Markdown, command output and typed action presentation. `SessionIdentity` resolves the shared notebook root, independently from the current reply branch or execution machine. `SessionSurface` binds the composer to that identity. The first submission docks the existing composer in the session pane; later Bash and AI turns share the notebook.

`SessionLayout` divides that pane into transcript and input rectangles. The docked composer paints only its controls, leaving the pane's material intact. `Notebook.scrollOffset` bounds scrolling from the same cell heights used for drawing, including after a resize or a shorter response. Following output stops when the user scrolls away from the end.

Automatic composer input uses non-executing command lookup and parse-only shell validation. Recognized executable commands, builtins, assignments, and shell keywords can run; conversational requests, unknown commands, and invalid shell syntax go to the model. Quoted operands and explicit shell syntax retain their command meaning. Opening a terminal does not bypass automatic routing: direct input to a running program requires explicit Shell mode. Explicit Message mode always targets the model.

The provider decoder recovers completed-output text if stream deltas were absent. `Agent` rejects turns with neither visible text nor action calls; usage alone cannot mark a request successful. The saved request remains in its branch, while the response becomes a visible failure. Legacy empty replies also render a missing-response explanation.

A shell session lives under its owning chat. `ProcessExecution` identifies its target machine, session and originating message. Each command has its own history cell. `BashSession` is the actor owning the actual process and its queued input; the selected Bash or Zsh login shell retains directory, exports, aliases and functions. Application entrypoints opt into account startup files, while headless engine callers default to clean Bash. User program input has its own daemon operation, validates the active command identity, and cannot become a framed idle-shell command. Selecting older history can reuse the live shell without making its output the owner of a new unrelated session. Subchats retain their own identity.

Each connection-usage record stores the requested model alongside tokens and elapsed request time. Message model-run details use those historical records, never the current model picker. Output speed is output tokens divided by request time, including latency and any provider-reported reasoning tokens. The footer shows the average output rate; input-token burn is a separate measurement. Older messages without these records remain explicitly unmeasured.

The shell adapter uses a controlling PTY and framed completion records. Pane size changes resize that PTY and notify its foreground process group. Full-screen terminal emulation and detached daemon reconnect remain future work. App restart restores saved history, not live process environments. See [CONVERSATIONS.md](CONVERSATIONS.md) for the portable stored format.

## Actions and provider translation

`BuiltinAction` defines canonical built-in wire names and titles. `ActionSpec` declares validated fields and effect categories. `ActionRegistry` owns registered handlers, bounded calls, idempotence and authorization. Unknown names remain possible for future connectors. Provider-specific encoders translate our model request/history to Responses, Chat Completions or Claude Messages; the saved resource format is independent of them.

AI-generated mutations go through this registry. Typed UI requests return to the desktop and are acknowledged over the same protocol. Tool calls/results remain resources and render as activity cards; raw JSON is an explicit inspection view. Explicit user command submission and AI-proposed actions have different authorization origins. See [ACTION_PROTOCOL.md](ACTION_PROTOCOL.md).

Credentials stay outside workspace snapshots. The desktop refreshes ChatGPT credentials and passes a limited inference session to the daemon. Local keys use Keychain; remote proxy configuration is an adapter choice. Stable signing preserves macOS permission identity across local builds.

## Input, selection and notifications

`CommandRegistry` owns remappable definitions and scope. `NormalKeyState` handles counts/sequences; `RowJumpInput` handles numeric row entry. `FocusManager` prevents workspace commands from consuming text-editor input. Native text input supplies selection, composition and clipboard behaviour.

`RowSelection` owns selected IDs, focus and range anchor. Tree and notifications share it. V enables row range selection; Shift extends and Cmd toggles. Tree h/Left collapses an open branch, otherwise selects its parent. l/Right expands a closed branch, otherwise enters its first displayed child.

The inbox keeps every pending approval above the latest 100 history items. Reading a request leaves it pending. Only completed or expired requests can be dismissed. The workspace, Dock and menu bar show how many decisions are waiting, then fall back to unread history. The list supports group actions. An open review can answer only the request on screen. Sting checks its key against the live request before sending a response. The saved summary cannot authorize an action.

`ComposerDraftContext` owns auto-injected references. An empty generated draft can follow selection; authored text, manual references and attachments preserve the chosen destination. The global orchestrator has no artificial workspace mention. `ComposerVisibility` handles recent typing and delayed hiding independently of message content.

## Panes and rendering

`PaneTree` owns split geometry. `WorkspaceStyle.surface` uses one configured gutter at outside edges and between adjacent panes, accounting for the split divider once. Window rounding and pane rounding are independent. `PaneHandles` resolves a single hovered handle: a junction, the sidebar boundary, one split, or one pane header. `PaneJunction` gathers every split touching the intersection (including T-junctions and sidebar edges). A captured `PaneJunctionDrag` applies pointer deltas to the original tree, recomputing ancestor geometry before descendants. Neighboring panes never draw duplicate grips. Titles reserve a fixed leading grip slot even when no handle is visible. Sidebar width persists in appearance settings. Header dragging swaps pane positions; Ctrl+W then Shift+H/J/K/L does the same in a direction. `PaneDivider` uses a path through that tree to identify a drag target. Fractions are bounded; keyboard resizing moves the nearest divider on the requested axis. `PaneAttachment` restores hidden inspector panes alongside surviving siblings instead of restoring a stale whole-window snapshot. `PaneMotion` interpolates structural and keyboard changes; dragging follows the pointer directly.

`WorkspaceStyle` defines shared geometry. `WorkspaceIndex` and tree projections avoid repeated graph scans in a frame. `SourceTextLayout` prepares line offsets once per changed command output. Notebook cells are clipped to the visible viewport before producing selection or glyph geometry; full original text remains available for copy. Large source highlighting and Markdown layout still need more caching, as detailed in the review.

`WorkspaceSurface` supplies common panel fill, rim and radius to panes, sidebar, footer and toasts. Sidebar/footer tint rectangles do not overlap. Floating windows and composers use the same window-underlay plus panel composition. `Ink` roles resolve through the chosen theme. Glass is independent from palette: non-opaque native host and Metal surfaces allow background windows through. Blur defaults on. Full-window backdrops use `NSVisualEffectView` with `.behindWindow`, explicit `.active` state and no emphasis. This keeps workspace glass stable when a command palette or another auxiliary window takes key focus. `NSGlassEffectView` was removed here because its automatic inactive appearance has no public activity override. `GlassMaterial` compensates stacked window/pane tint alpha so the Metal layers reach the requested opacity together; the OS material contributes its own adaptive appearance. Foreground text stays opaque. Explicit saved blur/opacity choices are retained. `GlassControls` shares continuous slider geometry with `GlassSliderDrag`, which captures one control and preserves the thumb grab offset. `GlassAppearanceWindow` handles input and paints during tracking; `DesktopAppearance` broadcasts live changes and persists on release/close. Adjustable blur uses `BackdropSession`, an actor-owned ScreenCaptureKit stream and Metal Performance Shaders Gaussian compute filter per distinct display/backdrop layer. Main windows exclude Sting surfaces. Floating windows include only lower Sting windows, excluding themselves and higher windows, so layers compose without recursive feedback. Matching layers share a stream; invisible layers are stopped. A newest-frame-only channel and one in-flight filter bound the work; GPU Gaussian filtering runs off the main actor at up to 60 frames/second. Clamped texture reads avoid edge fringes. Completed textures stay on the GPU and are presented through a retained display-sized CAMetalLayer behind sharp foreground content. A display link in common run-loop modes repositions that layer at the screen refresh rate, including during window dragging; it does not wait for new capture frames or invalidate foreground content. Crop changes explicitly flush their Core Animation transaction during tracking. Native window dragging is owned by Window Server, which can move a window much faster than AppKit updates its cached frame. While the mouse is down, the crop uses public Window Server metadata for that window’s live origin, preserving the view inset; it keeps using that origin after release until AppKit catches up. Tint opacity remains separate. This path requires Screen Recording access; without it the UI identifies fixed native frosting instead of presenting an adjustable-radius claim. Capture errors clear stale images and fall back to native frosting. No capture audio, storage or uploads are used. Tab switches the keyboard target between controls. The preferences adapter accepts a separate UserDefaults store for isolated native verification. Rounded clipping applies to nested pane content and hit regions. Reduce Motion and Reduce Transparency are respected.

Our insignia and wordmark follow the theme accent. A pending approval adds a glow around the mark. The count badge shows up to 99, then 99+. The footer's inscription is aspect-fitted and glows on hover. Font/artwork provenance is in `assets/brand` and [DEPENDENCIES.md](DEPENDENCIES.md).

## Native controls and forms

| macOS surface | Rendering and controls | Platform integration |
| --- | --- | --- |
| Workspace panes, tree, footer, terminal and chat timeline | Sting owns the layout and draws it in Metal. OneShotUI supplies shared tabs, row controls, buttons, badges and empty states. [Workspace layout](../impl/swift/Sources/StingRender/WorkspaceLayout.swift) · [Tabs](../Packages/oneshot-ui-swift/Sources/OneShotUI/UITabs.swift) | AppKit hosts windows, routes input, and exposes accessibility. |
| Source editor | Sting draws the line-number gutter and diagnostic underlines. OneShotUI renders the language tooltip and completion choices. [Editor](../impl/swift/Sources/StingDesktop/DocumentEditor.swift) · [Language card](../impl/swift/Sources/StingDesktop/DocumentLanguageCard.swift) · [Choice popover](../impl/swift/Sources/StingAppKit/ChoicePopover.swift) | AppKit text view, scrolling, selection, IME, undo, context menu, and local speech. |
| Composer and command bar | Sting draws the composer surface with shared controls. The inline `:` command bar uses native text fields. [Composer](../impl/swift/Sources/StingDesktop/FloatingComposer.swift) · [Command bar](../impl/swift/Sources/StingDesktop/BufferCommandBar.swift) | AppKit text editing, clipboard, drag and drop, and panel focus. |
| Settings, connections, command palette and approval dialogs | OneShotUI draws reusable controls, status feedback and choice lists. Sting composes the workflows and forms. [Settings](../impl/swift/Sources/StingDesktop/KeyboardSettingsController.swift) · [Connections](../impl/swift/Sources/StingDesktop/ConnectionController.swift) · [Dialogs](../impl/swift/Sources/StingAppKit/Prompts.swift) | Native text and secure inputs. Some reset and destructive confirmations still use `NSAlert`. |
| Read-only previews and hex editor | Sting composes the document/media/CSV views and draws the live hex grid with `HexRenderer`. OneShotUI supplies shared controls and loading states. [Document preview](../impl/swift/Sources/StingRender/UIDocumentPreview.swift) · [Media preview](../impl/swift/Sources/StingRender/UIMediaPreview.swift) · [Hex editor](../impl/swift/Sources/StingRender/UIHexEditor.swift) | WebKit renders markup preview where needed. AVFoundation handles playback. |
| Menus and pickers | [DesktopActionMenu](../impl/swift/Sources/StingAppKit/DesktopActionMenu.swift) supplies Sting’s appearance and actions to [OneShotUIAppKit.NativeContextMenu](../Packages/oneshot-ui-swift/Sources/OneShotUIAppKit/NativeContextMenu.swift) for tabs, tree rows, messages, CSV columns, accounts, meetings and language cards. [Workspace menu host](../impl/swift/Sources/StingDesktop/MetalWorkspaceView+ContextMenu.swift) | AppKit provides the macOS main and system menus, native editor services, file pickers and file grants. [Main menu](../impl/swift/Sources/StingDesktop/Commands.swift) · [File access](../impl/swift/Sources/StingDesktop/FileAccessController.swift) |
| Meeting Library and phone pairing | Both screens use native layout and controls. [Meeting Library](../impl/swift/Sources/StingDesktop/MeetingLibraryController.swift) · [Phone pairing](../impl/swift/Sources/StingDesktop/MobileLinkController.swift) | AppKit table, scrolling, text, buttons and window lifecycle. |

Meeting Library and phone pairing are candidates
for OneShotUI rendering. Window management, IME, secure entry and system file pickers
can continue through the native adapters.

The [per-file UI ownership map](STING_UI_OWNERSHIP.md) identifies current components,
package adoption candidates, and app behavior each migration needs to preserve.

Use the shared components in [OneShotUI](../Packages/oneshot-ui-swift/README.md) for generic
state, drawing and motion; keep workspace actions and platform services in host
adapters. Reuse semantic colors, control dimensions and typography. Keep labels
visible while editing, explain invalid input beside the field, and identify
pending, failed and destructive actions with text. Pointer and keyboard targets
stay stable through animation; native accessibility retains its separate roles
and state metadata. Motion respects Reduce Motion and stops when settled or
unavailable. A reference demo does not change Sting's approval semantics.

OneShotUI draws fields, feedback and dialog actions. OneShotUIAppKit hosts native
editors. Sting’s `UIDialogContent` caches measured Markdown and source text.
Dialogs keep actions outside the scrollable review body, stack actions when
needed and clamp scrolling after resize. Dispatch
selection once; acceptance callbacks run before close so close handling cannot
replace an accepted response with cancellation. Restore focus only to a still
available owner. Async forms preserve newer drafts and tie progress and errors
to the request that produced them.

`NativeSecretInput` keeps `NSSecureTextField` as the canonical value and uses a
plain native field only during explicit reveal. Preserve UTF-16 selection when
toggling, clear the plain field when hidden/reset, and keep secret values out of
drawing commands. Password-rule feedback describes checks met, not an entropy
estimate. `UIRGBColor` keeps canonical RGB separate from editable hex drafts;
invalid drafts retain the last valid preview and Escape restores canonical hex.

`NativeFileInput` reads local regular files with bounded size and concurrency;
the catalog defaults to two files and a 20 MB per-file limit. Each read/retry owns
a fresh request identity. Removal clears ownership before cancelling, and late
progress/completion must match the current identity. The demo discards read data
and performs no upload. Skeleton/reveal work is finite, cancels when unavailable
and settles under Reduce Motion. These contracts do not replace the explicit
native-runtime verification rules in [AGENTS.md](../AGENTS.md).

## Files and platform access

Filesystem browsing is lazy, including Home and the startup volume. Hidden-file visibility is a view preference. Directory nodes are projections, distinct from project shortcuts. Discovery errors surface through `WorkspaceStore.discover`; denied access offers a native folder chooser and retries through a transferred grant. A failed read must not be presented as an empty directory.

Remote directory browsing uses `SSHFilesProvider` over the installed OpenSSH transport. Machine expansion discovers Home and /; directory expansion requests a bounded, NUL-framed listing. Each remote file carries `RemoteFileSource` (machine identity and address), independent of its pathname. Preview and command routing consult that origin; remote editing, binary access and physical Trash cannot accidentally fall back to a local pathname. Remote text previews are currently read-only and bounded to 64 KiB. Listings reject more than 1,024 entries rather than presenting partial results as complete.

Undo belongs to semantic resource operations. Multi-delete deduplicates overlapping branches and filesystem aliases, preflights local Trash moves and rolls back partial failure. The editor keeps its own local undo. Moving a pane or dismissing a notification never deletes a file.

## Dynamic observations and rollups — first slice and target

**Target:** a nested, live spreadsheet. A resource row owns typed observations; collectors supply them; views choose what to display; parent rows derive explicitly defined rollups. Docker containers, VMs, services and billing accounts must not each require another branch in the renderer.

**Implemented first slice:** `ComputedColumn` is an optional persisted row field with open IDs/titles/units. Its typed sources read existing metrics, sum matching descendant source columns, or sample a command on an explicit machine. `column_set` and `column_remove` expose this to the AI action loop. `resource_read` returns definitions, history/errors and values; `resource_discover` expands actual local/SSH directories. Configured values and sampled sparklines precede automatic built-in slots. Natural-language “show…” requests reach the model; only the explicit offline `columns …` shortcut uses the old keyword map.

`NumericCollector` owns each sampler. Captures are bounded to 64 KiB/10 seconds, intervals to 1–3600 seconds, history to 120 points, and active collectors to 32. Applying a script requires process authorization; subsequent samples use that approved definition. Removing/replacing a watch cancels it; generation IDs reject late results. On restart definitions remain but command collectors pause until explicitly reapplied.

Limits: collectors emit one finite number, not discovered resources or batches. Values use `Double`; USD is a display unit, not an exact financial ledger. Matching-unit sums are not currency conversion or distinct-user counting. Custom rollups traverse descendants; incremental caches, source deduplication across projections, aligned timestamps, stale-sample expiry and richer reducers remain future work.

```text
request → AI discovers available sources / fields
        → collector + view proposal → normal action authorization
        → daemon-owned collector → validated observation batches
        → indexed rows + incremental rollups → slots / tables / charts
```

Responsibilities:

- **Protocol:** open, namespaced field/resource/source IDs; definitions, values, units, timestamps, provenance, rollup rules and view descriptions. Built-in IDs remain convenient constants, not the complete vocabulary. Closed enums describe supported value types and reducer operations, not every possible business metric.
- **Providers:** adapters read actual sources. An AI-generated script can be an adapter by emitting the same versioned JSON-line observation format. Its stdout is data; stderr is diagnostics. Samples and discovered child resources stay within that collector's ownership. Labels never become executable expressions.
- **Runtime:** actors own collector processes, sampling intervals, cancellation, bounded batches/history and expiry. Watchers continue independently of open panes. Failures yield unavailable/stale readings, not invented zeros. Generated code runs through process authorization; merely declaring a collector "read only" cannot grant trust or restrict what its code can do. The current process runner is not a general-purpose code sandbox.
- **Views:** refer to field IDs, formatting preferences and reducers. Row slots stay aligned but may show different fields. Tables, charts and inspector use the same definitions and samples. Formatting never changes the underlying values. A view cannot start arbitrary code as a drawing side effect.
- **AI actions:** discover fields/sources, propose or configure a collector, start/stop a watch, and set a view. Validate every referenced ID, resource scope, unit and operation. Unknown questions can prompt source discovery; they must not silently become a vaguely matching built-in metric. The AI proposes formulas in a bounded expression vocabulary; it does not inject Swift or JavaScript into the renderer.

An illustrative future field definition (this is **not** a currently accepted wire message):

```json
{
  "id": "billing.cost",
  "title": "Spend",
  "valueType": "decimal",
  "unit": { "kind": "currency", "code": "USD" },
  "rollup": { "operation": "sum", "scope": "leaves" }
}
```

The source supplies the amount and billing period. Currency amounts retain decimal precision; rounding is a display choice. USD and EUR do not share a total without an explicit exchange-rate source and conversion time. Active users similarly need an actual service/analytics collector; naming a field does not make the data available.

Rollups are field semantics, not a universal `sum(children)`:

| Observation | Meaningful parent rule |
| --- | --- |
| Container count | Count distinct owned containers |
| Cost | Sum disjoint charges in the same currency and billing period |
| RAM | Sum compatible disjoint process readings, or use the authoritative machine reading; never add both |
| CPU | Use authoritative host usage or a capacity-weighted aggregation with defined units |
| Throughput / network rates | Combine compatible sources over aligned sample windows |
| Active users | Distinct identities or an authoritative aggregate; plain counts alone cannot produce deduplicated users |
| Open ports | Union host/protocol/port identities when available, or label a sum as endpoint count |
| Status | A defined severity/availability rule, not numeric addition |

Keep direct observations distinct from derived totals and show provenance on inspection. A shared source appearing through multiple tree references contributes once to the same rollup. Update affected ancestor accumulators when a sample changes; do not scan the entire graph or invoke AI on each frame. The first implementation slice should adapt one existing measurement and one custom collector through this whole path before adding more resource-specific integration code.

## Verification and tooling

`make test` covers protocol, runtime and pure rendering/selection behaviour. `scripts/dev.sh` runs native checks, previews and optimized profiles using the real modules. See [PERFORMANCE.md](PERFORMANCE.md) for measurements and their limits. Native preview scripts do not change application preferences or the active workspace.

The root contains build entry points, source/config/assets, specifications and documentation. Generated output stays in ignored `.build`, `.models` and `dist`; private research stays in ignored `.private`. None belongs in the published source repository.

## Identity ownership

Prefer guard clauses for missing prerequisites and early `continue` for skipped loop entries, leaving the main path flat. Keep short optional side effects as `if` statements. Preserve cleanup and notifications with `defer` when introducing early exits; do not turn a local branch into an exit from the entire operation.

Use `MessageRole` across stored messages, conversation exports and model turns. Translate its raw value only while serializing. `ProviderFormat` is the portable format identity; the model adapter aliases it as `ProxyStyle`.

`CommandID` and `MachineAddress` are open typed values, because plugins and SSH hosts are not a fixed list. `HitAction` and `IconName` are closed render vocabularies shared by producers and consumers. A display title is never a dispatch key. `NoticeKey` owns approval/operation deduplication; `PreferenceKey` owns persistent setting keys. Existing raw JSON values remain unchanged.

Provider JSON fields/events belong to `StingProviders`, action argument fields to `StingProtocol`, and macOS interface IDs to `StingDesktop`. Do not move unrelated strings into one global constants file. The audit and intentional boundary literals are documented in [REVIEW.md](archive/REVIEW.md).

Discovery namespaces, digest framing and compatibility live in `DiscoveryIdentity`. Filesystem conventions, project scanning defaults, SSH configuration grammar and OpenSSH options live in named definitions at the top of `ResourceDiscovery.swift`; remote listing tokens and limits belong to `DirectoryWire`. Markdown's recognized prefixes belong to `MarkdownSyntax`, shared by measurement and drawing. Use enums for closed vocabularies and named constants for protocol syntax/configuration, preserving wire values during refactors. Do not scatter raw comparisons or create a global bag of unrelated strings.

## Application settings

`UserSettings` (in StingRender alongside the portable appearance data) is the
versioned non-secret preferences document. `DesktopSettings` is the main-actor
adapter shared by all desktop windows. `SettingsFile<UserSettings>` in
StingProviders is an independent disk actor: it validates, bounds reads, merges
field changes against current disk contents and atomically replaces the file.
DesktopSettings orders saves and observes external edits; it does not use
UserDefaults as a second source after migration. DesktopAppearance adapts the
same snapshot for material/redraw notifications and keeps temporary drag previews
out of disk writes until release. WorkspaceStore and dictation read the shared
snapshot rather than copy preferences into long-lived private state.

Settings JSON and visual controls are two editors of the same document, with
conflict detection and visible failures. Credential storage and workspace/runtime
state stay outside this document. See [settings audit](SETTINGS-AUDIT.md).

### Settings descriptors

`SettingDefinition<Value>` colocates typed access, default, validation and JSON value translation. `AppearanceSettings` and `GeneralSettings` contribute ordered groups; `SettingsRegistry` erases types only at the generic UI boundary. General settings are generated from these definitions. Full-document persistence remains owned by `SettingsFile`/`DesktopSettings`. Toggle Glass is a quick action and Adjust opens its two continuous sliders. Inline palette controls and untrusted plugin execution are not implemented; see `docs/reviews/settings-extensibility.md`.
## Agent progress checkpoints

`Agent` adds host-owned progress instructions to every model request,
including delegated runs that use the same runner. The original user turns
remain in context. The agent is asked to identify the requested outcome,
completion evidence, current blocker and the smallest useful next action;
optional improvements should not displace delivery.

After a failed tool round, an identical action with new call IDs, or every
third tool round, the next request includes a checkpoint with execution
counters. It asks the model to distinguish necessary investigation from
repetition or adjacent work and explain material changes of strategy. It
does not add an extra inference call, authorize new actions, or claim that
tool counts prove semantic progress. The model still makes that judgment.
Checkpoint text is ephemeral: tool/result adjacency and persisted conversation
history stay intact. Raw tool output is never promoted into system instructions.

A separate, tool-free review uses the configured Decisions connection when a
run reaches its round or call budget, or when the same short action sequence
produces unchanged results three times. Reviews see the user goal, a bounded
public progress update, action names and outcome changes. They can extend the
run within the hard limits or stop it with a reason in the saved transcript.
