# Reviewing one Swift file

Run a diagnostics review or a simplification review with the Codex CLI and Luna.

```sh
scripts/checks/audit-source-file.sh impl/swift/Sources/StingRuntime/WorkspaceEngine.swift
scripts/checks/audit-source-file.sh --simplify impl/swift/Sources/StingProtocol/RemovalPrompt.swift
```

Each invocation reads one source file. Before inlining a forwarding function, check its callers for protocol requirements, selector dispatch, actor isolation, and changes to evaluation order.
