# Settings and command audit

Appearance's feature-owned registry includes `Pane spacing`, `Sidebar width`, and
`Sidebar side` (Left/Right). These controls edit the same `settings.json` appearance
object as other appearance controls. `Move Sidebar to Other Side` is the quick
command; `Toggle Sidebar` remains the visibility command. Side docking preserves
the split tree and moves only its reserved sidebar strip.

- The palette and keyboard list now show one Glass toggle. The old Enable Glass
  command remains a hidden alias so saved shortcut overrides still work.
- Settings and Edit Keyboard Shortcuts opened the same window. The latter is now
  a hidden alias; both old shortcuts continue to work through hidden native menu
  accelerators. There is one visible settings entry.
- Palette toggles show their current state; the active theme is marked Current.
- Glass opacity and blur commands are allowed while a text field/dialog has focus,
  matching other appearance commands. Destructive workspace shortcuts remain
  blocked while editing text.
- Reset selected now displays the actual resolved default shortcut, including an
  automatically allocated shortcut, and indicates that Apply is still required.
- Voice shortcut enablement and microphone authorization remain separate actions:
  one controls the binding, the other requests an OS permission. File access and
  working-directory selection likewise have different effects.
- Close Window/Close Pane and Focus Composer/Edit or Chat remain separate because
  they target different scopes. Their existing shortcut bindings are retained.

## Unified preferences — November 5

The previous design had two independent persistence paths: keyboard overrides in
`keymap.json`, and appearance/voice/tree/approval/model preferences in UserDefaults.
The JSON editor changed a keyboard draft without saving it; its parent Apply
button was still required. Existing windows did not observe file edits.

The new authority for non-secret application preferences is `settings.json`, next
to `workspace.json` (normally `~/Library/Application Support/Sting/`). `--data-dir`
selects a different directory. Settings categories and Keyboard share this document;
Settings JSON edits that same file. JSON Save validates, writes and updates all
consumers without a second Apply. Keyboard edits intentionally keep their Apply
step so an incomplete shortcut cannot immediately replace its own controls.

- `UserSettings` defines the versioned schema. Unknown keys, invalid enum values,
  unsupported versions, bad shortcuts and out-of-range glass values fail visibly.
- `DesktopSettings` owns the live main-actor snapshot. `SettingsFile` owns bounded
  disk I/O in an actor; UI writes are ordered and atomic. App shutdown awaits writes.
- External file edits are polled every 750 ms off the UI actor. Valid changes update
  appearance, keyboard/menu bindings, guides, visibility, voice, approvals and
  model preferences. Invalid JSON leaves the last working state active and is
  reported in Settings and the notification inbox.
- Drafts merge only changed fields into the latest file. Independent edits survive;
  conflicting changes to the same field are rejected. An edited keyboard draft
  stays intact when another preference changes. Clean JSON editors refresh live.
- The JSON editor can repair invalid contents. Repair checks that the original
  bytes have not changed before replacing them. Reload File explicitly discards
  the editor's draft and reads the actual source again.
- At first creation, the file imports the old preferences and valid `keymap.json`.
  Subsequent starts use `settings.json`; legacy values are no longer writers.
  The old keymap remains on disk as a migration backup, not an active config file.
- Credentials/accounts remain in Keychain. Workspace content, notifications,
  dynamic observations and `filesystem.json` discovery inputs are separate data,
  not duplicates of application settings.

Glass terminology: **Tint opacity** controls the painted window/pane layers.
**Blur radius** is Gaussian convolution of captured background pixels, independent
of alpha. Native frosting remains the fallback without Screen Recording access.
Both controls retain their version-1 JSON keys. The tint equation remains
`1 - (1 - windowAlpha) * (1 - paneAlpha)`.

Appearance now has separate `rounded` (windows), `roundedPanes`, `paneGap`, and
`sidebarWidth` values. One geometry function accounts for the shared divider and
outside margins, avoiding double padding. Feature-owned typed setting descriptors
generate settings rows and keep groups, validation, controls and reset
behavior together. Full-document schema checks and the actor persistence path are
unchanged. Quick Glass toggle + detailed adjustment is intentional; full nested
palette navigation and inline sliders remain future work.

## Category navigation — November 8

The settings window now opens to Appearance and has a persistent sidebar for
All Settings, Appearance, Layout, Workspace, Voice, AI & Models, Connections, and Keyboard.
Pane rounding and spacing live in Layout; voice and AI approvals have their own
categories instead of appearing among tree/file preferences. Category descriptions
explain each page, and counts show how many preferences it contains. Connections
now renders inside this same window; its shortcut selects that category. Settings
JSON remains available at the bottom of the sidebar.

Searching a preference category searches all registered preferences and shows
matching category headings. Clearing search restores the previously selected
category. Keyboard has its own command search. Tab/Shift-Tab cycle categories;
palette setting results select the owning category and reveal the control.
Category changes preserve unsaved shortcut drafts. Saved setting IDs, the JSON
schema, validation and persistence behavior are unchanged.

Validation: 15 focused search/setting tests passed. Production-controller native
checks passed for category isolation, search across categories, clear/restore,
palette routing, Tab/Shift-Tab, pending shortcut drafts, native editor focus,
resize/scroll bounds and shortcut persistence. Light/dark review frames are in
`dist/surfaces/settings-categories/`; no shortcut targets extend outside the list.

## Model failures and inference controls — November 8

