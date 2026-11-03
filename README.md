# Sting

A macOS prototype with a custom Metal workspace renderer, an actor-owned runtime,
and a floating command/chat surface. No third-party packages.

## Run

Requires macOS 14+ and the Xcode/Swift toolchain.

```sh
make run
```

Or open `dist/Sting.app` after `make build`. `make test` runs the protocol, runtime,
provider, layout, routing and command-map tests. `make release` builds an optimized
app. Development builds use a persistent code-signing identity from your Keychain so permissions survive rebuilds. They are not notarized for distribution. Set `STING_SIGN_IDENTITY` to select a certificate.

## Use

- Workspaces, machines, folders, processes, conversations, messages and files share
  the resource tree. Select with the mouse or `j/k`; use `h/l` to collapse or go to parent / expand or enter a child.
- Press `i` to edit a selected text file/note, or open chat for other resources.
  `Shift+I` opens AI chat about the selected file/note. `Cmd+S` saves edits; Escape
  finishes editing or returns from the composer to normal mode. Shift-Return inserts
  a line break. Type `@` for resource references; arrows and Return accept.
- Known shell commands run locally by default. Unresolved input goes to chat.
  The route is shown before sending; click it to override. `!` forces a shell command.
  Live Bash command sessions retain their directory and variables; full PTY terminal emulation is still pending.
- Type `show cpu bandwidth ram processes ports` to choose row-specific live metric slots.
  Slots have typed metadata and shared alignment without common headers. TCP listener counts are limited to what this
  user can inspect. Unavailable readings are omitted.
- `dd` in normal mode removes the selected item; actual local files move to macOS Trash. `⌘Z` undoes workspace changes, while text/hex editors keep local undo.
- `⌘D` splits right; `⌥⌘D` splits below; Tab changes pane focus; `⇧⌘W` closes a pane.
  Pane layouts animate independently of resource state.
- `⌘B` toggles the sidebar; `⇧⌘B` toggles the inspector. Tree, inspector and resource content are panes in the same split layout.
- The app-owned header contains close/minimize/maximize controls; drag its empty area to move the window, or double-click to maximize/restore.
- `⌘K` → Theme selects Light, Paper, Sting, Gruvbox, Ayu Mirage or Atom Dark. **Appearance: Toggle Glass** makes the app transparent without changing its colours. **Glass: Toggle Background Blur** separately softens the windows behind; blur defaults off.
- `⌘K` opens the command palette; `⌥⌘K` edits the JSON keymap. Changes are validated
  and applied to menus and normal-mode input immediately. See `spec/keymap.example.json`.
- Use Import Files or Folder in the Workspace menu to add real projects/artifacts.
  Folder import is capped at 300 items and does not copy or modify source files.
- Startup discovers projects in common local development folders and SSH aliases
  from the user's SSH config. Expand project folders to load their children on demand. `⌘R` refreshes the selected resource. Discovery does not connect to
  remote machines; a command under an SSH machine uses system SSH in batch mode
  with strict host-key checking. Text previews read at most 64 KiB.
- Settings (`⌘,`) includes a searchable, editable Keyboard table with advanced JSON.
  Counts (`10j`, `10k`), `gg`, `G`, `10G`, `gt 10` then Return, and `/` resource search
  work in normal mode.
- Connections (`⌥⌘,` or the button in Settings) supports OpenAI Chat Completions, Responses and Anthropic Messages, with an OpenRouter preset and custom endpoints.
  The ChatGPT button implements the documented browser OAuth flow with this app's
  own registration, PKCE, nonce, state, signature validation and Keychain storage.
  Claude Console sign-in is followed by a user-provided API key. ChatGPT/Claude
  live account access needs a separate successful sign-in; fixture tests do not
  demonstrate that access.
- Connected tool-capable models can read/list resources, rename, propose file edits, start commands/SSH checks and open views. Side effects pass through the same action registry and native approvals. See `docs/ACTION_PROTOCOL.md`.
- `python3 scripts/checks/test-agent-loop.py` tests the compiled daemon's tool loop against a local fixture in all three formats, without external accounts.

Workspace state is stored in `~/Library/Application Support/Sting/workspace.json`.
Keymap overrides live alongside it. `--data-dir /path` uses an isolated state folder.
Proxy keys, connection selections and ChatGPT tokens stay in Keychain and never enter snapshots.

Hold Control+Option for local dictation, release to transcribe into a draft; Escape cancels.
Model installation and the 30-second recording limit are documented in `docs/VOICE.md`.

The command palette includes View: Text / Markdown / Image / Hex / Chart. `examples/plot.chart.json` shows explicit chart data. Native project-folder access is requested when macOS denies a file operation; the grant is forwarded to the daemon. See `docs/VIEWS_AND_FILES.md`.

## Architecture

Read `docs/ARCHITECTURE.md` for the three architecture passes and
`docs/DEPENDENCIES.md` for dependency decisions. `docs/PRODUCT.md` extracts the
technical intent from the provided WhatsApp export and accessible Granola notes.

```
spec/                       portable contracts and examples
docs/                       product, architecture, dependency ledger
impl/swift/Sources/
  StingProtocol/            typed resources, commands, slots, wire envelopes
  StingRuntime/             actor state, operations, persistence, input routing
  StingProviders/           processes, host metrics, model streams, auth
  StingRender/              display list, pane geometry, Markdown/chart renderers
  StingDesktop/             Metal backend and macOS window/input host
  StingDaemon/              JSON-line runtime executable
  StingSpeech/              PCM, waveform envelope and actor-owned Parakeet adapter
  StingTranscribe/          local speech integration-test CLI
```

The desktop depends on a `WorkspaceClient` capability. The headless `stingd` accepts
versioned JSON-line requests. A future Go/custom-language implementation must satisfy
the shared semantic contract; it should not copy Swift's ABI. A WebGPU renderer can
consume the display-list primitives without reimplementing resource ownership.

## Prototype limits

The Markdown renderer covers basic headings, lists, code fences, quotes and wrapping;
it is not a complete CommonMark engine. Charts render explicit line/bar/scatter data; inferred token charts were removed. Accessibility for GPU-drawn controls, richer chart interaction,
pane rearrangement, terminal emulation, recursive remote inventory, VM execution, sandboxing, multiplayer,
remain follow-on work. Local Parakeet dictation is implemented; see `docs/VOICE.md` for its limits. The first text renderer uses a bounded
CoreText texture cache; future batching/atlas work should be guided by measurements.

The raw WhatsApp ZIP is private source material and is excluded from version control.


To inspect the current layout without launching or modifying the workspace, run
`zsh scripts/dev.sh preview workspace "/path/to/workspace.json" "$PWD/dist/previews"`. It exports actual Metal-rendered previews to `dist/previews` using the same native renderer.

## Development layout and review

See [the architecture review](docs/REVIEW.md) and [developer tool index](scripts/README.md).
`BuiltinAction` is the canonical built-in tool vocabulary; `NotificationAction` and
`PaneResizeCommand` register scoped/remappable actions. `RowSelection` is shared by
resource and notification lists.

Drag a pane divider to resize, or use `⌘⌃←/→/↑/↓` to move the nearest divider.
In notifications, click to select, Cmd-click to toggle, Shift-click or V + j/k to
select a range; Return opens, r reads, d dismisses and y/n answer selected pending
requests. Escape exits range selection, then closes the window.

Private research is kept in ignored `.private/`; model weights, builds and previews
remain ignored under `.models/`, `.build/` and `dist/`.
