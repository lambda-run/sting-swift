# Sting state and recovery

Open **Workspace → Workspace History…** or search the command palette for **Workspace History**. Search by item, path or author. Each row shows the original action, when it happened and its source. **You** covers direct workspace commands, **Agent** covers model tool calls and **Connector** covers connector actions. Selecting an available row asks for confirmation before changing anything. The list covers retained reversible changes across all windows. It is not an audit log of shell commands or a line-by-line diff.

After a drop finishes, use Ctrl+Z or Cmd+Z in the tree or a folder tab. Add Shift to redo. A resource preview scopes the shortcut to its item. Text, hex and draft editors use local history while editing. The command palette also offers **Undo Workspace Change** and **Redo Workspace Change**.

An older change can be undone independently when later changes do not overlap. Undo conflicting edits first. Redo follows the reverse order of undo. A new recorded action clears redo. If a path is occupied, move the conflicting item somewhere safe before retrying. When a restore depends on Trash, keep the original item in Trash.

## What survives

- The daemon atomically saves the current workspace, undo and redo in the same private `workspace.json`. The default macOS directory is `~/Library/Application Support/Sting/` and `--data-dir` can override it. Older snapshots open with empty history. Only summaries are sent to the desktop. Prior file contents and removed items may remain in this file even after a save or deletion. Protect backups accordingly.
- The stacks share a limit of 100 changes and an estimated 32 MiB for inverse data, retaining at least one change. This is a rolling history, not a backup. Unsaved drafts and editor keystrokes remain local to the session.
- Before changing files, Sting saves the intended operation. After interruption it checks paths and file identity for moves and compares bytes for saves. Verified completions are added to history or moved between stacks once. Recovery never retries a disk operation automatically. An ambiguous copy, cross-volume move or interrupted Trash operation can require manual review. Check the recovery notification, the original and destination paths and macOS Trash. The system chooses Trash filenames.
- File writes, workspace persistence and exported conversations can fail independently. Check actual paths before repeating a failed operation. A damaged or lost workspace file requires a backup.
- A restart marks active runs and unfinished queue entries cancelled. Reconcile external effects before retrying. Collector definitions survive but need reapplying. A request or a process can have effects after cancellation.

## Workspace commands

| Command | Recovery | What changes |
| --- | --- | --- |
| `create`, `ensureResource`, `linkFolder` | Undo on creation | Adds a resource or reference. Reusing an existing entry adds no inverse. Undo removes the created subtree, including attached work. It does not erase the source file. |
| `rename` | Undo | Restores the workspace title. Disk filenames are separate. Meeting title edits use meeting history instead. |
| `move`, `moveMany` | Undo | Restores the previous parents of the moved roots. A group is one step. Identical names or parents do not consume history. |
| `transferFiles` | Conditional Undo | A real move goes back to its original path. Undo of a copy deletes only a copy that still passes identity and metadata checks and has no children. A batch is preflighted together. Partial I/O failures retain the completed subset for undo and the unreverted subset for retry. |
| `remove`, `removeMany` | Conditional Undo, Trash | Restores nodes, ordering, hidden SSH aliases and recoverable Trash items. A name conflict blocks restoration. Running work stays stopped. Separate remote files are unaffected. |
| `deleteMessage` | Workspace Undo | Restores a deleted message and reconnects children still attached at the expected parent. Use the palette when the deleted row no longer has focus. |
| `undo`, `undoResource`, `undoChange`, `redo`, `redoResource`, `redoChange` | Persistent history | Replays a checked change globally, by resource or by history ID. Stale selections are rejected. Live metrics are independent. |
| `spawnAgent` | Partial Undo | New agent creation is tracked. Removing its subtree cannot reverse actions already performed. |
| `setChatPin` | Conditional Undo | User pins and dismissals restore the earlier pin if still current. Automatic pin updates are separate. |
| `syncMeeting` | Rebuild from history | Updates generated conversation rows. Source metadata and retained audio live separately. |
| `restoreSSH` | Manual | Rediscover hidden hosts. Remove unwanted entries again if necessary. |
| `connect`, `run`, `terminal`, `shell`, `cancel` | Stop or retry | Session and process records can remain. Side effects and terminal input have no inverse. |
| `startTask`, `taskChat` | Stop or continue | Task team, messages, execution state and possible VM work. Restoring a record cannot recreate a VM or retract messages. |
| `send`, `queueMessage`, `routeQueuedMessage`, `cancelQueuedMessage` | Cancel pending work | Conversation turns, routing, compaction receipts, output and tool activity. A message can be edited or deleted later. Provider requests already sent cannot be recalled. |

