#!/usr/bin/env python3
"""Freeze OneShotUI files and compute a Git-compatible publication manifest."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil


def git_hash(kind, content):
    header = f"{kind} {len(content)}".encode() + b"\0"
    return hashlib.sha1(header + content).hexdigest()


def tree_hash(files):
    root = {}
    for item in files:
        directory = root
        parts = item["path"].split("/")
        for part in parts[:-1]:
            directory = directory.setdefault(part, {})
        directory[parts[-1]] = item["gitBlobSHA"]

    def encode(directory):
        content = bytearray()
        ordered = sorted(
            directory.items(),
            key=lambda item: item[0] + ("/" if isinstance(item[1], dict) else ""),
        )
        for name, value in ordered:
            is_directory = isinstance(value, dict)
            mode = "40000" if is_directory else "100644"
            sha = encode(value) if is_directory else value
            content.extend(f"{mode} {name}".encode() + b"\0" + bytes.fromhex(sha))
        return git_hash("tree", content)

    return encode(root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--previous-manifest", type=Path, required=True)
    parser.add_argument("--source", type=Path, help="Package source, defaults to the resolved SwiftPM checkout")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    source = (args.source or (root / "Packages/oneshot-ui-swift")).resolve()
    if not (source / "Package.swift").is_file():
        parser.error(f"No OneShotUI package at {source}. Run bash scripts/prepare-ui.sh or pass --source.")
    previous = json.loads(args.previous_manifest.read_text())
    known = {item["path"]: item["gitBlobSHA"] for item in previous}
    paths = {".gitignore", "Package.swift", "README.md", "NOTICE.md"}
    if (source / ".swift-format").is_file():
        paths.add(".swift-format")
    for folder in ["Sources", "Tests", "Examples", "Scripts", ".github"]:
        paths.update(
            path.relative_to(source).as_posix()
            for path in (source / folder).rglob("*")
            if path.is_file() and path.name != ".DS_Store"
        )
    output = args.output.resolve()
    frozen = output / "package"
    if frozen.exists():
        raise SystemExit(f"Choose a new output directory. Snapshot already exists at {frozen}")
    frozen.mkdir(parents=True)
    manifest = []
    for name in sorted(paths):
        destination = frozen / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source / name, destination)
        content = destination.read_bytes()
        manifest.append({
            "path": name,
            "bytes": len(content),
            "gitBlobSHA": git_hash("blob", content),
        })
    changed = [item["path"] for item in manifest if known.get(item["path"]) != item["gitBlobSHA"]]
    result = {
        "files": len(manifest),
        "bytes": sum(item["bytes"] for item in manifest),
        "tree": tree_hash(manifest),
        "changed": changed,
        "removed": sorted(set(known) - paths),
    }
    for name, value in [("publish-manifest.json", manifest), ("publication-input.json", result)]:
        (output / name).write_text(json.dumps(value, indent=2) + "\n")
    print(json.dumps(result))


if __name__ == "__main__":
    main()
