#!/bin/sh
# Tests run.sh without the Accessibility permission. Fake apps stand in for Blood Drive.
# Then the built app, if there is one, must refuse bad arguments.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d "${TMPDIR:-/tmp}/blood-drive-test.XXXXXX")
trap 'rm -rf "$dir"' EXIT
failed=0

# check NAME WANTED_STATUS WANTED_TEXT COMMAND...
check() {
  name=$1; want=$2; text=$3; shift 3
  got=0; out=$("$@" 2>&1) || got=$?
  if [ "$got" = "$want" ] && printf '%s' "$out" | grep -qF -- "$text"; then echo "ok   $name"
  else echo "FAIL $name: wanted $want and '$text', got $got and '$out'"; failed=1; fi
}

# fake SCRIPT: makes an app that runs SCRIPT
fake() {
  c="$dir/build/Blood Drive.app/Contents"; rm -rf "$dir/build"; mkdir -p "$c/MacOS"
  cat > "$c/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.blood-drive-test</string>
<key>CFBundleExecutable</key><string>fake</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
  printf '#!/bin/sh\n%s\n' "$1" > "$c/MacOS/fake"; chmod +x "$c/MacOS/fake"
}
cp "$here/run.sh" "$dir/run.sh"

fake 'echo "got $*"; echo 0 > "$BLOOD_DRIVE_STATUS"'
check "success and arguments" 0 "got 42 press All Clear" "$dir/run.sh" 42 press "All Clear"
fake 'echo nope >&2; echo 1 > "$BLOOD_DRIVE_STATUS"'
check "failure" 1 "nope" "$dir/run.sh" 42
fake 'sleep 1; echo slow; echo 3 > "$BLOOD_DRIVE_STATUS"'
check "a slow app" 3 "slow" "$dir/run.sh"
fake 'sleep 1; exit 0'
check "no status is a failure" 70 "gave no result" "$dir/run.sh"
rm -rf "$dir/build"
check "no app is a failure" 70 "gave no result" "$dir/run.sh"

if [ -d "$here/build/Blood Drive.app" ]; then
  check "a process ID that is text" 2 "must be a positive number" "$here/run.sh" abc
  check "an unknown command" 2 "command is not known" "$here/run.sh" 42 click 5

  # The real program in an app with another identifier and a folder of its own, so it meets no other Blood Drive.
  # Without arguments, as after a double-click, it serves. Reading an app would leave a line in the action log.
  app="$dir/build/Blood Drive.app"
  fake "export BLOOD_DRIVE_DIR='$dir/home'; echo \"arguments: \$#\" > '$dir/args'; exec \"\$(dirname \"\$0\")/program\" \"\$@\""
  cp "$here/build/Blood Drive.app/Contents/MacOS/blood_drive" "$app/Contents/MacOS/program"
  # Its signature belongs to the other app.
  codesign --force --sign - "$app/Contents/MacOS/program" 2> /dev/null
  works() { BLOOD_DRIVE_DIR="$dir/home" "$here/build/blood-drive" ping && echo "it works"; }
  open -g "$app"
  tries=0
  while ! works > /dev/null 2>&1 && [ $tries -lt 200 ]; do sleep 0.05; tries=$((tries + 1)); done
  check "opened without arguments, it serves" 0 "it works" works
  check "macOS added no arguments" 0 "arguments: 0" cat "$dir/args"
  check "a second start leaves the first alone" 0 "already running" "$app/Contents/MacOS/fake"
  check "the first one still works" 0 "it works" works
  check "it read no app" 1 "No such file" ls "$dir/home/actions.jsonl"
  BLOOD_DRIVE_DIR="$dir/home" "$here/build/blood-drive" quit > /dev/null
fi

if [ -x "$here/build/fake_app" ]; then
  fake "export BLOOD_DRIVE_DIR='$dir/list' FAKE_LOG='$dir/log'; exec \"\$(dirname \"\$0\")/program\" \"\$@\""
  cp "$here/build/fake_app" "$dir/build/Blood Drive.app/Contents/MacOS/program"
  check "run.sh without arguments still lists" 0 "control 3" "$dir/run.sh"
fi
exit $failed
