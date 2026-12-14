#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    app=$(cd -- "$BATS_TEST_DIRNAME/.." && pwd -P)
    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
    export XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
    export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
    unset NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR
    umask 077
    mkdir -p -- "$HOME"
}

@test 'the application lists its demonstration task' {
    run --separate-stderr "$app/bin/@APP_ID@" tasks --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '.schema_version == 1
        and (.tasks | map(.id)) == ["demo.hello"]
        and (.tasks[0].available == true)' <<<"$output"
}

@test 'the demonstration task passes static validation' {
    run --separate-stderr "$app/bin/@APP_ID@" task validate "$app/tasks.d/demo.hello.sh" --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '.valid == true' <<<"$output"
}
