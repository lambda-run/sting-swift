#!/usr/bin/env python3
"""Parse staged Swift ports without building targets or executing their code."""
import argparse
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="+", type=Path)
    arguments = parser.parse_args()
    files = set()
    for path in arguments.paths:
        if path.is_dir():
            files.update(file.resolve() for file in path.rglob("*.swift") if file.is_file())
        elif path.is_file() and path.suffix == ".swift":
            files.add(path.resolve())
        else:
            parser.error(f"Expected a Swift file or source directory: {path}")
    if not files:
        parser.error("No Swift sources found")
    result = subprocess.run([
        "xcrun", "swiftc", "-frontend", "-parse", "-swift-version", "6",
        *(str(file) for file in sorted(files)),
    ])
    if result.returncode:
        raise SystemExit(result.returncode)
    print(f"Swift syntax passed for {len(files)} source files; no code executed.")


if __name__ == "__main__":
    main()
