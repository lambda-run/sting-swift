# Workspace and task flow

Use **Workspace / Tasks** in the navigation pane, or **Control–Command–M**.
The selected presentation is saved in `settings.json` as `navigationPresentation`.
The tree retains its expansion, selection, pane arrangement and scroll position.

The workspace tree shows machines, projects, files, data and reports. Task execution
branches are shown in Tasks. Each task has its own objective, team, history, status,
inputs and outcome. Existing resources retain their ownership.

Ask in chat to start a task team, list tasks, check status, stop a task, or
send its coordinator a follow-up. The chat model uses the task tools in the
action registry. For a direct command, type `/task` for syntax. For example,
`/task stop <id>` works while a model reply is still running.

Sting creates a Coordinator, Builder, and Reviewer using the selected model
connection. The Coordinator uses `agent_delegate` and `agent_join` to assign
work and obtain independent review. The connection must support tool calling.

For isolation, connect Freestyle or Boat in **Settings → VM Providers** and
name the provider in chat, or use `/task start --vm freestyle <objective>`
or `/task start --vm boat <objective>`. A run gets a fresh Linux VM shared by
the team. The guest starts without project mounts, provider credentials, or
public network access. Its files are discarded when the run ends, and a follow-up
gets a fresh guest. Keep outputs you need in the task transcript. The daemon
also accepts `FREESTYLE_API_KEY` and `BOAT_API_KEY` through its environment.

Select a task to open **Trace**. Delegated agent runs sit under the run that called
them. Expand or collapse a run to inspect its children and tool calls on a shared
time axis. Mailbox rows measure dispatch to recipient start. Join rows measure time waiting for the requested deliveries. Task traces mark the first text received from each model. Rows include reported tokens when available. Delegation time combines
overlapping waits once. Select a row to inspect its saved message or tool payload.

Switch to **Transit map** for the same run history. Purple tracks show coordination,
orange tracks show work, and green tracks show review. Each marker represents a
recorded message. Failed messages are red, and a dotted ring indicates a pending
approval. The Coordinator is an interchange. Select a track for its message list,
or select a station for its activity. Scroll to pan, Shift-scroll to pan sideways,
and use zoom or Fit for larger maps. Trace and Transit map share the inspector.
Both support keyboard next/previous and first/last selection.

Standalone conversations and handoffs appear under the workspace’s **Agent activity**
entry in Tasks. Each team task keeps its own trace and map.

Click a station to inspect its ownership, connection, status and recent activity.
Click a message marker or activity row for the actual message body or tool
arguments/result, with status and timestamp. **Open original resource** returns
to the normal resource view. Inspection uses a resource pane without replacing
the current composer session or an unsaved file editor.

Click the task status to inspect the objective, team responsibilities and latest
outcome, with links to its inputs and Coordinator response. Stopping a task
from chat cancels the team, its queued work and its pending approvals. Task
completion creates one notice. In a VM task, ask the agent to run a command in
the guest.

## Agent runs

Each message starts a run. The trace shows time spent waiting inside a running
operation. Completion, failure and cancellation belong to that individual run.

```mermaid
stateDiagram-v2
    [*] --> Running: Message accepted
    state Running {
        [*] --> Model
        Model --> Tool: Tool call
        Tool --> Approval: Host asks
        Approval --> Tool: Approved
        Approval --> Model: Denial result
        Tool --> Model: agent_delegate returns handle
        Tool --> Join: agent_join or agent_send
        Join --> Model: Outcomes or error
        Tool --> Model: Tool result
    }
    Running --> Complete: Final reply
    Running --> Failed: Run error
    Running --> Cancelled: Stop
```

| Team role | Responsibility |
|---|---|
| Coordinator | Break down the objective, delegate work, request review and report the outcome. |
| Builder | Investigate and implement using the task’s resources and tools. |
| Reviewer | Inspect the work independently and return evidence, defects and risks. |

Roles guide the model through its system prompt. The provider’s tool support,
registered actions and host approval policy determine which effects can run.

