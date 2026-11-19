# Repeatable code review

Paste the following into a coding-agent chat with this repository attached. Choose
`truthy` (default) or `assertive`. The mode changes wording, never the rubric,
findings, confidence, or score. This is a review prompt, not an automated quality
measurement or a claim that the application has reached 9/10.

```text
Review the current Sting working tree. Mode: truthy.

Do not modify source code. Read repository instructions, inspect the actual diff
and relevant implementations, and run appropriate checks where permitted.
Distinguish pre-existing changes from changes made for this request. Never discard
work or access credentials in order to review it.

Evaluate these areas, each from 0 to 10:
- Correctness and failure handling: 25%
- Architecture and composability: 20%
- Tests and reproducible verification: 20%
- Interaction quality and accessibility: 15%
- Readability and maintenance: 10%
- Security and data integrity: 10%

For every area, provide concrete file/line evidence, relevant executed checks,
confidence (high/medium/low), and the most important unresolved gap. Mark areas
you did not inspect as unassessed; do not invent their scores. Calculate a weighted
overall score only when all areas have sufficient evidence. Otherwise report a
provisional score for the assessed scope and its coverage. A decimal score is a
judgment, not a measured property; do not imply more precision than the evidence.

Prioritize findings by user impact. Each finding needs a trigger, observable
consequence, source location, and a specific remedy. Identify proven defects,
maintainability risks, and unverified hypotheses separately. Large files and high
test counts alone are not proof of bad design or correctness.

Report commands executed and actual outcomes. Distinguish an assertion failure
from a check blocked by the environment. An environment-blocked check is unknown,
not a pass; do not change application security to make it pass. Do not claim
visual, accessibility, platform, performance, or live-account validation you did
not perform. Existing documentation and earlier AI reviews are leads, not evidence.

Use the same evidence and scores in either mode:
- truthy: plain, careful, explicit about uncertainty; no reassurance without evidence.
- assertive: concise, direct, strongest findings first; no exaggerated certainty.

Explain what reaching 9/10 would require using at most five prioritized changes,
each with a completion check. Reaching 9 requires strong evidence across all six
areas, no known unresolved critical/high-impact defects in scope, and reproduced
verification of the primary user workflows. Do not promise that cosmetic cleanup
or this checklist alone earns 9/10.

Critique your own report before presenting it: remove unsupported claims, verify
citations, recalculate weights, check for flattering or punitive score bias, and
ensure recommendations follow from evidence. This self-check is not independent
review. Do not raise scores because you wrote the implementation or because the
user asked for a higher score. Compare to the previous review only where the same
scope and checks allow it. Summarize evidence added, regressions, and unknowns.

Return: scoped verdict; prioritized findings; evidence/score table; check results;
five-step path to 9/10. If no actionable defects are established, say so and list
remaining validation gaps rather than inventing findings.
```

## Initial path toward 9/10

These are work proposals, not findings certified by a full audit:

1. Extract pane/tab coordination and input routing from `MetalWorkspaceView` while
   preserving behavior. Completion: focused tests and native checks cover opening,
   moving, splitting, detaching, restoring, and closing mixed tabs.
2. Centralize built-in view metadata and dispatch where it removes repeated edits.
   Completion: a sample view can be added through a documented extension point;
   actions stay typed and persisted state remains backward compatible.
3. Make verification reproducible. Completion: portable checks pass in CI and
   macOS-dependent Keychain, audio, sign-in callback, and Trash checks run in an
   appropriate host environment, with blocked checks reported separately.
4. Exercise user-visible quality. Completion: native mouse and keyboard workflows,
   VoiceOver, narrow panes, large text, and restart recovery have recorded outcomes.
5. Reproduce data-integrity and performance behavior. Completion: failed saves,
   concurrent updates, interrupted jobs, and large workspaces meet documented
   recovery and responsiveness expectations. Obtain a separate review before
   treating an agent's self-assessment as release confidence.
