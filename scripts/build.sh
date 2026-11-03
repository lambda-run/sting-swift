#!/bin/zsh
set -eu
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
configuration="${1:-debug}"
swift build --disable-sandbox --manifest-cache local -c "$configuration"
bin="$(swift build --disable-sandbox --manifest-cache local -c "$configuration" --show-bin-path)"
mkdir -p "$PWD/dist"
stageRoot="$(mktemp -d "$PWD/dist/.build-XXXXXX")"
trap 'rm -rf "$stageRoot"' EXIT
app="$stageRoot/Sting.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Sting" "$app/Contents/MacOS/Sting"
cp "$bin/stingd" "$app/Contents/MacOS/stingd"
cp assets/brand/sting-mark-white.png "$app/Contents/Resources/StingAvatar.png"
cp assets/brand/sting-mark-blue.png "$app/Contents/Resources/StingAvatarAttention.png"
cp assets/brand/sting-inscription-line.png "$app/Contents/Resources/StingInscription.png"
cp assets/brand/Tengwar-Ariador-LICENSE.txt "$app/Contents/Resources/Tengwar-Ariador-LICENSE.txt"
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
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>run.lambda.sting.open</string>
<key>CFBundleURLSchemes</key><array><string>sting</string></array>
</dict></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSDesktopFolderUsageDescription</key><string>Sting accesses projects you select on your Desktop.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Sting reads and edits documents you select.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Sting opens files you select from Downloads.</string>
<key>NSMicrophoneUsageDescription</key><string>Sting records your voice while you hold Control and Option, then transcribes it locally into a draft.</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
# Keep the same identity across rebuilds: Keychain and microphone grants follow it.
identity="${STING_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identity="$(security find-identity -v -p codesigning | sed -n 's/.*) \([A-F0-9]\{40\}\) .*/\1/p' | head -1)"
fi
if [[ -z "$identity" ]]; then
    print -u2 "No persistent signing identity found. Set STING_SIGN_IDENTITY (or STING_ALLOW_ADHOC=1 for a disposable build)."
    [[ "${STING_ALLOW_ADHOC:-0}" == 1 ]] || exit 1
    identity="-"
fi
codesign --force --sign "$identity" --identifier run.lambda.sting.runtime "$app/Contents/MacOS/stingd" >/dev/null
codesign --force --sign "$identity" --entitlements config/Sting.entitlements "$app" >/dev/null
codesign --verify --strict "$app"
if [[ -d "$PWD/dist/Sting.app" ]]; then
    mv "$PWD/dist/Sting.app" "$stageRoot/previous.app"
fi
mv "$app" "$PWD/dist/Sting.app"
print "$PWD/dist/Sting.app"
