#!/bin/zsh
set -eu
cd "${0:A:h:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
swift build --disable-sandbox --manifest-cache local --product Sting
bin="$(swift build --disable-sandbox --manifest-cache local --show-bin-path)"
source scripts/previews/native-build-inputs.zsh
stage_native_modules StingAppKit OneShotUI OneShotUIAppKit OneShotUIMetal StingProtocol StingProviders StingRender
stage_native_sources scripts/checks/check-image-refresh.swift
mkdir -p .build/tools
xcrun swiftc -package-name sting -swift-version 6 -parse-as-library -I "$nativeStageRoot/modules" \
    "$nativeStageRoot/modules"/{StingAppKit,OneShotUI,OneShotUIAppKit,OneShotUIMetal,StingProtocol,StingProviders,StingRender}.o \
    "${nativeStagedSources[@]}" -o .build/tools/check-image-refresh
.build/tools/check-image-refresh
