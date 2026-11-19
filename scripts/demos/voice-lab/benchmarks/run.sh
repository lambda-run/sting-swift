#!/bin/zsh
# Run one compute policy at a time; parallel runs distort the comparison.
set -eu
cd "${0:A:h:h:h:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
voiceAudio="${1:?Pass an audio-file path}"
voicePolicy="${2:-neuralEncoderCPUDecoder}"
case "$voicePolicy" in
    baseline|gpuEncoderCPUDecoder|neuralEncoderCPUDecoder|automatic) ;;
    *) print -u2 'Unknown compute policy'; exit 1 ;;
esac
# Rebuild the measured library from current sources; an existing dylib is not a freshness check.
zsh scripts/demos/voice-lab/build.sh
xcrun swiftc -O -swift-version 6 -parse-as-library \
    -I .build/voice-lab -L .build/voice-lab -lStingSpeech \
    -Xlinker -rpath -Xlinker "$PWD/.build/voice-lab" \
    scripts/demos/voice-lab/benchmarks/profile.swift -o .build/voice-lab/profile
exec .build/voice-lab/profile "$PWD/.models/parakeet-v3" "$voiceAudio" "$voicePolicy" \
    "$PWD/.build/voice-lab/profile-$voicePolicy.json"
