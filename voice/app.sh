#!/bin/sh
# Builds "build/Blood Drive Voice.app". As an app, it has its own microphone permission.
# SIGN_IDENTITY names the signing certificate. Without one, macOS asks for the permission again after each build.
set -eu
cd "$(dirname "$0")"
version=$(cat ../VERSION 2>/dev/null || true)
if ! printf '%s\n' "$version" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' || [ "$(printf '%s\n' "$version" | wc -l)" -ne 1 ]; then
  echo "The file VERSION is missing or wrong. It must hold one line such as 0.1.0." >&2; exit 1
fi
# The one place for this name. Blood Drive refuses to act in the windows of the app with this name.
id="local.blood-drive.voice"
swift build -c release --build-system native
app="../build/Blood Drive Voice.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/BloodVoice .build/release/Fang "$app/Contents/MacOS/"
cp -R Sources/Fang/Art "$app/Contents/Resources/Art"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>Blood Drive Voice</string>
<key>CFBundleExecutable</key><string>BloodVoice</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Blood Drive listens only after you choose Start Talking, and until you stop it.</string>
</dict></plist>
P
rights="$(mktemp)"
trap 'rm -f "$rights"' EXIT
cat > "$rights" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>
P
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app/Contents/MacOS/Fang"
codesign --force --options runtime --entitlements "$rights" --sign "${SIGN_IDENTITY:--}" "$app"
