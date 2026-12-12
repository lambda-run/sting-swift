# Sting desktop to iPhone feature map

Sting on iPhone should be a compact view of the same workspace: the same resource identities, task teams, conversations, execution records, approvals, and settings concepts. The Mac runs the workspace; the phone presents and controls the parts supported by the paired-client protocol. The landing overview is one view into that workspace, not a separate agent product.

This map describes the source as of November 11, 2026. “Available” below means implemented in the phone client, not a claim of complete physical-device interaction coverage. Proposed phone presentations are design decisions, not completed features.

## Shared foundation

Both clients use `OneShotUI`, `StingRender` display lists, and the Metal renderer. AppKit on Mac and UIKit on iPhone provide native text input, windows, menus, accessibility, and platform integration. Sharing a rendering engine does not mean the phone already uses every desktop component: `MobileWorkspaceLayout` currently implements a smaller presentation alongside the desktop layouts.

The shared model is `WorkspaceSnapshot` and `ResourceNode`, with workspace, machine, project, directory, process, agent, conversation, message, artifact, and note identities. A task owns its objective, context, and coordinator/builder/reviewer team. Recorded agent communications carry prompts, replies, tool calls, results, and handoffs. They should drive the phone’s activity view instead of invented connections or inferred agent behavior.

Sources: [package targets](../../Package.swift), [resource model](../../impl/swift/Sources/StingProtocol/Messages.swift), [task model](../../impl/swift/Sources/StingProtocol/AgentTask.swift), [agent graph projection](../../impl/swift/Sources/StingRender/AgentTubeGraph.swift), [mobile renderer](../../impl/swift/Sources/StingRender/MobileWorkspace.swift).

## Feature mapping

| Desktop capability | Current phone capability | Intended compact presentation | Remaining work |
| --- | --- | --- | --- |
| Workspace tree: machines, projects, directories, conversations, artifacts; lazy discovery | Resource browsing and expansion exist. The home is an attention canvas; its tray-adjacent browser button opens the resource list. | A Home overview plus an accessible Resources view; open a resource without losing its identity or context. | Give Resources a direct entry from Home; add search/filter and preserve navigation position. |
| Tasks: objective, team, coordinator/builder/reviewer roles, continue/stop, trace | Individual agents can be opened. There is no phone task dashboard or task creation flow. | Group the overview by actual task, show team status, then drill into objective, agents, and trace. Keep project and machine filters available. | Port task selection/details; define and expose bounded task operations through the link. |
| Agent map: recorded messages, routes, handoffs, tool calls/results, inspection | An explicit agent/process browser; no recorded route visualization | Map/list switch over the same task data. Selecting an agent, route, or event opens an inspector. | Reuse `AgentTubeGraph` projection and relevant map/trace components with touch geometry. |
| Conversations: branches, model replies, activity, context, continuation | Existing history, Markdown rendering, real send, create, and cancel; a persistent tray remains while reading | The tray becomes the selected conversation; expand for reading, minimize to return to the overview. | Integrate shared rich conversation rendering, branch navigation, and activity disclosures. |
| Composer: attachments, context chips, route, approval, model, thinking/speed, send; embedded/floating contexts | Native single-line field with keyboard Send, on-device microphone dictation, and profile avatar. Drafts are kept per selected resource. Host model is used; phone sends require approval. | A persistent compact composer; expand for multiline text and controls. Always show which conversation/task receives the draft. | Multiline drafts, explicit draft ownership, context picking, attachments, provider/model options, and supported route controls. |
| Process sessions: command/output notebook, terminal input, cancel, local/SSH target | Process details/output and some cancellation; no direct shell launch/input UI | Process sheet with state/output first; terminal input only once protocol and interaction support are explicit. | Native terminal/output presentation, target selection, bounded start/input/resize commands. |
| Activity and approvals: grouped actions, errors, expandable trace, notification inbox | Running/failed resource list; approval review is in Settings | Attention queue in the tray, with approval actions and a drill-down trace. | First-class pending approvals, completed activity, failure details, read/dismiss state. |
| Inspector: resource details, task/agent/route inspection, metrics | Basic status/CPU/memory/tokens and child resources | Contextual detail sheet with overview and activity sections; back returns to the same canvas position. | Use shared inspector data and richer per-resource metadata rather than a generic detail layout. |
| Open views and panes: persistent tabs, previews, split panes, detached windows | One selected resource on a narrow screen; master/detail on wide bounds | Open-view switcher and history on phone; adaptive side-by-side presentation on large screens. | Preserve tabs, drafts, scroll and selection across view changes. Do not squeeze desktop pane dividers onto a phone. |
| Files and artifacts: text/Markdown, images, audio/video, hex, charts, documents, editing | Text/note editing through native editor; simple text/output display | Full-screen reader/editor by content type, with an explicit return path to its owning task. | Port shared rich/media viewers and binary transfer; keep unsupported operations clear. |
| Local and SSH browsing: configured roots, refresh, discovery | Browse/refresh existing host resources through link | Machine/project filters and a Resources browser | Dedicated remote-host health and connection controls; file transfer; supported remote write operations. |
| Metrics: per-resource slots, CPU/RAM, tokens, host summaries, collectors | A few fixed detail metrics; no active-connection card on Home | Small truthful summary card; tap for counts, health, and metric details | Reuse `WorkspaceOverview` and slot definitions; expose custom observations without duplicating aggregates. |
| Appearance: six palettes, separate glass/material settings, text size and layout | Shared palettes apply to Home, detail, chat, composer, and controls. Phone theme selection persists; optional host metadata enables Follow Mac. | Shared theme tokens throughout; phone-specific density and typography preferences | Material/blur parity and complete settings synchronization. Older Mac builds do not send the theme until updated. |
| Voice: capture, transcription, dictation history, cleanup and insertion | One-touch microphone starts explicit on-device speech recognition; stopping leaves editable draft text. The keyboard also supports dictation. | Voice entry attached to the composer with clear capture and destination state | Physical microphone permission and recognition require device validation. Desktop dictation history/cleanup is not yet shared. |
| Settings, provider accounts and security: typed registry, saved model connections, credentials, file grants | Pairing, connection details, theme, rename/edit, approval review | Grouped phone settings; host-only controls described where needed | Port relevant typed settings. Credentials, host filesystem grants, and execution policy remain owned by the Mac. |
| Keyboard navigation and command palette | Native touch targets/accessibility; no complete hardware-keyboard command system | Search/actions sheet plus hardware-keyboard shortcuts where applicable | Share command identities and scope rules; adapt gestures instead of copying Vim keystrokes into touch UI. |

