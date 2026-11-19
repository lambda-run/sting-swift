#!/bin/bash
# Explicit factory reset: removes Sting-owned state and sign-ins, never project files.
set -euo pipefail

running() {
    local status=0
    pgrep -x "$1" >/dev/null || status=$?
    case "$status" in
        0) return 0 ;;
        1) return 1 ;;
        *) echo "Cannot inspect running $1 processes; reset stopped." >&2; exit "$status" ;;
    esac
}

if running Sting; then
    osascript -e 'tell application id "run.lambda.sting.prototype" to quit'
    for attempt in {1..100}; do
        if ! running Sting; then break; fi
        sleep 0.1
    done
    if running Sting; then
        echo 'Sting is still running. Finish closing it, then run this script again.' >&2
        exit 1
    fi
fi
# Do not let a lingering daemon recreate the workspace after deletion.
if running stingd; then
    echo 'A Sting daemon is still running. Close its owning Sting session first.' >&2
    exit 1
fi

for service in run.lambda.sting.credentials run.lambda.sting.connections run.lambda.sting.chatgpt run.lambda.sting.host-pairing run.lambda.sting.mobile-pairing; do
    while true; do
        status=0
        security delete-generic-password -s "$service" >/dev/null 2>&1 || status=$?
        case "$status" in
            0) continue ;;
            44) break ;; # errSecItemNotFound
            *) echo "Could not clear $service from Keychain (status $status). Reset stopped." >&2; exit "$status" ;;
        esac
    done
done

defaults delete run.lambda.sting.prototype >/dev/null 2>&1 || true
rm -rf -- \
    "$HOME/Library/Application Support/Sting" \
    "$HOME/Library/Preferences/run.lambda.sting.prototype.plist" \
    "$HOME/Library/Caches/run.lambda.sting.prototype" \
    "$HOME/Library/Saved Application State/run.lambda.sting.prototype.savedState"

test ! -e "$HOME/Library/Application Support/Sting"
test ! -e "$HOME/Library/Preferences/run.lambda.sting.prototype.plist"
echo 'Sting reset. Open Sting-latest.app to start fresh. Project files are unchanged.'
