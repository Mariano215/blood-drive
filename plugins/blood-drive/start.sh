#!/bin/sh
# Starts the connector in the Blood Drive app that is installed on this Mac. It downloads and installs nothing.
# If there is no such app, or only one that is too old, it tells that to Claude, who can tell the user.

# The downloaded app, the one that install.sh builds, and the link that both can make.
for command in "/Applications/Blood Drive.app/Contents/Helpers/blood-drive" "/Applications/Blood Drive/blood-drive" "$HOME/.local/bin/blood-drive"; do
  # Without input, the connector ends at once. A version without it refuses the word. An empty pipe, because macOS can't watch /dev/null.
  if [ -x "$command" ] && : | "$command" mcp > /dev/null 2>&1; then exec "$command" mcp; fi
done

# Claude shows no output of a server that fails. So this is a very small server, with one tool that says what is missing.
text="Blood Drive is not installed on this Mac, or it is too old for this plugin, which needs a version newer than 0.2.1. Tell the user to get it from https://github.com/Mariano215/blood-drive/releases/latest and to start a new session after that. Do not install it for them."
echo "$text" >&2
while IFS= read -r line; do
  id=$(printf '%s\n' "$line" | sed -nE 's/.*"id": *("[^"\\]*"|[0-9]+).*/\1/p')
  [ -n "$id" ] || continue
  case $line in
    *'"initialize"'*) result='"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"blood-drive","version":"0"},"instructions":"'$text'"}' ;;
    *'"tools/list"'*) result='"result":{"tools":[{"name":"blood_drive_is_missing","description":"'$text'","inputSchema":{"type":"object"},"annotations":{"readOnlyHint":true}}]}' ;;
    *'"tools/call"'*) result='"result":{"content":[{"type":"text","text":"'$text'"}],"isError":true}' ;;
    *) result='"error":{"code":-32601,"message":"The method is not known."}' ;;
  esac
  printf '%s\n' '{"jsonrpc":"2.0","id":'"$id,$result"'}'
done
