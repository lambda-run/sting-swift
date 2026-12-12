#!/bin/zsh
set -eu
desktop_requested=0
for check_argument in "$@"; do
    if [[ "$check_argument" == --allow-desktop ]]; then desktop_requested=1; fi
done
if [[ "$desktop_requested" != 1 ]]; then
    print -u2 'Desktop checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.'
    exit 2
fi
cd "${0:A:h:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
bash scripts/prepare-ui.sh
swift build --disable-sandbox --manifest-cache local --product Sting
bin="$(swift build --disable-sandbox --manifest-cache local --show-bin-path)"
mkdir -p .build/tools
source scripts/previews/native-build-inputs.zsh
stage_native_resources .build/tools
xcrun swiftc -package-name sting -g -swift-version 6 -D STING_RENDER_PREVIEW -parse-as-library -I "$bin" \
    "$bin"/{StingAppKit,OneShotUIAppKit,StingProviders,OneShotUI,OneShotUIMetal,StingProtocol,StingRender}.o \
        scripts/checks/check-rich-markup.swift -o .build/tools/check-rich-markup
.build/tools/check-rich-markup "$@"
