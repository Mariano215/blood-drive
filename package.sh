#!/bin/sh
# Makes the download: one "Blood Drive.app" with everything in it, and a disk image to drag it from. See `usage`.
set -eu

usage() {
  cat <<'P'
usage: ./package.sh             Builds the app and Blood-Drive-VERSION.dmg in build/download. Sends nothing.
       ./package.sh appcast     Makes appcast.xml, the signed list that the update button reads.
           --account NAME       The account of the update key in the keychain. Without it: blood-drive.
           --key-file FILE      Takes the update key from a file instead. For tests.
           --not-notarized      Goes on with a disk image that Apple did not check. For tests.
       ./package.sh notarize --send-to-apple --keychain-profile NAME
                                Sends the app and the disk image to Apple, waits, and adds Apple's answer to both.
       ./package.sh staple --send-to-apple --keychain-profile NAME
                                Adds the answer to the disk image again, if only that last step failed.
P
  cat <<'P'

SIGN_IDENTITY is the SHA-1 or the name of the signing certificate. Without one, the app works only on this Mac.
UPDATE_KEY is the public half of the update key. Without it, the app can't update itself.
P
}

# The one place for the name of the downloaded app. control/permission.blood must know it too. A change after the
# first release takes the permissions of every person away, and their app refuses the update.
id=${BLOOD_DRIVE_ID:-io.github.mariano215.blood-drive}
# Where the releases are.
releases=${BLOOD_DRIVE_RELEASES:-https://github.com/Mariano215/blood-drive/releases}

fail() { echo "$*" >&2; exit 1; }

cd "$(dirname "$0")"
version=$(cat VERSION)
printf '%s\n' "$version" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' || fail "The file VERSION must hold one line such as 0.1.0."
out=${BLOOD_DRIVE_PACKAGE:-build/download}
app="$out/Blood Drive.app"
voice="$app/Contents/Helpers/Blood Drive Voice.app"
image="$out/Blood-Drive-$version.dmg"
sign=${SIGN_IDENTITY:--}
packages=voice/.build/checkouts
sparkle=voice/.build/artifacts/sparkle/Sparkle

step=${1:-build}
[ $# = 0 ] || shift
send=no profile="" account=blood-drive key="" checked=yes
while [ $# -gt 0 ]; do
  case "$1" in
    --send-to-apple) send=yes ;;
    --keychain-profile) profile=${2:?$1 needs a name}; shift ;;
    --account) account=${2:?$1 needs a name}; shift ;;
    --key-file) key=${2:?$1 needs a file}; shift ;;
    --not-notarized) checked=no ;;
    *) usage >&2; exit 2 ;;
  esac
  shift
done

# Signs one part. Apple's check needs the time stamp, which comes from Apple, so an ad hoc signature has none.
seal() {
  if [ "$sign" = - ]; then codesign --force --options runtime --sign - "$@"
  else codesign --force --options runtime --timestamp --sign "$sign" "$@"; fi
}

make_image() {
  rm -rf "$out/image" "$image"
  mkdir "$out/image"
  ditto "$app" "$out/image/Blood Drive.app"
  ln -s /Applications "$out/image/Applications"
  hdiutil create -quiet -srcfolder "$out/image" -volname "Blood Drive" -fs HFS+ -format ULMO "$image"
  rm -rf "$out/image"
  [ "$sign" = - ] || codesign --force --timestamp --sign "$sign" "$image"
}

