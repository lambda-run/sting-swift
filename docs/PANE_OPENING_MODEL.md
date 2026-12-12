# Pane opening model

- Single-clicks, keyboard movement and row jumps in a tree preview the selected
  resource in another pane already showing compatible content. Same-project and
  nearby-directory tabs help choose among matching panes. Focus stays in the
  tree. Visual and range selection only move the selection.
- Explicit resource and conversation opens reuse an existing matching tab, then
  prefer matching content types and project or directory proximity. Terminal
  sessions have their own type and open as kept tabs when created. For explicit
  opens, ties use the active pane, then the last content pane.
  If no type matches, an existing content pane is preferred over a tree-only pane,
  then an existing utility pane. An empty workspace may
  initialize one pane. No ordinary open creates a split.
- `Cmd+1…9` only focuses existing panes; a missing number is a no-op.
- Double-click and Enter explicitly open a kept resource tab.
- Settings → Workspace → **Experimental line number movement** is off by default.
  When enabled, a bare number in normal mode jumps to that absolute line after a
  one-second pause. Enter commits immediately, Backspace edits, and Escape cancels.
  Typing a command before the pause retains counts such as `5j` and `3.`.
  Moving focus, clicking, or scrolling cancels the capture. Source previews
  highlight the current logical line for jumps and counted `j` or `k` movements.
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
- **View → Nest Pane** wraps the focused pane in a group. Split right or below
  to add panes inside that group. **Split Outside Pane Groups** adds a pane next
  to the outermost enclosing group. **Ungroup** removes the boundary and keeps
  the panes, tabs, and splits inside it.

## Closing and restart

Structural changes, including closing tabs, supersede any pending scroll-save debounce.
The current layout is flushed before hiding the main window or quitting. A closed detached
window cannot publish a late layout save and reinsert itself into the next launch.
Saved open tabs still restore normally; background meeting restoration does not open or
select a transcript. Once termination starts, late callbacks cannot reveal windows.

The [November pane audit](archive/PANE_OPENING_MODEL-2026-11.md) records the earlier routing design.
