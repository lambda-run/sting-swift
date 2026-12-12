# Dependency ledger

Prefer owning the implementation. This is a design pressure, not an absolute ban.
The user explicitly allows exceptions when justified. Model weights and the adapters
that load them are separate decisions; a model does not imply adopting its surrounding
application framework.

Before adding a dependency, record:

- The concrete capability it supplies and why our code needs it.
- The lowest platform primitive or small in-house implementation considered instead.
- Build size, startup time, memory, portability, licensing and maintenance costs.
- Its narrow adapter boundary and how it could be replaced.
- Evidence from a working test or measurement. Do not invent performance benefits.

Do not add a framework just because it makes a prototype shorter. Equally, do not
write a fragile cryptography, TLS or font-shaping implementation to satisfy a slogan.
Default to OS/hardware primitives for those foundations and keep them behind adapters.

## Current decisions

| Dependency | Use | Boundary / decision |
| --- | --- | --- |
| Swift standard library / Foundation | Data, concurrency, files, JSON, HTTP/TLS | Initial implementation language and OS runtime; wire types remain portable |
| Metal / MetalKit | GPU device, drawable, shader compilation and submission | macOS display backend only; no layout inside shaders |
| CoreText / CoreGraphics | Font shaping and texture rasterization, image decode | macOS text/image adapter; our code owns caching, geometry and composition |
| AppKit | Windows, keyboard/IME, clipboard, file selection, native menus | Platform host; custom renderer owns workspace visuals |
| Security / CryptoKit | Keychain storage, secure randomness, PKCE hashes and signature validation | Authentication foundation; no custom cryptographic primitives |
| Apple Swift Crypto 5.1.1 | SHA-256 on Linux; SPAKE2 for short-code pairing on Apple platforms | Linux uses `Crypto`; StingLink uses `CryptoExtras` to link its pinned BoringSSL implementation. Other Apple cryptography remains in CryptoKit. |
| Carbon Hot Key API | Escape dismisses the floating composer while another app is active | Registers only Escape while visible, no global keystroke stream |
| Network | Loopback-only OAuth callback listener | Native socket transport; OAuth state machine is ours |
| System zsh / Bash | Execute user-authored commands | zsh on macOS, Bash on Linux; persistent sessions use Bash on both. Not a UI or parser dependency |
| System OpenSSH | Connect to an explicitly selected configured SSH host | Our adapter quotes arguments, preserves configuration and uses strict host-key checks |
| Swift Testing | Development tests shipped with toolchain | Test-only, no runtime dependency |
| [OneShotUI](https://github.com/lantos1618/oneshot-ui-swift) | Shared controls, native editing, rendering and resources | [Setup](../scripts/prepare-ui.sh) fetches [the pinned revision](https://github.com/lantos1618/oneshot-ui-swift/commit/fc0359637d710299f57fa68c3f0ff9e798b12646). Mac, iOS and the catalog all use this checkout. Keep local edits in a separate clone. |

SwiftUI and Combine were removed after the initial prototype. Current source imports
ten Apple frameworks (Foundation, AppKit, MetalKit, CoreText, Security, CryptoKit,
Network, Carbon, AVFoundation, CoreML), plus Darwin's OS interfaces. MetalKit brings Metal and CoreGraphics system
components transitively. The system `lsof` utility supplies visible TCP listener counts;
CPU, memory, network counters and process count use native host APIs.

The Linux target adds Apple Swift Crypto. Model weights, model-specific inference
runtimes, GPU compute adapters and speech processing are evaluated separately.
Parakeet weights and our own Core ML adapter are now explicitly recorded below. Audio capture, preprocessing, decoding, cancellation and composer binding
belong behind an adapter we own.

## Local speech (2026-11-02)

- **AVFoundation**: microphone permission/capture, audio file decoding and high-quality sample-rate conversion. We own capture lifecycle, mono conversion, buffering and waveform envelope. Using the OS converter avoids a fragile home-grown anti-aliasing filter. Replaced behind `PCMRecording` and the desktop capture adapter.
- **Core ML**: hardware inference for our `ParakeetTranscriber` actor. No layout or application state enters the adapter. Replaced through `SpeechTranscribing` for Linux/another runtime.
- **Parakeet v3 converted weights**: one external model distribution, pinned revision and SHA-256-checked LFS files. Approximately 631 MB, lazy loading; observed exact transcription of the generated reference sentence. Converted by FluidInference from NVIDIA Parakeet. License metadata says CC-BY-4.0; model-card prose conflicts, so distribution requires clarification. See `VOICE.md` and the local `provenance.json`.
- **Python standard library** is a development-only model installer/export utility; not embedded in the app. No downloaded Python packages.

The Apple apps use system cryptography except for the pinned BoringSSL SPAKE2 adapter described below; the Linux daemon uses Swift Crypto. The application also imports AVFoundation and Core ML. Model weights are an explicit dependency, separate from source packages. FluidAudio is linked only into the separate `sting-diarize` helper, not the GUI or daemon.

### Nemotron diarization runtime

The user requested speaker diarization. `sting-diarize` reuses FluidAudio's
Nemotron 3 streaming frontend, speaker-cache/FIFO updater and Core ML adapter,
pinned to `653386fa4a8f7083ce669560b5bafd9ac54754a1`, with only the Diarizer
trait requested. Reimplementing those model-specific algorithms directly on
Core ML would add a substantial correctness and maintenance burden beyond
loading a model. The package is isolated behind file-in/JSON-out processing;
`SpeakerDiarization` is our replaceable, library-independent result format.
The GUI and Linux daemon do not import it. The helper also uses our existing
Parakeet adapter to recognize speaker intervals.

The runtime is Apache-2.0; preserve its license on redistribution. Model weights
are separately pinned and verified by `scripts/models/nemotron-manifest.json`.
Core ML controls actual placement; CPU/Neural Engine is the allowed policy.
The process exits after each recording to release model memory. Package source,
helper size, cold loading and peak memory add costs; no reduction or measured
production latency benefit is claimed. This SwiftPM toolchain also resolves
the declared NeMo binary artifact despite the disabled TTS trait, so offline
builds need its cache. The artifact is not intentionally used by our adapter.

Native filesystem permission grants use Foundation URL bookmarks and AppKit’s folder chooser. The desktop passes only explicit user-selected grants to the daemon; no permission library or ownership-changing helper was added.

Installed language servers supply semantic tokens for local source files. Only the separate `zen-lsp` helper links the generated v3 grammar and the C runtime from Tree-sitter v0.25.10 in `Packages/ZenSyntax`. Preview requests to this helper skip compiler checks. The bundled Swift `sting-json-lsp` handles JSON and JSONC locally when no external JSON server is installed. Both helpers share stdio framing. User settings can replace either server per extension. Core Text shapes the coloured preview runs. The insignia glow uses our Metal shader sampling the existing transparent image's alpha.

Markdown wrapping uses system Core Text in `StingRender` with the same font traits as the Metal text adapter and native selection. Foundation's inline `AttributedString` Markdown parser supplies emphasis/code/link runs; our block layout handles headings, lists, quotes, tables, fences and media. `MarkdownLayout` owns measured rows and UTF-16 selection mappings; prepared notebooks cache those rows. `ChatContentActions` uses system AVKit/AVFoundation for click-to-play video, pauses/removes offscreen players, and clips native controls to the transcript. No third-party package was added; arbitrary HTML is never executed and remote image references open only on click.

Model tool calling adds no SDK or external package. Our SSE argument assembler, protocol encoders and actor action loop use Foundation and the existing HTTP transport. OpenRouter is an optional configured remote endpoint; no OpenRouter library is linked. `scripts/checks/test-agent-loop.py` uses only Python's standard library as a development fixture.

The engraved Latin wordmark uses macOS-provided Baskerville through Core Text. Notification state uses Foundation Codable and the existing MainActor/UI boundary; no notification SDK or additional package was added.

The Tengwar inscription is a build-time artwork exception: Tengwar Ariador by Igor Voloshin (SIL OFL 1.1), pinned to commit `45f6371235c0facbf3e27fdf68da3d4e9de4f2f3`. The local Core Text export script creates outlined SVG and transparent PNG assets of the full Sindarin blade text in the Mode of Beleriand. The font is not shipped or installed; there is no runtime font dependency or download. Its license and wording/glyph provenance are retained in `assets/brand/`. This is Ariador calligraphy of the inscription, not an exact replica of the prop's engraved lettering.

Preview text selection uses our portable UTF-16 document/line metadata, with Core Text hit testing and the system clipboard isolated in the desktop adapter. Context drag/drop uses AppKit's existing pasteboard protocols; no UI library is added.

- Glass backdrop: system ScreenCaptureKit + Metal Performance Shaders/Metal, no package dependencies. Optional Screen Recording permission enables real adjustable Gaussian radius; fixed native frosting works without it. Capture is transient, visual-only and excludes Sting windows.

## Linux daemon (2026-11-06)

- **Apple Swift Crypto 5.1.1** supplies CryptoKit-compatible SHA-256 for stable resource IDs, file-conflict digests and conversation export digests. The existing CryptoKit implementation remains on macOS. This avoids writing a cryptographic primitive or requiring a distribution-specific OpenSSL development package and module map. The API boundary is the existing three hashing call sites. Apache-2.0 licensing applies; the package vendors BoringSSL, and its resolver also pins Swift ASN.1 (the Linux target does not use `CryptoExtras`). The package and transitive revisions are recorded in `Package.resolved`.
- Cost: first-time source resolution needs network access, and Linux builds compile bundled crypto sources. No new process or startup initialization is introduced. No binary-size, startup-time or memory advantage is claimed. Maintenance includes updating the pinned release when security or toolchain changes require it. Hash compatibility is checked with fixed vectors in `PortabilityTests`.
- **FoundationNetworking** uses the Swift toolchain's HTTP/TLS implementation on Linux. A bounded URLSession delegate adapter preserves streaming because Linux lacks Apple's `URLSession.AsyncBytes` API. Split UTF-8 framing, incomplete replies and redacted HTTP errors are checked by portable tests. There is no added HTTP client package.
- **Linux `/proc`** supplies CPU, memory, network, process and TCP-listener counters. Missing counters remain unavailable instead of displaying invented zeros. Deterministic recorded-counter tests run on both platforms. Desktop rendering, browser authentication, Keychain, security-scoped bookmarks and macOS Trash remain outside the Linux capability set.

### Security verification, 2026-11-06

- Swift Crypto is pinned to **5.1.1**, with Swift ASN.1 **1.7.4** in `Package.resolved`. Upstream's three published Crypto advisory ranges and one ASN.1 advisory range do not include these versions. The initially considered Crypto 4.5.2 is deliberately excluded: [CVE-2026-86983](https://github.com/apple/swift-crypto/security/advisories/GHSA-jwv7-rv4f-rff2) affects versions through 5.0.2. Sting does not use its affected VOPRF API, but retains no exception for that version. The RSA double-free [CVE-2026-43823](https://github.com/apple/swift-crypto/security/advisories/GHSA-8q93-f6xh-4f6f) was fixed in 4.5.1; the ASN.1 parsing [CVE-2025-0343](https://github.com/apple/swift-asn1/security/advisories/GHSA-w8xv-rwgf-4fwh) was fixed before the pinned ASN.1 version.
- `scripts/checks/check-dependencies.py` queries public upstream advisory records for every locked package. A network failure, unsupported source, unversioned pin or unrecognized affected-version range fails the check. It must be rerun when versions change and before release; this dated result is not a permanent assurance.
- Swift Crypto vendors BoringSSL revision `0226f30467f540a3f62ef48d453f93927da199b6`. Package-level advisory checks alone do not establish the security of every vendored native component. Review that revision and the actual linked code separately.
- The official Swift 6.4.2 static Linux SDK software inventory lists musl 1.2.5, libxml2 2.14.5, curl 8.15.0, zlib 1.3.1, XZ 5.8.1, libarchive 3.8.1 and mimalloc 2.2.4, with incomplete version metadata for some other components. [curl 8.15.0 has published advisories](https://curl.se/docs/vuln-8.15.0.html). This SDK is used only for isolated build and synthetic runtime verification here. Static artifacts are **not approved for deployment** until native dependencies, build options and reachable advisory paths have been audited or patched. A native Linux build likewise requires checking actual distribution packages/backports; an upstream version string alone is insufficient.
- The daemon remains a trusted stdio interface. No network listener, plaintext credential vault, relaxed SSH host-key checking or automatic remote deployment was added. The Linux HTTP adapter rejects cross-origin and HTTPS-to-HTTP redirects, preserving the credential boundary.
- The prior storage-permission and daemon I/O-cleanup findings are now addressed. `PrivateStorage` writes new state as 0600, protects existing state on read, and rejects symlink/hard-link or foreign-owned state files. `AtomicFileWriter` keeps temporary data private and uses descriptor-relative rename; the Linux document path preserves existing file modes. Shutdown denies pending host requests and joins command, shell, collector and remote-read cleanup. Ordinary child process groups that ignore SIGTERM receive SIGKILL after a bounded grace period; intentionally detached processes still require OS-level containment. The Sting frontend closes the pipe and lets the headless daemon finish cleanup before its timeout fallback.
- Verification: the official Swift 6.4.2 compiler package's signing/notarization was verified, and the static SDK archive matched SHA-256 `3786b179936d9cc9e266dd506bd1654176358d7b25288e243359f4d17cc4dc5a`. The daemon cross-compiled into ARM64 and x86-64 Linux ELF executables. These are compile-only results: neither executable was run on a Linux host. The supplied static SDK has no `Testing` module, so Linux test-target compilation stopped there; use the native Linux toolchain and `check-linux.sh` for runtime acceptance. On macOS, 45 existing focused checks and 10 portability/transport checks passed; the advisory check's five regression tests also passed.

### Native Linux security and HITL validation, 2026-11-06

The updated ARM64 daemon ran as uid 1000 in an isolated Alpine 3.24.3 VM on Linux 6.18.58-0-virt. Only synthetic fixtures were shared read-only; no user workspace, credentials or SSH configuration entered the VM.

- `check-daemon-lifecycle.py`: new and reopened private state, export permissions, symlink rejection, atomic document edits with retained mode, and all eight combinations of one-off/persistent shell, normal/broken output connection, and cancellation before shutdown passed. The child deliberately ignored SIGTERM and could write its failure marker only after the daemon exited. Eight separate stubborn shell sessions also closed concurrently within the frontend grace period.
- `test-agent-loop.py`: 27 cases passed—three wire formats × resource rename/shell command/file edit × allow/deny/cancel. Each sensitive action stayed pending before a host decision. Denied/cancelled work did not mutate the fixture, stale approval could not revive cancelled work, and successful actions persisted structured results. These tests drive the same host-request protocol consumed by the Sting frontend; they do not claim a completed cross-host GUI connection.
- Native testing exposed a failure in Foundation's atomic-save path in the supplied static SDK. Initial filesystem configuration and Linux document writes now use the descriptor-relative atomic writer. The fix was verified on the real Linux kernel; no unsafe non-atomic fallback was added.
- On macOS, 64 focused Swift checks passed, including frontend disconnect cleanup, pending/stale approvals, file modes, links, shell state, collectors and edits. The expanded HTTP fixture is also exercised separately. The complete Swift Testing suite on Linux remains a separate check because the static SDK lacks the `Testing` module.
- This validates these runtime paths, not a release-wide CVE clearance. The SDK/native-library findings above remain a deployment gate. The desktop's connection to a remotely deployed daemon remains separate integration work.


### Short-code pairing, 2026-11-07

StingLink now depends on the existing locked package's `CryptoExtras` product on
Apple platforms. This links its vendored BoringSSL and exposes the internal C
SPAKE2 functions to a narrow adapter. No new remote package or version is added.
[Swift Crypto documents that CryptoExtras bundles BoringSSL on Apple platforms](https://github.com/apple/swift-crypto).

The adapter uses the pinned [BoringSSL SPAKE2 API](https://github.com/google/boringssl/blob/main/include/openssl/curve25519.h),
not a locally implemented elliptic-curve protocol. Its draft-based SPAKE2 API is
an internal dependency: keep the package pinned and revalidate the adapter on
upgrade rather than assuming source or wire compatibility with another SPAKE2
implementation. The two roles and nearby service identity are bound into the
exchange. Separate HKDF-derived proof/encryption keys, role-specific HMAC
confirmation, and AES-GCM protect delivery of the permanent pairing credential.
The permanent TLS key is random 256-bit data, not derived from the eight-digit
code. Code windows expire after five minutes, consume an attempt at connection
acceptance, allow five attempts, and close after one successful transfer.

Checks cover both sides of the exchange, incorrect codes and service contexts,
role-specific confirmation, modified ciphertext, code expiration/attempt caps,
one-time credential transfer, saved-state pause/revocation, and reconnection to a
restarted workspace server. These are implementation acceptance checks, not a
claim that the full pairing composition has received independent cryptographic
review. PAKE and credential-transfer messages are bounded to 4 KiB; active peers
and handshake time are bounded separately. Pairing codes and permanent keys are
never logged or included in Bonjour advertisements.

## Credential storage

Sting asks for a storage backend before restoring credentials on the first launch
of a data directory. Change it later in **Settings → Connections → Storage**.

- **Keychain** stores one JSON credential document as `run.lambda.sting.credentials`
  / `active`, shared by API accounts, ChatGPT credentials, and macOS phone pairing.
  It is cached during the process lifetime. An unchanged save does not rewrite it.
- **Local JSON (Development)** stores the same document in `credentials.json`
  beside the app's settings, outside workspace exports. It is unencrypted; the
  file is owner-only (`0600`). Records are base64 JSON payloads, not encryption.
  Atomic replacement and a file lock protect writes from separate app instances.
- `credential-storage.json` remembers the choice and contains no credentials.
- **Import Keychain…** explicitly copies old records into the selected backend.
  This can require a final round of macOS prompts. Local mode never automatically
  reads Keychain. Switching backends copies the active records and retains the
  previous backend for recovery; it does not silently delete stored credentials.
- iOS pairing remains in its native Keychain. This setting controls macOS only.

Keep the same signing certificate and bundle identifier between production builds.
Ad-hoc development signatures can change the executable's identity and trigger
Keychain authorization again. The local-file development option avoids that
rebuild dependency without weakening Keychain access controls.