# The license texts of everything that is in the app. An unknown part or a missing text stops the script.
licenses() {
  files="LICENSE $sparkle/LICENSE"
  blood=$HOME/.blood/default
  for name in LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt; do files="$files $blood/$name"; done
  list=voice/.build/release/BloodVoice.product/Objects.LinkFileList
  [ -s "$list" ] || fail "$list is missing."
  for part in $(tr ' ' '\n' < "$list" | sed -nE 's#.*/([^/]+)\.build/.*#\1#p' | sort -u); do
    case "$part" in
      BloodVoice|Packaged|Updating|InnerFiles) continue ;;
      AudioCommon|KokoroTTS|MLXCommon|ParakeetStreamingASR|SpeechRuntime|SpeechVAD) more="speech-swift/LICENSE speech-swift/ThirdPartyNotices/*" ;;
      PocketTTS) more="speech-swift/Sources/PocketTTS/THIRD_PARTY_NOTICES.md speech-swift/Sources/PocketTTS/Apache-2.0.txt" ;;
      Cmlx) c=mlx-swift/Source/Cmlx
        more="$c/mlx/LICENSE $c/mlx/ACKNOWLEDGMENTS.md $c/mlx/mlx/3rdparty/pocketfft.h $c/mlx-c/LICENSE $c/fmt/LICENSE $c/json/LICENSE.MIT $c/metal-cpp/LICENSE.txt" ;;
      MLX|MLXFFT|MLXFast|MLXNN) more="mlx-swift/LICENSE" ;;
      ComplexModule|Numerics|RealModule|_NumericsShims) more="swift-numerics/LICENSE.txt" ;;
      Crypto) more="swift-crypto/LICENSE.txt swift-crypto/NOTICE.txt" ;;
      EventSource) more="eventsource/LICENSE.md" ;;
      Hub) more="swift-transformers/LICENSE" ;;
      HuggingFace) more="swift-huggingface/LICENSE" ;;
      InternalCollectionsUtilities|OrderedCollections) more="swift-collections/LICENSE.txt" ;;
      Jinja) more="swift-jinja/LICENSE" ;;
      yyjson) more="yyjson/LICENSE" ;;
      *) fail "The voice app has a new part, $part. Add its license to package.sh." ;;
    esac
    for file in $more; do files="$files $packages/$file"; done
  done
  echo "Blood Drive $version contains the work of others. These are their licenses and notices, after its own."
  for file in $(printf '%s\n' $files | awk '!seen[$0]++'); do
    [ -s "$file" ] || fail "The license $file is missing."
    title=${file#"$packages/"} title=${title#voice/.build/artifacts/sparkle/}
    printf '\n\n======== %s ========\n\n' "$(printf %s "$title" | sed "s#^$blood/#Blood/#")"
    # This one is in a comment at the start of the code.
    case "$file" in *.h) sed '/\*\//q' "$file" ;; *) cat "$file" ;; esac
  done
}

build() {
  grep -q "OWN_IDS.*[\",]$id[\",]" control/permission.blood || fail "control/permission.blood does not know the name $id. Blood Drive could then act in its own windows."
  # The log of everything that was heard and done is for test copies only.
  case "$id" in local.blood-drive*) ;; *)
    ! grep -q 'DEBUG_LOG: bool = true' control/debug.blood && ! grep -q 'static let on = true' voice/Sources/BloodVoice/DebugLog.swift || fail "The debug log is on. A public app must never have it." ;;
  esac
  update_key=${UPDATE_KEY:-}
  [ -n "$update_key" ] || [ "$sign" = - ] || fail "UPDATE_KEY is missing. People could never update this app."
  ./build.sh
  voice/app.sh
  rm -rf "$out"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
  cp voice/.build/release/Launcher "$app/Contents/MacOS/Blood Drive"
  cp "build/Blood Drive.app/Contents/MacOS/blood_drive" "build/Blood Drive.app/Contents/MacOS/blood-drive-claude" "build/Blood Drive.app/Contents/MacOS/blood-drive-question" "build/Blood Drive.app/Contents/MacOS/blood-drive-mac" build/blood-drive "$app/Contents/Helpers/"
  cp design/brand/AppIcon.icns "$app/Contents/Resources/"
  ditto "build/Blood Drive Voice.app" "$voice"
  # The words that the voices for French, Hindi and Portuguese know.
  ditto voice/.build/release/Qwen3Speech_KokoroTTS.bundle "$voice/Contents/Resources/Qwen3Speech_KokoroTTS.bundle"
  chmod -R u+w "$voice"
  # A part of Swift that macOS 15 does not have.
  ditto "$(dirname "$(xcrun --find swift)")/../lib/swift-6.2/macosx/libswiftCompatibilitySpan.dylib" "$voice/Contents/Frameworks/libswiftCompatibilitySpan.dylib"
  licenses > "$app/Contents/Resources/Licenses.txt"
  plutil -replace CFBundleIdentifier -string "$id.voice" "$voice/Contents/Info.plist"
  # Questions of macOS and messages show this name and icon.
  plutil -replace CFBundleName -string "Blood Drive" "$voice/Contents/Info.plist"
  plutil -insert CFBundleIconFile -string AppIcon "$voice/Contents/Info.plist"
  cp design/brand/AppIcon.icns "$voice/Contents/Resources/"
  # Sparkle reads these. Nothing is looked for or installed before a click, and each list and download needs a
  # signature. SUSignedFeedFailureExpirationInterval 0: without it, Sparkle takes a list with a wrong signature after 20 days.
  cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>Blood Drive</string>
