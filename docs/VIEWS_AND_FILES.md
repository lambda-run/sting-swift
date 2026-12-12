# Views, editing and filesystem access

A resource has one identity and can be shown through a named view: automatic, text, Markdown, image, hex, chart or CSV. `ResourceViewKind` chooses a default; `RendererRegistry` dispatches it; each pane can override it through the command palette. Text editing and hex editing keep their own focus/undo state. AI chat is a separate action (`Shift+I`).

The bottom status line shows the execution destination: `LOCAL · Sting daemon` or `SSH · <host>`. It follows the focused conversation/composer and switches to actual running command or remote-read targets. Concurrent work on different destinations shows a multiple-target label; a missing saved execution machine is reported as unavailable rather than local. This identifies where tools run, independently of the selected AI model.

## Images, SVG, and Mermaid

Drag inside an image or diagram to pan. Pinch or hold Option while scrolling to
zoom around the pointer. Scroll sideways or hold Shift while scrolling to pan
horizontally. Click **Full**, **Small**, or **Medium** to cycle the preview width.
**Fit** returns the whole image or diagram to view. Image previews put **Reload**
in the upper-right corner.

Open an `.svg` file and click **View source** to read its XML. In a fenced SVG or
Mermaid block, use the presentation toggle in the block header to switch to source.

## Text and hex

Source previews use a dedicated renderer with line numbers, preserved indentation, a continuous background, consistent line spacing and semantic highlighting from an installed language server. Each line is shaped as one Core Text line, including its colored runs. Syntax colors follow the chosen theme. Vertical rendering is limited to visible lines; horizontal scrolling and full language parsing remain future work. Markdown uses its own renderer.

`i` opens the selected readable text file, with UTF-8/BOM and UTF-16 BOM detection. The floating composer is hidden before the editor receives focus. Failed file reads do not silently route to chat. Files above the 4 MiB editing limit report the limit explicitly.

Binary files can be inspected in hex. `i` enters byte editing for a complete file up to 4 MiB; type hexadecimal digits to replace bytes, use arrows to navigate and Cmd+S to save. Byte insert/delete and larger-file editing are not implemented. Larger files expose a bounded preview. Ctrl+Z and Cmd+Z use the selected editor’s history while editing. In a resource preview they undo the latest workspace change to that resource. The tree and **Undo Workspace Change** use workspace-wide history. Both text and binary saves check the original contents/hash before writing.

## Filesystem permissions

The local machine groups roots, project shortcuts and connections; it is not itself a directory listing. Its `/` child is the actual OS filesystem root, and Home is the current user's real home. Hidden entries have a separate visibility toggle.

`filesystem.json` beside `workspace.json` configures included directories and project-search locations. Normally this lives in `~/Library/Application Support/Sting/`; `--data-dir` overrides that location. For example:

```json
{
  "includedDirectories": ["/", "~", "~/Downloads"],
  "projectSearchDirectories": ["~/Projects", "~/Developer"]
}
```

Relaunch after editing configuration. No project names are hard-coded. Removing a search location does not delete saved project shortcuts. `r` in workspace normal mode or `Cmd+R` refreshes the selected resource. Refresh reconciles actual directory entries, preserves attached saved chats and never deletes disk files. SSH expansion exposes the remote Home and `/`; previews carry explicit machine origin and remain read-only.

Refresh detects when a path changes between a file and a directory, removes stale discovered children, and retains saved discussions and custom labels. Replacing previewed text with binary data clears the old text. The model's `resource_read` tool fetches fresh SSH text through the remote provider, reports bounded-preview truncation, and rejects binary data; it never opens a remote path as a local file.

Select a remote machine (or one of its items) and use **Disconnect Remote Machine** to stop its active sessions, reads, collectors and associated AI work while keeping the entry. **Remove Remote Machine from Sting…** stops that work and removes the entry and its saved children from the workspace; its confirmation explains the effect. Remote files and the user's SSH configuration are unchanged. Removed aliases stay hidden across refresh and restart. Undo restores the removed entries without restarting jobs; **Restore Removed SSH Machines** makes hidden aliases discoverable again.

