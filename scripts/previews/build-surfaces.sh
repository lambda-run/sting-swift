#!/bin/zsh
set -eu
cd "${0:A:h:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
swift build --disable-sandbox --manifest-cache local --product Sting
bin="$(swift build --disable-sandbox --manifest-cache local --show-bin-path)"
source scripts/previews/native-build-inputs.zsh
stage_native_modules StingAppKit OneShotUI OneShotUIAppKit OneShotUIMetal StingProtocol StingProviders StingRuntime StingRender StingSpeech StingAudioBridge
mkdir -p .build/tools
stage_native_audio_bridge
audioBridgeModule="$nativeAudioBridgeModule"
sources=(impl/swift/Sources/StingDesktop/*.swift)
sources=(${sources:#*/main.swift})
sources=(${sources:#*/MobileLinkController.swift})
sources=(${sources:#*/LocalLinkAddresses.swift})
stage_native_sources "${sources[@]}" scripts/checks/NativeCheckSupport.swift scripts/previews/preview-surfaces.swift scripts/previews/FeedbackSurfaceChecks.swift scripts/previews/NotificationSurfaceChecks.swift scripts/previews/FormSurfaceChecks.swift scripts/previews/ChoiceSurfaceChecks.swift scripts/previews/DialogSurfaceChecks.swift scripts/previews/ListSurfaceChecks.swift scripts/previews/OpenViewsSurfaceChecks.swift scripts/previews/TabSurfaceChecks.swift scripts/previews/ContentSurfaceChecks.swift scripts/previews/ImageSurfaceChecks.swift scripts/previews/MediaSurfaceChecks.swift scripts/previews/EditorSurfaceChecks.swift scripts/previews/SessionSurfaceChecks.swift scripts/previews/ResponseSurfaceChecks.swift scripts/previews/SourceSurfaceChecks.swift scripts/previews/DocumentSurfaceChecks.swift scripts/previews/DocumentPreparationSurfaceChecks.swift scripts/previews/LinkSurfaceChecks.swift scripts/previews/ChartSurfaceChecks.swift
xcrun swiftc -package-name sting -g -swift-version 6 -parse-as-library -I "$nativeStageRoot/modules" -Xcc "-fmodule-map-file=$audioBridgeModule" \
    "$nativeStageRoot/modules"/{StingAppKit,OneShotUI,OneShotUIAppKit,OneShotUIMetal,StingProtocol,StingProviders,StingRuntime,StingRender,StingSpeech,StingAudioBridge}.o \
    "${nativeStagedSources[@]}" -o .build/tools/preview-surfaces
print "$PWD/.build/tools/preview-surfaces"
