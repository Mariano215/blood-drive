#!/bin/sh
# Tests what the keys do in the question window. It opens no window.
set -eu
cd "$(dirname "$0")"
dir=$(mktemp -d "${TMPDIR:-/tmp}/blood-drive-keys.XXXXXX")
trap 'rm -rf "$dir"' EXIT
# Swift wants the code that runs in a file with this name.
cp Keys.swift "$dir/Keys.swift"
cp test.swift "$dir/main.swift"
swiftc "$dir/Keys.swift" "$dir/main.swift" -o "$dir/test"
"$dir/test"
