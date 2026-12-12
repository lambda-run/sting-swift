# Sting

A macOS prototype with a custom Metal workspace renderer, an actor-owned runtime,
and a floating command/chat surface. The headless daemon also targets Linux.

A paired iPhone client shares the desktop workspace through an encrypted local
connection and uses the same Swift resource model and Metal backend. Open
`impl/ios/StingMobile.xcodeproj`; see [the iOS guide](docs/IOS.md) for pairing,
capabilities, and the iPhone / foldable layout direction.

The desktop separates the machines-and-data workspace from tasks with their own
agent teams, live Tube maps and timing traces. Chat also renders common inline
and display equations. See [task flow, handoffs and math](docs/AGENT-MAP.md).

## Run

The desktop requires macOS 14+ and Swift 6.2 or newer. The first build
fetches the pinned [OneShotUI](https://github.com/lantos1618/oneshot-ui-swift)
revision. Before opening
the iPhone project or invoking SwiftPM directly on a fresh checkout, run
`bash scripts/prepare-ui.sh`. The Mac, iPhone and catalog use that same checkout.
Run `zsh scripts/build.sh release --verify-only` to sign and check a build
while leaving the installed app and any open sessions alone.

```sh
make run
```

Or open `dist/Sting.app` after `make build`. On macOS, `make build` and `make run`
use an optimized release app; `make debug` packages an unoptimized app for debugging.
`make test` runs the protocol, runtime, provider, layout, routing and command-map
tests. Builds use a persistent code-signing identity from your Keychain so
permissions survive rebuilds. They are not notarized for distribution. Set
`STING_SIGN_IDENTITY` to select a certificate.

For routine UI validation, run `make test-ui-library` or
`bash scripts/checks/check-ui-library.sh`. This headless path runs the OneShotUI
package tests and catalog state/layout tests without creating an `NSApplication`,
opening windows, activating apps, changing focus, or reading/moving the OS cursor.
It runs tests serially and uses local Swift caches and two build jobs by default;
set `ONESHOT_TEST_JOBS` to adjust the build limit. The routing regression tests
intercept desktop launch commands and block cursor APIs before checking refusal,
so those safety checks cannot operate your desktop if a guard regresses.
They also check that every selected catalog suite exists and stays free of
desktop APIs, that CPU drawing dependencies do not import desktop UI frameworks,
and that the shared GPU renderer contains no window, capture or cursor calls.
The native harnesses must refuse before creating an application. Desktop tests
require a fresh explicit request; a consent flag or environment variable alone
does not authorize them. Native focus and IME checks stay manual or run on an
isolated test machine.

For optional offscreen catalog PNGs, build the command-line renderer with
`zsh scripts/previews/build-ui-library-headless.sh`, then run
`.build/tools/render-ui-library-headless --card 30 dist/previews/catalog`.
It uses private Metal textures without creating windows or operating the desktop;
a GPU is required. See the [developer tool index](scripts/README.md) for fixture
commands, catalog builds and the explicit-request rules for native checks.

### Open a path from the terminal

After `make release`, run `./scripts/sting .` from the checkout. To use
`sting` from any directory, link the launcher into a directory on your
`PATH` once, for example from the checkout:

```sh
mkdir -p ~/.local/bin
ln -s "$PWD/scripts/sting" ~/.local/bin/sting
```

If needed, add `export PATH="$HOME/.local/bin:$PATH"` to your shell startup
file. Then use `sting .`, `sting README.md`, or `sting "/path/to/My Folder"`.
Folders open in the workspace and files open in the editor or a preview.

### Linux daemon

On Linux, install Swift 6.2+, Bash, OpenSSH and util-linux (`script`), then build only the headless runtime:

```sh
swift build -c release --product stingd
.build/release/stingd --store /path/to/private/sting/workspace.json
```

`make build`, `make release` and `make run` also select the daemon on Linux.

`stingd` reads versioned JSON lines from stdin and writes replies to stdout. It
opens no network listener. The daemon owns workspace state, execution and approval
policy; the Sting frontend displays that state and collects human decisions.
Sensitive AI actions wait for a host approval and fail closed on shutdown.
Configure model endpoints through `configureProxy`,
or provide an expiring ChatGPT inference session through `connectChatGPT`.
You can also opt into a provider at daemon startup with `--model-provider` and
`--model`, using your own credentials as described below.
Browser sign-in and Keychain storage remain in the macOS desktop; Linux does not
save credentials to a plaintext replacement vault. Host metrics use `/proc`, and
one-shot commands use Bash. Persistent terminals load the configured Bash or Zsh login shell.
macOS bookmarks and moving files to Trash return explicit
unsupported-operation errors on Linux. File editing still uses OS permissions.

`bash scripts/checks/check-linux.sh` builds the daemon, runs its portable tests,
and exercises approvals, denials and cancellations against a local model fixture.
It requires Python 3 and does not contact an external model service.
ARM64 and x86-64 Linux cross-builds have been checked. The updated ARM64 daemon
has also passed isolated native Linux storage, process-cleanup and 27 AI/HITL
integration cases. The complete Swift Testing suite on Linux remains pending;
the static SDK does not include its `Testing` module.

For cross-compilation, use the matching open-source Swift toolchain and
[Static Linux SDK](https://www.swift.org/documentation/articles/static-linux-getting-started.html):

```sh
swift build -c release --product stingd --swift-sdk x86_64-swift-linux-musl
swift build -c release --product stingd --swift-sdk aarch64-swift-linux-musl
```

These commands verify portability; they do not approve the resulting binary for
deployment. Review the SDK's software inventory and bundled native-library
advisories before shipping a static executable. The Swift 6.4.2 SDK inspected
here lists curl 8.15.0, which has [published advisories](https://curl.se/docs/vuln-8.15.0.html).
For deployment, verify the actual linked libraries and distribution security
patches on the target Linux host as well.

Run `python3 scripts/checks/check-dependencies.py` to check every version in
`Package.resolved` against its public upstream advisories. It fails when a
dependency is affected or the check cannot complete. This check covers Swift
packages, not the SDK, vendored C code, or system libraries.

The desktop currently starts its bundled local daemon. Connecting the desktop
to a deployed Linux daemon is separate work. Swift Crypto supplies SHA-256 on
Linux; macOS continues using CryptoKit. See [the dependency ledger](docs/DEPENDENCIES.md).

### Connect your own AI account

Every user connects their own provider account. Distributing `Sting.app` does not
distribute the builder's ChatGPT session, API keys, Keychain entries or workspace.
The bundle contains executables and static resources; connections are created on
each user's machine. Requests use that user's provider credentials and allowances.

In **Settings → Connections**:

Connections opens as an account table. Add multiple ChatGPT logins or named API
accounts, edit a row, or disable/remove an account. **Round robin** rotates enabled
accounts within each provider on each model request (including tool continuations).
With it off, Sting uses the selected account, falling back to the first enabled one.
Saving a model for an API provider applies it to that provider’s accounts. Credentials
stay in Keychain, and request failures are surfaced without automatic cross-account retries.
The table shows total recorded tokens, per-account usage bars, and average token burn
(input plus output tokens per second of active request time). Older usage without account
attribution remains in the workspace total; bars are relative usage, not quota remaining.

- **Add ChatGPT** opens the system browser. Sign in to your account,
  approve ChatGPT plan usage, and return to Sting. Sting selects an available
  model and saves the connection in your macOS Keychain. Access tokens refresh
  automatically. Sign-in alone does not grant plan usage; eligibility and usage
  limits still apply. See the [official integration guide](https://developers.openai.com/cookbook/articles/sign-in-with-chatgpt).
- **Add Claude** opens your Claude Console API-key page when a key is needed.
  Create and paste your own key, load models, choose one, and select **Use connection**.
  This uses your Claude API account and its billing. It does not authorize Sting
  through your Claude subscription. Anthropic's [third-party application guidance](https://support.claude.com/en/articles/13189465-log-in-to-your-claude-account)
  directs developers to API keys or supported cloud providers.
- Select **OpenAI API** in the Connection menu to use an OpenAI API key instead
  of a ChatGPT plan. Other API/proxy endpoints remain available.
- Select **Add Morph** in Settings → Connections for a Morph Ultra API key. Sting fills
  in `https://api.morphllm.com/v1` and uses OpenAI Responses. Paste your key,
  choose **Load models** or enter a model ID, then test and save the connection.
  The composer refreshes from the provider and keeps the configured model available.
  Saved credentials use the existing Keychain vault. A paired phone uses the Mac’s
  selected connection.
- The **API key / Bearer token** selector beside the credential field supports
  manually supplied API access tokens as well. An OIDC identity token must be
  exchanged with the provider first; it cannot be pasted directly as API access.
  Manually supplied tokens need replacement when they expire.

For headless use, `stingd --help` lists the options. Supply credentials through
the environment or files mounted by your secret manager, rather than arguments:

```sh
# After setting OPENAI_API_KEY in the process environment:
stingd --model-provider openai --model YOUR_OPENAI_MODEL --store /private/sting/workspace.json

# After setting ANTHROPIC_API_KEY in the process environment:
stingd --model-provider claude --model YOUR_CLAUDE_MODEL --store /private/sting/workspace.json

# After setting MORPH_API_KEY in the process environment:
stingd --model-provider morph
# Use the faster model:
stingd --model-provider morph --model morph-dsv41flash
```

For the selected provider, set exactly one credential source:

| OpenAI | Claude | Morph | Content |
| --- | --- | --- | --- |
| `OPENAI_API_KEY` | `ANTHROPIC_API_KEY` | `MORPH_API_KEY` | Your API key |
| `OPENAI_API_KEY_FILE` | `ANTHROPIC_API_KEY_FILE` | `MORPH_API_KEY_FILE` | Path to a file containing your API key |
| `OPENAI_ACCESS_TOKEN` | `ANTHROPIC_ACCESS_TOKEN` | `MORPH_ACCESS_TOKEN` | An API access token, without `Bearer `; requires provider support |
| `OPENAI_ACCESS_TOKEN_FILE` | `ANTHROPIC_ACCESS_TOKEN_FILE` | `MORPH_ACCESS_TOKEN_FILE` | Path to a file containing an API access token; requires provider support |

`OPENAI_MODEL`, `ANTHROPIC_MODEL` or `MORPH_MODEL` can replace `--model`. Morph
defaults to `morph-kimik31` when neither `--model` nor `MORPH_MODEL` is set.
The configured provider ID in JSON commands is `OpenAI`, `Claude` or `Morph`. Startup does not send an API request;
the first model request verifies provider acceptance. Files are reread before
each request, so an external token-exchange process can renew federated access
tokens without restarting Sting. Sting does not perform OIDC token exchange or
renew manually supplied tokens itself. Keep credential files private.

No credentials are written to workspace snapshots or conversation exports.
Without `--model-provider`, ambient API-key variables do not configure a model.

## Use

- Workspaces, machines, folders, processes, conversations, messages and files share
  the resource tree. Select with the mouse or `j/k`; use `h/l` to collapse or go to parent / expand or enter a child.
- Type a name prefix in the focused tree to select the first matching visible row.
  A one-second pause starts a new prefix. For a name starting with a shortcut key, type `'` first.
- Press `i` to edit a selected local text file/note, or open chat for other resources.
  On SSH resources, `i` opens AI chat with the remote machine and directory as context.
  `Shift+I` opens AI chat about the selected file/note. `Cmd+S` saves edits; Escape
  finishes editing or returns from the composer to normal mode. Shift-Return inserts
  a line break. Type `@` for resource references; arrows and Return accept.
- In a local source editor, Option-click a symbol or press F12 at the caret to go to its
  definition. Hover over a symbol for details or over a squiggly underline for the diagnostic
  message. The right-click menu also offers these commands and **Complete Symbol** (Control-Space).
  Sting uses installed stdio language servers: SourceKit-LSP for Swift, clangd for C/C++ and
  Objective-C, rust-analyzer, gopls, pyright-langserver, typescript-language-server, and
  bash-language-server. It searches the process PATH and standard macOS tool directories.
  Zen and JSON/JSONC work out of the box. You can [add or replace language servers](docs/LANGUAGE_SERVERS.md)
  from **Settings → Settings JSON…** while files are open.
  clangd reads the project's compilation database or compile flags. TypeScript and JavaScript
  use the language server's project configuration, including `tsconfig.json` and `jsconfig.json`.
- With an enabled Gemini API-key connection, the editor’s **Speech** submenu can read
  the selection or clicked line using Gemini. That action sends the excerpt to Gemini.
  **Start Speaking** uses the macOS voice on your device.
- Send `/compact` (alias `/compaction`) in a chat to shorten the context used by future replies on that branch.
  It works offline and leaves the original messages available to read and edit.
- Long agent chats automatically compact older turns into excerpts for inference above an
  estimated 96 KiB of history. Host instructions, the latest user request, and the newest tool
  exchange stay intact. The saved conversation retains its original messages and tool results.
- Known shell commands run locally by default. Unresolved input goes to chat.
  The route is shown before sending; click it to override. `!` forces a shell command.
  Live Bash or Zsh sessions use an OS terminal and retain their directory, variables and exit status.
  Activity stays collapsed until opened; individual output and a graph view share the same history.
  Terminal dimensions follow the active pane. Full-screen terminal emulation remains pending.
  Tab completes partial command names in Automatic mode and file paths in shell commands.
  Ambiguous matches offer a choice.
  Commands show their output without automatic exit-code labels. Use `echo $?` to check the previous status.
- Type `show cpu bandwidth ram processes ports` to choose row-specific live metric slots.
  Slots have typed metadata and shared alignment without common headers. TCP listener counts are limited to what this
  user can inspect. Unavailable readings are omitted.
- `dd` in normal mode removes the selected item; actual local files move to macOS Trash. `⌘Z` undoes workspace changes, while text/hex editors keep local undo.
- `⌘D` splits right; `⌥⌘D` splits below; Tab changes pane focus; `⇧⌘W` closes a pane.
  **View → Nest Pane** wraps the focused pane in a group. Splits stay inside the group.
  Use **Split Outside Pane Groups** to add a workspace-level pane, or **Ungroup** to remove the boundary.
  `⌘1` through `⌘9` open or focus numbered panes in the current window, creating empty panes when missing. These shortcuts
  work while editing and can be remapped in Keyboard settings. **View → Reset Workspace Layout**
  restores a useful arrangement and missing built-in views while keeping open tabs,
  chats, files, and drafts. It affects the current window and saves automatically.
  Drag any pane header to move it, including the navigation sidebar. Drop in the
  center of another pane to swap, or at an edge to split beside it. Pane positions,
  sizes, active pane, and hidden sidebar/inspector locations are saved across restarts.
  Ask the AI to arrange panes, for example “put navigation on the right and chat
  below the tree.” It applies and saves the layout after the desktop confirms it.
  Pane layouts animate independently of resource state.
- Panes are sections that accept any view as a tab. Workspace, Open views, Tasks, Navigation, Inspector and resource views use the same tab model. Single-click a resource to reuse a preview; double-click to keep it open.
  The **↔ / ↕** control switches each pane between horizontal and vertical tabs.
  Tabs stay visible. Drag a tab by its title to move it; the pointer changes to a hand over draggable tabs.
  Drag tabs to reorder them or move them into any pane. Drag into another Sting window to transfer a tab; release outside Sting windows to create a new native window. Closing a tab leaves the saved resource intact.
  `Control+Tab` / `Control+Shift+Tab` switch tabs; `Option+Command+W` closes the active tab.
- Use **View → Workspace Tree** in the macOS menu bar, or **⇧⌘E**, to reopen the tree after closing it.
  The View menu can also recover Open Views, Tasks, Navigation and Inspector tabs without duplicating an existing view.
- **Workspace**, **Open views**, and **Tasks** are independent, draggable view tabs.
  Open views groups the actual open tabs by pane; it is not a duplicate resource library.
  Tab groups, active tabs, orientation, document scroll positions, and detached native window layouts are saved.
- `⌘B` toggles the sidebar; `⇧⌘B` toggles the inspector. Navigation, tree, inspector and resource content share the same split layout.
- The app-owned header contains close/minimize/maximize controls; drag its empty area to move the window, or double-click to maximize/restore.
- Source highlighting follows the light or dark appearance. In **Settings → Settings JSON**, add `syntaxColors` inside the existing `appearance` object, for example `"syntaxColors": {"light": {"function": "#2457c5"}, "dark": {"function": "#7fb0ff"}}`. Each mode accepts partial overrides for `keyword`, `string`, `function`, `number`, `type` (including atoms), `comment` and `punctuation` (including operators). Removing a key restores its default. Source previews and fenced code share the editor palette.
- For local source files with an installed language server, use **Control-Space** for completion, **F12** for definition and the editor context menu for symbol information. Local editors and complete local source previews use full LSP semantic tokens for syntax colours. Sources without tokens display as plain text.
- Zen previews for `.z`, `.zh`, and legacy `.zen` use the Zen v3 Tree-sitter grammar directly. The bundled `zen-lsp` uses the same grammar in the editor and resolves module definitions. Run `bash scripts/build-zen-compiler.sh /path/to/zen-v3` before the Release build to bundle native compiler diagnostics, or set `ZEN_COMPILER` to an installed compiler.
- `⌘K` → Theme selects Light, Paper, Sting, Gruvbox, Ayu Mirage or Atom Dark. **Appearance: Toggle Glass** makes the app transparent without changing its colours. **Glass: Toggle Background Blur** separately softens the windows behind; blur defaults off.
- `⌘K` opens the command palette; `⌥⌘K` edits the JSON keymap. Changes are validated
  and applied to menus and normal-mode input immediately. See the [keymap example](docs/VIM_MAPPING.md#keymap-configuration).
- **Open Folder** (`⌘O`) opens any project directory as live files. Drop a folder onto empty workspace space to open it, or use **Recent Folders** to return to it. The last available folder is remembered across launches. Import Files or Folder links files and opens directories without copying source files or taking a recursive snapshot. **New Group** organizes resources inside Sting; it does not create a disk directory.
- **New Terminal** (`⇧⌘T`) starts an independent terminal in the selected folder or SSH location. Bash and Zsh sessions load the account's login startup files, retaining PATH, aliases and functions. While a program runs, type or paste into its input; Control-C interrupts, while Stop closes the session. Choose the model route to send a message instead of program input.
- Startup discovers SSH aliases from the user's SSH config. New installations do not guess project directories; existing explicit `filesystem.json` search paths still work. Expand project folders to load their children on demand. `⌘R` refreshes the selected resource. Discovery does not connect to
  remote machines; a command under an SSH machine uses system SSH in batch mode
  with strict host-key checking. Text previews read at most 64 KiB.
- The bottom-right usage readout shows the current model connection, latest request status, and tokens recorded in this workspace. Click ChatGPT plan usage to open the account’s remaining allowance and reset details.
- Settings (`⌘,`) includes Appearance, Layout, Workspace, Voice, Agent Behavior, Connections, and Keyboard. Agent Behavior holds AI action approvals and Auto queue. The sidebar lists Model Accounts, SSH Hosts, and Devices under Connections. `⌥⌘,` opens Model Accounts. SSH Hosts opens the Workspaces view, and Devices opens iPhone pairing.
  All Settings shows the grouped preferences, and Settings JSON opens their configuration file.
  `⌘F` focuses preference or shortcut search. Keyboard edits require Apply.
- Sting’s production footer uses shared status badges with readable narrow-window summaries and full accessible details. Pane sizing protects readable inspector/content widths while preserving saved split ratios.
- **OneShot UI** is a separate 178-card native catalog. Build it with
  `zsh scripts/previews/build-ui-library.sh`; the app is `dist/OneShot UI Catalog.app`.
  The live host source is `impl/swift/Examples/OneShotUICatalog`, and reusable components
  come from [OneShotUI](https://github.com/lantos1618/oneshot-ui-swift).
  Sting imports the package through SwiftPM. Catalog targets, fixtures and tests are separate from
  production modules; see [the source layout](impl/swift/Examples/README.md).
  Wide windows have a scrolling sidebar; compact windows
  retain **Browse**. See the [developer tool index](scripts/README.md) for headless
  validation and the [reference inventory](docs/reference/oneshot/2026-11-08-reference-component-inventory.md)
  for scoped coverage and remaining platform limits.
- `⌘+` / `⌘=` increases text size, `⌘−` decreases it, and `⌘0` restores 100%. Text and layout scale together from 75–200%; the saved size is also available in Settings → Appearance → Text size.
- Settings → Workspace includes **Tree column dividers**, an optional set of vertical lines between the tree's name and metric columns. The choice saves automatically and is independent of tree hierarchy guides.
  Counts (`10j`, `10k`), `gg`, `G`, `10G`, `gt 10` then Return, and `/` resource search
  work in normal mode.
- Connections (`⌥⌘,` or the Connections category in Settings) supports OpenAI Chat Completions, Responses and Anthropic Messages, with an OpenRouter preset and custom endpoints.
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
See the [voice guide](docs/VOICE.md) for microphone settings, model installation, and transcript recovery.

The command palette includes View: Text / Markdown / Image / Hex / Chart. The [chart example](docs/VIEWS_AND_FILES.md#charts) shows explicit chart data. Native project-folder access is requested when macOS denies a file operation; the grant is forwarded to the daemon. See `docs/VIEWS_AND_FILES.md`.

## Architecture

The [documentation index](docs/README.md) links to user guides, architecture,
protocols, development checks, and the backlog.

```
docs/                       guides, workspace protocol, architecture, dependency ledger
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

## Math and diagrams

Chat and Markdown documents render inline math with `$…$` or `\(…\)` and display
math with `$$…$$` or `\[…\]`. The native, bounded TeX subset includes fractions,
roots, scripts, binomial coefficients, boxes, aligned equations, matrices, and
cases. Unrecognized or malformed TeX remains visible as copyable source. Code
fences remain literal, including fences labeled `latex` or `tex`.

Fenced `mermaid` blocks render directly through Sting’s native Swift/Metal
renderer, with no JavaScript or browser engine. Native support includes:

- Flowcharts: nested subgraphs with local directions, links to groups, chained
  and bidirectional edges, labels, classes/styles, edge styles, native links,
  and rectangle, rounded, diamond, circle, double-circle, subroutine, cylinder,
  hexagon, parallelogram, trapezoid, and asymmetric shapes.
- Sequences: actors, aliases, participant boxes, self/bidirectional messages,
  custom numbering, nested loop/alt/opt/par/critical/break frames, notes,
  stacked activations and arrow activation shortcuts, and create/destroy markers.
- States: composite states, concurrent regions, choice/fork/join/history nodes,
  scoped start/end markers, descriptions, transitions, and notes.
- Classes: namespaces, generic labels, members, stereotypes, inheritance,
  realization, composition, aggregation, and endpoint multiplicities.
- Indented mind maps and pie charts.

Callbacks, external icon packs, arbitrary CSS/HTML, and other Mermaid diagram
families remain unsupported and keep their source available. Style properties
are deliberately bounded: fill, stroke, color, font size, stroke width/dashes,
and fill/stroke opacity. Diagram text never executes code.

Use the view control for source, side-by-side, or stacked views, and Copy for
the original text. Wide diagrams retain readable text and expose left/right
pan controls instead of shrinking to illegible sizes. Layout uses measured
node sizes, nested containers, obstacle-aware orthogonal routing, and separate
label placement. Diagram complexity is bounded to 80 nodes and 200 edges.

Run `zsh scripts/dev.sh check rich-markup` to create the dark/light visual
regression gallery at `dist/previews/rich-markup/index.html`. It includes full,
320-point, and 860-point captures, runs geometry checks for overlap, clipping,
and paths through unrelated nodes, and compares approved image baselines.
`--review` renders candidate images without comparison; `--approve` updates baselines after visual review; the comparison tolerates up
to 0.5% materially changed pixels for native rasterization differences.
The source fixtures live in `assets/qa/mermaid`. Tests and exports use no model,
network, workspace data, JavaScript, or browser engine.

## Rendering and platform limits

Sting renders Markdown, code, Mermaid diagrams, images, and explicit chart data.
Local images render inline. Linked remote images open on click. Rich Markdown
and filesystem views are covered in the [views and files guide](docs/VIEWS_AND_FILES.md).

Local shell sessions use a PTY, and SSH can request a remote PTY. The transcript
renders terminal output with a bounded screen model. See the [architecture
guide](docs/ARCHITECTURE.md#one-notebook-multiple-cell-kinds) for session behavior
and terminal limits.

To inspect the current layout without launching or modifying the workspace, run
`zsh scripts/dev.sh preview workspace "/path/to/workspace.json" "$PWD/dist/previews"`. It exports actual Metal-rendered previews to `dist/previews` using the same native renderer.

## Development layout and review

See [the workspace protocol](docs/WORKSPACE_PROTOCOL.md) and [developer tool index](scripts/README.md).
Use the [review prompt](docs/CODE_REVIEW_PROMPT.md) to trace a user action and report reproducible failures.
The [API improvement loop](docs/API_HILL_CLIMB.md) records measurable contracts, regressions, and the next candidates.
`BuiltinAction` is the canonical built-in tool vocabulary; `NotificationAction` and
`PaneResizeCommand` register scoped/remappable actions. `RowSelection` is shared by
resource and notification lists.

Drag a pane divider to resize, or use `⌘⌃←/→/↑/↓` to move the nearest divider.
Notifications show pending decisions first, followed by up to 100 recent updates.
Click a row or press Return to review it. In a review, Y and N answer only the
request on screen. Escape returns to the list. There, Cmd-click toggles rows,
Shift-click or V + J/K selects a range, and Y/N answers selected requests.
R marks rows read. D dismisses history. Pending requests stay until resolved.

Private research is kept in ignored `.private/`; model weights, builds and previews
remain ignored under `.models/`, `.build/` and `dist/`.

On macOS, `make test` includes the independent package tests and
`make test-ui-library` runs routine UI checks headlessly. The separate native
editing check requires an explicit interactive-testing request and
`make test-ui-native ALLOW_DESKTOP=1`, preferably on an isolated machine.
