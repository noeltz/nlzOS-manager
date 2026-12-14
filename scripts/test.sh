#!/usr/bin/env bash

set -Eeuo pipefail
shopt -s inherit_errexit nullglob

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

if (($# == 0)); then
    files=(tests/{unit,integration,terminal,security,install}/*.bats examples/*/tests/*.bats)
elif (($# == 1)) && [[ $1 == unit || $1 == integration || $1 == terminal || $1 == security || $1 == install ]]; then
    files=("tests/$1/"*.bats)
else
    printf 'Usage: %s [unit|integration|terminal|security|install]\n' "$0" >&2
    exit 2
fi

if ! command -v bats >/dev/null; then
    printf 'test: Bats is required (bats not found in PATH).\n' >&2
    exit 1
fi
if ((${#files[@]} == 0)); then
    printf 'test: no .bats files found for %s.\n' "${1:-any suite}" >&2
    exit 1
fi
exec bats "${files[@]}"
