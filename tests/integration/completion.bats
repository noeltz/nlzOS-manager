#!/usr/bin/env bats

# shellcheck disable=SC2030,SC2031 # Bats runs every test in its own subshell.

bats_require_minimum_version 1.5.0

setup() {
    ((EUID != 0)) || skip 'preview refuses running tasks as root'
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    app="$BATS_TEST_TMPDIR/completion app"
    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config" XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
    export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
    unset NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR
    umask 077
    mkdir -p -- "$app/tasks.d" "$HOME"
    jq '.id = "nlz-completion-test" | .name = "Completion Test"' "$root/application.json" >"$app/application.json"
}

run_app() {
    bash -c 'set -Eeuo pipefail; shopt -s inherit_errexit; source -- "$1"; shift; nlz_main --application "$@"' bash \
        "$root/lib/nlz/bootstrap.sh" "$app/application.json" "$@"
}

@test 'completion prints a valid Bash script for the application launcher' {
    run --separate-stderr run_app completion bash
    [[ $status == 0 && -z $stderr ]]
    [[ $output == *'_nlz_complete_nlz_completion_test() {'* ]]
    [[ $output == *'complete -o default -F _nlz_complete_nlz_completion_test nlz-completion-test' ]]
    [[ $output == *'nlz-completion-test history --json --limit 200'* ]]
    printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/completion.bash"
    run bash -n "$BATS_TEST_TMPDIR/completion.bash"
    [[ $status == 0 ]]
    # The generated script must not depend on framework functions.
    run bash -c 'grep -nE "_nlz_(history|registry|ui|application)_" "$1"' bash "$BATS_TEST_TMPDIR/completion.bash"
    [[ $status == 1 ]]
}

@test 'completion prints a valid Zsh script for the application launcher' {
    run --separate-stderr run_app completion zsh
    [[ $status == 0 && -z $stderr ]]
    [[ $output == '#compdef nlz-completion-test'* ]]
    [[ $output == *'_nlz_complete_nlz_completion_test() {'* ]]
    [[ $output == *'&& compdef _nlz_complete_nlz_completion_test nlz-completion-test'* ]]
    [[ $output == *'nlz-completion-test history --json --limit 200'* ]]
    [[ $output != *'@APP@'* && $output != *'@FUNC@'* && $output != *'@THEMES@'* ]]
    printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/_nlz-completion-test"
    if command -v zsh >/dev/null 2>&1; then
        run --separate-stderr zsh -f -n "$BATS_TEST_TMPDIR/_nlz-completion-test"
        [[ $status == 0 ]]
    fi
    run bash -c 'grep -nE "_nlz_(history|registry|ui|application)_" "$1"' bash "$BATS_TEST_TMPDIR/_nlz-completion-test"
    [[ $status == 1 ]]
}

@test 'completion prints a Zsh script that lists task IDs on demand' {
    cp "$root/examples/hello-world/tasks.d/demo.hello.sh" "$app/tasks.d/demo.hello.sh"
    mkdir -p -- "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/home"
    {
        printf '#!/usr/bin/env bash\nset -Eeuo pipefail\n'
        printf 'source -- %q\n' "$root/lib/nlz/bootstrap.sh"
        printf 'nlz_main --application %q "$@"\n' "$app/application.json"
    } >"$BATS_TEST_TMPDIR/bin/nlz-completion-test"
    chmod 755 "$BATS_TEST_TMPDIR/bin/nlz-completion-test"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    command -v jq >/dev/null 2>&1 || skip 'jq is required for dynamic completion'
    command -v zsh >/dev/null 2>&1 || skip 'zsh is not installed'
    run --separate-stderr run_app completion zsh
    [[ $status == 0 ]]
    printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/completion.zsh"
    run --separate-stderr zsh -f -c 'source "$1"; _nlz_complete_nlz_completion_test_ids task' zsh "$BATS_TEST_TMPDIR/completion.zsh"
    [[ $status == 0 ]]
    [[ $output == *'demo.hello'* ]]
}

@test 'completion prints a Fish script using the public commands only' {
    run --separate-stderr run_app completion fish
    [[ $status == 0 && -z $stderr ]]
    [[ $output == '# Fish completion for nlz-completion-test.'* ]]
    [[ $output == *'complete -c nlz-completion-test -f'* ]]
    [[ $output == *"-n '__fish_use_subcommand' -a dashboard"* ]]
    [[ $output == *"-n '__fish_seen_subcommand_from run' -a '(_nlz_complete_nlz_completion_test_ids task)'"* ]]
    [[ $output == *"-l theme -x -a '"* ]]
    [[ $output != *'@APP@'* && $output != *'@FUNC@'* && $output != *'@THEMES@'* ]]
    printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/completion.fish"
    # The generated script must not depend on framework functions.
    run bash -c 'grep -nE "_nlz_(history|registry|ui|application)_" "$1"' bash "$BATS_TEST_TMPDIR/completion.fish"
    [[ $status == 1 ]]
}

@test 'completion rejects an unknown shell and wrong argument counts' {
    run --separate-stderr run_app completion powershell
    [[ $status == 69 ]]
    run --separate-stderr run_app completion
    [[ $status == 2 ]]
    run --separate-stderr run_app completion bash extra
    [[ $status == 2 ]]
}

@test 'the generated completion function completes commands and known task IDs' {
    # A task never runs here; only its declared ID is completed.
    cp "$root/examples/hello-world/tasks.d/demo.hello.sh" "$app/tasks.d/demo.hello.sh"
    mkdir -p -- "$BATS_TEST_TMPDIR/bin"
    {
        printf '#!/usr/bin/env bash\nset -Eeuo pipefail\n'
        printf 'source -- %q\n' "$root/lib/nlz/bootstrap.sh"
        printf 'nlz_main --application %q "$@"\n' "$app/application.json"
    } >"$BATS_TEST_TMPDIR/bin/nlz-completion-test"
    chmod 755 "$BATS_TEST_TMPDIR/bin/nlz-completion-test"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    run --separate-stderr run_app completion bash
    printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/completion.bash"
    cat >"$BATS_TEST_TMPDIR/drive.bash" <<'BASH'
set -u
shopt -s progcomp
source "$1"
COMP_WORDS=(nlz-completion-test run '')
COMP_CWORD=2
_nlz_complete_nlz_completion_test
printf '%s\n' "${COMPREPLY[@]}"
COMP_WORDS=(nlz-completion-test '')
COMP_CWORD=1
_nlz_complete_nlz_completion_test
printf '%s\n' "${COMPREPLY[@]}"
BASH
    run --separate-stderr bash "$BATS_TEST_TMPDIR/drive.bash" "$BATS_TEST_TMPDIR/completion.bash"
    [[ $status == 0 ]]
    [[ $output == *'demo.hello'* ]]
    [[ $output == *'history'* && $output == *'logs'* ]]
}
