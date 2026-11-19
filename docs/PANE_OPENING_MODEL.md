# Pane opening model

Source audit, 15 November 2026. The audit below records the original behavior.
The implementation update in the next section supersedes its opening rules. The screenshot is consistent with the preview
path, but no live event trace was captured for that particular click.

## Implementation update

- Selection/preview uses `ResourceOpenPlan` and never creates a pane.
- Explicit resource and conversation opens reuse an existing matching tab, then
  prefer the pane whose kept tabs most strongly match the incoming content type
  (work trees, text, chats, images, audio, video, charts, or binary views).
  Temporary previews do not redefine a pane that already has kept tabs. Ties use
  the active pane, then the last content pane. Classification uses existing node
  metadata and filenames without reading files or asking a model.
  If no type matches, an existing content pane is preferred over a tree-only pane,
  then an existing utility pane. An empty workspace may
  initialize one pane. No ordinary open creates a split.
- `Cmd+1…9` only focuses existing panes; a missing number is a no-op.
- Double-click and Enter explicitly open a kept resource tab.
- `hjkl`, arrow keys, row jumps, and visual-selection movement only navigate the
  tree. They do not create preview tabs. A direct file click can still preview it.
- Settings → Workspace → **Experimental line number movement** is off by default.
  When enabled, a bare number in normal mode jumps to that absolute line after a
  450 ms pause; Enter commits immediately, Backspace edits, and Escape cancels.
  Typing a command before the pause retains counts such as `5j` and `3.`.
  Moving focus, clicking, or scrolling cancels the capture. Jumps stay in the
  current tree, chat, or text buffer and never open a resource.
- `.` repeats the last workspace change at the current selection; `3.` overrides
  its count. Motions, search, and Undo preserve the last repeatable change.
  Repeated removal keeps its confirmation and advances to the next visible row.
  Successful `:q`, `:bd`, and other buffer-closing commands also become repeatable:
  `:q` then `.` closes the next active buffer; `3.` closes up to three, stopping
  at a refused close. Unsaved-buffer checks still apply. Opening `:` or navigating
  with `:bn`/`:bp` does not overwrite the last change.
- A single unmodified click on a folder expands/collapses it in the shared tree;
  a double-click opens the folder in a kept tab with its contents expanded.
- Workspace and folder tabs scope the existing workspace tree to that resource.
  They share its expansion state, sorting, metric columns, selection, and keyboard
  navigation. Disclosure changes stay in the tree, and opening a child keeps the
  scoped tree tab available.
- Message actions are in the right-click menu: copy, model-run information,
  follow-up, branch, open, pin, edit, and delete. Deleting a message preserves later
  messages and supports Undo. Chat rows in the workspace tree export Markdown or JSON.
- `:` uses an inline native command bar in the workspace, with Escape cancellation
  and unknown-command feedback; no command dialog window is created.
- Explicit Split, tear-out, Open in New Window and utility restoration remain
  deliberate layout actions. Editor save/discard guards remain in place.

The following sections are the before-state analysis and design rationale.

## Why clicking `/` creates a pane

A tree-row click selects the resource and calls `previewResource`. There is no
directory exception. A directory is rendered as a resource preview just like a
file, which explains the directory listing in the screenshot.

`resourcePane(for:)` excludes the current text editor and hex editor. For a
non-conversation resource such as `/`, it also excludes the chat pane, even when
the chat has no unsent draft. It first tries eligible existing resource tabs and
panes. If none exists, `ensureResourcePane` creates a resource pane below the
first workspace tree. The chat remains open.

```mermaid
flowchart TD
    A["Click a resource row"] --> B["Select resource and request preview"]
    B --> C{"Same as last preview?"}
    C -->|Yes| D["No preview change"]
    C -->|No| E["Exclude text and hex editors"]
    E --> F{"Conversation resource?"}
    F -->|No| G["Also exclude chat pane"]
    F -->|Yes| H["Find eligible destination"]
    G --> H
    H --> I{"Existing resource tab?"}
    I -->|Yes| J["Reuse its pane"]
    I -->|No| K{"Eligible resource pane?"}
    K -->|Yes| J
    K -->|No| L["Create resource pane"]
    J --> M["Open or replace preview tab"]
    L --> M
```

