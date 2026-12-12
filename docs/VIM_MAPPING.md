# Keyboard review

Bindings live in `CommandRegistry.catalog`; keyboard settings store user overrides. These recommendations concern the resource tree, not a complete Vim text editor.

| Rank | Keys | Sting meaning | State / recommendation |
| --- | --- | --- | --- |
| 1 | `h j k l` | Collapse/parent, next, previous, expand/first child | Implemented; keep. |
| 2 | `10j`, `10k`, `gg`, `G`, `42G` | Counted movement, first/last/exact row | Implemented; keep. |
| 3 | `V`, then movement | Select whole rows | Implemented; best selection model for the tree. |
| 4 | `Ctrl+D`, `Ctrl+U` | Half-page movement | Proposed; highest-value next addition for long trees. |
| 5 | `zz` | Center selected row | Proposed; restores orientation after jumps. |
| 6 | `yy` / `y` in selection | Copy selected resource references | Proposed; choose paths vs text vs @references first. |
| 7 | `za`, `zo`, `zc` | Toggle/open/close branch | Proposed; explicit folding alongside h/l. |
| 8 | `Ctrl+W`, then `h/j/k/l` | Focus adjacent pane | Proposed; distinct from resizing. |
| 9 | Marks / jump history | Return to a previous resource | Proposed; store resource IDs, not row numbers. |
| 10 | `v`, `Ctrl+V` | Character/block selection | Defer to text-editor Vim support; not whole-row selection. |

## Buffer commands

Press Escape in the text editor to keep its buffer open and return to normal mode.
Press `:` to open the inline buffer command bar, then Enter to run. Escape cancels without opening a separate window:

| Command | Action |
| --- | --- |
| `:q`, `:bd` | Close the current buffer; refuse unsaved edits |
| `:q!`, `:bd!` | Discard unsaved edits and close the current buffer |
| `:qa` | Close all resource buffers in this window; refuse if any has unsaved edits |
| `:qa!` | Discard unsaved edits and close all resource buffers in this window |
| `:w` | Save the current text or hex editor |
| `:wq`, `:qs`, `:x` | Save successfully, then close the buffer |
| `:bn`, `:bp` | Next or previous tab in the current pane |

The final buffer closes its pane. These commands do not quit Sting, delete files,
or stop running jobs. Save operations retain the existing approval and conflict checks.
An active save must finish before a buffer can be discarded. Chat drafts retain
the existing draft-history protection.

## Deliberate Sting differences

| Keys | Meaning | Note |
| --- | --- | --- |
| `r`, `Cmd+R` | Refresh selected resource | Workspace normal mode only. Vim's r replaces a character. |
| `i` | Edit a readable file or enter a resource interaction | Editor exit restores the tree selection. |
| `Shift+I` | Ask AI about the resource | Vim uses I to insert at line start. |
| `n` | Notifications | Vim uses n to repeat search; decide this conflict before adding search-repeat. |
| `dd`, `Cmd+Delete` | Remove selection / Trash local files | Existing confirmation and undo apply. |
| `Cmd+Z` | Undo | Keep native editing and workspace undo scopes separate. |
| `gt` | Go-to-row prompt | Vim uses gt for the next tab; prefer 42G for shared muscle memory. |
| `Cmd+B`, `Cmd+Shift+B` | Sidebar / inspector | Implemented. |
| `Cmd+Ctrl+arrows` | Resize pane | Implemented; dividers also support dragging. |

References: [Vim motions](https://raw.githubusercontent.com/neovim/neovim/master/runtime/doc/motion.txt), [visual modes](https://raw.githubusercontent.com/neovim/neovim/master/runtime/doc/visual.txt), [scrolling](https://raw.githubusercontent.com/neovim/neovim/master/runtime/doc/scroll.txt).

### Pane arrangement

| Input | Action |
| --- | --- |
| Cmd+1…9 | Open or focus a numbered pane; create empty panes through a missing number. If already active, cycle its tabs. |
| Ctrl+W, then Shift+H/J/K/L | Swap focused pane with its left/below/above/right neighbor |
| Ctrl+Cmd+Arrow | Move the nearest divider on that axis |
| Drag pane header | Swap with the highlighted target pane |
| Drag shared divider | Resize neighboring panes |
| Drag sidebar boundary | Resize sidebar; width is saved |

Hovering a header reveals a six-dot grip. Hovering a divider reveals one short
resize handle near the pointer. Shared splits own handles, not individual panes.

## Keymap configuration

Keyboard settings validate and save command overrides. The advanced keymap JSON
uses command IDs as keys; this example shows the versioned format:

```json
{
  "version": 1,
  "bindings": {
    "focus": "i",
    "split": "cmd+d",
    "splitDown": "cmd+alt+d",
    "palette": "cmd+k"
  }
}
```

Use **Settings → Keyboard** to edit and validate bindings.

## Resource opening

Single-click and keyboard movement select a resource and update an existing eligible
preview. They never create panes. If no preview destination exists, selection alone
leaves the layout untouched. Double-click or Enter opens a kept tab, reusing an
existing matching tab first. Explicit opens may add a tab to the current utility
pane; only explicit splits and window actions create additional containers.
Unsaved editor transitions retain Save / Keep editing / Discard handling.
