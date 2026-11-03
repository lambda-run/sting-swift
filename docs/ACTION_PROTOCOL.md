# Actions, model tools and connectors

The provider asks for an action; Sting owns its implementation, scope and authorization. Providers cannot supply executable UI code or choose their own permissions.

```
Provider SSE → ToolStreamDecoder → completed ActionCall
                                     ↓
                           AgentRunner (12 rounds / 32 calls)
                                     ↓
                          ActionRegistry actor
                    schema → scope → approval → scope again
                                     ↓
                       workspace / file / process / UI
                                     ↓
                  ActionResult → stored ModelTurn → provider
```

## Boundaries

- `StingProtocol`: Codable `ActionSpec`, `ActionCall`, `ActionResult`, `ModelTurn` and `HostRequest`. No AppKit or provider SDK.
- `StingProviders`: request translation for Responses, Chat Completions and Claude Messages. `ToolStreamDecoder` buffers partial arguments and emits calls only after a complete turn. Invalid/truncated turns execute nothing. Responses continuation items and Claude signed thinking blocks are retained as opaque provider data, not displayed reasoning.
- `StingRuntime`: `AgentRunner` owns the serial conversation loop. `ActionRegistry` validates a closed schema, enforces workspace ancestry before and after approval, deduplicates IDs and dispatches to engine operations. Cancellation propagates to the action task. Fields support required strings, numbers, booleans and bounded arrays of nonempty strings (1–1,000 entries), not arbitrary JSON Schema.
- Desktop: displays pending `HostRequest.approval` items and acknowledges typed `HostRequest.present` items. Approval requests cross the stdio protocol; UI code never lives in the daemon.

Every side effect is assigned an effect by Sting's registration, not by the model. Reads need no prompt. In automatic mode, workspace-only rename and removal are allowed; file writes, shell/process actions and network connections use the approval policy (simple read-only shell commands are allowed automatically). In ask mode, workspace mutations also prompt. Requests expire after 120 seconds, disappear on cancellation and are never persisted as reusable authorizations. A late approval cannot restart a cancelled run. Direct daemon callers remain trusted callers, not an authenticated remote API.

## Registered tools

| Tool | Effect | Result |
|---|---|---|
| `resource_list` | Read | Bounded immediate children, IDs, kinds and states |
| `resource_read` | Read | Current text-file/note contents, status, output and truncation flag |
| `resource_rename` | Workspace write | Undoable rename |
| `resource_remove` | Workspace write | Exact-ID group removal of saved virtual items, count and receipt; one undo |
| `file_edit` | File write | Original-text checked replacement through the normal save path |
| `command_run` | Process | Actual process operation ID; observe output/exit status separately |
| `ssh_connect` | Network | Actual SSH check operation ID; dispatch is not connection success |
| `ui_open` | UI | Existing resource opened using a validated view kind; desktop acknowledgement required |

Handlers reuse the engine's existing file, command and undo paths. The selected resource's ancestry determines the machine for shell execution; SSH changes directory remotely and preserves strict host-key checking. File-access errors are returned as tool errors; the model cannot grant filesystem permissions. Select the folder through the desktop access flow before retrying.

`resource_remove` uses the same `RemovalSelection`/`.removeMany` operation as
keyboard deletion. It checks every descendant and rejects files, machines,
workspaces, running work, and the current agent's branch. Scope and selection are
revalidated after approval; final validation and mutation happen in one actor
turn. Automatic policy permits this undoable workspace-only action; Ask policy
uses a named, counted delete dialog with y/n controls. The result lists what was
actually removed, without clickable links to deleted IDs. It does not grant AI a
filesystem Trash operation or the ability to stop active processes.

Tool audit nodes appear beneath the model response. Calls/results also live in canonical conversation blocks; audit nodes are excluded from export to avoid duplicate calls. Interrupted calls are sealed with error results so a later turn does not replay an unresolved side effect. Provider credentials remain outside snapshots and exports.

## Provider support and limits

Responses, OpenAI-compatible Chat Completions and Claude Messages carry tools and results. OpenRouter has a named Chat Completions preset; compatible custom endpoints can use the same adapter. A selected upstream model must support function calling. Provider-specific routing, multimodal inputs, structured output and configurable reasoning budgets are still separate work.

The loop caps requests at 8 MiB, each call's arguments at 128 KiB, each action result at 1 MiB, and visible response text at 256 KiB. These bounds are protocol safeguards, not a security sandbox. Completed call IDs are cached within one registry (up to 512); this is not a durable distributed idempotency guarantee.

`ToolWireFormat.mcp` exposes the same schema shape, but an MCP client/transport is **not implemented**. Arbitrary MCP tools need schema validation, explicit capabilities and authentication before registration.

## Verification

`ToolCallingTests` covers full request/stream/action/result cycles for all three adapters using local HTTP fixtures, native continuation state, approvals, denials, cancellation, restart persistence, scope changes during approval and typed UI acknowledgement. `scripts/checks/test-agent-loop.py` additionally drives the actual compiled daemon through stdin/stdout and a loopback HTTP server, with allow/deny/cancel for every protocol. Neither test uses a real account or external model API.

Live account tool calls and visual approval/pane interactions remain manual checks.

References: [OpenAI function calling](https://developers.openai.com/api/docs/guides/function-calling), [Claude streaming](https://platform.claude.com/docs/en/build-with-claude/streaming), [OpenRouter integration](https://openrouter.ai/developers).
