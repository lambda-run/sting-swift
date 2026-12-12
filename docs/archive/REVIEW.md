# Code and architecture review — 2026-11-03

Scope: scrolling, filesystem discovery, tree navigation, notification selection, pane resizing, shared identifiers, and developer tooling. This is a targeted review of the current prototype, not a certification of every path.

## Findings addressed

| Priority | Finding | Change |
| --- | --- | --- |
| High | A live sample spent 1,232 of 2,253 main-thread samples in source rendering, including 821 in selection-line expansion. Notebook cells passed their entire height to the source renderer, so an offscreen command still built selection geometry for its whole output. | `Notebook` clips each cell to the visible viewport before drawing. `SourceTextLayout` retains line offsets across frames and unchanged snapshots. Only visible lines build selection geometry; horizontal text is bounded while the full original remains copyable. |
| High | Directory discovery errors were swallowed in expansion paths. Denied access looked like an empty folder. | `WorkspaceStore.discover` is the single desktop entry point: deduplicate concurrent loads, retry through the native folder grant, and surface failures. One unreadable entry's optional attributes no longer discard the directory listing. |
| High | Opening an old unresolved approval notification could open whichever approval happened to be active. | Match exact approval keys. Responses apply only to selected requests that remain pending; stale notifications cannot approve a different request. |
| Medium | Tree multi-selection existed, but notification clicks immediately opened items and shortcuts acted on only one row. | Shared `RowSelection`, single-click selection, double-click/Return open, group read/dismiss, V/Shift range selection, and a separate remappable notification command scope. |
| Medium | Pane fractions were editable only through fixed split construction. | Split-path divider identity, bounded drag resizing and remappable directional commands. Resize touches geometry without changing resource ownership. |
| Medium | Built-in tool names and labels were repeated in registration, presentation and approval dispatch. | `BuiltinAction` owns wire names and display titles. Protocol strings remain stable for saved transcripts. Unknown external tools remain supported as strings. |
| Medium | Five wrappers duplicated compilation paths tied to Xcode's internal output layout. | One `scripts/dev.sh` runner builds the real shared modules and dispatches checks, previews and profiles. |

## Boundaries to keep

- `StingProtocol`: portable values, wire messages and canonical command/tool identifiers.
- `StingRuntime`: actors own workspace mutation, execution, approval continuations and persistence.
- `StingProviders`: external protocols and native process/filesystem/metrics adapters.
- `StingRender`: layout and selection values, typed notebook cells, display-list output. No windows, network calls or file writes.
- `StingDesktop`: macOS windows, keyboard focus, native text input, access grants and Metal submission.
- `StingSpeech`: PCM/model adapter, independent of the workspace view.

A resource's containment parent, a shell's execution machine and the selected pane are separate identities. Keep that separation: moving a pane must not change where a command runs.

## Remaining debt, in order

1. `MetalWorkspaceView`, `WorkspaceStore`, `WorkspaceEngine` and `FloatingComposer` still coordinate many features. Extract focus/session presentation, notification/approval coordination and resource discovery into focused collaborators as those areas change. A whole-file rewrite during bug fixes would increase risk.
2. External identifiers remain open: resource IDs, user-defined command/tool/provider names, model IDs, paths and opaque provider payloads. Keep conversion at their owning boundary; use the typed vocabularies below for internal decisions.
3. Source highlighting still scans earlier lines to reconstruct multiline-comment state. Cache lexical checkpoints for very large editable source files. Markdown layout also needs prepared runs and better inline formatting; the command-output fix does not claim to solve that.
4. The desktop still rebuilds some projections on snapshots. Large live histories need incremental invalidation and a measured end-to-end budget, beyond the cached rendering measurements.
5. The daemon currently follows the app lifetime. Persistent remote supervision, reconnect and PTY terminal interaction remain unfinished.
6. Native TCC permission dialogs, real microphone timing and physical input need live validation; passing pure selection tests does not prove those OS interactions.

No third-party package dependencies were introduced. Tests here protect resource identity, destructive selection, permission/error behavior and bounded render work. They should not grow by duplicating every UI label.

## Typed-identity audit — November 3

Searched all Swift app modules, tests and native development tools for role comparisons, command dispatch, hit actions, settings keys, provider formats, stream events, icon names and UI-label-driven routing. Updated callers together with their owning types.

| Owner | Vocabulary | Reason |
| --- | --- | --- |
| Protocol | `MessageRole`, `ProviderFormat`, `WireErrorCode` | Stored messages, model requests and daemon replies share a checked vocabulary. |
| Protocol | `CommandID` | Built-ins use named members; extensions can supply new IDs. Existing JSON keymaps retain string keys. |
| Protocol | `MachineAddress`, `NoticeKey` | Local/remote classification and approval matching no longer depend on scattered sentinel/prefix strings. Both encode as their existing strings. |
| Protocol | `PreferenceKey`, `KeyModifier`, `NamedKey`, `ActionField` | Preferences, shortcut parsing and built-in action schemas have one owning vocabulary. Printable keys and extension fields remain open. |
| Providers | `ConnectionPreset`, `ModelField`, stream/item/stop enums | Connection routing is independent of labels. Provider-specific names are translated at the JSON boundary. |
| Render | `HitAction`, `IconName`, `ActionPresentation.Status` | Drawing and input agree on semantic identities; status styling does not compare display text. |
| Render/Desktop | typed theme/view mappings and interface identifiers | Removed prefix slicing for theme/view dispatch and repeated window identifiers. |

Removed an unused `submit(text, mode: String, ...)` route and unused string filter state instead of maintaining parallel APIs. Public provider continuation data remains opaque: unknown fields and item types are retained for round-trip requests. Closed enums reject unsupported internal values rather than silently selecting a default.

Literals that intentionally remain: interface copy; registered shortcut strings (the editable keymap grammar); file extensions and shell syntax; URLs, HTTP/OAuth fields, system symbol/selector names and fixed protocol version markers at adapter boundaries; legacy migration sentinels. These are data or external contracts, not interchangeable internal roles. A new provider or action must not require adding its user-defined name to a closed enum.

Validation: 171 tests in 31 suites pass, including existing JSON decoding, custom command IDs, unknown provider continuation fields, persistent credentials, local callbacks and Trash/undo. Native selection/copy/drop and button-alignment checks pass. The packaged daemon passed allow/deny/cancel tool loops for Responses, Chat Completions and Anthropic Messages against local fixture servers. The signed app was rebuilt; this refactor does not substitute for a live-account or physical-keyboard walkthrough.
