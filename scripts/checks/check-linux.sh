#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ "$(uname -s)" != Linux ]]; then
    echo "Run this check on a Linux host with Swift 6.2+, Bash, OpenSSH and Python 3." >&2
    exit 1
fi
swift package resolve
python3 scripts/checks/check-dependencies.py --active-only
swift build --product stingd
swift test --package-path Packages/OneShotUI
swift test
binary="$(swift build --show-bin-path)/stingd"
python3 scripts/checks/check-daemon-lifecycle.py --daemon "$binary"
python3 scripts/checks/test-agent-loop.py --daemon "$binary"
