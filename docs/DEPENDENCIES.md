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
| Carbon Hot Key API | Escape dismisses the floating composer while another app is active | Registers only Escape while visible, no global keystroke stream |
| Network | Loopback-only OAuth callback listener | Native socket transport; OAuth state machine is ours |
| System zsh | Execute user-authored commands | Local execution provider; not a UI or parser dependency |
| System OpenSSH | Connect to an explicitly selected configured SSH host | Our adapter quotes arguments, preserves configuration and uses strict host-key checks |
| Swift Testing | Development tests shipped with toolchain | Test-only, no runtime dependency |

SwiftUI and Combine were removed after the initial prototype. Current source imports
ten Apple frameworks (Foundation, AppKit, MetalKit, CoreText, Security, CryptoKit,
Network, Carbon, AVFoundation, CoreML), plus Darwin's OS interfaces. MetalKit brings Metal and CoreGraphics system
components transitively. The system `lsof` utility supplies visible TCP listener counts;
CPU, memory, network counters and process count use native host APIs.

No third-party Swift package is installed. Model weights, model-specific inference
runtimes, GPU compute adapters and speech processing are evaluated separately.
Parakeet weights and our own Core ML adapter are now explicitly recorded below. Audio capture, preprocessing, decoding, cancellation and composer binding
belong behind an adapter we own.

## Local speech (2026-11-02)

- **AVFoundation**: microphone permission/capture, audio file decoding and high-quality sample-rate conversion. We own capture lifecycle, mono conversion, buffering and waveform envelope. Using the OS converter avoids a fragile home-grown anti-aliasing filter. Replaced behind `PCMRecording` and the desktop capture adapter.
- **Core ML**: hardware inference for our `ParakeetTranscriber` actor. No layout or application state enters the adapter. Replaced through `SpeechTranscribing` for Linux/another runtime.
- **Parakeet v3 converted weights**: one external model distribution, pinned revision and SHA-256-checked LFS files. Approximately 631 MB, lazy loading; observed exact transcription of the generated reference sentence. Converted by FluidInference from NVIDIA Parakeet. License metadata says CC-BY-4.0; model-card prose conflicts, so distribution requires clarification. See `VOICE.md` and the local `provenance.json`.
- **Python standard library** is a development-only model installer/export utility; not embedded in the app. No downloaded Python packages.

Current third-party Swift package count remains **zero**. The application now also imports AVFoundation and Core ML. Model weights are an explicit dependency, separate from source packages. No FluidAudio framework is linked or copied.

Native filesystem permission grants use Foundation URL bookmarks and AppKit’s folder chooser. The desktop passes only explicit user-selected grants to the daemon; no permission library or ownership-changing helper was added.

Source syntax highlighting is our own small lexer; Core Text handles shaped, colored glyph runs. The insignia glow uses our Metal shader sampling the existing transparent image's alpha. Neither adds a package dependency.

Model tool calling adds no SDK or external package. Our SSE argument assembler, protocol encoders and actor action loop use Foundation and the existing HTTP transport. OpenRouter is an optional configured remote endpoint; no OpenRouter library is linked. `scripts/checks/test-agent-loop.py` uses only Python's standard library as a development fixture.

The engraved Latin wordmark uses macOS-provided Baskerville through Core Text. Notification state uses Foundation Codable and the existing MainActor/UI boundary; no notification SDK or additional package was added.

The Tengwar inscription is a build-time artwork exception: Tengwar Ariador by Igor Voloshin (SIL OFL 1.1), pinned to commit `45f6371235c0facbf3e27fdf68da3d4e9de4f2f3`. The local Core Text export script creates outlined SVG and transparent PNG assets of the full Sindarin blade text in the Mode of Beleriand. The font is not shipped or installed; there is no runtime font dependency or download. Its license and wording/glyph provenance are retained in `assets/brand/`. This is Ariador calligraphy of the inscription, not an exact replica of the prop's engraved lettering.

Preview text selection uses our portable UTF-16 document/line metadata, with Core Text hit testing and the system clipboard isolated in the desktop adapter. Context drag/drop uses AppKit's existing pasteboard protocols; no UI library is added.