Evidence: `MetalWorkspaceView+Pointer.swift` row-selection branch,
`MetalWorkspaceView+Actions.swift` `.select`,
`MetalWorkspaceView+Synchronization.swift` `previewResource`,
`MetalWorkspaceView+Navigation.swift` `resourcePane` and `ensureResourcePane`,
and `PaneTabs.swift` `resourceDestination`.

## State that changes the result

| State | Effect |
| --- | --- |
| `store.selectedID` | Requested resource. Selection changes can trigger a preview during synchronization, even without a mouse click. |
| `lastPreviewedResourceID` | Suppresses a repeated preview request for the same resource. |
| `canvas.activePane` | First destination preference within eligible panes. |
| `lastResourcePaneID` | Second destination preference after active pane. |
| Existing automatic-view tab | Preferred before adding a preview in a different eligible pane. |
| `documentEditor?.paneID`, `hexEditor?.paneID` | Excluded by ordinary preview routing, even if their contents are clean. |
| `sessionPaneID` | Excluded for ordinary non-conversation previews; eligible for conversation switching. |
| `resourceBrowsePaneID` | One-use destination override after Browse changes an empty content pane into a workspace tree. |
| `floating.hasUnsentWork` | Explicit conversation presentation can add a background tab while preserving the current draft. |
| Tab `isPreview` | A new preview replaces the existing preview slot; a kept tab remains open. |
| Hidden navigation/inspector attachments | Showing utilities may reattach old splits instead of creating a fresh pane. |
| Saved layout and active window | Startup restores panes; shared-store callbacks can affect the active workspace window. |

## Actions and outcomes

| Trigger | Routing path | Reuse / creation behavior |
| --- | --- | --- |
| Single tree-row click, including `/` | `previewResource → resourcePane` | Reuse eligible existing tab/pane; otherwise create a pane. |
| Shift-click / Cmd-click row selection | Pointer selection → `previewResource` | Previews the resulting focused selection as well as changing selection. |
| Keyboard resource movement / programmatic selection | Synchronization → `previewResource` | Same routing as click when selection differs from the last preview. |
| Tree disclosure arrow / `h` and `l` expansion | `toggle`, discovery | Expansion itself does not create a pane; a changed selection can still trigger preview. |
| Double-click resource | Preview, then `keepSelectedResource` | Keeps the tab; subsequent previews add/replace a different preview slot. |
| Existing tab / Open Views entry | `changeTab` | Reuses that exact tab and pane; may resume its conversation input. |
| Right-click tab | Tab context menu | Targets the clicked tab without activating it. Offers reveal, local Finder/source path, chat export, pane moves/splits and closing as applicable. |
| `i` / Edit document | `insertOrChat → ensureResourcePane` | Reuses an eligible resource pane, or creates one if absent. Settles existing editor first. |
| Compose on a conversation / recovery action | `showComposer → bindSession` | Reuse the requested pane, an existing conversation tab, or another eligible pane; create if absent. |
| Compose with no conversation selected | `floating.show` | Opens the floating composer rather than a new resource pane. Submission may later create a session pane. |
| Model response / shell submission | `pendingSession → attachPendingSession → bindSession` | Can attach a session and create a pane without a fresh row click. |
| Raw output / Open output / resource link action | `presentResource` | Non-conversation presentation excludes the chat pane; reuse another resource pane or create one. |
| Agent `ui_open` | Host request → `presentResource` | Same as explicit output opening; requires desktop acknowledgement, not a separate approval dialog. |
| Saved meeting publication | Store data update | Does not select a resource or open a tab; explicit meeting open/start presents separately. |
| Task station / message / route inspection | `inspectTraffic → ensureResourcePane` | Protects editor and chat panes; reuse another resource pane or create one. |
| Split Right / Split Below | `paneAction → splitting` | Explicitly creates one pane, subject to the manual eight-pane limit. |
| `Cmd+1…9` | `focusPane(at:)` | Focuses an existing pane; creates every missing pane up to the requested number. Repeating current number cycles its tabs. |
| Workspace / Tasks / Open Views command | `reopenView → ensuringView` | Reuses matching view; otherwise adds tab to preferred/available pane. Creates a pane only when no existing pane can accept a tab. |
| Browse from empty content pane | `reopenView(...reuseOtherPanes:false)` | Adds workspace view to that pane; next resource selection is routed back there. |
| Show navigation / inspector | `setNavigationVisible`, `setInspectorVisible` | Restores a hidden attachment, or creates a utility pane if none exists. |
| Reset layout | `resetPaneLayout` | Restores hidden utility panes and adds missing workspace/navigation/inspector views. Preserves existing tabs. |
| Agent `ui_arrange` | `CanvasState.arrange` | Move/resize reuse panes; show and utility selectors may create/reveal navigation or inspector. |
| Drag tab onto tab strip / center | `transferTab` | Moves a tab into an existing pane; no new pane. |
| Drag tab onto pane edge | Insert pane → `transferTab` | Creates a split on that edge; rolls back if transfer fails. |
| Drag whole pane | `docking` | Rearranges an existing pane; does not increase pane count. |
| Tear tab outside app windows | `onTearOut → makePaneWindow` | Creates a new OS window containing one pane, then transfers the tab. |
| Open in New Window / `Cmd+Shift+O` | `openDetail → makePaneWindow` | Creates a separate OS window containing one resource pane. |
| Startup / reopening saved windows | Layout restoration | Restores the saved pane tree; not a resource-click decision. |

