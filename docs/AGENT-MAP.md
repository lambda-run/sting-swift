# Workspace and task flow

Use **Workspace / Tasks** in the navigation pane, or **Control–Command–M**.
The selected presentation is saved in `settings.json` as `navigationPresentation`.
The tree retains its expansion, selection, pane arrangement and scroll position.

The workspace tree shows machines, projects, files, data and reports. Task execution
branches are shown in Tasks. Each task has its own objective, team, history, status,
inputs and outcome. Existing resources retain their ownership.

Open **Tasks → Start a task…** (or **Option–Command–N**), enter the desired outcome,
and start. The form shows the selected connection and source context. Sting creates
a Coordinator, Builder and Reviewer using that connection. The Coordinator is
instructed to delegate concrete work and obtain an independent review through
real `agent_send` calls. A connection supporting tool calling is required.

Select a task to see its map. Purple routes show coordination, orange routes show
work, and green routes show review. The Coordinator is an interchange; red dots
are actual messages. Idle agents remain idle until they receive work. Internal
handoff tool bookkeeping is available in the trace without adding duplicate map
stations. Positions stay stable as events arrive. Scroll to pan, Shift-scroll to
pan sideways, and use zoom/Fit for larger maps. Keyboard next/previous and
first/last commands select stations.

Task selection uses a full-height map and waterfall column with details beside it.
Returning to Workspace restores its previous pane arrangement when the same panes
remain open. Fit follows changes in the available space until you manually pan or
zoom. Tracks use straight and 45-degree segments; shared tool stops are junctions.
You can click along a track to inspect its recorded messages.

The waterfall shows recorded elapsed time and reported tokens for each agent. Expand
a row to inspect tool and handoff timings, then click it for the real payload.
Hatched spans represent recorded time waiting for delegated agents, partitioned
from the parent operation rather than painted over a solid work bar. All rows
share a time axis; expandable rows have their own measured tool durations. Approval waits
are shown in task status. Unknown token counts display a dash. Collapse the waterfall
for more map space. Animation timing never changes the measured execution times.

Click a station to inspect its ownership, connection, status and recent activity.
Click a message marker or activity row for the actual message body or tool
arguments/result, with status and timestamp. **Open original resource** returns
to the normal resource view. Inspection uses a resource pane without replacing
the current composer session or an unsaved file editor.

Click the task status to inspect the objective, team responsibilities and latest
outcome, with links to its inputs and Coordinator response. Stop task cancels the
team and its pending approvals. Continue opens a follow-up to the same task.
Task completion creates one notice; individual team replies do not create a
separate notification each. Task conversations prefer model messages, with `!`
and the explicit shell mode available for intentional commands.

## Real traffic and agent handoffs

Use **New Agent…** in the command palette after connecting a model. Select
the project or a resource inside it first. The form shows the destination and
connection. Enter the agent name and optionally its first objective.
**Create agent** leaves it idle. **Create & run** creates the agent and submits
one objective to its existing message queue. Messages and handoffs use its
saved model route. Its transcript belongs to the agent.

Models can call `agent_send` with an existing agent's `resourceID` and a concrete
`text` task. The target must be connected and in the same workspace. The caller
waits for the recipient's actual result; the result includes its response resource
ID, status and text (with an explicit truncation flag for longer replies).

Starting a task authorizes handoffs within its team. Standalone handoffs follow
the caller's approval setting. The recipient begins with **Ask**
approval for its own effects, even if the caller used Automatic. Cancellation
propagates to the recipient, including a pending approval. Concurrent work in an
already busy agent is rejected. Delegating back into the active chain is rejected;
chains are limited to eight active agent runs and 32 handoffs per initiating run.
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
still starts through **Start a task**.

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