| Capability | Built-in calls |
|---|---|
| Inspect resources | `resource_list`, `resource_read`, `resource_discover` |
| Modify resources | `resource_rename`, `resource_remove`, `file_edit` |
| Communicate | `agent_delegate`, `agent_join`, `agent_send`, `conversation_create`, `chat_pin` |
| Manage teams | `task_start`, `task_list`, `task_status`, `task_stop`, `task_continue` |
| Execute or connect | `command_run`, `shell_start`, `shell_input`, `ssh_connect` |
| Arrange the workspace | `ui_open`, `ui_arrange`, `column_set`, `column_remove` |

LocalModel carries the conversation agent’s tool catalog using function envelopes in text. The agent runs registered tools under the workspace approval policy and sends their results back through the selected connection. Team tasks use the same tool loop.

## Real traffic and agent handoffs

Use **New Agent…** in the command palette after connecting a model. Select
the project or a resource inside it first. The form shows the destination and
connection. Enter the agent name and optionally its first objective.
**Create agent** leaves it idle. **Create & run** creates the agent and submits
one objective to its existing message queue. Messages and handoffs use its
saved model route. Its transcript belongs to the agent.

| Tool | Arguments | Result |
|---|---|---|
| `agent_delegate` | `resourceID`, `text` | A delivery handle in `operationID` as soon as Sting accepts the work. |
| `agent_join` | `operationIDs` | One outcome per owned delivery, in input order, including status, response resource ID, content and truncation flag. |
| `agent_send` | `resourceID`, `text` | Waits for one agent and returns its reply or an error. |

Dispatch independent assignments before joining their handles. Use one synchronous send when the next step depends on its answer.

Starting a task authorizes handoffs within its team. Standalone handoffs follow
the caller's approval setting. The recipient begins with **Ask**
approval for its own effects, even if the caller used Automatic. Cancellation
propagates to deliveries owned by the cancelled run, including queued work and pending approvals. Busy agents process delegated work in arrival order. Sting checks joins for cycles through active runs and mailbox dependencies. Chains are limited to eight active agent runs and 32 handoffs per initiating run.
Task agents cannot hand off to another task's team.

Communication metadata is saved on the actual message or tool audit resource.
Old saved workspaces remain readable. Older replies with a real model transcript
and their tool audit records are projected into the map; ordinary notes,
assistant-looking prose and `@mentions` are not treated as evidence of traffic.

Each task map displays up to 200 recent events, retaining running events first. The
footer reports the displayed and total event counts. The full resource history
remains saved with the task's resources. Existing completed history stays still; new events
move once and running events pulse. macOS Reduce Motion disables those animations.

## Work Tree gap and rollout

The proposed workspace has four panes. Groups set the scope, the Work Tree
shows the structure within it, Conversation is a temporary place to read and
reply, and Pinned keeps evidence available across scope changes.

```text
GROUPS              WORK TREE                 CONVERSATION            PINNED
All projects · 1    ▾ Build Tools · 1         Release build           Release terminal
Tooling · 1           ▾ Release build · 1     Approve lint retry      Live lint log
Release · 1             ▾ CI watcher · 1      CI watcher              Agent map
                          Approve lint retry  [Review action]         [Float]
```

### Starting an agent

Select **Build Tools**, or a file inside it, and choose **New Agent…**.
The form shows **Scope**, **Connection**, **Agent name**, and an optional
**First objective**. Enter **CI reviewer** and **Review the lint failure**,
then choose **Create & run**. The saved agent appears under the project and
its objective enters the normal message queue under that agent. A task team
starts from chat.

```text
NEW AGENT
Scope              Build Tools
Connection         General model route
Agent name         CI reviewer
First objective    Review the lint failure

                             [Cancel]  [Create & run]
```

In the proposed Work Tree, this command also opens from the project row.
The new run appears beneath the saved agent. Selecting the run opens its
conversation and trace. Selecting an action opens its exact output or review
request. The run and action use saved IDs so the UI and assistant can reveal
the same item. The continuous-agent version adds a trigger, enabled state,
and pause and stop controls. Each trigger starts a separately recorded run.

