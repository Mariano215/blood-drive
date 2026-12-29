#!/bin/sh
# Installs or updates Blood Drive from this folder. Run it again after you get new code.
# It builds first. Then it replaces the installed copy, and puts the old one back if the new one does not start.
# It downloads only after a yes, never uses sudo, and never changes a permission. The options are in `usage` below.
set -eu

usage() {
  cat <<'P'
usage: ./install.sh [OPTION...]
  --check            Only look at what is there and what is missing. Changes nothing.
  --voice            Build the voice app too. It downloads its source packages from github.com, about 480 MB.
  --no-voice         Leave the voice app out. An installed one stays as it is.
  --install-blood    Download the Blood compiler from blood-lang.org if it is missing, about 140 MB.
  --get-model        Download the AI model gemma4:e4b-mlx with Ollama if it is missing, about 9.5 GB.
  --start-at-login   Start Blood Drive when you log in.
  --uninstall        Remove what this script installed. Your settings and records stay.
  --yes              With --uninstall: do not ask.
In a terminal, it asks about each download. Without a terminal it never asks: it leaves out what has no option.
BLOOD_DRIVE_INSTALL_DIR names another folder than "/Applications/Blood Drive".
P
}

check=no voice=ask blood=ask model=ask login=ask uninstall=no sure=no
for option in "$@"; do
  case "$option" in
    --check) check=yes ;;
    --voice) voice=yes ;;
    --no-voice) voice=no ;;
    --install-blood) blood=yes ;;
    --get-model) model=yes ;;
    --start-at-login) login=yes ;;
    --uninstall) uninstall=yes ;;
    --yes) sure=yes ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $option" >&2; usage >&2; exit 2 ;;
  esac
done

here=$(cd "$(dirname "$0")" && pwd -P)
target=${BLOOD_DRIVE_INSTALL_DIR:-/Applications/Blood Drive}
case "$target" in /*) ;; *) echo "BLOOD_DRIVE_INSTALL_DIR must start with a slash." >&2; exit 2 ;; esac
app="Blood Drive.app" voice_app="Blood Drive Voice.app" command="blood-drive"
new="$target/New version" old="$target/Previous version"
link="$HOME/.local/bin/blood-drive"
agent="$HOME/Library/LaunchAgents/local.blood-drive.start.plist"
rc="${ZDOTDIR:-$HOME}/.zshrc"
case "${SHELL:-/bin/zsh}" in */bash) rc="$HOME/.bash_profile" ;; esac
block_start="# >>> Blood Drive >>>" block_end="# <<< Blood Drive <<<"
model_name="gemma4:e4b-mlx"
version=$(cat "$here/VERSION" 2>/dev/null || true)
blood_version=$(sed -n 's/.*toolchain: "\(.*\)".*/\1/p' "$here/workspace.blood")

say() { printf '%s\n' "$*"; }
die() { printf '%s\n' "$*" >&2; exit 1; }
terminal() { [ -t 0 ] && [ -t 1 ]; }
# ask QUESTION: true only after a typed yes.
ask() { printf '%s [y/N] ' "$1"; read -r answer || answer=no; case "$answer" in y|Y|yes|Yes|YES) return 0 ;; esac; return 1; }

# The process IDs of programs that run from these folders, and no others.
running() {
  ps -axww -o pid=,comm= | while read -r pid program; do
    for folder in "$@"; do case "$program" in "$folder/"*) echo "$pid" ;; esac; done
  done
}

# quit FOLDER...: ends the programs that run from there and waits until they are gone.
quit() {
  for pid in $(running "$@"); do kill "$pid" 2>/dev/null || true; done
  tries=0
  while [ -n "$(running "$@")" ]; do
    [ $tries -lt 100 ] || return 1
    sleep 0.1; tries=$((tries + 1))
  done
}

answers() { "$1/$command" ping > /dev/null 2>&1; }

# start FOLDER: opens the app there and waits until it answers.
start() {
  open -g "$1/$app" || return 1
  tries=0
  while ! answers "$1"; do
    [ $tries -lt 100 ] || return 1
    sleep 0.1; tries=$((tries + 1))
  done
}

# Puts back what "Previous version" holds. The file `items` in it names what was about to be replaced.
restore() {
  while IFS= read -r item; do
    if [ -e "$old/$item" ]; then rm -rf "${target:?}/$item"; mv "$old/$item" "$target/$item"
    # No old one: a new one that is in its place already goes away.
    elif [ ! -e "$new/$item" ] && ! grep -qxF "$item" "$old/kept"; then rm -rf "${target:?}/$item"; fi
  done < "$old/items"
  rm -rf "$old" "$new"
}

