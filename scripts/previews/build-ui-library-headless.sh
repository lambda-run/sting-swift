#!/bin/zsh
# Builds only a command-line offscreen renderer. Never opens or activates an app.
set -eu
cd "${0:A:h:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
# SwiftBuild can otherwise pass the hardware count to SwiftDriver even when
# SwiftPM --jobs is bounded. Cap target scheduling and compiler workers.
ui_build_jobs="${ONESHOT_BUILD_JOBS:-2}"
if [[ ! "$ui_build_jobs" =~ ^[1-9][0-9]*$ ]]; then
    print -u2 'ONESHOT_BUILD_JOBS must be a positive integer'
    exit 2
fi
swift build --disable-sandbox --manifest-cache local --jobs "$ui_build_jobs" -Xswiftc "-j$ui_build_jobs" --product OneShotUICatalogHeadless
bin="$(swift build --disable-sandbox --manifest-cache local --show-bin-path)"
mkdir -p .build/tools
cp "$bin/OneShotUICatalogHeadless" .build/tools/render-ui-library-headless
print "$PWD/.build/tools/render-ui-library-headless"