<key>CFBundleExecutable</key><string>Blood Drive</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>$(plutil -extract NSMicrophoneUsageDescription raw "$voice/Contents/Info.plist")</string>
<key>SUFeedURL</key><string>$releases/latest/download/appcast.xml</string>
<key>SUPublicEDKey</key><string>$update_key</string>
<key>SURequireSignedFeed</key><true/>
<key>SUSignedFeedFailureExpirationInterval</key><integer>0</integer>
<key>SUVerifyUpdateBeforeExtraction</key><true/>
<key>SURequireFeedBundleIdentifier</key><true/>
<key>SURelaunchHostBundle</key><true/>
<key>SUAllowsPackageUpdates</key><false/>
<key>SUEnableAutomaticChecks</key><false/>
<key>SUAllowsAutomaticUpdates</key><false/>
</dict></plist>
P
  [ -n "$update_key" ] || plutil -remove SUPublicEDKey "$app/Contents/Info.plist"

  # The compiler writes the folders of this Mac into the programs, and a download must not tell them. The rest of them are in texts
  # of the libraries, for errors. There, a name of the same length takes their place, so nothing in the file moves.
  for file in "$app/Contents/MacOS/Blood Drive" "$voice/Contents/MacOS/BloodVoice" "$voice/Contents/MacOS/Fang"; do
    xcrun strip -S "$file" 2> /dev/null
    HERE=$(pwd -P) perl -0777 -pi -e 'BEGIN { $here = $ENV{HERE}; $there = substr("/build" . "/" x length $here, 0, length $here) } s/\Q$here\E/$there/g' "$file"
  done
  for place in "$(pwd -P)" "$HOME"; do
    ! LC_ALL=C grep -rqaF "$place/" "$app" || fail "The app holds the name of a folder of this Mac: $(LC_ALL=C grep -rlaF "$place/" "$app")"
  done

  # Every program must start on macOS 15, and look for its parts only in macOS and in the app.
  find "$app" -type f -perm +111 | while IFS= read -r file; do
    vtool -arch arm64 -show-build "$file" | awk '$1 == "minos" && $2 > 15 { bad = 1 } END { exit bad }' || fail "$file needs a newer macOS than 15."
    otool -l "$file" | awk '$1 == "path" && $2 ~ /^\/Applications/ { print $2 }' | sort -u | while IFS= read -r path; do
      install_name_tool -delete_rpath "$path" "$file" 2>/dev/null
    done
  done

  # From the inside out. Each signature covers the ones inside it.
  inner="$voice/Contents/Frameworks"
  seal "$inner/Sparkle.framework/Versions/B/Autoupdate"
  seal "$inner/Sparkle.framework/Versions/B/Updater.app"
  seal "$inner/Sparkle.framework"
  seal "$inner/libswiftCompatibilitySpan.dylib"
  seal --identifier "$id.voice.fang" "$voice/Contents/MacOS/Fang"
  seal --preserve-metadata=entitlements "$voice"
  seal --identifier "$id.claude" "$app/Contents/Helpers/blood-drive-claude"
  seal --identifier "$id.question" "$app/Contents/Helpers/blood-drive-question"
  seal --identifier "$id.mac" "$app/Contents/Helpers/blood-drive-mac"
  seal --identifier "$id.command" "$app/Contents/Helpers/blood-drive"
  seal --identifier "$id.background" "$app/Contents/Helpers/blood_drive"
  # macOS counts the voice app as a part of this one. Without the same right here, it refuses the microphone and never asks.
  plutil -create xml1 "$out/rights.plist"
  plutil -insert 'com\.apple\.security\.device\.audio-input' -bool true "$out/rights.plist"
  seal --entitlements "$out/rights.plist" "$app"
  rm "$out/rights.plist"
  codesign --verify --strict --deep "$app"
  for part in "$app" "$voice"; do
    codesign -d --entitlements - --xml "$part" 2>/dev/null | grep -q com.apple.security.device.audio-input &&
      plutil -extract NSMicrophoneUsageDescription raw "$part/Contents/Info.plist" > /dev/null || fail "macOS would refuse the microphone to $part without a question."
  done
  "$voice/Contents/MacOS/BloodVoice" parts
  make_image
  du -sh "$app" "$image"
  [ -n "$update_key" ] || echo "UPDATE_KEY is not set, so this app can't update itself."
}