| Area | In Sting today | Gap | Acceptance check |
| --- | --- | --- | --- |
| Groups and Work Tree | Workspaces can reference project folders. Resource and task trees are separate views. | Add an **All projects** scope and saved project groups. Project existing resources, tasks, agents, runs, and actions into one tree without duplicating their identity. | One project appears in two groups and once under All. Switching groups preserves expansion and restores selection when the item is in scope. |
| Attention | The inbox has saved notices and tasks expose approval status. | Roll up each actionable notice through its action, run, parent run, task, project, and matching groups. Show the highest-priority reason on collapsed rows. Count each notice once per scope and keep running activity separate. | A subagent approval is visible without expanding ten projects. Opening it reveals the exact action. Resolving it clears the count in both groups and All. |
| Conversation | Sting has branch-aware replies, a composer, rich transcript cells, and chat pins. | Bind a temporary pane to the selected thread or message. Keep a thread’s draft while the pane is hidden. Put user pins and pending decisions above the scrolling transcript. | Switch projects and return to the same draft and pinned context. A resolved approval clears from attention and user pins stay until unpinned. |
| Pinned and floating evidence | Sting has resource tabs, live terminals, and detachable pane windows. | Add a persistent evidence pane plus explicit Pin, Float, and Dock actions that reference the same resource. | Pin a live log, float a terminal, and review another project. The terminal and log keep their place and identity. |
| Agent lifecycle | A saved agent can submit an initial objective through **New Agent…**. A task team can hand off work and record traces. | Expose the spawn action at the project row. Distinguish saved agents, runs, and actions visually. Add durable triggers and recovery for continuous agents. | A one-shot objective starts once. A continuous agent can wait, start on a trigger, and preserve a separate history for each run. Pausing prevents new launches. |

Build the first end-to-end Work Tree flow around one real run. After scoped
agent creation, project a run and its actions into the tree, then surface an
approval reason on the collapsed project. Use it to open a temporary
conversation and pin the action’s evidence. Extend group filtering and
continuous agents after that path works with saved data.

## Verification

`AgentTubeTests` and `TaskFlowTests` exercise actual runtime handoffs, saved history, declined
approval, cross-workspace and cycle rejection, busy agents, cancellation, nested
approval isolation, task isolation, grouped completion notices, timing traces,
graph bounds, stable station positions and clipped hit targets.

For native acceptance checks, build the isolated preview with:

```sh
zsh scripts/previews/build-agent-tube.sh
```

Open `.build/AgentTubeQA.app`. It uses the production desktop view and runtime,
local delayed test providers and a temporary settings directory. It does not open
the production workspace, restore credentials or call a network model. Command–R
runs another task for checking live transitions and message inspection. The preview
includes equations in its test replies for native visual checks.

## Equations in chat

The shared Markdown renderer recognizes inline `$…$` and `\(…\)`, and display
`$$…$$` and `\[…\]`. The offline native typesetter handles fractions, roots,
superscripts, subscripts, Greek letters, common operators, aligned expressions,
matrices and cases. Formula height contributes to chat layout, including wrapping,
scrolling and text selection. Display equations have a Copy equation action that
preserves their original source.

Code spans, fenced source code, escaped dollars and ordinary currency remain
literal. Unknown TeX commands display their source instead of silently dropping
syntax. This is a bounded math notation renderer, not a full TeX document engine.
`MathRenderingTests` covers geometry, source fidelity, code/currency boundaries,
fallbacks, narrow layouts and parser limits.

## Registering tools

A conversation or saved agent has a stable Swift `Agent`. Its active runs own the model, transcript and streaming phase. The workspace mailbox orders deliveries. Each run invokes tools through its own authorization and audit context.

```swift
let agent = try await engine.agent(for: chatID)
try await agent.register(AgentTool(
    ActionSpec(name: "project_title", description: "Return this project’s title",
               effect: .read, fields: [:])
) { _, _ in .string(projectTitle) })
```

For an MCP server, place an array of endpoints in `mcp-servers.json` beside `workspace.json` and restart Sting. The default macOS directory is `~/Library/Application Support/Sting/`. For example, a server listening locally on port 8000 can be registered with this configuration.

```json
[{"id":"notes","url":"http://127.0.0.1:8000/mcp"}]
```

Sting negotiates MCP 2025-06-18 over Streamable HTTP, discovers paginated tools, and accepts JSON or SSE responses. A server tool named `search` appears in the agent catalog as `mcp__notes__search`. Its schema travels with the model request. The server receives its original tool name and arguments after Sting authorizes the call. This configuration supports HTTPS endpoints and loopback HTTP endpoints that need no authentication.
