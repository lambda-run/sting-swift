# Chat events and ownership

## User flow

```mermaid
flowchart TD
    Navigate[Select tree row] --> Kind{Resource kind}
    Kind -->|Folder or machine| Stay[Keep current content]
    Kind -->|Chat or message| Preview[Preview conversation]
    Kind -->|File| File[Preview file]
    Preview --> Draft[Edit draft]
    Draft -->|Paste or drop| Media[Copy into chat/img]
    Media --> Draft
    Draft -->|Send| Commit[Save user message and references]
    Commit --> Run[Start model response]
    Run -->|Text delta| Render[Update notebook]
    Run -->|Tool call| Gate[Approval gate]
    Gate -->|Allowed| Execute[Execute and record result]
    Gate -->|Declined| Denied[Record refusal]
    Execute --> Run
    Denied --> Run
    Run -->|Finished| Idle[Ready for next message]
```

Container selection does not replace a content preview. Container content itself renders no generated file list, including restored tabs. Explicit chats and their messages use the notebook renderer. `:q`, `:w`, and other buffer commands edit a native text field inside the existing footer; Escape restores workspace focus.

## Composer queue

The composer keeps accepted model messages in a durable queue. Only pending messages appear above the editor; running responses appear in the transcript. The
four handling choices are **Update**, **Wait**, **Interrupt**, and **Subtask**. Click
or right-click a queue row to change a pending message's handling or remove it. A
running response can be stopped in the composer; **View all** lists the pending messages.
The compact strip shows at most three pending rows, disappears when nothing is waiting, and respects Reduce Motion.

Sending from a file, folder, or other resource first resolves its existing discussion
or creates a conversation under that resource. The source is retained as referenced
material. The empty conversation can open as soon as the message is accepted; it
does not wait for the model's first response. The queue uses that conversation's
identity for subsequent messages, including when the source remains selected.
Legacy message-first discussions use the same existing thread.

**Auto queue** is opt-in, under the Send/Stop dropdown’s **Follow-up handling**
menu and in Agent Behavior settings. The dropdown is part of the send control; it
does not add a floating status label beside History. **Wait for current reply**
queues follow-ups in order; **Automatic** chooses their handling. While a
chat is running, it asks the configured **Decisions** model to classify the new
message using a bounded summary of recent messages, current operations, and waiting
requests. The classifier has no tools and interprets intent in context; there is
no stop-keyword override. A valid model action is honored without a self-reported
confidence threshold. Missing, invalid, failed or timed-out decisions fall back
to Wait with an explicit fallback label and diagnostic, rather than masquerading
as a model choice. The decision budget is ten seconds. Without an active run the
message starts normally.

Model settings stay open when a model is selected. Once the switch succeeds, the
same popup updates its selected model, thinking/speed controls and checkmark while
retaining the search and list position. Escape or an outside click dismisses it.

For a Google Gemini API-key connection, choosing `gemini-decision-1` for the
**Decisions** role uses `POST /v1beta/decisions`. The conversation, current work
and incoming message are supplied as shared evidence for a single four-option
choice question. The server returns the chosen action, calibrated confidence
and per-option probabilities; it generates no answer text. The adapter serializes
that result locally into the existing queue interface and records zero generated
tokens. Network sessions are reused. This selection stays on the dedicated
endpoint and reports failures explicitly rather than falling through to chat
generation. The same typed client supports action-risk questions separately.
The ordinary chat model and its generation settings are independent.

- **Update** delivers instructions at the next model-turn boundary, after any current
  tool batch. The row says pending until instructions are included in the active
  task's persisted history. If that task has already ended, the update becomes a
  waiting follow-up instead of being lost.
- **Wait** preserves submission order within the conversation and builds history
  after earlier replies finish. Explicit selection of an earlier message continues
  to choose its branch when there is no intervening queued work.
- **Interrupt** requests cancellation and waits for the old worker's cleanup before
  starting the replacement, ahead of waiting follow-ups.
- **Subtask** creates a separate conversation under the current task, with its own
  response and queue. Its result is available from the queue without automatically
  opening another pane. Auto only chooses it for explicitly requested parallel work.

Queue handling does not change action approval policy. Queued text survives a restart,
but unfinished entries are marked cancelled rather than automatically replayed.

## Approval state machine

