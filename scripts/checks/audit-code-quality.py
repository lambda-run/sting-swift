#!/usr/bin/env python3
"""Collect offline review candidates; never classify matches as proven defects."""

import argparse
from collections import defaultdict
from datetime import date
from pathlib import Path
import re


SOURCE_SUFFIXES = {".swift", ".py", ".sh", ".zsh", ".m", ".h", ".c"}
EXCLUDED = {".git", ".build", "dist", "node_modules", ".private", ".models", "vendor", "__pycache__"}
LITERAL = re.compile(r'"([^"\n\\]*(?:\\.[^"\n\\]*)*)"')
HISTORY = re.compile(r"\b(as requested|updated implementation|updated version|previous implementation|old .* now|always .* now)\b", re.I)
TERNARY = re.compile(r"(?<!\S)\?(?![?.])\s")
INLINE_WORKSPACE_ERROR = re.compile(r'\bWorkspaceError\.(?:invalid|fileAccessDenied)\(\s*#*"([^\n]*)')


def inline_workspace_errors(name, lines):
    if not name.startswith(("impl/swift/Sources/", "impl/ios/StingMobile/")):
        return
    if name.endswith(("WorkspaceError.swift", "WorkspaceErrors.swift", "WorkspaceDiagnostics.swift")):
        return
    source = "\n".join(lines)
    for match in INLINE_WORKSPACE_ERROR.finditer(source):
        number = source.count("\n", 0, match.start()) + 1
        if not lines[number - 1].lstrip().startswith("//"):
            yield number, match.group(1)


def nested_ternary_candidates(lines):
    code = [LITERAL.sub('""', line).split("//", 1)[0] for line in lines]
    covered_until = -1
    for start, line in enumerate(code):
        if start <= covered_until or not TERNARY.search(" " + line):
            continue
        indent = len(line) - len(line.lstrip())
        end = start + 1
        while end < len(code):
            following = code[end]
            if following.strip() and len(following) - len(following.lstrip()) <= indent:
                if not following.lstrip().startswith(("?", ":")):
                    break
            end += 1
        if len(TERNARY.findall(" " + "\n".join(code[start:end]))) >= 2:
            yield start + 1, " ".join(part.strip() for part in lines[start:end])
            covered_until = end - 1


def collect(root):
    files = []
    for directory in ("impl", "Packages", "scripts"):
        for path in sorted((root / directory).rglob("*")):
            relative = path.relative_to(root)
            if path.is_symlink() or EXCLUDED.intersection(relative.parts):
                continue
            if path.is_file() and path.suffix in SOURCE_SUFFIXES and path.name != Path(__file__).name:
                files.append((relative.as_posix(), path.read_text(encoding="utf-8", errors="replace").splitlines()))
    return files


def analyze(files):
    literals = defaultdict(list)
    windows = defaultdict(list)
    matches = defaultdict(list)
    for name, lines in files:
        swift = name.endswith(".swift")
        if swift:
            for number, expression in inline_workspace_errors(name, lines):
                matches["Inline workspace error messages"].append((name, number, expression))
            for number, expression in nested_ternary_candidates(lines):
                matches["Possible nested ternaries"].append((name, number, expression))
        for number, line in enumerate(lines, 1):
            stripped = line.strip()
            comment = stripped.startswith(("//", "#", "/*", "*"))
            if comment and HISTORY.search(line):
                matches["Possible edit-history comments"].append((name, number, stripped))
            if comment:
                continue
            if swift:
                for match in LITERAL.finditer(line):
                    value = match.group(1)
                    if 3 <= len(value) <= 100 and "\\(" not in value:
                        literals[value].append((name, number))
                if re.search(r'\bcase\s+"|(?:==|!=)\s*"', line):
                    matches["String-based branching"].append((name, number, stripped))
                if line.count(";") >= 3:
                    matches["Dense multi-statement lines"].append((name, number, stripped))
                if "try?" in line:
                    matches["Optional error handling to inspect"].append((name, number, stripped))
                if "<svg" in line:
                    matches["Inline SVG references to inspect"].append((name, number, stripped))
        # Exact six-line windows only. Near-duplicates and semantics require review.
        if swift:
            normalized = [(n, " ".join(line.split())) for n, line in enumerate(lines, 1)
                          if line.strip() and not line.lstrip().startswith(("//", "import "))]
            for index in range(len(normalized) - 5):
                window = normalized[index:index + 6]
                if sum(len(line) for _, line in window) >= 180:
                    windows[tuple(line for _, line in window)].append((name, window[0][0]))
    repeated = [(value, sorted(set(sites))) for value, sites in literals.items()
                if len(set(sites)) >= 3 and len({name for name, _ in sites}) >= 2]
    repeated.sort(key=lambda item: (-len(item[1]), item[0]))
    duplicates = []
    covered = set()
    for block, sites in sorted(windows.items(), key=lambda item: (-len(set(item[1])), item[1][0])):
        sites = sorted(set(sites))
        if len({name for name, _ in sites}) < 2 or any(site in covered for site in sites):
            continue
        duplicates.append((block, sites))
        for name, number in sites:
            covered.update((name, n) for n in range(number, number + 6))
    return matches, repeated, duplicates