Selecting a file in a discovered tree is not an OS access grant. On a permission error, the desktop displays an NSOpenPanel for the containing project folder. The approved folder is converted into a bookmark and passed to the daemon. The runtime resolves and retains the grant; the desktop retains a persistent bookmark separately from workspace documents and reissues grants after restart. Grants are closed when the daemon shuts down.

Permission errors, including nested POSIX access failures, carry a typed `fileAccessDenied` code across RPC. The editor opens the native folder grant picker and retries. Cancelling keeps the draft open without a second error alert. A blocked retry offers Choose Folder, Open Settings or Keep Editing; selecting Choose Folder explicitly requests another attempt. **Files: Grant Folder Access** in the palette can request a grant directly. Sting does not change file ownership, invoke sudo or grant itself Full Disk Access.

The exact protected-Desktop prompt still requires a live user check; the suite tests the bookmark handoff and error-code transport on temporary files.

## Moving folders

Drag a nested local folder onto a destination folder or an ancestor in the work tree. To move it out of its current parent, right-click it and choose **Move Up One Level**. Both actions move the folder on disk. **⌘Z** moves it back if the original location is free. Dropping a folder onto a workspace creates a link and leaves the folder in place.

## Trash and undo

`dd` in normal mode uses the same removal operation as the menu. Local file/project removal moves the actual item to macOS Trash; other workspace entries are removed from the graph. Removed conversation export folders also move to macOS Trash. Virtual entries without separate files are recoverable through workspace history across restarts.

Folder tabs and the main tree use the same workspace history. After a move or copy finishes, press Ctrl+Z or Cmd+Z in either tree, or choose **Undo Workspace Change** in the command palette. A batch transfer is one change. The workspace history is shared across windows and can include tool actions.

Restoring a file refuses to overwrite a newly created file at the original path. Resolve the conflict and retry. Undo of a copy requires the original unmodified copy. Restoring a removed running operation restores a cancelled record. Open **Workspace → Workspace History…** to search changes by name, path or author and confirm Undo or Redo. Add Shift to the undo shortcut to redo. History persists across restarts, bounded to 100 changes and approximately 32 MiB with at least one change retained. See [state and recovery](STATE_RECOVERY.md) for other actions and limitations.

## CSV

Sting opens `.csv` files in a read-only table by default and uses the first record as column headers. Cell text wraps to fit the column, and rows expand to show the wrapped text. Numeric columns are right-aligned, with thousands separators and a distinct color for negative values. Identifier columns and values with leading zeros keep their original display. Scroll sideways or hold Shift while scrolling to see more columns. To edit a local CSV, select its pane, press `i` to open the source editor, and save with `Cmd+S`. **View source** opens a raw-text preview. Use **View: CSV** in the command palette to return to the table. Large files may show a partial preview containing only complete records.

Click a cell or drag over a range, then press `Cmd+C` to copy the original values. Shift-click extends the range, double-click a column header to select its whole column, and `Cmd+A` selects the displayed table. Multiple cells copy as tab-separated text for pasting into a spreadsheet. The bottom-right summary shows the sum, average, and median of selected numbers. Large selections update on mouse-up. Press Escape to clear the highlight and summary.

Drag the divider at the right edge of a column header to resize it. Double-click the divider to fit the column to its heading and the loaded values. Long values can still wrap in wide columns.

## Charts

The inferred “Tokens by resource” plot and its toggle were removed. `Plot` requires explicit axes and series. `.chart.json` files auto-select the chart view; line, scatter and bar are supported, with up to 16 series and 20,000 finite points. The renderer owns scale/layout and uses native Metal geometry. It is not a gnuplot parser or a full Chart.js replacement.

Save a document with the `.chart.json` extension to use this explicit schema; no example data is seeded into the workspace:

```json
{
  "title": "Example plot format",
  "xLabel": "x",
  "yLabel": "y",
  "series": [
    {"name": "Example values", "style": "line", "points": [{"x": 0, "y": 1}, {"x": 1, "y": 3}, {"x": 2, "y": 2}]}
  ]
}
```

Future additions include zooming, cursor inspection, streaming series and more plot types.