```mermaid
stateDiagram-v2
    [*] --> Validate
    Validate --> Reject: invalid arguments or scope
    Validate --> Allow: registered read or UI effect
    Validate --> Human: Ask mode
    Validate --> Classify: Approve for me
    Classify --> Human: mandatory L3 boundary
    Classify --> Evaluate: isolated classifier result
    Evaluate --> Allow: L1 or L2 and confidence at least 0.95
    Evaluate --> Human: L3 or lower confidence
    Classify --> Human: error, timeout, invalid output
    Human --> Allow: approved exact call
    Human --> Reject: declined, cancelled, disconnected
    Allow --> Revalidate
    Revalidate --> Execute: scope still valid
    Revalidate --> Reject: scope changed
    Execute --> Record
    Reject --> Record
    Record --> [*]
```

| Level | Meaning | Default |
| --- | --- | --- |
| L1 | Read-only inspection or presentation | Allow |
| L2 | Bounded, reversible local work | Allow only with classifier confidence ≥ 0.95 |
| L3 | Production, remote mutation, deletion, deployment, external communication, money, credentials, security changes, or uncertain effects | Ask |

The confidence threshold is an initial conservative policy, not an empirically calibrated guarantee. Unknown scripts must be classified L3. Network effects, saved-item removal, and known remote file/process changes have mandatory review boundaries. The registry validates again after approval. Cancellation is checked before executing the handler.

Each action node persists `actionRisk` (level, confidence, reason, classifier), `actionCall`, and `actionResult`. Expanded action details display the assessment. Registered reads and UI actions use a deterministic L1 decision without a network request. Other automatic-mode actions receive a separate classification request with no executable tools and no working-agent reasoning.

- Direct OpenAI API-key connections: OpenAI Decisions API, `gpt-6-luna`.
- ChatGPT subscription connections: separate `gpt-6-luna` request using the same scoped subscription grant.
- Other configured providers: separate tool-free classification request through that provider.
- Errors or invalid responses: ask the user. No silent fallback to automatic permission.

No provider key is forwarded to another origin. No additional account is provisioned. Google and Jev are researched alternatives, not implemented adapters in this change.

Provider references, checked 2026-11-16:

- [OpenAI Decisions API](https://developers.openai.com/api/docs/guides/decisions)
- [Google Gemini Decisions API](https://blog.google/innovation-and-ai/technology/developers-tools/gemini-decisions-api/)
- [TypeSafe Jev](https://docs.typesafe.ai/introduction)

## Storage and events

| Owner | Data | Events |
| --- | --- | --- |
| Composer | Draft text, selected references, attachment jobs | Edit, paste, undo, destination change, send |
| Chat | `img` resource folder and copied attachment bytes | Attach before send; detached draft media stays out of transcript |
| User message | Text and context IDs | Send commits the draft references |
| Assistant message | Streamed text, model turns, action children | Text delta, tool call, tool result, complete/fail/cancel |
| Action node | Exact call, assessment, result | Validate, classify, approve/decline, revalidate, execute |
| Workspace persistence | Snapshot and portable conversation exports | Ordered save, recovery, restart |

On disk, `chats/chat-<encoded-stable-id>/img/<import-id>/...` and `chats/chat-<encoded-stable-id>/msgs/messages.json` share the same stable identity. The existing `conversations/.../conversation.json` interchange format stays available. Message parent IDs retain branches; follow-ups use ancestor history rather than unrelated sibling messages.

```mermaid
flowchart TD
    Draft[Composer draft] -->|Send| Message[User message]
    Message -->|context IDs| Image[Chat img resource]
    Chat[Chat identity] --> Image
    Chat --> Messages[msgs/messages.json]
    Message --> Reply[Assistant response]
    Reply --> Action[Action record]
    Action -->|result| Reply
    Reply --> Snapshot[Persisted workspace snapshot]
    Snapshot -->|subscription| Notebook[Notebook display]
```

Legacy clipboard resources at the workspace root are reparented only when their references identify one chat unambiguously. Shared references and ordinary user-imported workspace files are untouched. Existing file paths remain valid; this repair does not destructively move old attachment bytes.

## Validation boundary

Use `bash scripts/checks/check-ui-library.sh` and focused headless tests. No app activation, windows, desktop input, or cursor interaction is required. Live provider classification needs the user's configured connection; automated checks use injected classifiers and transport fixtures.

## Managed resource identity

The workspace assistant and chat media folder use persisted `ResourceRole` values,
not title comparisons. `ensureResource(parentID:role:)` resolves or creates them
atomically in the daemon. Renaming either resource changes only its visible label.
Legacy title matching runs once when loading an old snapshot to assign roles.

To retry onboarding from a clean installation, quit Sting and run
`bash scripts/reset-sting.sh` from this repository. It removes Sting application
data, preferences, caches, and its saved credential records, not referenced project
files. The next launch asks for credential storage before restoring any accounts.