code_of() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
# What macOS uses to know an app again.
rule_of() { codesign -d -r- "$1" 2>/dev/null; }

if [ "$uninstall" = yes ]; then
  say "This removes the apps and the command in \"$target\", the link $link, the start at login, and the Blood Drive block in $rc."
  if [ "$sure" != yes ]; then
    terminal || die "Nothing was removed. To go on without a question: ./install.sh --uninstall --yes"
    ask "Remove them?" || { say "Nothing was removed."; exit 0; }
  fi
  if [ -d "$target" ]; then
    target=$(cd "$target" && pwd -P)
    quit "$target/$app" "$target/$voice_app" || die "Blood Drive did not quit. Nothing was removed."
    rm -rf "${target:?}/$app" "${target:?}/$voice_app" "${target:?}/$command" "$target/New version" "$target/Previous version"
    rmdir "$target" 2>/dev/null || say "Other files are in \"$target\", so that folder stays."
  fi
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$target/$command" ]; then rm "$link"; fi
  if [ -f "$agent" ]; then
    launchctl bootout "gui/$(id -u)/local.blood-drive.start" 2>/dev/null || true
    rm "$agent"
  fi
  if [ -f "$rc" ] && grep -qxF "$block_start" "$rc" && grep -qxF "$block_end" "$rc"; then
    text=$(mktemp); awk -v a="$block_start" -v b="$block_end" '$0 == a {skip = 1} !skip {print} $0 == b {skip = 0}' "$rc" > "$text"
    cat "$text" > "$rc"; rm "$text"
  fi
  say "Blood Drive is removed. These stay:"
  say "- Settings and records: $HOME/Library/Application Support/Blood Drive"
  say "- API keys that you added to the Keychain: blood-drive-gemini and blood-drive-anthropic"
  say "- The entries for Blood Drive in System Settings, under Privacy & Security. Remove them there."
  say "- Blood in $HOME/.blood, Ollama and its models, and this folder"
  exit 0
fi

# 1. Look, and change nothing.
missing=""
need() { missing=yes; say "MISSING  $1"; say "         $2"; }
have() { say "ok       $1"; }
note() { say "note     $1"; say "         $2"; }

if [ -e "$target/$app" ]; then
  before=$(plutil -extract CFBundleShortVersionString raw "$target/$app/Contents/Info.plist" 2>/dev/null) || before="an older version"
  say "Updating $before to $version in \"$target\"."
