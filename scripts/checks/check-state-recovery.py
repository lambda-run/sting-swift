"""Keep the state recovery review in sync with Sting's public entry points."""
from collections import Counter
from pathlib import Path
import re

root = Path(__file__).resolve().parents[2]
protocol = root / "impl/swift/Sources/StingProtocol"
audit = (root / "docs/STATE_RECOVERY.md").read_text()
errors = []
for heading, source, name in [
    ("Workspace commands", "Messages.swift", "WorkspaceCommand"),
    ("Runtime operations", "Messages.swift", "RuntimeOperation"),
    ("Built-in actions", "BuiltinAction.swift", "BuiltinAction"),
]:
    body = (protocol / source).read_text().split(f"public enum {name}:", 1)[1].split("\n}", 1)[0]
    cases = re.findall(r'^    case (\w+)(?: = "([^"]+)")?', body, re.M)
    expected = Counter(value or key for key, value in cases)
    table = audit.split(f"## {heading}\n", 1)[1].split("\n## ", 1)[0]
    recorded = Counter()
    for row in table.splitlines():
        if row.startswith("| `"):
            _, names, recovery, effect, _ = row.split("|")
            if not recovery.strip() or not effect.strip():
                errors.append(f"Missing recovery or effect for {names}")
            recorded.update(re.findall(r"`([\w]+)`", names))
    if not expected or expected != recorded:
        errors.append(f"{name}: missing {list(expected - recorded)}, extra {list(recorded - expected)}")
    print(f"{name}: {len(expected)} entries")
if errors:
    raise SystemExit("\n".join(errors))
