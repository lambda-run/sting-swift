#!/usr/bin/env bash
# Materialize one shared Swift package for the Mac app, iOS app and catalog.
set -euo pipefail
cd "$(dirname "$0")/.."
revision=fc0359637d710299f57fa68c3f0ff9e798b12646
upstream=https://github.com/lantos1618/oneshot-ui-swift.git
ui=Packages/oneshot-ui-swift
if [[ -e "$ui" ]]; then
    if [[ -d "$ui/.git" && "$(git -C "$ui" rev-parse HEAD)" == "$revision" ]] &&
        changes="$(git -C "$ui" status --porcelain --untracked-files=normal)" && [[ -z "$changes" ]]; then
        exit 0
    fi
    echo "Unexpected OneShotUI revision or local edits. Move $ui aside before restoring it." >&2
    exit 1
fi
stage="$(mktemp -d Packages/.oneshot-XXXXXX)"
trap 'rm -rf "$stage"' EXIT
git init -q "$stage/ui"
git -C "$stage/ui" remote add origin "$upstream"
git -C "$stage/ui" fetch -q --depth=1 origin "$revision"
git -C "$stage/ui" checkout -q --detach "$revision"
if [[ -e "$ui" ]]; then
    echo "A checkout already appeared at $ui. Retry to check its revision." >&2
    exit 1
fi
mv "$stage/ui" "$ui"
