#!/usr/bin/env bash

set -Eeuo pipefail
shopt -s inherit_errexit nullglob

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

if (($# == 0)); then
    mode=-w
elif (($# == 1)) && [[ $1 == --check ]]; then
    mode=-d
else
    printf 'Usage: %s [--check]\n' "$0" >&2
    exit 2
fi

if ! command -v shfmt >/dev/null; then
    printf 'format: shfmt is required (shfmt not found in PATH).\n' >&2
    exit 1
fi

files=(scripts/*.sh lib/nlz/*.sh examples/*/bin/* examples/*/tasks.d/*.sh)
files+=(tests/{unit,integration,terminal,security,install}/*.bats examples/*/tests/*.bats)
if [[ -f bin/nlz ]]; then
    files+=(bin/nlz)
fi
shfmt -i 4 -ci -bn "$mode" -- "${files[@]}"