else say "Installing $version in \"$target\"."; fi
mac=$(sw_vers -productVersion)
major=${mac%%.*}; rest=${mac#*.}; minor=${rest%%.*}; [ "$rest" != "$mac" ] || minor=0
if [ "$major" -ge 15 ]; then have "macOS $mac"; else need "macOS 15 or later. This Mac has $mac." "Update macOS in System Settings, under General, Software Update."; fi
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then have "Apple silicon"; else need "Apple silicon. This Mac has an Intel chip." "Blood Drive does not run on it."; fi
if xcode-select -p > /dev/null 2>&1; then have "Xcode Command Line Tools"; else need "Xcode Command Line Tools, to build Blood Drive." "Run: xcode-select --install"; fi

blood_ready() { [ -x "$HOME/.blood/bin/blood" ] && [ -x "$HOME/.blood/toolchains/v$blood_version/blood" ]; }
if blood_ready; then have "Blood $blood_version"
elif [ "$blood" = yes ] || { [ "$check" = no ] && terminal; }; then note "Blood $blood_version, the compiler, is missing." "It comes from https://blood-lang.org/install.sh, about 140 MB."
else need "Blood $blood_version, the compiler. It comes from https://blood-lang.org/install.sh, about 140 MB." "Run: ./install.sh --install-blood"; fi

place="$target"
while [ ! -e "$place" ]; do place=$(dirname "$place"); done
if [ -d "$place" ] && [ -w "$place" ]; then have "The folder can be written"; else need "Permission to write in \"$place\"." "Use an administrator account, or set BLOOD_DRIVE_INSTALL_DIR to a folder of your own, such as \"$HOME/Applications/Blood Drive\"."; fi

xcode=""
for place in "${DEVELOPER_DIR:-/Applications/Xcode.app}" "$(xcode-select -p 2>/dev/null || true)"; do
  if [ -z "$xcode" ] && [ -d "$place" ] && DEVELOPER_DIR="$place" xcodebuild -version > /dev/null 2>&1; then xcode=$place; fi
done
packages=no; [ ! -d "$here/voice/.build/checkouts" ] || packages=yes
if [ "$voice" = no ]; then :
elif [ -z "$xcode" ] || ! DEVELOPER_DIR="$xcode" xcodebuild -license check > /dev/null 2>&1; then
  what="the voice app needs Xcode, opened once and with its license accepted."; how="Get it at https://apps.apple.com/app/xcode/id497799835, then run: ./install.sh --voice"
  if [ "$voice" = yes ]; then need "Xcode: $what" "$how"; else note "No voice: $what" "$how"; voice=no; fi
else
  have "Xcode, for the voice app"
  if [ "$voice" = ask ] && [ $packages = yes ]; then voice=yes; fi
  if [ "$voice" = ask ] && { [ "$check" = yes ] || ! terminal; }; then
    note "The voice app is left out. It needs source packages from github.com, about 480 MB." "Run: ./install.sh --voice"; voice=no
  fi
fi

if ! command -v ollama > /dev/null 2>&1; then
  note "Ollama is missing. Plain English requests and local voice need it, single commands do not." "Get it at https://ollama.com and open it once. Then run: ./install.sh --get-model"; model=no
elif ! models=$(ollama list 2>/dev/null); then
  note "Ollama does not run. Plain English requests and local voice need it." "Open the Ollama app, then run this again."; model=no
elif printf '%s\n' "$models" | awk '{print $1}' | grep -qxF "$model_name"; then have "The AI model $model_name"; model=no
else
  note "The AI model $model_name is missing. Plain English requests and local voice need it." "It comes from ollama.com, about 9.5 GB. Run: ollama pull $model_name"
fi

if [ -n "$missing" ]; then say ""; die "Nothing was changed. Get what is missing, then run this again."; fi
if [ "$check" = yes ]; then say ""; say "Nothing was changed. Blood Drive can be installed: ./install.sh"; exit 0; fi

# 2. The questions, all before the long work.
if ! blood_ready; then
  [ "$blood" = yes ] || ask "Download Blood $blood_version from blood-lang.org, about 140 MB, and run its installer?" || die "Blood Drive can't be built without it. Nothing was changed."
fi
if [ "$voice" = ask ]; then ask "Build the voice app too? It downloads source packages from github.com, about 480 MB." && voice=yes || voice=no; fi
if [ "$model" = ask ]; then if terminal && ask "Download the AI model $model_name from ollama.com, about 9.5 GB?"; then model=yes; else model=no; fi; fi
if [ "$login" = ask ]; then
  if [ -f "$agent" ]; then login=yes
  elif terminal && ask "Start Blood Drive when you log in?"; then login=yes
  else login=no; fi
fi

if ! blood_ready; then
  installer=$(mktemp)
  curl -fsSL https://blood-lang.org/install.sh -o "$installer" && sh "$installer" --version "$blood_version" || { rm -f "$installer"; die "Blood could not be installed. Blood Drive was not changed."; }
  rm -f "$installer"
  blood_ready || die "Blood is still missing in $HOME/.blood. Blood Drive was not changed."
fi

# 3. Build. The installed copy still works.
mkdir -p "$here/build"
log="$here/build/install.log"
build() {
  say "Building $1 ..."
  shift
  "$@" > "$log" 2>&1 || { tail -20 "$log" >&2; die "The build failed. All of it is in $log. The installed copy was not changed."; }
}
build "Blood Drive" "$here/build.sh"
[ "$voice" = no ] || build "the voice app, which takes some minutes the first time" env DEVELOPER_DIR="$xcode" "$here/voice/app.sh"

# 4. Replace only what is new.
mkdir -p "$target" || die "\"$target\" can't be made. Nothing was changed."
target=$(cd "$target" && pwd -P); new="$target/New version" old="$target/Previous version"
if [ -f "$old/items" ]; then say "An earlier run was stopped halfway. The version from before it is put back first."; restore; fi
rm -rf "$new" "$old"

items="" app_changed=no app_known=yes
for item in "$app" "$command" "$voice_app"; do
  [ "$item" != "$voice_app" ] || [ "$voice" = yes ] || continue
  if [ "$item" = "$command" ]; then cmp -s "$here/build/$item" "$target/$item" && continue
  elif [ -e "$target/$item" ] && [ -n "$(code_of "$here/build/$item")" ] && [ "$(code_of "$here/build/$item")" = "$(code_of "$target/$item")" ] && codesign --verify --strict "$target/$item" 2>/dev/null; then
    say "$item is the same as the installed one, so that stays, with its permissions."; continue
  elif [ -e "$target/$item" ] && [ "$(rule_of "$here/build/$item")" != "$(rule_of "$target/$item")" ]; then
    say "$item has a new signature, so macOS sees a new app."
    if [ "$item" = "$app" ]; then app_known=no; else say "macOS will ask for the microphone again."; fi
  fi
  [ "$item" != "$app" ] || { app_changed=yes; [ -e "$target/$item" ] || app_known=no; }
  items="$items$item
"
done
[ $app_changed = no ] || [ $app_known = yes ] || [ ! -e "$target/$app" ] || say "You must give Blood Drive its permission again. The last lines say how."

ran=no voice_ran=no
[ -z "$(running "$target/$app" "$here/build/$app")" ] || ran=yes
[ -z "$(running "$target/$voice_app" "$here/build/$voice_app")" ] || voice_ran=yes

# Puts everything back after a failure or a stop.
undo() {
  code=$?
  trap - EXIT INT TERM HUP
  [ $code != 0 ] || code=1
  say "The new version was not installed." >&2
  if [ -f "$old/items" ]; then quit "$target/$app" "$target/$voice_app" || true; restore; else rm -rf "$new" "$old"; fi
  if [ -e "$target/$app" ]; then
    say "The version from before is in its place." >&2
    if [ $ran = yes ] && ! answers "$target"; then if start "$target"; then say "It runs again." >&2; else say "It did not start. Open \"$target/$app\"." >&2; fi; fi
    if [ $voice_ran = yes ] && [ -z "$(running "$target/$voice_app")" ] && [ -e "$target/$voice_app" ]; then open "$target/$voice_app" || true; fi
  else rmdir "$target" 2>/dev/null || true; fi
  exit $code
}
trap undo EXIT
trap 'exit 130' INT TERM HUP

if [ -n "$items" ]; then
  mkdir "$new"
  printf '%s' "$items" | while IFS= read -r item; do
    if [ "$item" = "$command" ]; then cp "$here/build/$item" "$new/$item"
    else ditto "$here/build/$item" "$new/$item" && codesign --verify --strict "$new/$item"; fi || exit 1
  done || die "The copy failed."
  if [ $ran = yes ] || [ $voice_ran = yes ]; then say "Quitting Blood Drive, to replace it."; fi
  quit "$target/$app" "$target/$voice_app" "$here/build/$app" "$here/build/$voice_app" || die "Blood Drive did not quit."
  if answers "$here/build"; then die "Another copy of Blood Drive runs from a different folder. Quit it with: \"$here/build/$command\" quit. Then run this again."; fi
  mkdir "$old"
  # Names that are there now but have no old copy yet. `restore` must not remove them.
  printf '%s' "$items" | while IFS= read -r item; do [ ! -e "$target/$item" ] || printf '%s\n' "$item"; done > "$old/kept"
  printf '%s' "$items" > "$old/list"; mv "$old/list" "$old/items"
  printf '%s' "$items" | while IFS= read -r item; do
    if [ -e "$target/$item" ]; then mv "$target/$item" "$old/$item" || exit 1; fi
    mv "$new/$item" "$target/$item" || exit 1
  done || die "The new files could not be put in place."
fi
if ! answers "$target"; then start "$target" || die "The new version does not start."; fi
trap - EXIT INT TERM HUP
rm -rf "$old" "$new"
say "Blood Drive $version is installed in \"$target\" and runs."
if [ $voice_ran = yes ] && [ -z "$(running "$target/$voice_app")" ] && [ -e "$target/$voice_app" ]; then open "$target/$voice_app" || true; fi

[ "$voice" = no ] || say "Keep this folder if you use local voice in Italian, French, Spanish, Portuguese or Hindi: the voice app reads files from it."

# 5. The command.
if [ -e "$link" ] && [ ! -L "$link" ]; then say "$link is another file, so it stays. Use the full path instead: \"$target/$command\""
else mkdir -p "$(dirname "$link")"; ln -sfn "$target/$command" "$link"; fi
broken='alias blood-drive="/Applications/Blood Drive/blood-drive"'
if [ -f "$rc" ] && grep -qxF "$broken" "$rc"; then
  text=$(mktemp)
  BROKEN=$broken awk '$0 == ENVIRON["BROKEN"] {print "alias blood-drive='\''\"/Applications/Blood Drive/blood-drive\"'\''"; next} {print}' "$rc" > "$text"
  cat "$text" > "$rc"; rm "$text"
  say "Corrected one line in $rc: the blood-drive alias was broken by the space in its path."
