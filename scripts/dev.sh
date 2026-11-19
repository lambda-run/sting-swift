#!/bin/zsh
# One entry point for development checks, previews, and performance tools.
set -eu
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
group="${1:-help}"; task="${2:-}"; (( $# >= 2 )) && shift 2
# Refuse before compiling checks that create application/window objects or
# access the desktop clipboard. Flags require a separate explicit user request.
if [[ "$group" == check && ( "$task" == glass || "$task" == backdrop-drag || "$task" == accessibility || "$task" == composer-surface || "$task" == text-size || "$task" == chat-content || "$task" == rich-markup ) ]]; then
    desktop_requested=0
    for check_argument in "$@"; do
        if [[ "$check_argument" == --allow-desktop ]]; then desktop_requested=1; fi
    done
    if [[ "$desktop_requested" != 1 ]]; then
        print -u2 'Desktop checks require an explicit user request and --allow-desktop. Use scripts/dev.sh check ui-library for headless validation.'
        exit 2
    fi
fi
case "$group/$task" in
    check/ui-library) exec bash scripts/checks/check-ui-library.sh "$@" ;;
    preview/ui-library)
        ONESHOT_BUILD_TASK=preview zsh scripts/previews/build-ui-library.sh
        exec "dist/OneShot UI Catalog.app/Contents/MacOS/OneShotUIPlayground" "$@" ;;
    preview/status-footer) exec zsh scripts/previews/preview-status-footer.sh "$@" ;;
    check/image-refresh) exec zsh scripts/checks/check-image-refresh.sh "$@" ;;
    check/microphone-startup|check/microphone-tail|check/microphone-stream)
        mkdir -p .build/tools
        microphoneSources=("scripts/checks/check-${task}.m")
        if [[ "$task" != microphone-stream ]]; then
            microphoneSources+=(impl/swift/Sources/StingAudioBridge/StingAudioBridge.m)
        fi
        xcrun clang -fobjc-arc -fmodules -I impl/swift/Sources/StingAudioBridge/include -I impl/swift/Sources/StingMicrophoneProtocol/include \
            "${microphoneSources[@]}" \
            -framework AVFoundation -framework Foundation -framework AudioToolbox \
            -framework CoreAudio -framework CoreMedia -o ".build/tools/check-${task}"
        exec ".build/tools/check-${task}" ;;
    check/dictation-paste)
        mkdir -p .build/tools
        xcrun swiftc -swift-version 6 -parse-as-library \
            impl/swift/Sources/StingDesktop/DictationPaste.swift \
            impl/swift/Sources/StingDesktop/DictationExternalTarget.swift scripts/checks/check-dictation-paste.swift \
            -o .build/tools/check-dictation-paste
        exec .build/tools/check-dictation-paste ;;
    check/glow|check/clipping)
        sourceFile="scripts/checks/check-${task}.swift"
        [[ "$task" == clipping ]] && sourceFile="scripts/checks/check-pane-clipping.swift"
        ;;
    check/agent) exec python3 scripts/checks/test-agent-loop.py "$@" ;;
    check/interactions) sourceFile=scripts/checks/check-interactions.swift ;;
    check/settings) sourceFile=scripts/checks/check-settings.swift ;;
    check/accessibility) sourceFile=scripts/checks/check-control-accessibility.swift ;;
    check/composer-surface) sourceFile=scripts/checks/check-composer-surface.swift ;;
    check/rich-markup) exec zsh scripts/checks/check-rich-markup.sh "$@" ;;
    check/text-size) sourceFile=scripts/checks/check-text-size.swift ;;
    check/text-rendering) sourceFile=scripts/checks/check-text-rendering.swift ;;
    check/text-cache) sourceFile=scripts/checks/check-text-cache.swift ;;
    check/backdrop) sourceFile=scripts/checks/check-backdrop.swift ;;
    check/backdrop-drag) sourceFile=scripts/checks/check-backdrop-drag.swift ;;
    check/glass) sourceFile=scripts/checks/check-glass-controls.swift ;;
    check/transcript-selection) sourceFile=scripts/checks/check-transcript-selection.swift ;;
    check/chat-media) sourceFile=scripts/checks/check-chat-media.swift ;;
    check/chat-content) sourceFile=scripts/checks/check-chat-content.swift ;;
    preview/tabs) sourceFile=scripts/previews/preview-pane-tabs.swift ;;
    preview/workspace) sourceFile=scripts/previews/preview-workspace.swift ;;
    preview/mobile) sourceFile=scripts/previews/preview-mobile.swift ;;
    preview/models) sourceFile=scripts/previews/preview-model-controls.swift ;;
    preview/ui-library) sourceFile=impl/swift/Examples/OneShotUICatalog/CatalogMain.swift ;;
    preview/activity) sourceFile=scripts/previews/preview-activity.swift ;;
    preview/chat) sourceFile=scripts/previews/preview-chat.swift ;;
    profile/workspace|profile/metal|profile/notebook|profile/transcript-redraw|profile/ui-library) sourceFile="scripts/profiling/profile-${task}.swift" ;;
    *) print 'Usage: scripts/dev.sh check {rich-markup|microphone-startup|microphone-tail|microphone-stream|dictation-paste|interactions|transcript-selection|chat-media|chat-content|composer-surface|settings|accessibility|ui-library|text-size|text-cache|backdrop|backdrop-drag|glass|glow|clipping|agent}'
       print '       scripts/dev.sh preview {workspace <snapshot> <output>|status-footer [output]|mobile [output]|models <output>|activity|chat [output|--window]|ui-library [output|--window]}'
       print '       scripts/dev.sh profile {workspace [counts...]|metal|notebook|transcript-redraw|ui-library}'
       exit 0 ;;
