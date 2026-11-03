# Conversation documents

`conversation.json` is the portable name: a conversation includes turns, references and nested threads rather than being only a list of messages.

```
conversations/
  index.json
  my-chat--<stable-id>/
    conversation.json
    sub-chat--<stable-id>/
      conversation.json
```

The document has `schema: "sting.conversation"`, `version: 1`, an ID, title, parent-conversation ID, messages and child-conversation IDs. Each message has a stable ID, parent-message ID, role, typed content blocks, explicit context IDs and creation time. Block types include text and canonical tool call/result envelopes. The live model loop writes calls and results as typed blocks. Image/audio blocks remain future work.

Parent-message IDs retain branching: sending one branch to a model must not accidentally include its siblings. A sub-conversation is a separate document and points to its parent conversation. Folder names keep their stable identity across a title change; the updated title is in JSON.

## Ownership and migration

The WorkspaceEngine actor writes the files alongside `workspace.json`. Existing snapshots are retained and remain the authoritative recovery state in this first migration stage. Exported JSON is portable and human-readable, but editing it does **not yet live-edit the running chat**. Round-trip import and file watching are tracked in `TODO.md`; we must validate IDs, version and branch structure before enabling that path.

An index stores paths and the hash of the last export. External changes cause an explicit export error instead of silent overwrite. The exporter validates all existing documents before writing any changed document. Each file and the index are written atomically; this is not a multi-file database transaction. The runtime snapshot remains intact if an export fails. Removed conversations are moved into macOS Trash and retained; permanent trash deletion is not implemented.

## Provider boundary

The saved format contains no provider API keys or request-specific options. `ModelRequestBody` translates current text turns into OpenAI Responses, OpenAI-compatible Chat Completions or Anthropic Messages requests. The adapter separates system/developer instructions into Claude's top-level `system` field, preserving ordinary user/assistant turns. OpenAI Responses uses `input` and `store: false`.

Tool calls/results translate to all three formats. Opaque Responses output items and Claude signed thinking blocks are also retained for same-provider continuation; they are not displayed or flattened into prompt prose. A tool cycle exports multiple linked messages with stable derived IDs, while audit nodes are excluded to prevent duplication. Image/audio payloads, cache controls, configurable reasoning and cross-provider translation of private reasoning are not implemented.
