#!/bin/zsh
# One entry point for development checks, previews, and performance tools.
set -eu
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
group="${1:-help}"; task="${2:-}"; (( $# >= 2 )) && shift 2
case "$group/$task" in
    check/glow|check/clipping)
        sourceFile="scripts/checks/check-${task}.swift"
        [[ "$task" == clipping ]] && sourceFile="scripts/checks/check-pane-clipping.swift"
        exec xcrun swift "$sourceFile" "$@" ;;
    check/agent) exec python3 scripts/checks/test-agent-loop.py "$@" ;;
    check/interactions) sourceFile=scripts/checks/check-interactions.swift ;;
    preview/workspace) sourceFile=scripts/previews/preview-workspace.swift ;;
    preview/models) sourceFile=scripts/previews/preview-model-controls.swift ;;
    preview/activity) sourceFile=scripts/previews/preview-activity.swift ;;
    profile/workspace|profile/metal|profile/notebook) sourceFile="scripts/profiling/profile-${task}.swift" ;;
    *) print 'Usage: scripts/dev.sh check {interactions|glow|clipping|agent}'
       print '       scripts/dev.sh preview {workspace <snapshot> <output>|models <output>|activity}'
       print '       scripts/dev.sh profile {workspace [counts...]|metal|notebook}'
       exit 0 ;;
esac
# Standalone tools share our real modules and native renderer. No app launch,
# preferences changes, or reliance on Xcode's internal object-file layout.
toolBuild="$PWD/.build/tools"
mkdir -p "$toolBuild" dist/previews
for module in StingProtocol StingRender; do
    moduleArgs=()
    [[ "$module" == StingRender ]] && moduleArgs=(-I "$toolBuild" -L "$toolBuild" -lStingProtocol)
    xcrun swiftc -O -swift-version 6 -parse-as-library -module-name "$module" -emit-module -emit-library \
        "${moduleArgs[@]}" impl/swift/Sources/$module/*.swift \
        -emit-module-path "$toolBuild/$module.swiftmodule" -o "$toolBuild/lib$module.dylib"
done
sources=()
if [[ "$group" != profile || "$task" == metal ]]; then
    sources+=(impl/swift/Sources/StingDesktop/MetalBackend.swift impl/swift/Sources/StingDesktop/DesktopAppearance.swift)
fi
if [[ "$task" == interactions ]]; then
    sources+=(impl/swift/Sources/StingDesktop/RenderedTextSelection.swift impl/swift/Sources/StingDesktop/ContextDrop.swift)
fi
xcrun swiftc -O -swift-version 6 -parse-as-library -I "$toolBuild" -L "$toolBuild" -lStingProtocol -lStingRender \
    "${sources[@]}" "$sourceFile" -o "$toolBuild/$group-$task"
DYLD_LIBRARY_PATH="$toolBuild" "$toolBuild/$group-$task" "$@"