esac
# Mobile previews use only portable layout and the shared GPU backend. They do
# not need the desktop runtime, settings, or provider modules.
if [[ "$group/$task" == preview/mobile ]]; then
    mobileBuild="$PWD/.build/mobile-preview"
    mkdir -p "$mobileBuild"
    for module in OneShotUI OneShotUIMetal StingProtocol StingRender; do
        moduleArgs=()
        moduleSources=(impl/swift/Sources/$module/*.swift(N))
        [[ "$module" == OneShotUI || "$module" == OneShotUIMetal ]] && moduleSources=(Packages/OneShotUI/Sources/$module/*.swift)
        [[ "$module" == OneShotUIMetal ]] && moduleArgs=(-I "$mobileBuild" -L "$mobileBuild" -lOneShotUI)
        [[ "$module" == StingRender ]] && moduleArgs=(-I "$mobileBuild" -L "$mobileBuild" -lStingProtocol -lOneShotUI)
        xcrun swiftc -package-name sting -O -swift-version 6 -parse-as-library -module-name "$module" -emit-module -emit-library \
            "${moduleArgs[@]}" "${moduleSources[@]}" \
            -emit-module-path "$mobileBuild/$module.swiftmodule" -o "$mobileBuild/lib$module.dylib"
    done
    xcrun swiftc -O -swift-version 6 -D STING_RENDER_PREVIEW -parse-as-library \
        -I "$mobileBuild" -L "$mobileBuild" -lOneShotUI -lOneShotUIMetal -lStingProtocol -lStingRender \
        impl/swift/Sources/StingAppKit/MetalBackend.swift "$sourceFile" -o "$mobileBuild/preview-mobile"
    DYLD_LIBRARY_PATH="$mobileBuild" exec "$mobileBuild/preview-mobile" "$@"
fi
# Standalone tools share our real modules and native renderer. No app launch,
# production preferences changes, or reliance on Xcode's internal object-file layout.
toolBuild="$PWD/.build/tools"
mkdir -p "$toolBuild" dist/previews
for module in OneShotUI OneShotUIMetal StingProtocol StingProviders StingRender OneShotUIAppKit StingAppKit OneShotUICatalogSupport; do
    moduleArgs=()
    moduleSources=(impl/swift/Sources/$module/*.swift(N))
    [[ "$module" == OneShotUI || "$module" == OneShotUIAppKit || "$module" == OneShotUIMetal ]] && moduleSources=(Packages/OneShotUI/Sources/$module/*.swift)
    [[ "$module" == StingProviders || "$module" == StingRender ]] && moduleArgs=(-I "$toolBuild" -L "$toolBuild" -lStingProtocol)
    [[ "$module" == StingRender ]] && moduleArgs+=(-lOneShotUI)
    [[ "$module" == OneShotUIAppKit || "$module" == OneShotUIMetal ]] && moduleArgs=(-I "$toolBuild" -L "$toolBuild" -lOneShotUI)
    [[ "$module" == StingAppKit ]] && moduleArgs=(-I "$toolBuild" -L "$toolBuild" -lOneShotUI -lOneShotUIAppKit -lOneShotUIMetal -lStingProtocol -lStingProviders -lStingRender)
    [[ "$module" == OneShotUICatalogSupport ]] && moduleArgs=(-I "$toolBuild" -L "$toolBuild" -lOneShotUI -lStingProtocol -lStingRender)
    [[ "$module" == OneShotUICatalogSupport ]] && moduleSources=(impl/swift/Examples/OneShotUICatalogSupport/*.swift)
    xcrun swiftc -package-name sting -O -swift-version 6 -parse-as-library -module-name "$module" -emit-module -emit-library \
        "${moduleArgs[@]}" "${moduleSources[@]}" \
        -emit-module-path "$toolBuild/$module.swiftmodule" -o "$toolBuild/lib$module.dylib"
done
sources=()
if [[ "$task" == interactions ]]; then
    sources+=(impl/swift/Sources/StingDesktop/RenderedTextSelection.swift impl/swift/Sources/StingDesktop/ContextDrop.swift)
fi
if [[ "$task" == transcript-selection ]]; then
    sources+=(impl/swift/Sources/StingDesktop/RenderedTextSelection.swift)
fi
if [[ "$group/$task" == check/chat-content ]]; then
    sources+=(impl/swift/Sources/StingDesktop/RenderedTextSelection.swift)
fi
if [[ "$task" == glass ]]; then
    sources+=(impl/swift/Sources/StingDesktop/GlassAppearanceWindow.swift)
fi

entryMode=(-parse-as-library)
[[ "$group/$task" == check/glow || "$group/$task" == check/clipping ]] && entryMode=()
xcrun swiftc -package-name sting -O -swift-version 6 "${entryMode[@]}" -I "$toolBuild" -L "$toolBuild" -lOneShotUI -lOneShotUIAppKit -lOneShotUIMetal -lStingProtocol -lStingRender -lStingProviders -lStingAppKit -lOneShotUICatalogSupport \
    "${sources[@]}" "$sourceFile" -o "$toolBuild/$group-$task"
DYLD_LIBRARY_PATH="$toolBuild" "$toolBuild/$group-$task" "$@"