def reference(name, number):
    return f"`{name}:{number}`"


def render(files, matches, repeated, duplicates, limit):
    out = ["# Code quality audit candidates", "",
           f"Run date: {date.today().isoformat()} (host local date).",
           f"Scanned {len(files)} owned source/test/tool files, {sum(len(lines) for _, lines in files)} lines.", "",
           "**These are unreviewed leads, not defects, scores, or evidence of AI authorship.**",
           "Full rubric: `docs/CODE_QUALITY_AUDIT.md`. Source was not modified.",
           "Generated/build/private/vendor folders are excluded. No network calls, application execution, or tests were run by this collector.",
           "Swift-only patterns use heuristics, not a parser: comments, string contents, and intentional boundary code may create false positives.",
           "Repeated windows preserve names and literals; renamed or semantic duplication requires manual review.", ""]
    for title, rows in sorted(matches.items()):
        out.extend([f"## {title} ({len(rows)} matches; showing at most {limit})", ""])
        for name, number, line in rows[:limit]:
            out.append(f"- {reference(name, number)} — {line[:240].replace('`', chr(39))}")
        out.append("")
    out.extend([f"## Repeated string literals ({len(repeated)} groups; showing at most {limit})", "",
                "Review semantic IDs first. Labels, protocol fields, fixtures, and format strings may correctly repeat.", ""])
    for value, sites in repeated[:limit]:
        out.append(f"- `{value.replace('`', chr(39))}` ({len(sites)} sites): " + ", ".join(reference(*site) for site in sites[:8]))
    out.extend(["", f"## Repeated six-line Swift windows ({len(duplicates)} groups; showing at most {limit})", "",
                "Overlapping windows are reduced heuristically. Similarity alone does not justify extraction.", ""])
    for block, sites in duplicates[:limit]:
        out.append("- " + ", ".join(reference(*site) for site in sites[:8]))
        out.append("  - Starts with: " + block[0][:180].replace('`', chr(39)))
    out.extend(["", "## Manual review still required", "",
                "- Trace near-duplicate behavior and existing helpers across modules.",
                "- Inspect enum/state invariants, branch completeness, guard opportunities, and derived state.",
                "- Verify error observability, cleanup ownership, timing, UI conventions, and test meaning.",
                "- Record inspected files, exclusions, verified findings, and rejected candidates in the final report.", ""])
    return "\n".join(out)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--output", type=Path, help="Report path (relative paths use --root)")
    parser.add_argument("--limit", type=int, default=40, help="Maximum entries per section (default: 40)")
    parser.add_argument("--force", action="store_true", help="Replace an existing candidate report")
    args = parser.parse_args()
    if args.limit < 1:
        parser.error("--limit must be positive")
    root = args.root.resolve()
    if not root.is_dir():
        parser.error("--root must be an existing directory")
    output = args.output or Path(f"docs/archive/reviews/{date.today().isoformat()}-code-quality-candidates.md")
    if not output.is_absolute():
        output = root / output
    if output.exists() and not args.force:
        parser.error(f"output already exists: {output}; choose --output or use --force")
    files = collect(root)
    if not files:
        parser.error("no supported source files found under impl, Packages, or scripts")
    matches, repeated, duplicates = analyze(files)
    report = render(files, matches, repeated, duplicates, args.limit)
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("w" if args.force else "x", encoding="utf-8") as stream:
        stream.write(report)
    print(f"Scanned {len(files)} files. Candidate report: {output}")
    print("Manual review required; match counts do not indicate quality or correctness.")


if __name__ == "__main__":
    main()