Model failures now retain redacted error codes, parameters, HTTP status and
request IDs across the daemon boundary and workspace reloads. ChatGPT plan usage
limits render a Manage ChatGPT usage link, including failures saved by older
versions. Rejected Thinking/Speed parameters have distinct recovery text.
Connections exposes Manage ChatGPT usage for the signed-in account.

Model progress and terminal states appear inline with the assistant reply. The
composer keeps its height stable during a model request and retains the Stop
control without a duplicate waiting, completion or failure banner. Local send
failures still appear in the composer and preserve the draft, as do attachment
errors. A reply that fails before submission acknowledgement remains visible in
the transcript without erasing a newer draft.

Validation: 30 focused tests passed for request encoding, provider failures,
stream completion and chat rendering. Native form checks verified failures before
and after Send acknowledgement, saved draft preservation and subsequent successful
completion. Existing inference wire mappings remain Medium → `reasoning.effort:
"medium"`, Fast → `service_tier: "priority"`, Standard → `"default"`, and Auto →
omitted overrides. Live request success is not established by these fixture tests.

Live follow-up: with the user's approval, the running app sent one minimal
no-tools prompt using `gpt-6.1-sol`, Medium thinking and Standard speed. The
Responses stream opened with HTTP 200, then failed with the structured code
`subscription_sharing_usage_limit_exceeded`. This reproduces the failure without
Fast enabled; it is not an unsupported-enum response. Medium/Fast preferences
were restored and verified in both the UI and saved settings.

## Bottom-right usage stats — November 8

The workspace footer shows the active provider, last request state and recorded
workspace token usage. ChatGPT plan usage opens the official Usage page; other
providers open Connections. Counts include assistant response metrics only,
without counting aggregate tree rows again. New replies retain a stable provider
ID so renaming a reply does not lose its usage. Legacy replies use their original
provider title. Unreported usage stays unknown; the display does not invent a
weekly remaining percentage, balance or reset deadline. Summaries are cached per
provider and invalidated on workspace snapshots rather than recalculated on each
animation frame. Footer geometry reserves space for modes, execution and pending
keys. Focused summary, provider failure and footer layout tests passed.

## Direct account diagnostic — November 8

Connections now displays the signed-in account and offers a minimal ChatGPT test.
The test uses the existing OIDC session, one short user prompt and automatic
inference settings. It sends no workspace, conversation history or tools and
does not change the selected model, billing settings or saved inference options.
Its result preserves the server's failure code. Native fixtures cover duplicate
prevention, captured models, failure details and stale-result rejection after
cancellation. The repeated transcript failure is now a compact message and
Manage usage link.

Live verification matched Sting's account to the Pro account shown in Chrome.
The minimal direct request also failed with
`subscription_sharing_usage_limit_exceeded` after an HTTP 200 stream opened.
Chrome showed 0% weekly allowance, Sting enabled at 100%, other-app credit fallback
disabled and first-party Desktop App credit charges. Inference remains blocked
by the service's sharing-limit response; no reset or credit setting was changed.

## Connections category and API test — November 9

Connections is a peer of the preference categories, without a second window
header or close button. The Settings window is reused by both shortcuts, and
saving a connection keeps its form open. Leaving the category or closing Settings
clears the secure key field and cancels discovery and test requests.

Test connection now supports Claude and other configured API/proxy endpoints. It
sends a short prompt with no conversation history or tools, requires a completed
nonempty text reply, and does not save or switch the active connection. Native
fixtures cover success, rejection with key redaction, cancellation and duplicate
clicks. The provider tests cover Anthropic request/stream handling. A live Claude
probe found no saved Anthropic connection in the Keychain vault, so live service
verification still requires an API key or configured proxy. Review renders are
in `dist/settings-tab-qa/`.

Connect Claude is now an always-visible action, including when ChatGPT is
selected. Without a key it opens Claude Console's key page and focuses the secure
field. Users can paste an existing key instead; Return loads models, and clicking
Connect Claude with a selected model runs the direct test without clearing the
form. This browser path obtains an API key; it does not claim Claude subscription
OAuth support.

**Blur capture rate** is available in Settings → Appearance and the Glass
adjustment window. Custom blur offers 30 FPS, 60 FPS (default), or Adaptive up
to 120 FPS. macOS manages the update rate for native blur. Reset in Glass
restores 60 FPS.

Glass popups are ordered at zero alpha while their initial backdrop is prepared.
Readiness tracks completion of the GPU presentation copy, rather than capture
availability alone, before revealing the window. Preparation remains bounded by
the existing timeout, with native material available if capture is unavailable.

Glass adjustment now uses labeled magnetic slider stops. Opacity retains its
8–95% range and attracts to its 28% default; blur offers 0 / Native / 100%.
Native is an explicit macOS-material mode, not an estimated Gaussian radius.
Moving away from Native selects custom blur again. Refresh rate uses 30 / 60 /
120 Adaptive stops. Adaptive limits capture to the screen maximum, capped at
120 FPS, and idle ScreenCaptureKit frames are skipped rather than filtered again.

Show window FPS is enabled by default and can be disabled in Appearance (or with
the existing FPS command). Each top-level Metal window draws its own bottom-left
UI submission-rate/CPU-time counter. Embedded forms share their parent counter.
UI counters and the blur capture ceiling measure different pipelines.

The FPS counter is also available in View → Show FPS Counters. Its native HUD
updates once per second independently of Metal content rendering, so turning the
counter on no longer forces continuous chat/window redraws. Idle content may
correctly show 0 FPS. CPU timing excludes drawable-acquisition waits.
