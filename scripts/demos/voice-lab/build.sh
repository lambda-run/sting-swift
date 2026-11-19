#!/bin/zsh
set -eu
cd "${0:A:h:h:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
app="$PWD/dist/Voice Lab.app"
build="$PWD/.build/voice-lab"
mkdir -p "$build" "$app/Contents/MacOS"
cp impl/swift/Sources/StingMicrophoneProtocol/include/{StingMicrophoneProtocol.h,module.modulemap} "$build/"
xcrun swiftc -O -swift-version 6 -parse-as-library -module-name StingSpeech \
    -I "$build" -emit-module -emit-library impl/swift/Sources/StingSpeech/*.swift \
    -emit-module-path "$build/StingSpeech.swiftmodule" \
    -Xlinker -install_name -Xlinker @rpath/libStingSpeech.dylib -o "$build/libStingSpeech.dylib"
xcrun swiftc -O -swift-version 6 -parse-as-library -target arm64-apple-macos26.0 \
    -I "$build" -L "$build" -lStingSpeech -Xlinker -rpath -Xlinker @executable_path \
    scripts/demos/voice-lab/*.swift -o "$app/Contents/MacOS/VoiceLab"
cp "$build/libStingSpeech.dylib" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>VoiceLab</string>
<key>CFBundleIdentifier</key><string>run.lambda.sting.voicelab</string>
<key>CFBundleName</key><string>Voice Lab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSMicrophoneUsageDescription</key><string>Compare local Apple and Parakeet transcription using the same microphone audio.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Compare Apple's local speech recognition with Parakeet.</string>
<key>NSHighResolutionCapable</key><true/>
<key>VoiceLabModelDirectory</key><string>$PWD/.models/parakeet-v3</string>
</dict></plist>
PLIST
identity="${STING_SIGN_IDENTITY:--}"
codesign --force --sign "$identity" "$app/Contents/MacOS/libStingSpeech.dylib"
codesign --force --sign "$identity" --entitlements config/Sting.entitlements "$app"
codesign --verify --strict "$app"
print "$app"