fi
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *)
  if ! { [ -f "$rc" ] && grep -qxF "$block_start" "$rc"; }; then
    [ ! -s "$rc" ] || [ -z "$(tail -c 1 "$rc")" ] || echo >> "$rc"
    printf '%s\n' "$block_start" 'export PATH="$HOME/.local/bin:$PATH"' "$block_end" >> "$rc"
    say "Added $HOME/.local/bin to the path in $rc. Open a new Terminal window to use: blood-drive"
  fi ;;
esac

# 6. Start at login. It counts from the next login on.
if [ $login = yes ]; then
  mkdir -p "$(dirname "$agent")"
  path=$(printf '%s' "$target/$app" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
  cat > "$agent" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.blood-drive.start</string>
<key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-g</string><string>$path</string></array>
<key>RunAtLoad</key><true/>
</dict></plist>
P
  say "Blood Drive starts when you log in. To undo that: rm \"$agent\""
else say "Blood Drive does not start at login. To change that: ./install.sh --start-at-login"; fi

if [ "$model" = yes ]; then ollama pull "$model_name" || say "The AI model was not downloaded. Try again: ollama pull $model_name"; fi

# 7. The permission. Only the person can give it.
if [ $app_known = no ]; then
  say ""
  say "Now give Blood Drive its permission. Open System Settings, then Privacy & Security, then:"
  if [ "$major" -gt 27 ] || { [ "$major" = 27 ] && [ "$minor" -ge 3 ]; }; then
    say "  System & App Protection Override. Click +, choose \"$target/$app\", and pick one:"
    say "  - Bypass System Protections: covers your entire Mac. Blood Drive was tested with this one."
    say "  - Choose Apps: only the apps that you add. This limits Blood Drive more, but it is not proven to work yet."
  elif [ "$major" = 27 ]; then say "  Device Control and Data Access. Turn on Blood Drive. If it is not there, click + and choose \"$target/$app\"."
  else say "  Accessibility. Turn on Blood Drive. If it is not there, click + and choose \"$target/$app\"."; fi
  say "If an older Blood Drive is in the list, remove it with the minus button first, then add this one."
  # Apple does not promise this address, so the words above count.
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
fi

# 8. One sum in Calculator, with the person there.
say ""
if ! terminal; then
  say "To test it after that, run these. The first two restart Blood Drive, because it can miss a permission that it gets while it runs."
  say "The last one needs the number that \"open Calculator\" prints. Click Yes in Blood Drive's window."
  # Right after "quit" the old one can still be there, and then the new one does not start.
  say "  \"$target/$command\" quit; sleep 1"
  say "  open -g \"$target/$app\""
  say "  \"$target/$command\" open Calculator"
  say "  \"$target/$command\" NUMBER press 6 Multiply 7 Equals"
elif ask "Test it now with 6 times 7 in Calculator? Say yes when the permission is given. Then click Yes in Blood Drive's window."; then
  shown=""
  # A running app can miss a permission that it got after its start.
  { quit "$target/$app" && start "$target"; } || die "Blood Drive did not start again. Open \"$target/$app\" and run this again."
  [ -z "$(running "$target/$voice_app")" ] || say "Blood Drive was restarted. If you are in a talk, stop it and start a new one."
  pid=$("$target/$command" open Calculator | sed -n 's/.*process ID //p') || true
  if [ -n "$pid" ]; then
    # The key is "Clear" while a number is there, then "All Clear".
    for key in Clear "All Clear"; do
      if "$target/$command" "$pid" | grep -q "AXButton $key\$"; then "$target/$command" "$pid" press "$key" > /dev/null || true; fi
    done
    if "$target/$command" "$pid" press 6 Multiply 7 Equals; then
      sleep 1
      shown=$("$target/$command" "$pid" | grep AXStaticText | grep -E '(^|[^0-9.,])42([^0-9.,]|$)') || true
    fi
  fi
  if [ -n "$shown" ]; then say "It works: Calculator shows 42."
  else say "The test did not work. Check the permission above. The message before this line can name the reason. If Calculator uses another language, its keys have other names."; exit 1; fi
fi
say "To update later, get the new code and run ./install.sh again. To remove it: ./install.sh --uninstall"
