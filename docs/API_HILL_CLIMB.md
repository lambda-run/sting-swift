# API improvement loop

Scope: the workspace/action API. Improve observable behavior through small,
reproducible iterations rather than asking an AI to award itself a higher score.

## Each iteration

1. Pick one user-relevant contract: correctness, authorization, consistency,
   cancellation, error clarity, composability, or measured performance.
2. State the expected behavior and add a regression or workload that exercises
   the public boundary. Record the actual baseline before changing production code.
3. Make the smallest change that satisfies the contract. Preserve unrelated work,
   approval policy, wire compatibility, and existing successful behavior.
4. Run the new check and adjacent contract checks. Retain the change only when the
   intended metric improves and no tested behavior regresses. Report blocked
   checks as unknown, not successful.
5. Record the result and choose the next contract. Tone does not change evidence.
   Use `CODE_REVIEW_PROMPT.md` for either truthy or assertive reporting.

## Iteration 1: action retry identity

Contract: reusing a call ID may share a result only when the action and full
execution context are identical. Different origins, workspaces, owners, or
execution targets must not inherit an earlier result. Identical retries must
still deduplicate.

Baseline: `ActionIdentityTests` reproduced four failed rejection checks across
two tests. The old identity omitted origin and concatenated context fields with
NUL separators; it also collapsed missing optional values into empty strings.

Change: `ActionRegistry` now serializes the call and its typed `ActionContext`
together with sorted JSON keys. Field boundaries, optional-value presence, and
origin participate in the identity. This affects the in-memory retry cache;
existing daemon request and response formats are unchanged.

Measured result: the four previously failing rejection checks pass. The focused
run passed 46 tests across action identity, action behavior, tool calling, built-in
views, tabs, and layout persistence, plus 8 daemon security tests. This is evidence
for the tested contracts, not a full-suite or live-provider certification.

Re-run the focused checks:

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache" \
SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache" \
swift test --disable-sandbox --manifest-cache local \
  --filter 'ActionIdentityTests|ActionTests|ToolCallingTests|DaemonSecurityTests'
```

These fixtures exercise registry behavior without production accounts. They do
not establish that a real provider can trigger a cross-origin replay, certify
the entire API, or justify an overall 9/10 score.

## Next candidate contracts

- Schema parity: compare accepted inputs and errors across the registry, daemon,
  and provider adapters, including malformed and oversized payloads.
- Extensibility: measure the changes needed to register one new typed action;
  reduce duplicated metadata while preserving explicit effects and authorization.
- Performance: measure registry throughput and bounded-memory behavior with
  representative workloads before making optimization claims.

## Iteration 2: shared action cancellation

Contract: cancellation belongs to an individual caller until the last caller
leaves. Explicit cancellation stops the whole shared operation. Waiting callers
return promptly even when a handler is slow to cooperate; shutdown still joins
handler cleanup. Replays cannot start a duplicate handler during cleanup.

Baseline: three tests produced four failing assertions. Cancelling the first
caller poisoned the shared result for the second, and both local and explicit
cancellation waited for a deliberately suspended handler to return.

Change: each caller has a continuation and identity. Removing a caller resumes
only that continuation; removing the last caller cancels the shared task. The
registry retains the in-flight entry until the task finishes. `shutdown()` closes
the registry and joins cleanup; the engine calls it for agent-owned registries.
Read-only `activeCallerCount` and `isInFlight` distinguish waiting from cleanup.

## Iteration 3: cancellation at asynchronous boundaries

Expanded tests found three further failures: cancellation during the first
preflight still entered authorization, cancellation during the second preflight
still entered the handler, and an uncooperative handler could cache a success
after cancellation had been processed.

Change: cancellation is checked after each awaited validation stage and after the
handler returns. Committing a result respects cancellation already processed by
the registry. Cancellation is reported consistently through `.cancelled`.

The suite also checks either shared caller cancelling, pre-cancelled callers,
explicit cancellation, retries during cleanup, shutdown/repeated shutdown,
rejection after shutdown, and cancellation of a reader of a cached result.
These checks use controlled gates and observable caller counts to establish
concurrency preconditions, not arbitrary sleeps to assume a caller has joined.

Run `make test-actions` to repeat the expanded contracts. A passing suite proves
these fixtures, not rollback of side effects or that arbitrary handlers cooperate.

Validation: the expanded focused run passed 38 tests across six suites plus 8
daemon security tests. All seven cancellation test methods (including both
values of each parameterized test) also passed 20 repetitions. Run
`make test-actions-stress` to repeat that race check against the current source.

The full local suite passed 399 tests in the main target and 18 in the daemon
target (417 total) when run with access to macOS test facilities. A restricted
run reproduced exactly the same eight Keychain, loopback callback, audio, and
Trash failures recorded before these changes; those eight also passed with host
access. This validates the local fixtures, not real model-account integration.
