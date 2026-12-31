#!/bin/sh
# Builds "build/Blood Drive.app" and its command line client, build/blood-drive. As an app, it holds its own Accessibility permission.
# An ad hoc signature changes with every build, and macOS then asks for the permission again.
set -eu
cd "$(dirname "$0")"
version=$(cat VERSION 2>/dev/null || true)
if ! printf '%s\n' "$version" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' || [ "$(printf '%s\n' "$version" | wc -l)" -ne 1 ]; then
  echo "The file VERSION is missing or wrong. It must hold one line such as 0.1.0." >&2; exit 1
fi
app="build/Blood Drive.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp design/brand/AppIcon.icns "$app/Resources/"
"$HOME/.blood/bin/blood" build blood_drive.main -o "$app/MacOS/blood_drive"
"$HOME/.blood/bin/blood" build client.main -o build/blood-drive
swiftc -O -target "$(uname -m)-apple-macos15.0" claude/main.swift -o "$app/MacOS/blood-drive-claude"
swiftc -O -target "$(uname -m)-apple-macos15.0" question/Keys.swift question/main.swift -o "$app/MacOS/blood-drive-question"
swiftc -O -target "$(uname -m)-apple-macos15.0" mac_things/main.swift -o "$app/MacOS/blood-drive-mac"
cat > "$app/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.blood-drive</string>
<key>CFBundleName</key><string>Blood Drive</string>
<key>CFBundleExecutable</key><string>blood_drive</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign "${SIGN_IDENTITY:--}" "$app/MacOS/blood-drive-claude"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app/MacOS/blood-drive-question"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app/MacOS/blood-drive-mac"
codesign --force --sign "${SIGN_IDENTITY:--}" "build/Blood Drive.app"