# For the steps that send something to Apple.
may_send() {
  [ "$send" = yes ] && [ -n "$profile" ] || fail "This sends the app to Apple. It needs --send-to-apple and --keychain-profile NAME."
  codesign -dvv "$app" 2>&1 | grep -q '^Authority=Developer ID Application' || fail "Apple checks only an app with a Developer ID signature. Build it with SIGN_IDENTITY first."
}

notarize() {
  may_send
  # The app first, so that it carries Apple's answer in it and also starts without the internet.
  rm -f "$out/app.zip"
  ditto -c -k --keepParent "$app" "$out/app.zip"
  xcrun notarytool submit "$out/app.zip" --keychain-profile "$profile" --wait --timeout 1h
  rm "$out/app.zip"
  xcrun stapler staple "$app"
  # The certificate of the app, by its SHA-1: an old and a new certificate can have the same name.
  codesign -d --extract-certificates="$out/certificate" "$app" 2> /dev/null
  sign=$(shasum "$out/certificate0" | cut -d ' ' -f 1 | tr a-f A-F)
  rm "$out"/certificate[0-9]
  make_image
  xcrun notarytool submit "$image" --keychain-profile "$profile" --wait --timeout 1h
  staple
}

staple() {
  may_send
  xcrun stapler staple "$image"
  xcrun stapler validate "$app"
  spctl --assess --type open --context context:primary-signature -v "$image"
}

appcast() {
  [ -f "$image" ] || fail "$image is missing. Run ./package.sh first."
  [ "$checked" = no ] || xcrun stapler validate -q "$image" || fail "Apple did not check $image yet. Run ./package.sh notarize first."
  public=$(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist") || fail "This app has no update key."
  name=$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")
  [ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" = "$version" ] || fail "The app is not version $version."
  signer() { if [ -n "$key" ]; then "$sparkle/bin/sign_update" --ed-key-file "$key" "$@"; else "$sparkle/bin/sign_update" --account "$account" "$@"; fi; }
  signature=$(signer -p "$image")
  # An app refuses every update that another key signed, so look now and not after the release.
  swift - "$public" "$signature" "$image" <<'P' || fail "The update key does not fit this app. Its people could not install the update."
import CryptoKit
import Foundation
let words = CommandLine.arguments
let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: words[1])!)
exit(key.isValidSignature(Data(base64Encoded: words[2])!, for: try Data(contentsOf: URL(fileURLWithPath: words[3]))) ? 0 : 1)
P
  cat > "$out/appcast.xml" <<P
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
<title>Blood Drive</title>
<sparkle:bundleIdentifier>$name</sparkle:bundleIdentifier>
<item>
<title>Blood Drive $version</title>
<link>$releases/tag/v$version</link>
<pubDate>$(LC_ALL=C date -R)</pubDate>
<sparkle:version>$version</sparkle:version>
<sparkle:shortVersionString>$version</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
<enclosure url="$releases/download/v$version/Blood-Drive-$version.dmg" length="$(stat -f %z "$image")" type="application/octet-stream" sparkle:edSignature="$signature"/>
</item>
</channel>
</rss>
P
  signer "$out/appcast.xml"
  signer --verify "$out/appcast.xml"
  echo "$out/appcast.xml"
}

case "$step" in
  build|appcast|notarize|staple) "$step" ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
