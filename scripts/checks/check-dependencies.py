#!/usr/bin/env python3
"""Check every locked GitHub Swift package against its public upstream advisories.

Network errors, unsupported version ranges, and unversioned pins fail the check.
This is a package-advisory check, not a certification of vendored C or the OS.
"""
import argparse
import json
import pathlib
import re
import sys
import subprocess
import urllib.parse
import urllib.request


def version(value):
    if not re.fullmatch(r"\d+\.\d+\.\d+", value):
        raise ValueError(f"Unsupported release version: {value!r}; review manually")
    return tuple(int(part) for part in value.split("."))


def affected(release, expression):
    current = version(release)
    clauses = expression.split("||")
    matches = []
    for clause in clauses:
        clause = clause.strip()
        interval = re.fullmatch(r"(\d+\.\d+\.\d+)\s+-\s+(\d+\.\d+\.\d+)", clause)
        if interval:
            matches.append(version(interval[1]) <= current <= version(interval[2]))
            continue
        tests = []
        for condition in clause.split(","):
            match = re.fullmatch(r"\s*(<=|>=|<|>|=)?\s*(\d+\.\d+\.\d+)\s*", condition)
            if not match:
                raise ValueError(f"Unsupported advisory range: {expression!r}; review manually")
            target = version(match[2])
            tests.append({"<": current < target, "<=": current <= target,
                          ">": current > target, ">=": current >= target,
                          "=": current == target}[match[1] or "="])
        matches.append(all(tests))
    return any(matches)


def repository(location):
    url = urllib.parse.urlsplit(location)
    if url.scheme != "https" or url.netloc != "github.com" or url.query or url.fragment:
        raise ValueError(f"Unsupported package source: {location!r}; review manually")
    path = url.path.removesuffix(".git").strip("/")
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", path):
        raise ValueError("Invalid package repository")
    return path


def advisories(repo):
    for page in range(1, 21):
        request = urllib.request.Request(
            f"https://api.github.com/repos/{repo}/security-advisories?per_page=100&page={page}",
            headers={"Accept": "application/vnd.github+json", "User-Agent": "Sting-dependency-check"})
        with urllib.request.urlopen(request, timeout=30) as response:
            data = response.read(2 * 1024 * 1024 + 1)
        if len(data) > 2 * 1024 * 1024:
            raise ValueError("Advisory response exceeded 2 MiB")
        values = json.loads(data)
        if not isinstance(values, list):
            raise ValueError("Invalid advisory response")
        yield from values
        if len(values) < 100:
            return
    raise ValueError("Advisory pagination limit reached; review manually")


def active_pins(pins, graph):
    """Match locked packages to SwiftPM's resolved graph for this platform."""
    active = set()
    def visit(node):
        if not isinstance(node, dict) or not isinstance(node.get("url"), str) or not isinstance(node.get("dependencies"), list):
            raise ValueError("Malformed resolved dependency graph")
        url = node["url"]
        if url.startswith("https://"):
            active.add(repository(url).lower())
        elif not (url.startswith("/") or url.startswith("file://")):
            raise ValueError(f"Unsupported resolved package source: {url!r}")
        for dependency in node["dependencies"]:
            visit(dependency)
    visit(graph)
    by_repo = {repository(pin["location"]).lower(): pin for pin in pins}
    missing = active - by_repo.keys()
    if missing:
        raise ValueError(f"Resolved packages missing from lockfile: {sorted(missing)}")
    return [pin for pin in pins if repository(pin["location"]).lower() in active]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--active-only", action="store_true",
                        help="Audit only the current platform's resolved dependency graph")
    args = parser.parse_args()
    root = pathlib.Path(__file__).resolve().parents[2]
    pins = json.loads((root / "Package.resolved").read_text())["pins"]
    if args.active_only:
        graph = subprocess.run(
            ["swift", "package", "show-dependencies", "--format", "json"],
            cwd=root, check=True, capture_output=True, text=True, timeout=60)
        pins = active_pins(pins, json.loads(graph.stdout))
    findings = []
    for pin in pins:
        repo = repository(pin["location"])
        release = pin["state"].get("version", "")
        version(release)
        checked = 0
        for advisory in advisories(repo):
            if advisory.get("withdrawn_at"):
                continue
            for vulnerability in advisory["vulnerabilities"]:
                if vulnerability["package"]["ecosystem"] != "swift":
                    raise ValueError("Unexpected advisory ecosystem; review manually")
                checked += 1
                if affected(release, vulnerability["vulnerable_version_range"]):
                    findings.append(f"{repo} {release}: {advisory['ghsa_id']} {advisory['html_url']}")
        print(f"Checked {repo} {release} against {checked} published advisory ranges")
    for finding in findings:
        print("VULNERABLE: " + finding, file=sys.stderr)
    print("Scope: locked Swift packages only; vendored C, toolchain and host libraries require separate review.")
    return 1 if findings else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        print(f"Dependency check incomplete: {error}", file=sys.stderr)
        sys.exit(2)
