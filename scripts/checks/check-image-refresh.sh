#!/bin/zsh
set -eu
cd "${0:A:h:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
bash scripts/prepare-ui.sh
swift build --disable-sandbox --manifest-cache local --product Sting
bin="$(swift build --disable-sandbox --manifest-cache local --show-bin-path)"
source scripts/previews/native-build-inputs.zsh
stage_native_modules StingAppKit OneShotUI OneShotUIAppKit OneShotUIMetal StingProtocol StingProviders StingRender
stage_native_sources scripts/checks/check-image-refresh.swift
mkdir -p .build/tools
stage_native_resources .build/tools
xcrun swiftc -package-name sting -swift-version 6 -parse-as-library -I "$nativeStageRoot/modules" \
    "$nativeStageRoot/modules"/*.o \
    "${nativeStagedSources[@]}" -o .build/tools/check-image-refresh
.build/tools/check-image-refresh
