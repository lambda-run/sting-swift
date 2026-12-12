# Actions, model tools and connectors

The provider asks for an action; Sting owns its implementation, scope and authorization. Providers cannot supply executable UI code or choose their own permissions.

```
Provider SSE → ToolStreamDecoder → completed ActionCall
                                     ↓
                           Agent (budget starts at 12 rounds / 32 calls)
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
- `StingRuntime`: `Agent` owns the streaming and tool loop for each active run. `ActionRegistry` validates a closed schema, enforces workspace ancestry before and after approval, deduplicates IDs and dispatches to engine operations. Cancellation propagates to the action task. Fields support required strings, numbers, booleans and bounded arrays of nonempty strings (1–1,000 entries), not arbitrary JSON Schema.
- Desktop: displays pending `HostRequest.approval` items and acknowledges typed `HostRequest.present` items. Approval requests cross the stdio protocol; UI code never lives in the daemon.

The configured decision model can review the run at either budget limit or when
the same action sequence returns unchanged results three times. It receives a
bounded summary of the request, actual tool names and outcome changes. Only an
explicit extension raises a limit, up to 24 model rounds and 64 tool calls.
Every tool still goes through the registry's original approval and scope checks.

Every side effect is assigned an effect by Sting's registration, not by the model. Reads need no prompt. In automatic mode, workspace-only rename and removal are allowed; file writes, shell/process actions and network connections use the approval policy. Simple read-only shell commands and narrowly recognized local `find` searches are allowed automatically, including quoted name filters, grouped expressions, pruning and stderr discarded to `/dev/null`. These searches execute `/usr/bin/find` with parsed arguments and a clean environment, outside the mutable shell session. Find actions that execute programs, delete files, write output files, follow symlinks, run remotely, use shell expansion or chain other commands still prompt. This limits execution capabilities; it does not sandbox the filesystem or replace the account's file permissions. In ask mode, workspace mutations and shell commands also prompt. Requests expire after 120 seconds, disappear on cancellation and are never persisted as reusable authorizations. A late approval cannot restart a cancelled run. Direct daemon callers remain trusted callers, not an authenticated remote API.

## Retry identity and cancellation

`ActionRegistry` shares in-flight work only for an identical call ID, action,
arguments, and full context (workspace, origin, owner, and execution target).
Reusing an ID for different input fails. Completed results are cached for bounded
in-session replay; this is not durable exactly-once execution across restarts.

Each `invoke` caller owns its wait. Cancelling one caller returns a structured
`.cancelled` result to it without cancelling work another caller still needs.
Cancelling the last caller requests cancellation of the underlying task.
`cancel(callID)` explicitly cancels shared work and releases all its callers.
Already-cancelled callers do not start work or read a cached success.

Cancellation checks bracket asynchronous validation, authorization, and handler
execution. A cancelled action stays registered while its handler cleans up, so a
retry cannot start another handler for that ID. If cancellation is processed
before the result is committed, the cached terminal result is cancelled. If
completion is committed first, later cancellation does not undo that result.

Handlers must cooperate with cancellation. A cancelled result does not mean a
file write, process, or remote side effect was rolled back. `activeCallerCount`
reports waiting callers; `isInFlight` also includes handlers finishing cleanup.
`shutdown()` closes the registry, rejects new invocations, cancels outstanding
work, and waits for handler cleanup. Each engine-owned agent registry is shut
down before its operation finishes, preserving runtime cleanup on exit.

Run `make test-actions` for the focused workspace/action contract suite.

## Registered tools

| Tool | Effect | Result |
|---|---|---|
| `resource_list` | Read | Bounded immediate children, IDs, kinds and states |
| `resource_read` | Read | Text-file/note contents, status, output and truncation flag; local images return a bounded image preview for model inspection and inline chat display |
| `resource_rename` | Workspace write | Undoable rename |
| `resource_remove` | Workspace write | Exact-ID group removal of saved virtual items, count and receipt; one undo |
| `file_edit` | File write | Original-text checked replacement through the normal save path |
| `shell_run` | Process | Actual process operation ID; observe output/exit status separately |
| `shell_start` | Process | New independent terminal resource ID; existing terminals stay alive |
| `shell_input` | Process | Input delivery to an executing program, not proof of command completion |
| `conversation_create` | Workspace write | New conversation resource ID; optional first message returns its started operation ID |
| `ssh_connect` | Network | Actual SSH check operation ID; dispatch is not connection success |
| `ui_open` | UI | Existing resource opened using a validated view kind; desktop acknowledgement required |
| `ui_arrange` | UI | Validated batch of pane moves, resizing and visibility changes; applies atomically and requires desktop acknowledgement |

`conversation_create` uses the calling conversation as its parent when passed
an empty `resourceID`. Without a calling conversation, it uses the workspace
root. An exact resource ID explicitly selects another parent, including a
workspace ID for explicit root placement. Transcript
messages resolve to their owning conversation, so a new thread appears directly
under that conversation in the tree. Creation does not open a pane; `ui_open`
is a separate action for an explicit request to show the new thread. Opening a
conversation reuses the conversation pane with a new tab. An authored draft
keeps its active tab; the requested thread opens in a background tab.

The optional `text` field submits the user's requested initial work using the
calling model and approval policy. Omitted/null/empty text creates a blank
thread. The result distinguishes `created` from `started` and returns an
`operationID` for started work. Inspect that operation before claiming completion.
If initial submission fails after creation, the result preserves the new
resource ID and reports `created; initial message failed`; retry the message
in that thread instead of creating a duplicate. Optional action fields use
nullable required properties in strict provider schemas, while older callers
can omit them.

The composer displays its conversation destination and execution host/path.
Explicit destination choices remain pinned; passive browsing cannot redirect
an authored draft. New Conversation uses this bound destination before tree
selection and leaves the existing pane active. A global message still runs in
the orchestrator, but carries `conversationParentID` in its send request so
new threads default to the workspace root when nothing was addressed.
Explicitly addressing the orchestrator instead makes it the parent.
Conversations created under a
machine or directory capture its execution location, including SSH identity,
so later moves cannot silently switch their commands to the local host.
Model-created threads inherit the caller's execution location when their
explicit parent is only an organizational group, including workspace root.
`resource_discover` and `resource_list` include the current resource and child
parent IDs, paths, and remote identities for walking down and back up SSH trees.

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

### Terminal activity

Older clients may send `command_run` as an alias for `shell_run`.

`shell_run` normally reuses the calling conversation's live shell. To select an
independent shell, call `shell_start` with the machine and working directory, then
use its returned `resourceID` in `shell_run`. `shell_input` takes a terminal or
command `resourceID` and `text`; include a newline to submit a line. Idle terminals
reject input rather than evaluating it as a command. These actions use the normal
scope checks and process approval policy. A terminal input receipt means bytes
were delivered, not that the waiting program accepted or finished its work.

Conversation activity collapses by default. Expanding it exposes one row per
recorded action; opening a row shows its output. The Graph toggle shows the same
records and their hierarchy. It does not run anything or reveal private model
reasoning. Command results linked to tool calls are displayed only once. Raw JSON
remains an explicit action inside an opened row.
## Programmable workspace columns

Use `column_set` with a resource ID and `definitionJSON`. Definitions appear in
insertion order; replacing an existing ID keeps its position. Use `column_remove`
to remove a column. `resource_read` reports current text or numeric values.

```json
{"id":"greeting","title":"Greeting","unit":"","display":"text","source":{"text":{"value":"hello"}}}
```

For script output, use a collector source with `display: "text"`. It accepts up
to 4096 bytes of text; the tree displays line breaks as spaces. Number and
sparkline collectors still require one finite number. Scripts run on the named
machine under the existing process approval, timeout and refresh limits. Use an
explicit directory in the script when collecting data for a folder. Collectors
pause after restart until reapplied. Static text survives restart.
