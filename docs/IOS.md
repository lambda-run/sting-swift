# Sting on iPhone

Before opening Xcode on a new checkout, run `bash scripts/prepare-ui.sh` from
the repository root. The phone and Mac use the same pinned UI package.

The iPhone is a paired client of the workspace already running in Sting on the
Mac. The Mac keeps model credentials, file access and process execution. The
phone sends operations through the existing `WorkspaceClient` contract.

## Pair and use

1. Run the updated desktop Sting and choose **Workspace → Connect iPhone…**.
2. Choose **Start pairing** (or **New code** if sharing is already on). Enable
   local-network access if macOS asks.
3. On the iPhone, scan the QR using Camera and confirm **Pair**, or choose
   **Pair with Mac → Connect with code**, select your nearby Mac, and enter the
   eight digits shown on the Mac. Allow local-network access. Keep Wi-Fi enabled
   and use the same network if peer-to-peer discovery is unavailable.
4. The phone opens an attention canvas: explicit host requests to view a resource,
   pending approvals, pinned results, and failed work. The tray is the only composer
   and navigation surface on every screen, including chats. Raise it to select a
   recent chat directly; sending from the workspace composer creates a chat. The avatar opens
   settings, with direct theme choices. The control attached above the tray opens
   the workspace browser; tapping Sting returns to the attention canvas.
5. The composer uses the model connected in desktop Sting. Stop cancels the
   running response. Missing model configuration returns an error, not a demo
   response. Notes and edits are persisted by the Mac's existing runtime.

Pairing is saved in each device's Keychain. A workspace has a stable discovery
identity and a random permanent key, so quitting/reopening either app does not
require a new scan or code. The Mac automatically resumes sharing on launch if
it was enabled. The phone reconnects to its saved Mac when opened.

The Mac includes local address hints in pairing and workspace replies. The phone
remembers refreshed hints and races authenticated connections through Bonjour
and those addresses, sending each operation only over the winning connection.
The Mac reuses its saved listening port when possible. These hints help when a
VPN interferes with discovery; they do not provide an Internet route to the Mac.
Startup discovery waits for the iOS scene to become active so the system can
present its Local Network permission alert. A blocked connection offers an
**Open Settings** action. If access is already enabled, check VPN local-network
policy instead of repeatedly pairing.

**Pause sharing** closes connections and saves the paused state; it does not
forget trusted phones. **Resume sharing** restores those connections.
**Forget phones…** stops sharing and removes this workspace's saved credential;
every phone paired with it must pair again. This first version shares one
workspace credential, so revocation applies to all its paired phones.
**Disconnect and forget Mac** on the phone removes that phone's saved credential.

The eight-digit code is a temporary bootstrap password, not the TLS key. It is
valid for five minutes, allows five attempts, and is consumed by a successful
pairing. **New code** does not revoke existing phones. A password-authenticated
key exchange and encrypted response deliver the permanent pairing key; it is
never advertised or sent in plaintext. The QR/copy-link route contains the
permanent credential and should only be used with your own phone.

## Current capabilities and limits

Implemented: live snapshots, resource browsing and refresh, existing chat
history, real model-backed send, response cancellation, conversation/note
creation, resource rename, text/note editing with the runtime's conflict checks,
and explicit approval/denial of pending model actions.

Direct shell launching, binary transfers, connection/credential management and
filesystem grants remain Mac-only. This is not a standalone iOS daemon or an
Internet relay. The Mac must stay awake with Sting and sharing running. Native
terminal rendering, rich chat media, full accessibility auditing, independent
offline work, and fold/unfold continuity remain future work.

Chat initiated from the phone forces the runtime's **Ask for approval** policy.
A paired phone can approve those requests, so pair only your own device. The
phone endpoint accepts a bounded set of typed workspace operations; it rejects
credential configuration and direct shell execution.

## Desktop feature mapping

The [November desktop-to-iPhone feature map](archive/IOS-FEATURE-MAP.md) records the original adaptation plan.

The composer tray uses OneShotUIUIKit’s shared `UIFloatingSheetView`, containing its own
OneShotUI Metal content and the native text field. Dragging the handle translates
that surface continuously; release velocity chooses a minimized, compact, or
expanded resting height. A shared analytic spring, sampled at the display refresh rate, settles it, can be interrupted by another
drag, and respects Reduce Motion. The workspace canvas is not rebuilt for each
drag or animation frame. The settings button is a separate transparent overlay: the canvas scrolls behind them, and empty space
between the controls passes touches through to the canvas. The minimized state is a 92-point floating composer pill with a 12-point bottom gap. The middle stop is half-height; full expansion reaches the top safe area. View controls are attached above the tray and fade out on approach to the middle stop. Settings → Theme provides the desktop palettes and a
Follow Mac choice; host theme metadata requires an updated Mac build. Settings, theme, connection, pairing, and create dropdowns use OneShotUI's
`UIContextMenu` and `UIMenuPanelLayout`, with 44-point touch rows and scrolling on
short screens. The dropdown is a separate overlay anchored to the source control.
Native alerts remain for text entry and approval confirmation. Connection details are available from Settings; Home does not show a connection/status card.

## Implementation

- `StingRender/MobileWorkspace.swift`: shared display list and touch layout.
- `StingAppKit/MetalBackend.swift`: the same GPU backend on Mac and iOS, with
  small conditional adapters for images, symbols and screen scale.
- `StingLink`: bounded, length-prefixed JSON over authenticated TLS-PSK;
  Network.framework's peer-to-peer Bonjour discovery; typed `WorkspaceClient`.
  Pairing uses a fresh random 256-bit key and TLS 1.2 PSK AES-128-GCM. There is no
  plaintext fallback or unconditional certificate acceptance callback.
