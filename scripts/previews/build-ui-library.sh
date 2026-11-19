#!/bin/zsh
# Fast native iteration using the same SwiftPM objects as the desktop app.
set -eu
cd "${0:A:h:h:h}"
case "${ONESHOT_BUILD_TASK:-}" in
    '') tasks=(preview check) ;;
    preview|check) tasks=("$ONESHOT_BUILD_TASK") ;;
    *) print -u2 'ONESHOT_BUILD_TASK must be preview or check'; exit 2 ;;
esac
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
# SwiftBuild can otherwise pass the hardware count to SwiftDriver even when
# SwiftPM --jobs is bounded. Cap target scheduling and compiler workers.
ui_build_jobs="${ONESHOT_BUILD_JOBS:-2}"
if [[ ! "$ui_build_jobs" =~ ^[1-9][0-9]*$ ]]; then
    print -u2 'ONESHOT_BUILD_JOBS must be a positive integer'
    exit 2
fi
for sharedTarget in OneShotUICatalog OneShotUICatalogSupport StingAppKit; do
    swift build --disable-sandbox --manifest-cache local --jobs "$ui_build_jobs" -Xswiftc "-j$ui_build_jobs" --target "$sharedTarget"
done
bin="$(swift build --disable-sandbox --manifest-cache local --show-bin-path)"
source scripts/previews/native-build-inputs.zsh
stage_native_modules StingAppKit OneShotUICatalogSupport OneShotUI OneShotUIAppKit OneShotUIMetal StingProtocol StingProviders StingRender
app="${ONESHOT_APP_PATH:-$PWD/dist/OneShot UI Catalog.app}"
bundleID="${ONESHOT_BUNDLE_ID:-dev.lantos.oneshotui.catalogqa}"
destinationApp="$app"
mkdir -p .build/tools
if (( ${tasks[(Ie)preview]} )); then
    mkdir -p "${destinationApp:h}"
    nativeAppStageRoot="$(mktemp -d "${destinationApp:h}/.oneshot-ui-stage.XXXXXX")"
    app="$nativeAppStageRoot/${destinationApp:t}"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp assets/qa/before-after-v013-seed21-{before,after}.png "$app/Contents/Resources/"
    cp assets/qa/carousel-v013-*.png "$app/Contents/Resources/"
    cp assets/qa/ui-video.mp4 "$app/Contents/Resources/StingVideoDemo.mp4"
    cp assets/qa/oneshot-night-drive-v013.wav "$app/Contents/Resources/StingAudioDemo.wav"
    cp assets/brand/StingAppIcon.png "$app/Contents/Resources/StingAppIcon.png"
fi
sources=(
    impl/swift/Examples/OneShotUICatalog/*.swift
)
sources=(${sources:#*/CatalogMain.swift})
for task in "${tasks[@]}"; do
    extras=()
    if [[ "$task" == preview ]]; then
        swift build --disable-sandbox --manifest-cache local --jobs "$ui_build_jobs" -Xswiftc "-j$ui_build_jobs" --product OneShotUICatalog
        cp "$bin/OneShotUICatalog" "$app/Contents/MacOS/OneShotUIPlayground"
        continue
    else
        sourceFile=scripts/checks/check-ui-library.swift
        extras+=(scripts/checks/NativeCheckSupport.swift scripts/checks/GalleryCheckSupport.swift scripts/checks/AgentGalleryChecks.swift scripts/checks/CatalogChartGalleryChecks.swift scripts/checks/InferenceChartGalleryChecks.swift scripts/checks/StatisticalChartGalleryChecks.swift scripts/checks/DistributionChartGalleryChecks.swift scripts/checks/GraphGalleryChecks.swift scripts/checks/ExplorerGalleryChecks.swift scripts/checks/ComparisonChartGalleryChecks.swift scripts/checks/ScrollChainingGalleryChecks.swift scripts/checks/HierarchyGalleryChecks.swift scripts/checks/AdditionalChartGalleryChecks.swift scripts/checks/DataCardGalleryChecks.swift scripts/checks/CompactChartGalleryChecks.swift scripts/checks/StatusGalleryChecks.swift scripts/checks/ListGalleryChecks.swift scripts/checks/NavigationGalleryChecks.swift scripts/checks/ContextMenuGalleryChecks.swift scripts/checks/HoverGalleryChecks.swift scripts/checks/CalendarInputGalleryChecks.swift scripts/checks/NewFormInputGalleryChecks.swift scripts/checks/DisclosureGlassGalleryChecks.swift scripts/checks/FormattedInputGalleryChecks.swift)
        extras+=(scripts/checks/ComponentPortGalleryChecks.swift scripts/checks/ComponentBatchTwoGalleryChecks.swift scripts/checks/ComponentBatchThreeGalleryChecks.swift scripts/checks/ComponentBatchFourGalleryChecks.swift scripts/checks/ComponentBatchFiveGalleryChecks.swift scripts/checks/ComponentBatchSixGalleryChecks.swift)
        output="$PWD/.build/tools/check-ui-library-debug"
    fi
    stage_native_sources "${sources[@]}" "$sourceFile" "${extras[@]}"
    xcrun swiftc -package-name sting -j "$ui_build_jobs" -g -swift-version 6 -parse-as-library -I "$nativeStageRoot/modules" \
        "$nativeStageRoot/modules"/{StingAppKit,OneShotUICatalogSupport,OneShotUI,OneShotUIAppKit,OneShotUIMetal,StingProtocol,StingProviders,StingRender}.o \
        "${nativeStagedSources[@]}" -o "$output"
done
if (( ${tasks[(Ie)preview]} )); then
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>OneShotUIPlayground</string>
<key>CFBundleIdentifier</key><string>$bundleID</string>
<key>CFBundleName</key><string>OneShot UI</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
python3 - "$app" "$destinationApp" <<'PY'
from pathlib import Path
import shutil
import subprocess
import sys

staged = Path(sys.argv[1]).resolve()
destination = Path(sys.argv[2]).resolve()
previous = staged.parent / "previous"
if destination.exists():
    destination.rename(previous)
try:
    staged.rename(destination)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(destination)], check=True)
except Exception:
    if destination.exists():
        destination.rename(staged)
    if previous.exists():
        previous.rename(destination)
    raise
if previous.exists():
    shutil.rmtree(previous)
PY
print "$destinationApp"
fi
if (( ${tasks[(Ie)check]} )); then
    print "$PWD/.build/tools/check-ui-library-debug"
fi
