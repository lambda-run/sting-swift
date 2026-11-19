#!/bin/zsh
set -eu
cd "${0:A:h:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
for target in StingRender OneShotUIMetal; do
    swift build --disable-sandbox --manifest-cache local --target "$target"
done
bin="$(swift build --disable-sandbox --manifest-cache local --show-bin-path)"
source scripts/previews/native-build-inputs.zsh
stage_native_modules OneShotUI OneShotUIMetal StingProtocol StingRender
stage_native_sources scripts/previews/preview-status-footer.swift
mkdir -p .build/tools
xcrun swiftc -swift-version 6 -parse-as-library -I "$nativeStageRoot/modules" \
    "$nativeStageRoot/modules"/{OneShotUI,OneShotUIMetal,StingProtocol,StingRender}.o \
    "${nativeStagedSources[@]}" -o .build/tools/preview-status-footer
.build/tools/preview-status-footer "$@"