Desktop sources: [built-in views](../../impl/swift/Sources/StingRender/BuiltinWorkspaceView.swift), [task layout](../../impl/swift/Sources/StingRender/TaskFlowLayout.swift), [activity](../../impl/swift/Sources/StingRender/ActivityPresentation.swift), [composer toolbar](../../impl/swift/Sources/StingRender/ComposerToolbar.swift), [model controls](../../impl/swift/Sources/StingRender/ModelControlLayout.swift), [resource viewers](../../impl/swift/Sources/StingRender/ResourceViews.swift), [workspace metrics](../../impl/swift/Sources/StingRender/WorkspaceOverview.swift), [settings model](../../impl/swift/Sources/StingRender/UserSettings.swift), [appearance registry](../../impl/swift/Sources/StingRender/AppearanceSettings.swift), [commands](../../impl/swift/Sources/StingProtocol/CommandID.swift).

Phone sources: [UIKit controller](../../impl/ios/StingMobile/StingMobileApp.swift), [shared mobile layout](../../impl/swift/Sources/StingRender/MobileWorkspace.swift), [overview](../../impl/swift/Sources/StingRender/MobileOverview.swift), [paired-client access boundary](../../impl/swift/Sources/StingLink/NetworkWorkspaceClient.swift).

## Screen structure

1. **Home:** a plain themed attention canvas. Explicit host presentation requests, pending approvals, pinned results and failed work appear here. Generic project/agent inventory is available from the browser button that hugs the tray.
2. **Composer tray:** one tray on every screen, with minimized/half/full detents. The minimized state retains text entry, microphone, and the profile avatar. Raising it exposes three mock placeholder circles and recent conversations as direct selections. Sending from the workspace composer creates a chat; there is no separate + action. No separate bottom tab bar or leading chat icon.
3. **Conversation:** selecting a recent chat shows its transcript on the canvas and restores its draft. The keyboard Send key submits; microphone input stays a draft until submitted.
4. **Navigation:** the Sting title returns home. The tray-adjacent browser button exposes resources. These controls fade as the tray passes halfway.
5. **Profile/settings:** the avatar opens the shared OneShotUI dropdown. Theme choices and connection entry are one further tap away. The avatar is a default silhouette until a real user image is available.

## Delivery order

### Current correction

Remove decorative background lines and fixed light colors. Use a separately composited tray with continuous handle dragging, velocity-aware snapping, and interruptible spring settling between minimized/compact/expanded states. Keep connection details in Settings and use OneShotUI dropdowns anchored to their actual touch targets. Reuse desktop theme tokens across all mobile views, persist phone palette choice, and support optional Mac theme metadata without breaking older hosts.

### Next coherent workflow

Start with one real task: Home → task/team → agent → conversation/activity → approval → back to the same Home state. Bring Resources and Tasks into navigation, bind the tray to the selected conversation, and reuse existing graph/trace and conversation projections. This is higher priority than additional decorative canvas treatments.

### Following work

Add rich artifact viewing, open-view continuity, model/context controls, and structured metrics. Then add supported process interaction and Sting voice input. Each protocol expansion should preserve the host’s typed operations and approval behavior.

## Protocol boundary

The phone link currently accepts conversation/note/folder creation, model send, cancel, rename, discovery, open/save document, and answering host requests. It rejects other operations. The phone UI currently exposes fewer operations than that list. Sending from the phone forces the host’s Ask approval policy. Direct shell start/input, provider credentials, and workspace-wide configuration cannot be implemented merely by adding a button; they require an explicit supported protocol path.

Theme metadata is optional and backward compatible. Follow Mac uses the host’s palette when supplied, otherwise the Sting palette; choosing a local palette changes only this phone. It does not silently rewrite the Mac’s settings.
