#!/bin/sh
# Launches Blood Drive as an app, so macOS uses its own permission. Prints its output and
# returns its exit status. Returns 70 if the app gave no result.
# The files go on the internal disk: launchd can't open a file on an external one.
set -eu
app="$(dirname "$0")/build/Blood Drive.app"
dir=$(mktemp -d "${TMPDIR:-/tmp}/blood-drive.XXXXXX")
trap 'rm -rf "$dir"' EXIT
: > "$dir/out"; : > "$dir/err"; : > "$dir/status"

# `open` can't return the app's status, so the app writes it to a file as its last step.
# `open -W` would wait for the app, but it is slower and fails if the app exits first.
opened=0
open -n "$app" --env "BLOOD_DRIVE_STATUS=$dir/status" \
  --env "BLOOD_DRIVE_TIMING=${BLOOD_DRIVE_TIMING:-}" \
  --stdout "$dir/out" --stderr "$dir/err" --args "$@" 2> "$dir/open" || opened=$?

# Wait for the status while the app runs. About once a second, check that it still does. Only the copy
# started here has this output file open. Another Blood Drive can run at the same time.
tries=0
while [ "$opened" = 0 ] && [ ! -s "$dir/status" ]; do
  sleep 0.005
  tries=$((tries + 1))
  if [ $((tries % 100)) = 0 ] && ! /usr/sbin/lsof -t "$dir/out" > /dev/null 2>&1; then break; fi
done

cat "$dir/out"
cat "$dir/err" >&2
if [ -s "$dir/status" ]; then exit "$(cat "$dir/status")"; fi
cat "$dir/open" >&2
echo "Blood Drive gave no result (open returned $opened)." >&2
exit 70
