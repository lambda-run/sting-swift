# Product extracted from the conversations

Sources: local WhatsApp ZIP (September 30–November 1, 2026), the user's current
instructions, [October 6 architecture notes](https://notes.granola.ai/d/6e4a9eac-116b-4057-8f4f-0ac5fd4a96d8),
[October 9 unified-container notes](https://notes.granola.ai/d/0b9a7153-e693-4d66-a7d2-a87e57bc925c),
and [October 7 prototype notes](https://notes.granola.ai/d/35b33bfb-de20-4851-a77c-ad86bc6a42e7).
Granola transcript access was unavailable. The ZIP independently includes pasted
meeting transcripts. Personal, payment, scheduling and interpersonal content is
excluded from this specification. The historical target screenshot is omitted in
the ZIP; the newly supplied image establishes the floating-composer design.

## Product intent

A fast control room for humans and agents: move between machines, processes,
conversations and artifacts without switching applications. Make information flow,
work and resource use visible. Mac first, but preserve a renderer/runtime boundary
that supports a future custom language and Linux/WebGPU backends.

## Build now

- Finder-like hierarchy unifying typed content, parent relationships and child nodes.
- Metric columns: tokens, throughput, output size, memory, status; aggregate where
  meaningful. Unknown values stay unknown.
- Custom renderer, reusable Markdown/chart/image/output surfaces, animated panes,
  tmux-like splitting/focus, detached windows and floating chat composer.
- Vim normal/insert modes; resource mentions/completion using `@`; single command
  registry for menus, keyboard and palette.
- Runtime-independent messages, explicit cancellation, bounded output, persistence,
  and behavior fixtures before adding another implementation language.
- Real local process execution and supported model connections; browser authentication
  and clear connection state rather than invisible credential assumptions.

## Follow-on capabilities preserved from the source

- Remote SSH respecting the user's configuration; import wizard; tunnels/SOCKS;
  local and remote terminal use; daemon updates; fast modes and search settings.
- Provider-agnostic VM/container orchestration, ephemeral workspaces and OverlayFS
  where supported, runtime supervision and isolated execution.
- Agents and humans in shared sessions, agent-to-agent messages and delegation,
  linked contexts as a graph, and optional compaction.
- Provider routing, budgets, usage accounting, token pooling where supported by
  provider permissions, model-quality evaluation and reproducible benchmarks.
- Extensible external providers/plugins, capability negotiation, typed requests,
  version rejection, operation IDs, crash handling and responsive cancellation.
- AST-aware editing, conflict resolution, structured prompting and model/image tool
  inputs as later modules. Historical discussion explicitly deferred full AST support.
- Performance measurement across implementations, low memory and build times,
  and large parallel workloads. Measure before making performance claims.

Historical notes mention prior Go/C work and a repository elsewhere. This folder
contained only the chat ZIP at the start; this prototype does not claim to include
or repair that unseen implementation.