## Different rules currently coexist

1. Ordinary preview and explicit opening do not share a destination resolver.
   Preview searches existing tabs; explicit `presentResource` starts with
   `ensureResourcePane`, which can choose a different pane.
2. Ordinary preview protects a chat pane unconditionally for non-conversation
   resources. The nearby comment refers to live input, but the check does not
   depend on whether a draft exists.
3. Editors are protected by their existence, rather than only when dirty.
   Explicit openings instead use transition/save handling on the chosen pane.
4. Selection synchronization performs layout changes. A selection made by a
   keyboard command, store update or callback can therefore create a pane.
5. Limits differ: manual Split stops at 8 visible panes; numbered focus accepts
   positions 1–9; saved layouts and tab-edge drops allow 64 panes including hidden
   attachments. Automatic preview creation has no matching eight-pane guard.
6. `ensureResourcePane` initializes the new pane with `store.selectedID`. A
   preview into that pane can reuse this initial kept tab instead of creating a
   replaceable preview slot. First-preview behavior differs from later previews.

## Recommended unified decision model

Represent an opening as an intent plus a context, resolve it without mutation,
then perform one validated transition:

```mermaid
flowchart TD
    A["Intent and current pane state"] --> B["Resolve target and reason"]
    B --> C{"Result"}
    C --> D["Focus existing tab"]
    C --> E["Open tab in existing pane"]
    C --> F["Create explicit split or window"]
    C --> G["No-op or blocked"]
    D --> H["Check draft and save guards"]
    E --> H
    F --> H
    H --> I["Commit layout once"]
```

| Intent | Proposed default |
| --- | --- |
| Select / inspect | Update selection and preview in an existing eligible pane. Do not create a split solely because selection changed. |
| Open | Reuse an existing matching tab; otherwise open a tab in the active/last eligible pane. |
| Open beside | Create a split deliberately. |
| Open in window | Create an OS window deliberately. |
| Open utility | Restore its existing identity; apply the same pane budget. |

Keep protection as a separate state: editor dirty, save pending, chat draft,
attachment pending. Return a reason with each decision, such as `existingTab`,
`activePane`, `protectedEditor`, `explicitSplit` or `paneLimit`. This makes
unexpected splits inspectable and supports a fixture matrix without driving
the desktop.

The implementation update above records the subsequent policy changes.

## Closing and restart

Structural changes, including closing tabs, supersede any pending scroll-save debounce.
The current layout is flushed before hiding the main window or quitting. A closed detached
window cannot publish a late layout save and reinsert itself into the next launch.
Saved open tabs still restore normally; background meeting restoration does not open or
select a transcript. Once termination starts, late callbacks cannot reveal windows.
