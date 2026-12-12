#!/bin/zsh
set -eu
cd "${0:A:h:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
export STING_CATALOG=1
bash scripts/prepare-ui.sh
swift build --disable-sandbox --manifest-cache local --product Sting
swift build --disable-sandbox --manifest-cache local --target OneShotUICatalogSupport
bin="$(swift build --disable-sandbox --manifest-cache local --show-bin-path)"
source scripts/previews/native-build-inputs.zsh
stage_native_modules StingAppKit OneShotUICatalogSupport OneShotUI OneShotUIAppKit OneShotUIMetal StingProtocol StingProviders StingRuntime StingRender StingSpeech StingAudioBridge
mkdir -p .build/tools
stage_native_audio_bridge
sources=(impl/swift/Sources/StingDesktop/*.swift)
sources=(${sources:#*/main.swift})
sources=(${sources:#*/MobileLinkController.swift})
sources=(${sources:#*/LocalLinkAddresses.swift})
stage_native_sources "${sources[@]}" scripts/checks/NativeCheckSupport.swift scripts/previews/preview-surfaces.swift scripts/previews/*SurfaceChecks.swift
xcrun swiftc -package-name sting -g -swift-version 6 -parse-as-library -I "$nativeStageRoot/modules" -Xcc "-fmodule-map-file=$nativeAudioBridgeModule" \
    "$nativeStageRoot/modules"/*.o \
    "${nativeStagedSources[@]}" -o .build/tools/preview-surfaces
stage_native_resources .build/tools
print "$PWD/.build/tools/preview-surfaces"
