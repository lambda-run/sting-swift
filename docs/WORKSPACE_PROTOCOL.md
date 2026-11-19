# Workspace protocol v1

Transport: UTF-8 JSON, one request/response per line. `stingd` uses standard input and
output and opens no network listener. The packaged desktop uses `StdioWorkspaceClient` to launch the bundled daemon.
`--in-process` selects the embedded runtime for development. This contract is the
bridge for another runtime implementation. Request IDs correlate responses; they are not idempotency keys.

Read a snapshot:

```json
{"version":1,"id":"read-1"}
```

Create a child conversation:

```json
{"version":1,"id":"create-1","command":{"create":{"parentID":"chats","title":"A conversation","content":{"conversation":{}}}}}
```

Run a command:

```json
{"version":1,"id":"run-1","command":{"run":{"parentID":"processes","command":"printf hello","directory":"/tmp"}}}
```

Send a message with references:

```json
{"version":1,"id":"send-1","command":{"send":{"parentID":"chats","text":"Explain @Processes","contextIDs":["processes"]}}}
```

Read requests may include optional `knownRevision`. When it matches the current
revision, the daemon returns only `version` and matching `id`, without a snapshot
or error. The client keeps its existing snapshot. This avoids serializing and
decoding unchanged workspaces on each poll. Requests without `knownRevision` and
all command/operation requests still return their full snapshots.

Other response envelopes contain `version`, matching `id`, and either `snapshot`
or `error`. The snapshot has `version`, monotonic in-session `revision`, and `nodes`.
Missing optional fields mean unavailable, not zero. Dates use ISO 8601. Unknown
versions or command tags fail explicitly. Native enum payloads use the case name
as the JSON tag, and named associated fields as its object.

Nodes carry opaque IDs and optional `parentID`. There is exactly one containment
parent, no missing parents, and no containment cycles. Reference IDs live separately
in `contextIDs`. A workspace is a node, not a separate database. A pane is not a node
in this graph: pane state belongs to the client presentation model.

`run` returns after creating an operation node; subsequent snapshots contain output
and the terminal state. The headless client polls by sending another read request.
EOF shuts down and cancels the runtime's active operations. The desktop uses a
coalescing snapshot stream. Output retention is 256 KiB per running process; total
byte accounting is independent of retained text.

Commands available in v1: create, rename, move, remove, undo, connect, run, cancel, send. An optional
`operation` field adds discover, openDocument, saveDocument, openBinary, saveBinary, grantFileAccess, configureProxy, connectChatGPT (an expiring inference grant), and answerHostRequest. Send exactly one command or operation; omitting
both reads a snapshot. Replies may carry `resourceID` or `document` alongside the
snapshot. Old read/command messages remain valid.

`completeShell(resourceID, directory, text, cursor)` returns optional `completions`
alongside the snapshot: UTF-16 `start` and `length`, an optional common or unique
`replacement`, and shell-escaped `candidates`. It uses the addressed live Bash
session when available, otherwise a temporary shell on the same execution host.
Completion never executes the submitted text, adds command history, or changes
the previous command's exit status. Busy sessions reject completion until idle.

The local stdio channel is a trusted boundary, not a network service. Proxy secrets
can enter through configureProxy but are never echoed in replies or stored in the
workspace. Do not expose this protocol over unauthenticated TCP. SSH can carry its
stdio for a deployed daemon. The Linux build supports the headless runtime and
model streaming; the desktop's remote-daemon connection is not yet implemented.
On Linux, `grantFileAccess` rejects macOS bookmarks and Trash-based file removal
is unsupported. Credentials can be supplied over the trusted pipe and remain in
memory; browser sign-in and Keychain persistence belong to the macOS host.

`configureProxy` accepts an optional `authentication` value: `apiKey` (the
backward-compatible default) or `bearerToken`. Bearer mode sends only
`Authorization: Bearer …`, including for Anthropic; it does not send `x-api-key`.
The credential is an API access token, not a raw upstream OIDC identity token.
The caller handles token exchange and renewal. For file-based rotation, headless
startup accepts `--model-provider openai|claude --model MODEL` with that user's
provider credential environment variables; see the README and `stingd --help`.

Display output is a separate Codable `DisplayList`: fills, text, lines, ellipses,
images, semantic icons, rectangular/rounded clips, and hit regions. Only the macOS backend sees Metal
objects. Type-specific font/texture processing is not part of the workspace protocol.

## Model actions and host requests

`send` accepts an optional `approvalMode` (`ask` or `automatic`, default `ask`). The daemon derives action scope from the message's containing workspace. Its trusted host supplies policy; provider arguments cannot override it.

Snapshots optionally include `hostRequests`, each with an ID, owning `operationID` and a tagged `kind`: `approval` (spec, call, workspaceID) or `present` (resourceID, view). The host answers:

```json
{"version":1,"id":"answer-1","operation":{"answerHostRequest":{"id":"request-id","approved":true}}}
```

Pending requests are transient, expire after 120 seconds and vanish when their run is cancelled. Stale answers are harmless. They are excluded from persisted snapshots; never interpret a saved reply as future authorization. `present` acknowledges an actual frontend action rather than granting permission to execute arbitrary UI code.

The daemon is headless Sting: it owns model execution, policy, pending approval
state and the workspace. The Sting frontend renders that state and returns the
human's decision through `answerHostRequest`; it does not replace the daemon's
authorization checks. An unanswered request stays blocked and eventually fails
closed. A host disconnect shuts down its daemon session, denies pending requests
and joins active process cleanup. The frontend closes the channel gracefully
before attempting to terminate an unresponsive daemon.

Daemon-owned snapshots and conversation exports are written atomically as 0600
files; newly created state directories are 0700. Existing state files are
restricted when read. Symbolic links, multiple hard links and foreign-owned
state files are rejected. User document editing has separate permissions and is
not routed through this private-state writer.

Resource nodes may carry optional `modelTurns`, `actionCall`, and `actionResult`. Older snapshots without them remain readable. Provider secrets never belong in these fields. A missing client acknowledgement causes an error result; headless operation does not invent an opened window.
