#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    export HOME="$BATS_TEST_TMPDIR/Home With Spaces"
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/Custom Config"
    unset XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_RUNTIME_DIR
    unset NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR
}

make_application() {
    local app=$1 location="$BATS_TEST_TMPDIR/$1 Checkout"
    mkdir -p -- "$location/config" "$XDG_CONFIG_HOME"
    mkdir -m 700 -- "$XDG_CONFIG_HOME/$app"
    jq --arg id "$app" '.id = $id | .default_theme = "daylight"' "$root/application.json" >"$location/application.json"
}

run_app() {
    local location="$BATS_TEST_TMPDIR/$1 Checkout"
    shift
    # The script is fixed; the path and arguments are separate positional parameters.
    bash -c 'set -Eeuo pipefail; shopt -s inherit_errexit; umask 077; source -- "$1"; shift; nlz_main --application "$@"' bash \
        "$root/lib/nlz/bootstrap.sh" "$location/application.json" "$@"
}

@test 'bundled application exposes its effective configuration' {
    run --separate-stderr "$root/bin/nlz" config show --theme=monochrome --no-color
    [[ $status == 0 && -z $stderr ]]
    jq -e '.schema_version == 1 and .ui.theme == "monochrome" and .ui.color == "never"' <<<"$output"
    [[ ! -e $XDG_CONFIG_HOME && ! -e $HOME ]]
}

@test 'two applications load independent config and honor their manifest defaults' {
    make_application one-test
    make_application two-test
    (
        umask 077
        printf '%s\n' '{"logging":{"max_runs":50}}' >"$XDG_CONFIG_HOME/one-test/config.json"
        printf '%s\n' '{"logging":{"max_runs":100}}' >"$XDG_CONFIG_HOME/two-test/config.json"
    )
    printf '%s\n' '{"ui":{"theme":"minimal"}}' >"$BATS_TEST_TMPDIR/two-test Checkout/config/application.json"

    run --separate-stderr run_app one-test config show
    [[ $status == 0 && -z $stderr ]]
    jq -e '.ui.theme == "daylight" and .logging.max_runs == 50' <<<"$output"
    run --separate-stderr run_app two-test config show
    [[ $status == 0 && -z $stderr ]]
    jq -e '.ui.theme == "minimal" and .logging.max_runs == 100' <<<"$output"
}

@test 'invalid config is diagnosed without blocking help or version' {
    mkdir -p -- "$XDG_CONFIG_HOME"
    mkdir -m 700 -- "$XDG_CONFIG_HOME/nlz"
    (
        umask 077
        printf '%s\n' '{"ui":{"theme":false}}' >"$XDG_CONFIG_HOME/nlz/config.json"
    )
    run --separate-stderr "$root/bin/nlz" config show
    [[ $status == 65 && -z $output && -n $stderr ]]
    run "$root/bin/nlz" --help
    [[ $status == 0 ]]
    run "$root/bin/nlz" --version
    [[ $status == 0 ]]
    run --separate-stderr "$root/bin/nlz" doctor --json
    [[ $status == 65 && -n $stderr ]]
    jq -se 'length == 1 and .[0].configuration == "invalid" and .[0].exit_code == 65' <<<"$output"
}

@test 'manifest rejects unknown keys and symlink escape in tasks_directory' {
    make_application broken-test
    local location="$BATS_TEST_TMPDIR/broken-test Checkout"
    jq '.unexpected = "value"' "$root/application.json" >"$location/application.json"
    run --separate-stderr run_app broken-test config show
    [[ $status == 64 && -z $output && $stderr == *'invalid application manifest'* ]]

    cp -- "$root/application.json" "$location/application.json"
    ln -s -- "$BATS_TEST_TMPDIR" "$location/tasks.d"
    run --separate-stderr run_app broken-test config show
    [[ $status == 64 && -z $output && $stderr == *'inside the application directory'* ]]
}