- `StingDesktop/MobileLinkController.swift`: opt-in listener attached to the
  existing desktop store and engine, plus pairing/revocation UI.
- `StingMobileApp.swift`: UIKit input, connection lifecycle, native text editing,
  Keychain pairing, nearby-device/code entry, safe areas, accessibility and keyboard avoidance.

The narrow layout works with Pro and Pro Max bounds. At 700 usable points the
resource list and detail are shown together. Sizes come from usable bounds,
not device-name checks. An actual display occlusion must be supplied by a future
posture adapter rather than treating a hinge as available space.

## Build and verify

Open `impl/ios/StingMobile.xcodeproj`, select `StingMobile`, then an iPhone.
Choose your development team or supply it when building. No team ID is committed.

```sh
xcodebuild -project impl/ios/StingMobile.xcodeproj -scheme StingMobile \
  -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/ios CODE_SIGNING_ALLOWED=NO build

swift test --package-path impl/ios --scratch-path .build/ios-checks
zsh scripts/dev.sh preview mobile dist/previews/mobile
```

`--demo` explicitly opts into the old fixture for visual review. It is no longer
the app default. `--demo --conversation` opens the fixture chat;
`--focus-composer` inspects the native keyboard. Exported large-screen images
are viewport fixtures, not proof of device posture behavior.

Debug device launches can set `STING_LINK_DIAGNOSTICS=1` to log transport state
and keep the foreground test screen awake. Pairing keys and request contents are
not logged. Add `STING_LINK_WIFI_ONLY=1` to require the Wi-Fi interface for every
workspace connection, excluding a development-cable fallback. Omit both variables
for normal automatic routing and screen-lock behavior.

Fifteen isolated checks pass: layout/safe area/keyboard bounds, navigation, fixture
validity, pairing parsing, encrypted round trip, wrong-key rejection, real
runtime note create/rename/edit with disk persistence, denial of unsupported
operations, and real runtime chat through a local streaming-model fixture. The
model fixture makes no requests to an external AI account. Additional checks cover
pairing persistence across new store instances and listener restarts, pause/resume
without changing the credential, revocation, code expiry/attempt limits, SPAKE2
confirmation, tamper detection, wrong-code rejection and one-time delivery.
They also cover address-hint round trips, direct-address fallback without
duplicating a mutation, and the Local Network settings recovery action.

The first visual build was installed on the connected iPhone 17 Pro Max (iOS
26.7.1); the live-client update must also be paired with the updated Mac app.
The persistent-pairing update was installed on that phone, and the Mac pairing
window was verified to restore sharing after an actual app restart. On November
7, the physical phone loaded the Mac's real conversation list using its saved
pairing after Local Network access was enabled and Proton was turned off.
An update/relaunch also restored the workspace without a new pairing. Diagnostics
showed the successful connection using a 169.254 address while the development
cable remained attached, so this does not establish Wi-Fi-only connectivity.
Earlier attempts returned DNS PolicyDenied both before and immediately after
the permission change. With Proton reported enabled, the physical phone also
loaded the real project tree and submitted a message that persisted on the Mac.
The user reported an unplugged send, but contemporaneous CoreDevice metadata
still reported a wired tunnel and active workspace connections used its IPv6
address. A subsequent cold launch with `STING_LINK_WIFI_ONLY=1` explicitly
required the Wi-Fi interface. With Proton reported enabled, that launch loaded
the live workspace and repeatedly reached authenticated Bonjour connections;
the development tunnel route was rejected as unavailable. This verifies Wi-Fi
workspace access without relying on the cable fallback. Off-LAN operation remains
unverified; no Internet relay is implemented. Physical short-code entry remains unverified. Native
iPhone 18 Pro Max and Duo verification and a full interaction audit remain pending.

## Motion verification

`--demo --motion-check` in a Debug build runs six native settling transitions and
writes `Documents/StingMotionCheck.json`. The fixture performs no workspace polling.
`scripts/profiling/summarize-mobile-motion.py` summarizes its display-link timing;
these timestamps measure main-thread callback pacing, not GPU-presented frames.
`scripts/profiling/profile-mobile.swift` measures complete overview layout on a
1,051-node fixture. Parent lookup is indexed and offscreen regions are not drawn.
Layout callbacks only rebuild when bounds or safe-area insets change; live updates
are deferred while the sheet is moving.

The November 11 composer build was measured on the connected iPhone at 120 Hz: 653 measured intervals, 8.334 ms p95 and worst interval, zero intervals above 1.5 frame budgets, and two workspace layout passes over six settling transitions. The raw report and summary are in `dist/previews/mobile-motion/composer-iphone-frame-timing.json` and `composer-iphone-timing-summary.json`. This is display-link pacing evidence, not a GPU throughput benchmark.

## Message and voice entry

The composer has no redundant chat icon or on-screen send arrow. Tap the field to
type, then use the keyboard's Send key. Its microphone starts on-device speech
recognition after the system permission prompts. Tap again to stop and review the
draft; it never sends automatically. If on-device recognition is unavailable,
the app explains that and keeps keyboard input available. Drafts are kept per
selected chat while switching between recent conversations. The profile avatar
is a default user silhouette; no account photograph is fabricated.

The raised tray includes three non-interactive circles labelled “Placeholder” for layout exploration, followed by compact recent-chat rows. There is no + action or Note creation menu; sending from the workspace composer creates a chat. Attention rows scroll inside a clipped region below the fixed “For you” heading.

The profile dropdown groups Appearance and Connected Mac instead of exposing every palette and host action at the root. It animates from the avatar using a UIKit spring and fades on dismissal; Reduce Motion uses opacity only.