## Runtime operations

| Operation | Recovery | What changes |
| --- | --- | --- |
| `saveDocument`, `saveBinary` | Conditional Undo | Restores earlier text, note, message or bytes if the current version still matches. Conversation JSON edits record individual message inverses. Atomic saves track the identity of a moved file. A rewritten copy retains the original deletion guard. |
| `openDocument`, `openBinary`, `completeShell` | Read | No user edit recorded. |
| `discover` | Refresh | Directory and host discovery reconcile the workspace with external state. Watchers can also update listings. External file changes require external recovery. |
| `shellInput`, `resizeShell` | Manual or external | Resize again if needed. Input already delivered to a process cannot be recalled. |
| `grantFileAccess` | Separate permissions | The client retains bookmarks and the daemon holds active grants. Review granted access separately. |
| `configureProxy`, `configureTaskVM`, `configureConnectionPool`, `connectChatGPT` | Reconfigure | Runtime connections are separate from saved credentials. Reconnect or supply a replacement credential when required. |
| `answerHostRequest` | No reversal | Approval or denial resolves a pending request. Check the underlying operation for actual effects. |

## Built-in actions

| Action | Recovery | What changes |
| --- | --- | --- |
| `resource_rename`, `resource_remove`, `file_edit` | Same workspace history | Uses the engine's rename, grouped virtual removal or checked save path. |
| `conversation_create` | Partial Undo | Creation is tracked. Any initial send has independent effects. |
| `resource_list`, `resource_read`, `task_list`, `task_status` | Read | Inspection can leave tool records or cached previews. |
| `resource_discover` | Refresh | Rebuilds the listing from the source. |
| `chat_pin`, `column_set`, `column_remove` | Manual | Re-pin or recreate the prior column definition. Collector activity can require a restart of the watch. |
| `ui_open`, `ui_arrange` | Manual | Reopen or rearrange panes. Saved layouts can change. |
| `agent_send`, `agent_delegate`, `agent_join`, `task_start`, `task_continue`, `task_stop` | Stop or retry | Task, handoff and run records persist independently of process or provider effects. |
| `shell_run`, `shell_start`, `shell_input`, `ssh_connect`, `web_fetch`, `ask_local_model` | External | Check process, filesystem or service state before retrying. |

## Other state outside the command stack

| Surface | Restart and recovery |
| --- | --- |
| Editors, composer, clipboard and selections | Unsaved edits and local Undo stacks are session state. Submitted composer history uses `composer-history.json`. A corrupt predecessor is preserved. A draft or copied file is not guaranteed to be in that history. |
| Windows, tabs, split sizes, navigation, CSV and media | Saved pane layout and preferences can restore part of the view. Restore, reopen or reset manually. Hover, focus, playback and transient selection have no general replay. A tab move differs from a disk move. |
| Settings, shortcuts, appearance, model routing, notifications | Saved settings support merge and conflict checks. Notification reads and dismissals use defaults. Reconfigure manually. Dismissed content has no general restore. |
| Connections, account removal and authentication | Credentials use the selected Keychain or local storage. Reauthorize or re-enter secrets. Never put prior secrets in an undo journal. |
| Meetings and dictation | History entries, names, audio, transcription and speaker metadata have separate writes. Interrupted recovery depends on retained files. Rename again or reanalyse retained audio. Discarding history or audio can delete it directly. |
| Imports, linking and exports | Multiple links can create separate undo entries. Opening an existing tab may create none. Exports, pasted attachments and generated media can leave files outside the workspace stack. Recover overwritten output through version control or backups. |
| Background activity and extensions | Streams, discovery, SSH, metrics, collectors and external MCP servers can update state outside Undo. Tool receipts describe attempts. They do not guarantee rollback. |

## Limits

Undoing creation can remove the attached subtree from the workspace. Review its contents first. Redo restores captured records. Neither operation reverses external actions, sent requests or discarded audio.

Run `python3 scripts/checks/check-state-recovery.py` to compare the tables with the protocol enums. This checks coverage of declared entry points. Behavior is exercised separately by the headless undo, directory watching, deletion, chat and persistence tests.

Run `python3 scripts/checks/check-daemon-lifecycle.py --history-only --daemon .build/release/stingd` for a headless interruption test. It stops a temporary daemon during a batch move, checks the paths against recovered history and interrupts the daemon again between undo and redo.
