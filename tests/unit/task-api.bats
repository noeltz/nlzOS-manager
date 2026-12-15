#!/usr/bin/env bats

# shellcheck disable=SC1091 # Bats resolves the unit under test at runtime.
source -- "$BATS_TEST_DIRNAME/../../lib/nlz/task-api.sh"

setup() {
    export NLZ_RUN_DIR=$BATS_TEST_TMPDIR/run NLZ_RUN_ID=20261214T131700Z-a8c7d91e
    unset _NLZ_TASK_LOG_LEVEL
    mkdir -m 700 -- "$NLZ_RUN_DIR"
    touch -- "$NLZ_RUN_DIR/"{stdout.log,stderr.log,events.jsonl}
}

@test 'task logs are JSON lines with severity filtering and no console output' {
    task_debug 'filtered by default'
    run task_info $'first line\n"second"\t\e'
    [[ $status == 0 && -z $output ]]
    task_success 'done'
    _NLZ_TASK_LOG_LEVEL=warn task_info 'filtered by threshold'
    _NLZ_TASK_LOG_LEVEL=warn task_warn 'warning'
    task_error 'error does not abort'
    _NLZ_TASK_LOG_LEVEL=debug task_debug 'debug enabled'
    jq -es --arg id "$NLZ_RUN_ID" --arg msg $'first line\n"second"\t\e' '
        map(.level) == ["info", "success", "warn", "error", "debug"]
        and .[0].message == $msg
        and all(.[]; .run_id == $id and .source == "task" and .event == "log"
            and (.timestamp | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")))
    ' "$NLZ_RUN_DIR/events.jsonl"
    run task_info one two
    [[ $status == 2 && -z $output ]]
    rm -- "$NLZ_RUN_DIR/events.jsonl"
    run task_error 'cannot log'
    [[ $status != 0 && -z $output && ! -e $NLZ_RUN_DIR/events.jsonl ]]
}

@test 'concurrent task event writers leave complete JSON lines' {
    local n payload pid
    local -a pids=()
    printf -v payload '%32000s' ''
    for n in {1..12}; do
        task_info "$n:$payload" 3>&- &
        pids+=("$!")
    done
    for pid in "${pids[@]}"; do
        wait "$pid"
    done
    [[ $(wc -l <"$NLZ_RUN_DIR/events.jsonl") == 12 ]]
    jq -es '[.[] | .message | split(":")[0] | tonumber] | sort == [range(1;13)]' "$NLZ_RUN_DIR/events.jsonl"
}

@test 'task_exec preserves argv, status and raw streams without logging arguments' {
    local code=0
    task_exec bash -c 'printf "%s\0" "$@"; printf "\033[31mraw\r\n" >&2; exit 42' \
        bash 'private value' '' '--literal' $'two\nlines' \
        >"$NLZ_RUN_DIR/stdout.log" 2>"$NLZ_RUN_DIR/stderr.log" || code=$?
    [[ $code == 42 ]]
    printf '%s\0' 'private value' '' '--literal' $'two\nlines' | cmp -s - "$NLZ_RUN_DIR/stdout.log"
    printf '\033[31mraw\r\n' | cmp -s - "$NLZ_RUN_DIR/stderr.log"
    _NLZ_TASK_LOG_LEVEL=error task_exec true
    jq -es 'length == 2 and map(.exit_code) == [42, 0]
        and all(.[]; .event == "command_exit" and .message == "Command exited")' "$NLZ_RUN_DIR/events.jsonl"
    run task_exec ''
    [[ $status == 2 && -z $output ]]
    rm -- "$NLZ_RUN_DIR/events.jsonl"
    run task_exec bash -c 'exit 42'
    [[ $status == 42 && $output == 'nlz: could not record command exit event' ]]
}

@test 'task_require checks every command without executing any of them' {
    side_effect() { return 1; }
    task_require bash printf side_effect
    run task_require bash nlz-no-such-task-api-command printf
    [[ $status == 69 && -z $output ]]
    run task_require
    [[ $status == 2 && -z $output ]]
    run task_require bash ''
    [[ $status == 2 && -z $output ]]
}

@test 'task results replace atomically and invalid data leaves the last result intact' {
    local fd invalid
    run task_result_json '{"original":true}'
    [[ $status == 0 && -z $output ]]
    exec {fd}<"$NLZ_RUN_DIR/task-result.json"
    (
        umask 777
        task_result_json '{"result":"é 🌍","n":-1.0e+2,"b":null}'
    )
    [[ $(stat -c '%a' -- "$NLZ_RUN_DIR/task-result.json") == 600 ]]
    jq -e '.original == true' <&"$fd"
    exec {fd}<&-
    for invalid in '' '[]' 'true' '{} {}' '{' '{"n":NaN}' '{"n":01}' '{"n":1.}' $'{"s":"\xff"}'; do
        run task_result_json "$invalid"
        [[ $status == 65 && -z $output ]]
    done
    jq -e '.result == "é 🌍" and .n == -100 and .b == null' "$NLZ_RUN_DIR/task-result.json"
    [[ -z $(find "$NLZ_RUN_DIR" -name '.task-result.json.*' -print) ]]
}

@test 'task results enforce a 1 MiB byte limit without passing JSON to an external argv' {
    local payload
    printf -v payload '{"s":"%1048568s"}' ''
    task_result_json "$payload"
    [[ $(wc -c <"$NLZ_RUN_DIR/task-result.json") == 1048576 ]]
    run task_result_json "$payload "
    [[ $status == 65 && -z $output ]]
    run task_result_json "${payload%\"\}}é\"}"
    [[ $status == 65 && -z $output ]]
    [[ $(wc -c <"$NLZ_RUN_DIR/task-result.json") == 1048576 ]]
}

@test 'progress is atomic and monotonic; stage-only updates never invent percentages' {
    local fd
    run task_stage 'preparing'
    [[ $status == 0 && -z $output ]]
    exec {fd}<"$NLZ_RUN_DIR/progress.json"
    task_progress 007 'working'
    jq -e '.schema_version == 1 and .sequence == 1 and .percent == null and .stage == "preparing"' <&"$fd"
    exec {fd}<&-
    task_progress 7 'same percent'
    task_stage $'still\nworking'
    run task_progress 6 'regression'
    [[ $status == 2 && -z $output ]]
    jq -e '.schema_version == 1 and .sequence == 4 and .percent == 7 and .stage == "still\nworking"
        and (.updated_at | endswith("Z"))' "$NLZ_RUN_DIR/progress.json"
    task_progress 100 'finished work'
    jq -e '.sequence == 5 and .percent == 100' "$NLZ_RUN_DIR/progress.json"
    jq -es 'length == 5 and all(.[]; .level == "info" and .event == "stage")' "$NLZ_RUN_DIR/events.jsonl"
}

@test 'invalid progress does not create a progress document or event' {
    local invalid oversized
    for invalid in -1 101 2.5 '' '1+2' '18446744073709551616'; do
        run task_progress "$invalid" 'invalid'
        [[ $status == 2 && -z $output ]]
    done
    printf -v oversized '%1025s' ''
    run task_stage "$oversized"
    [[ $status == 2 && -z $output ]]
    run task_progress 0
    [[ $status == 2 && -z $output ]]
    [[ ! -e $NLZ_RUN_DIR/progress.json && ! -s $NLZ_RUN_DIR/events.jsonl ]]
    touch -- "$NLZ_RUN_DIR/progress.json"
    run task_progress 0 'no reset of corrupt state'
    [[ $status == 65 && -z $output && ! -s $NLZ_RUN_DIR/progress.json ]]
}

@test 'cancellation is determined by the marker, without reading it' {
    run task_cancelled
    [[ $status == 1 && -z $output ]]
    mkfifo -- "$NLZ_RUN_DIR/cancel.request"
    run task_cancelled
    [[ $status == 0 && -z $output ]]
}

@test 'interaction and denied privilege calls do not read input or run commands' {
    local line fn
    sudo() { printf 'unexpected sudo\n'; }
    printf 'untouched\n' >"$NLZ_RUN_DIR/input"
    {
        for fn in task_confirm task_input task_secret task_choose; do
            run "$fn" 'prompt' 'option'
            [[ $status == 101 && -z $output ]]
        done
        run task_sudo touch "$NLZ_RUN_DIR/unexpected"
        [[ $status == 77 && $output == *'privilege elevation is unavailable'* && ! -e $NLZ_RUN_DIR/unexpected ]]
        IFS= read -r line
        [[ $line == untouched ]]
    } <"$NLZ_RUN_DIR/input"
}

# TEMPORARY: dump the failing state so CI logs are diagnosable.
teardown() {
    if [[ ${BATS_TEST_COMPLETED:-0} == 1 ]]; then
        return 0
    fi
    printf '\n--- DIAG %s\nstatus=%s\noutput=<<%s>>\nrun: %s\n---\n' \
        "$BATS_TEST_NAME" "${status-}" "${output-}" "${BATS_RUN_COMMAND-}" >&3
}
