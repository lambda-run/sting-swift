#!/bin/zsh
set -eu
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
configuration="${1:-release}"
usage='Usage: scripts/build.sh [debug|release] [--package-only|--verify-only]'
case "$configuration" in debug|release) ;; *) print -u2 "$usage"; exit 2 ;; esac
products=(Sting stingd sting-diarize zen-lsp sting-json-lsp)
if (( $# > 2 )) || [[ -n "${2:-}" && "$2" != --package-only && "$2" != --verify-only ]]; then
    print -u2 "$usage"; exit 2
fi
if [[ "${2:-}" == --package-only ]]; then
    # Allow packaging a frozen set of products from a SwiftPM --scratch-path.
    bin="${STING_BUILD_ROOT:-$PWD/.build}/$configuration"
    for product in "${products[@]}"; do
        [[ -x "$bin/$product" ]] || { print -u2 "Missing compiled executable: $bin/$product"; exit 1; }
    done
else
    bash scripts/prepare-ui.sh
    buildOptions=(--disable-sandbox --manifest-cache local --jobs 2 -Xswiftc -j2 -c "$configuration")
    if [[ -n "${STING_BUILD_SYSTEM:-}" ]]; then
        buildOptions+=(--build-system "$STING_BUILD_SYSTEM")
    fi
    for product in "${products[@]}"; do
        swift build "${buildOptions[@]}" --product "$product"
    done
    bin="$(swift build "${buildOptions[@]}" --show-bin-path)"
fi
mkdir -p "$PWD/dist"
stageRoot="$(mktemp -d "$PWD/dist/.build-XXXXXX")"
bundleCommitted=0
cleanup() {
    local installStatus=$?
    if (( ! bundleCommitted )) && [[ -d "$stageRoot/previous.app" ]]; then
        if [[ -e "$PWD/dist/Sting.app" ]] || ! mv "$stageRoot/previous.app" "$PWD/dist/Sting.app"; then
            print -u2 "Bundle installation failed; previous build retained at $stageRoot/previous.app"
            return "$installStatus"
        fi
    fi
    rm -rf "$stageRoot"
    return "$installStatus"
}
trap cleanup EXIT
app="$stageRoot/Sting.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# SwiftPM's Bundle.module searches the main app's resource directory.
cp -R "$bin/OneShotUI_OneShotUI.bundle" "$app/Contents/Resources/"
cp "$bin/Sting" "$app/Contents/MacOS/Sting"
cp "$bin/sting-json-lsp" "$app/Contents/MacOS/sting-json-lsp"
cp "$bin/zen-lsp" "$app/Contents/MacOS/zen-lsp"
if [[ -x "$PWD/.build/zen-toolchain/zen-compiler" ]]; then
    cp "$PWD/.build/zen-toolchain/zen-compiler" "$app/Contents/MacOS/zen-compiler"
fi
cp "$bin/stingd" "$app/Contents/MacOS/stingd"
cp "$bin/sting-diarize" "$app/Contents/MacOS/sting-diarize"
cp Packages/ZenSyntax/Vendor/tree-sitter/LICENSE "$app/Contents/Resources/Tree-sitter-LICENSE.txt"
cp Packages/ZenSyntax/Vendor/tree-sitter/lib/src/unicode/LICENSE "$app/Contents/Resources/Tree-sitter-Unicode-LICENSE.txt"
cp assets/licenses/LobeHub-Icons-LICENSE.txt "$app/Contents/Resources/LobeHub-Icons-LICENSE.txt"
cp assets/licenses/FluidAudio-LICENSE.txt "$app/Contents/Resources/FluidAudio-LICENSE.txt"
cp assets/brand/sting-mark-white.png "$app/Contents/Resources/StingAvatar.png"
cp assets/brand/sting-inscription-line.png "$app/Contents/Resources/StingInscription.png"
cp assets/brand/Tengwar-Ariador-LICENSE.txt "$app/Contents/Resources/Tengwar-Ariador-LICENSE.txt"
cp assets/qa/ui-video.mp4 "$app/Contents/Resources/StingVideoDemo.mp4"
cp assets/qa/ui-audio.wav "$app/Contents/Resources/StingAudioDemo.wav"
cp assets/brand/StingAppIcon.png "$app/Contents/Resources/StingAppIcon.png"
cp assets/brand/StingAppIconAttention.png "$app/Contents/Resources/StingAppIconAttention.png"
cp assets/brand/Sting.icns "$app/Contents/Resources/Sting.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Sting</string>
<key>CFBundleIdentifier</key><string>run.lambda.sting.prototype</string>
<key>CFBundleIconFile</key><string>Sting.icns</string>
<key>CFBundleName</key><string>Sting</string>
<key>CFBundleDisplayName</key><string>Sting</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Text and Source Files</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array>
<string>public.plain-text</string>
<string>public.source-code</string>
<string>public.json</string>
<string>net.daringfireball.markdown</string>
</array>
</dict><dict>
<key>CFBundleTypeName</key><string>CSV Files</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.comma-separated-values-text</string></array>
</dict><dict>
<key>CFBundleTypeName</key><string>Folders</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.folder</string></array>
</dict><dict>
<key>CFBundleTypeName</key><string>Files</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.data</string></array>
</dict></array>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>run.lambda.sting.open</string>
<key>CFBundleURLSchemes</key><array><string>sting</string></array>
</dict></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSDesktopFolderUsageDescription</key><string>Sting accesses projects you select on your Desktop.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Sting reads and edits documents you select.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Sting opens files you select from Downloads.</string>
<key>NSMicrophoneUsageDescription</key><string>Sting records while you hold Control and Option, or hands-free after a double tap, and transcribes audio locally.</string>
<key>NSLocalNetworkUsageDescription</key><string>Sting pairs with your iPhone to share the workspace you choose.</string>
<key>NSBonjourServices</key><array><string>_sting-link._tcp</string><string>_sting-pair._tcp</string></array>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
# Keep the same identity across rebuilds: Keychain and microphone grants follow it.
identity="${STING_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identities="$(security find-identity -v -p codesigning)"
    # Preserve the certificate used by the previous bundle even if Keychain's
    # identity ordering changes. Switching signers invalidates macOS grants.
    if [[ -d "$PWD/dist/Sting.app" ]] && codesign -d --extract-certificates "$stageRoot/signing-cert-" "$PWD/dist/Sting.app" >/dev/null 2>&1 && [[ -f "$stageRoot/signing-cert-0" ]]; then
        previousIdentity="$(shasum -a 1 "$stageRoot/signing-cert-0" | awk '{print toupper($1)}')"
        if [[ "$identities" == *"$previousIdentity"* ]]; then identity="$previousIdentity"; fi
    fi
    if [[ -z "$identity" ]]; then
        identity="$(print -r -- "$identities" | sed -n 's/.*) \([A-F0-9]\{40\}\) .*/\1/p' | head -1)"
    fi
fi
if [[ -z "$identity" ]]; then
    print -u2 "No persistent signing identity found. Set STING_SIGN_IDENTITY (or STING_ALLOW_ADHOC=1 for a disposable build)."
    [[ "${STING_ALLOW_ADHOC:-0}" == 1 ]] || exit 1
    identity="-"
fi
codesign --force --sign "$identity" --identifier run.lambda.sting.json-lsp "$app/Contents/MacOS/sting-json-lsp" >/dev/null
codesign --force --sign "$identity" --identifier run.lambda.sting.zen-lsp "$app/Contents/MacOS/zen-lsp" >/dev/null
if [[ -x "$app/Contents/MacOS/zen-compiler" ]]; then
    codesign --force --sign "$identity" --identifier run.lambda.sting.zen-compiler "$app/Contents/MacOS/zen-compiler" >/dev/null
fi
codesign --force --sign "$identity" --identifier run.lambda.sting.runtime "$app/Contents/MacOS/stingd" >/dev/null
codesign --force --sign "$identity" --identifier run.lambda.sting.diarize "$app/Contents/MacOS/sting-diarize" >/dev/null
codesign --force --sign "$identity" --entitlements config/Sting.entitlements "$app" >/dev/null
codesign --verify --strict "$app"
if [[ "${2:-}" == --verify-only ]]; then
    print "Verified $configuration app and helpers. Installation skipped."
    exit 0
fi
# A running parent must never launch helpers from a replacement bundle. Apart
# from mixing builds, that invalidates the code identity seen by microphone
# authorization. Quit through AppKit so pending documents and audio can close.
runningPattern="$(python3 -c 'import re,sys; print("^"+re.escape(sys.argv[1])+"$")' "$PWD/dist/Sting.app/Contents/MacOS/Sting")"
helpersPattern="$(python3 -c 'import re,sys; print("^"+re.escape(sys.argv[1])+"( --microphone-(engine-)?helper [0-9]+)?$")' "$PWD/dist/Sting.app/Contents/MacOS/Sting")"
# pgrep status 2 means inspection failed, not that Sting is absent.
# Never replace a running bundle when the sandbox hides its processes.
checkedRunning() {
    local probeStatus
    if pgrep -f "$1" >/dev/null; then
        print 1
    else
        probeStatus=$?
        if (( probeStatus == 1 )); then
            print 0
        else
            print -u2 'Cannot inspect running Sting processes. Kept the installed build unchanged.'
            return "$probeStatus"
        fi
    fi
}
if [[ -d "$PWD/dist/Sting.app" ]]; then
    running="$(checkedRunning "$runningPattern")"
    if [[ "$running" == 1 ]]; then
        print 'Closing the running Sting build before replacing it…'
        osascript - "$PWD/dist/Sting.app" <<'APPLESCRIPT'
    on run arguments
        tell application (item 1 of arguments) to quit
    end run
APPLESCRIPT
    fi
    for attempt in {1..200}; do
        running="$(checkedRunning "$helpersPattern")"
        if [[ "$running" == 0 ]]; then break; fi
        sleep 0.1
    done
    running="$(checkedRunning "$helpersPattern")"
    if [[ "$running" == 1 ]]; then
        print -u2 'Sting has not finished quitting. Kept the installed build unchanged; finish closing it and build again.'
        exit 1
    fi
fi
if [[ -d "$PWD/dist/Sting.app" ]]; then
    mv "$PWD/dist/Sting.app" "$stageRoot/previous.app"
fi
mv "$app" "$PWD/dist/Sting.app"
bundleCommitted=1
print "$PWD/dist/Sting.app"
