#!/usr/bin/env bash

set -Eeuo pipefail
shopt -s inherit_errexit nullglob

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

shell_files=(scripts/*.sh lib/nlz/*.sh examples/*/bin/* examples/*/tasks.d/*.sh)
if [[ -f bin/nlz ]]; then
    shell_files+=(bin/nlz)
fi
bats_files=(tests/{unit,integration,terminal,security,install}/*.bats examples/*/tests/*.bats)

status=0
for file in "${shell_files[@]}"; do
    bash -n -- "$file" || status=1
done
# 0.12.0 is the first release that understands Bats: it knows that `run` sets
# $status, $output, $lines and $stderr, and that each @test body is a function
# with its own scope. Older versions report dozens of false positives in the
# suites, so the gate refuses them instead of asking reviewers to ignore noise.
shellcheck_min=0.12.0
if ! command -v shellcheck >/dev/null; then
    printf 'lint: ShellCheck is required (shellcheck not found in PATH).\n' >&2
    status=1
elif ! version=$(shellcheck --version | LC_ALL=C sed -n 's/^version: //p'); then
    printf 'lint: cannot read the ShellCheck version.\n' >&2
    status=1
elif [[ $(printf '%s\n' "$shellcheck_min" "${version:-0}" | sort -V | head -n 1) != "$shellcheck_min" ]]; then
    printf 'lint: ShellCheck %s or newer is required (found %s); see DEVELOPMENT.md\n' \
        "$shellcheck_min" "${version:-unknown}" >&2
    status=1
else
    # Bats @test declarations are not Bash syntax until Bats preprocesses them.
    shellcheck --shell=bash --external-sources --source-path=SCRIPTDIR -- "${shell_files[@]}" "${bats_files[@]}" || status=1
fi
./scripts/format.sh --check || status=1
exit "$status"
