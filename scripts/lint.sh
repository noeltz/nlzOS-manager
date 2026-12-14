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
if command -v shellcheck >/dev/null; then
    # Bats @test declarations are not Bash syntax until Bats preprocesses them.
    shellcheck --shell=bash --external-sources --source-path=SCRIPTDIR -- "${shell_files[@]}" "${bats_files[@]}" || status=1
else
    printf 'lint: ShellCheck is required (shellcheck not found in PATH).\n' >&2
    status=1
fi
./scripts/format.sh --check || status=1
exit "$status"
