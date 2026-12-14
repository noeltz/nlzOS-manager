#!/usr/bin/env bash

# Fixed fzf preview entrypoint: read data only, never source task code.
set -Eeuo pipefail
export LC_ALL=C
[[ $# == 2 && $2 =~ ^[a-z][a-z0-9-]*(\.[a-z][a-z0-9-]*)+$ && -f $1 ]] || exit 64
preview=$(jq -er --arg id "$2" '
    [.tasks[] | select(.id == $id)] |
    if length == 1 then .[0] |
      "\(.title)\n\(.id)\n\n\(.description)\n\nCategory: \(.category)\nRisk: \(.risk)\nSudo: \(.sudo)\nConfirmation: \(.confirmation)\nProgress: \(.progress)\nAvailable: \(.available)" +
      (if .available then "" else "\nReasons: \(.unavailable_reasons | join("; "))" end)
    elif length > 1 then "Duplicate task ID: \($id)\nUnavailable"
    else error("unknown task") end
' -- "$1") || exit 65
# The preview is external terminal output: strip all control and non-ASCII
# bytes even if a future registry accepts them in descriptions.
while IFS= read -r line; do
    line=${line//[![:print:]]/?}
    printf '%s\n' "$line"
done <<<"$preview"
