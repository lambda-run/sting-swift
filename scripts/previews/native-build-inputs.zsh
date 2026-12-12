# Freeze standalone compiler inputs after SwiftPM finishes. Other chats may be
# editing controllers or rebuilding shared objects while these tools compile.
# This stages read-only copies; it never changes the checkout or another build.
nativeStageRoot="$(mktemp -d "$PWD/.build/native-inputs-XXXXXX")"
nativeAppStageRoot=""
trap 'rm -rf "$nativeStageRoot"; if [[ -n "${nativeAppStageRoot:-}" ]]; then rm -rf "$nativeAppStageRoot"; fi' EXIT
mkdir -p "$nativeStageRoot/modules"
cp impl/swift/Sources/StingMicrophoneProtocol/include/{StingMicrophoneProtocol.h,module.modulemap} "$nativeStageRoot/modules/"

stage_native_modules() {
    local nativeModule
    for nativeModule in "$@"; do
        cp "$bin/$nativeModule.o" "$nativeStageRoot/modules/"
        if [[ -e "$bin/$nativeModule.swiftmodule" ]]; then
            cp -R "$bin/$nativeModule.swiftmodule" "$nativeStageRoot/modules/"
        fi
    done
}

# Bundle.module locates the package's fixtures relative to the executable.
stage_native_resources() {
    local destination="$1" products="${2:-$bin}"
    mkdir -p "$destination"
    cp -R "$products/OneShotUI_OneShotUI.bundle" "$destination/"
}

stage_native_sources() {
    nativeStagedSources=()
    local nativeSource nativeDestination
    for nativeSource in "$@"; do
        nativeDestination="$nativeStageRoot/$nativeSource"
        mkdir -p "${nativeDestination:h}"
        cp "$nativeSource" "$nativeDestination"
        nativeStagedSources+=("$nativeDestination")
    done
}

stage_native_audio_bridge() {
    nativeAudioBridgeModule="$nativeStageRoot/StingAudioBridge.modulemap"
    cp impl/swift/Sources/StingAudioBridge/include/StingAudioBridge.h "$nativeStageRoot/"
    cat > "$nativeAudioBridgeModule" <<MODULE
module StingAudioBridge {
    header "$nativeStageRoot/StingAudioBridge.h"
    export *
}
MODULE
}
