# Code quality and reuse audit

Audit the current working tree, including relevant untracked source. Do not infer
authorship from style. Inspect existing implementations and call sites; earlier
reviews and automated matches are leads, not established findings. Leave source
unchanged unless the user separately requests fixes.

## Run

For a diagnostics audit, pass one source file to Luna per invocation.

```sh
scripts/checks/audit-source-file.sh impl/swift/Sources/StingRuntime/WorkspaceEngine.swift
```

Use `--simplify` with a single path to review forwarding functions and conditional
logic. Before inlining a candidate, check its callers, public interface, and
behavior when evaluated through a protocol, selector, or actor boundary.

The runner sends the selected file to `gpt-6-luna` through Codex and prints the
review. Each invocation starts a fresh session. For a batch, select the files
first and invoke the runner once per path. In Work Mode, assign one file at a
time to a Luna reviewer. Verify each reported line before changing the source.

## Agent run instructions

When an agent is asked to run this audit with subagents:

1. Read applicable repository instructions, this guide, `docs/ARCHITECTURE.md`, and
   `docs/CODE_REVIEW_PROMPT.md`. Record scope, date, and working-tree state without
   copying credentials or unrelated private content.
2. Review each selected file individually. Inspect relevant call sites when
   verifying a candidate finding.
3. If explicitly authorized to use subagents, split into desktop; render/shared
   UI; protocol/runtime/providers/link/speech; and coordinator-owned mobile,
   tests/tooling, and integration review. Otherwise perform these passes serially.
   Assign separate report files and prohibit source changes.
4. Use every checklist below. Read whole functions and consumers, verify both
   sides of proposed reuse, and check existing helpers before suggesting new ones.
5. Consolidate overlapping findings, verify line references against current files,
   challenge false positives, and distinguish demonstrated defects from risks.
6. Write a dated final Markdown report in `docs/archive/reviews/` with findings, reuse
   proposals, scope, exclusions, checks actually executed, and remaining unknowns.
   Run focused behavior checks only where needed to establish a claim. Do not
   claim application tests, visual checks, or whole-codebase coverage without them.

## Constants, enums, and definitions

- [ ] Repeated semantic identifiers use their existing named constants.
- [ ] Closed states, actions, and categories use enums; existing enums are not
      bypassed through equivalent strings or integer state codes.
- [ ] Related IDs, labels, values, and behavior have one owning definition.
- [ ] Shared constants live with their owning concept or a coherent local
      definitions section, not an unrelated top-of-file or global constant dump.
- [ ] Important limits, durations, and dimensions are named or use design tokens.
- [ ] Structured values are passed as types rather than encoded into strings and
      parsed back out; malformed values do not silently select valid behavior.
- [ ] Open resource/model/provider IDs and external wire values stay extensible.
      One-off copy, syntax tokens, URLs, and boundary field names do not need an
      enum or constant merely because they are string literals.

## Control flow and readability

- [ ] Guards and early returns clarify invalid or irrelevant cases.
- [ ] No unnecessary `else` follows an unconditional exit.
- [ ] Nested ternaries do not hide decision order or independent states.
- [ ] Repeated switches are checked for duplicated knowledge or missing ownership.
- [ ] Closed enum switches handle cases deliberately; defaults do not mask new cases.
- [ ] Independent operations are separate readable statements, not semicolon chains.
- [ ] Large functions have meaningful responsibilities; numbered comments do not
      substitute for structure. Switches and long functions are not defects alone.

## Repetition, helpers, and utilities

- [ ] Search for repeated operation sequences despite different variable names,
      formatting, labels, constants, or callbacks—not just identical lines.
- [ ] Inspect parsing, validation, formatting, conversions, error handling, UI
      construction, navigation, accessibility, and resource lifecycle operations.
- [ ] Business rules repeated across layers have an authoritative owner.
- [ ] Existing utilities, components, and dependencies are reused where appropriate.
- [ ] Near-duplicate helpers are compared for semantic differences and divergence.
- [ ] Repeated branches are evaluated for shared definitions or lookup tables.
- [ ] New helpers expose explicit inputs/outputs and live with the owning concept.
- [ ] Avoid generic `Utils` dumping grounds, hidden mutable state, pointless
      forwarding layers, and unnecessary factories/configuration.
- [ ] Extract when the shared concept simplifies callers or centralizes a rule.
      Keep code separate if reuse needs many flags or caller-specific exceptions.
- [ ] Do not flag type aliases and platform adapters as copied implementations
      without reading their actual responsibilities.

For each reuse proposal document at least two concrete call sites, the common
operation, existing helpers considered, proposed interface and owning module,
expected benefit, semantic differences, and coupling/tradeoff.

## State, errors, and asynchronous work

- [ ] Derived values are computed rather than stored and manually synchronized.
- [ ] Related flags cannot represent contradictory states.
- [ ] Errors retain context and are observable where users/callers need them.
- [ ] Fallback chains and optional conversions do not conceal invalid data.
- [ ] Force unwraps and assertions have enforceable invariants.
- [ ] Timing follows completion/events rather than guessed delays; distinguish
      real debounce, deadlines, animation pacing, and retry timing from races.
- [ ] Cancellation, resource cleanup, and observer ownership remain explicit.
- [ ] Optimization and memoization solve an evidenced need.

## Comments, naming, and UI

- [ ] Comments explain constraints, intent, or surprising behavior.
- [ ] Remove conversational remnants such as “as requested” or “updated version.”
- [ ] Historical comments remain only when compatibility/migration needs them.
- [ ] Remove obvious narration and obsolete commented-out implementations.
- [ ] Names express domain meaning instead of vague helpers/managers or numbered data.
- [ ] Icons use the established system; ad hoc SVG has an actual requirement.
- [ ] Styling uses existing tokens/components and coherent conventions.
- [ ] Demo data and simulated results stay out of production flows.
- [ ] Drawing, actions, and keyboard navigation share semantic definitions.

## Verification and scope

- [ ] Tests check observable behavior and meaningful failure/edge cases, rather
      than duplicating implementation or merely asserting source text exists.
- [ ] Fixes stay scoped; incidental renames/reformatting do not obscure behavior.
- [ ] Findings are supported by actual source and appropriate verification.
- [ ] Uninspected scope and blocked checks are reported as unknown, not passes.

## Finding format and priority

Use: ID; priority; category (defect / maintenance / reuse / hypothesis); confidence;
verified file and line(s); trigger or change scenario; consequence; suggested fix;
and validation needed. For a hypothesis, explicitly state what remains unproven.

- **High:** demonstrated significant wrong behavior, hidden operational failure,
  data loss, or invalid state with consequential effects.
- **Medium:** fragile conventions, duplicated rules, or control flow likely to
  cause maintenance errors; lower-impact demonstrated defects.
- **Low:** small readability, naming, formatting, and stale-comment issues.

Do not manufacture a finding count, numeric quality score, or attribution to AI.
The absence of scanner matches is not evidence of correctness.
