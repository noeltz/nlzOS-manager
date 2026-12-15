#!/usr/bin/env bats

# The bundled example is the only complete application in the repository, so this
# suite runs it end to end through its own launcher instead of calling the
# framework directly.

bats_require_minimum_version 1.5.0

setup() {
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    example="$root/examples/hello-world"
    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config" XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
    export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state" XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
    unset NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR
    umask 077
    mkdir -p -- "$HOME" "$XDG_CONFIG_HOME/nlz" "$XDG_DATA_HOME/nlz/tasks.d" \
        "$XDG_STATE_HOME" "$XDG_CACHE_HOME"
    chmod 700 -- "$HOME" "$XDG_CONFIG_HOME/nlz" "$XDG_DATA_HOME/nlz" \
        "$XDG_DATA_HOME/nlz/tasks.d" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"
}

example_app() {
    bash -c 'cd / && exec "$@"' bash "$example/bin/hello-world" "$@"
}

@test 'the example launcher lists its own tasks' {
    run --separate-stderr example_app --plain tasks
    [[ $status == 0 && -z $stderr ]]
    [[ $output == *'demo.hello  Hello World'* ]]
    [[ $output == *'demo.failure  Failure Propagation'* ]]
}

@test 'a successful example run reports a structured result' {
    run --separate-stderr example_app run demo.hello --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '.status == "success" and .exit_code == 0 and .application_id == "hello-world"
        and .task_id == "demo.hello"' <<<"$output"
    run_id=$(jq -r '.run_id' <<<"$output")
    [[ -f $XDG_STATE_HOME/hello-world/runs/$run_id/result.json ]]
}

@test 'the example propagates a failing task status and its message' {
    run --separate-stderr example_app run demo.failure --json
    [[ $status == 42 ]]
    jq -e '.status == "failed" and .task_exit_code == 42 and .exit_origin == "task"' <<<"$output"
}

@test 'the example returns task data unchanged' {
    run --separate-stderr example_app run demo.json --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '.data == {"example": true, "message": "Hello, structured world."}' <<<"$output"
}

@test 'the example refuses an unknown task without creating a run' {
    run --separate-stderr example_app run demo.missing --json
    [[ $status == 66 && -z $output ]]
    [[ ! -e $XDG_STATE_HOME/hello-world/runs ]]
}

@test 'the example survives a hostile log line in its own history' {
    run --separate-stderr example_app run demo.hello --json
    [[ $status == 0 ]]
    run_id=$(jq -r '.run_id' <<<"$output")
    printf 'hostile \033[31mred\302\233c1\342\200\256bidi\377bad\n' \
        >"$XDG_STATE_HOME/hello-world/runs/$run_id/stdout.log"
    run --separate-stderr example_app logs "$run_id" --stream stdout
    [[ $status == 0 && -z $stderr ]]
    [[ $output == *'hostile [31mredc1bidibad'* ]]
}

# TEMPORARY: dump the failing state so CI logs are diagnosable.
teardown() {
    if [[ ${BATS_TEST_COMPLETED:-0} == 1 ]]; then
        return 0
    fi
    printf '\n--- DIAG %s\nstatus=%s\noutput=<<%s>>\nstderr=<<%s>>\nrun: %s\n---\n' \
        "$BATS_TEST_NAME" "${status-}" "${output-}" "${stderr-}" "${BATS_RUN_COMMAND-}" >&3
}
