#!/bin/zsh
set -eu
cd "${0:A:h:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
swift build --disable-sandbox --manifest-cache local --product Sting
bin="$(swift build --disable-sandbox --manifest-cache local --show-bin-path)"
source scripts/previews/native-build-inputs.zsh
stage_native_modules StingAppKit OneShotUI OneShotUIAppKit OneShotUIMetal StingProtocol StingProviders StingRuntime StingRender StingSpeech StingAudioBridge
stage_native_audio_bridge
app="$PWD/.build/AgentTubeQA.app"
mkdir -p "$app/Contents/MacOS"
sources=(impl/swift/Sources/StingDesktop/*.swift)
sources=(${sources:#*/main.swift})
sources=(${sources:#*/MobileLinkController.swift})
sources=(${sources:#*/LocalLinkAddresses.swift})
stage_native_sources "${sources[@]}" scripts/previews/preview-task-flow.swift
xcrun swiftc -package-name sting -g -swift-version 6 -parse-as-library -I "$nativeStageRoot/modules" -Xcc "-fmodule-map-file=$nativeAudioBridgeModule" \
    "$nativeStageRoot/modules"/{StingAppKit,OneShotUI,OneShotUIAppKit,OneShotUIMetal,StingProtocol,StingProviders,StingRuntime,StingRender,StingSpeech,StingAudioBridge}.o \
    "${nativeStagedSources[@]}" -o "$app/Contents/MacOS/AgentTubeQA"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>AgentTubeQA</string>
<key>CFBundleIdentifier</key><string>run.lambda.sting.tubeqa</string>
<key>CFBundleName</key><string>AgentTubeQA</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
