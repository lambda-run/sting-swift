# Reviewing Sting

Start from a task someone uses Sting for. What should happen, what could go
wrong, and which check would tell the difference? The [review prompt](CODE_REVIEW_PROMPT.md)
is ready to paste into a new chat.

## Trace the task

1. Read [AGENTS.md](../AGENTS.md). Record the revision, local changes and scope.
   Include untracked code in the path. Keep reviews read-only unless asked to edit.
2. Follow the action from input through state changes to what the person sees.
   Check keyboard and mouse targets, accessibility labels, and saved state.
   Test a bad input, cancellation, a repeated action and a restart where relevant.
3. Find the owner of each rule. Look for copies that can disagree, contradictory
   flags, ignored failures and work that outlives its owner. Prefer exhaustive
   switches for closed choices. Preserve extensible IDs and stored formats.
4. Before merging similar code, compare actual callers. Check side effects,
   ordering, isolation and error handling. Give both locations and a behavior
   check that must pass after the change. Measure suspected slow paths.
5. Run the smallest permitted check that exercises the real path. Follow the
   repository's headless testing rules. Report blocked checks and untested scope.

## Report evidence

Rank by consequence. For each finding give a trigger, expected and observed
behavior, file and line, confidence, and a fix with a way to verify it.
Label hypotheses and cleanup suggestions separately. Include commands and
outcomes. Compare earlier results only when the workload and scope match.
Skip numeric quality scores. A scanner match needs verification at the call site.

## Optional single-file review

The following command sends one file to GPT-6 Luna through Codex. Use it only
when sharing that source is authorized. Exclude credentials and private data.

```sh
scripts/checks/audit-source-file.sh impl/swift/Sources/StingRuntime/WorkspaceEngine.swift
```

The default checks diagnostics. Add `--simplify` before the path to check
forwarding functions and conditionals. Each invocation starts a fresh session.
