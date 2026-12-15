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
# 1.14.0 is the pinned version (DEVELOPMENT.md). Older releases differ in
# BATS_TEST_TMPDIR, --separate-stderr and teardown behaviour, so a stale Bats
# fails here instead of producing misleading test failures.
bats_min=1.14.0
if ! version=$(bats --version | LC_ALL=C sed -n 's/^Bats //p'); then
    printf 'test: cannot read the Bats version.\n' >&2
    exit 1
fi
if [[ $(printf '%s\n' "$bats_min" "${version:-0}" | sort -V | head -n 1) != "$bats_min" ]]; then
    printf 'test: Bats %s or newer is required (found %s); see DEVELOPMENT.md\n' \
        "$bats_min" "${version:-unknown}" >&2
    exit 1
fi
if ((${#files[@]} == 0)); then
    printf 'test: no .bats files found for %s.\n' "${1:-any suite}" >&2
    exit 1
fi
exec bats "${files[@]}"
