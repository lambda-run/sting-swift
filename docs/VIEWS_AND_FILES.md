# Views, editing and filesystem access

A resource has one identity and can be shown through a named view: automatic, text, Markdown, image, hex or chart. `ResourceViewKind` chooses a default; `RendererRegistry` dispatches it; each pane can override it through the command palette. Text editing and hex editing keep their own focus/undo state. AI chat is a separate action (`Shift+I`).

The bottom status line shows the execution destination: `LOCAL · Sting daemon` or `SSH · <host>`. It follows the focused conversation/composer and switches to actual running command or remote-read targets. Concurrent work on different destinations shows a multiple-target label; a missing saved execution machine is reported as unavailable rather than local. This identifies where tools run, independently of the selected AI model.

## Text and hex

Source previews use a dedicated renderer with line numbers, preserved indentation, a continuous background, consistent line spacing and basic syntax highlighting. Each line is shaped as one Core Text line, including its colored runs. Syntax colors follow the chosen theme. Vertical rendering is limited to visible lines; horizontal scrolling and full language parsing remain future work. Markdown uses its own renderer.

`i` opens the selected readable text file, with UTF-8/BOM and UTF-16 BOM detection. The floating composer is hidden before the editor receives focus. Failed file reads do not silently route to chat. Files above the 4 MiB editing limit report the limit explicitly.

Binary files can be inspected in hex. `i` enters byte editing for a complete file up to 4 MiB; type hexadecimal digits to replace bytes, use arrows to navigate and Cmd+S to save. Byte insert/delete and larger-file editing are not implemented. Larger files expose a bounded preview. Cmd+Z inside a hex editor undoes byte edits; elsewhere it targets workspace undo. Both text and binary saves check the original contents/hash before writing.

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

## Trash and undo

`dd` in normal mode uses the same removal operation as the menu. Local file/project removal moves the actual item to macOS Trash; other workspace entries are removed from the graph. Removed conversation export folders also move to macOS Trash. Virtual entries without separate files are recoverable through the in-session workspace undo history.

Workspace undo stores semantic inverses for create, rename, move, remove, text save and binary save. It preserves unrelated live metrics and model output. Restoring a removed running operation restores a cancelled record, not a restarted process. Restoring files refuses to overwrite a newly created file at the original path. The in-memory history is bounded to 100 actions and approximately 32 MiB (always retaining the most recent action); it does not survive app restart.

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
