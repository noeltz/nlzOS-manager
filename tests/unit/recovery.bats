#!/usr/bin/env bats

setup() {
    _NLZ_ROOT=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    local module
    for module in constants paths security metadata run-state recovery; do
        # shellcheck source=/dev/null
        source -- "$_NLZ_ROOT/lib/nlz/$module.sh"
    done
    export HOME="$BATS_TEST_TMPDIR/Home With Spaces"
    export XDG_STATE_HOME="$BATS_TEST_TMPDIR/State With Spaces"
    export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/runtime"
    mkdir -m 700 -- "$HOME" "$XDG_RUNTIME_DIR"
    _NLZ_APP_ID=test-app
    TASK='{"id":"system.health","version":"2.0.0"}'
    RUNS=$XDG_STATE_HOME/$_NLZ_APP_ID/runs
}

teardown() {
    touch -- "$BATS_TEST_TMPDIR/release"
    _nlz_run_cleanup
}

start_running() {
    _nlz_run_create "$TASK" && _nlz_run_state validating && _nlz_run_state preparing && _nlz_run_state running
}

@test 'an absent state tree is not created and other application histories are untouched' {
    run _nlz_recover_stale
    [[ $status == 0 && -z $output && ! -e $XDG_STATE_HOME ]]
    _nlz_run_create "$TASK"
    _nlz_run_cleanup
    _NLZ_APP_ID=other-app run _nlz_recover_stale
    [[ $status == 0 && -z $output && ! -e $XDG_STATE_HOME/other-app && ! -e $_NLZ_RUN_DIR/result.json ]]
}

@test 'an unlocked pre-worker run is marked interrupted without changing logs or metadata' {
    _nlz_run_create "$TASK"
    _nlz_run_state validating
    local dir=$_NLZ_RUN_DIR id=$_NLZ_RUN_ID metadata result
    metadata=$(<"$dir/metadata.json")
    printf 'prior output\n' >"$dir/stdout.log"
    printf 'prior event\n' >"$dir/events.jsonl"
    _nlz_run_atomic_json "$dir/progress.json" \
        '{"schema_version":1,"sequence":1,"percent":40,"stage":"Checking","updated_at":"2026-12-14T13:17:04Z"}'
    _nlz_run_cleanup
    run _nlz_recover_stale
    [[ $status == 0 && -z $output ]]
    jq -e --arg id "$id" '.run_id == $id and .state == "interrupted"' "$dir/state.json" >/dev/null
    jq -e --arg id "$id" '.run_id == $id and .application_id == "test-app" and .task_id == "system.health"
        and .status == "interrupted" and .exit_code == 1 and .exit_origin == "framework" and .task_exit_code == null
        and .progress == 40 and (.duration_ms | type == "number" and . >= 0)' "$dir/result.json" >/dev/null
    [[ $(<"$dir/metadata.json") == "$metadata" && $(<"$dir/stdout.log") == 'prior output' ]]
    [[ $(<"$dir/events.jsonl") == 'prior event' && $(stat -c %a -- "$dir/result.json") == 600 ]]
    result=$(stat -c %i -- "$dir/result.json")
    _nlz_recover_stale
    [[ $(stat -c %i -- "$dir/result.json") == "$result" ]]
}

@test 'a locked run and a partially published finalized run are left alone' {
    _nlz_run_create "$TASK"
    local dir=$_NLZ_RUN_DIR result state
    run _nlz_recover_stale
    [[ $status == 0 && ! -e $dir/result.json ]]
    state=$(<"$dir/state.json")
    _nlz_run_finalize failed 70 framework null 'Original failure.'
    # Model a crash after the authoritative result was published.
    _nlz_run_atomic_json "$dir/state.json" "$state"
    _nlz_run_cleanup
    result=$(<"$dir/result.json")
    _nlz_recover_stale
    [[ $(<"$dir/result.json") == "$result" && $(<"$dir/state.json") == "$state" ]]
}

@test 'missing identity in worker-capable states or a different PID namespace is inconclusive' {
    start_running
    local dir=$_NLZ_RUN_DIR
    _nlz_run_cleanup
    printf '%s\n' "$BASHPID" >"$dir/worker.ready"
    _nlz_recover_stale
    [[ ! -e $dir/result.json ]]
    _nlz_run_atomic_json "$dir/worker-identity.json" "$(jq -cn --arg id "$_NLZ_RUN_ID" \
        --arg boot "$(_nlz_recovery_boot_id)" \
        '{schema_version: 1, run_id: $id, boot_id: $boot, pid_namespace: "pid:[0]", pgid: "2147483647"}')"
    _nlz_recover_stale
    [[ ! -e $dir/result.json ]]
    jq -e '.state == "running"' "$dir/state.json" >/dev/null
}

@test 'an unanchored foreground session is not declared recovered from a group probe' {
    start_running
    local dir=$_NLZ_RUN_DIR
    _nlz_recovery_record_worker 2147483647 session
    _nlz_run_cleanup
    _nlz_recover_stale
    [[ ! -e $dir/result.json ]]
    jq -e '.state == "running"' "$dir/state.json" >/dev/null
}

@test 'a foreground session from a previous boot is recovered' {
    start_running
    local dir=$_NLZ_RUN_DIR
    _nlz_run_atomic_json "$dir/worker-identity.json" "$(jq -cn --arg id "$_NLZ_RUN_ID" \
        '{schema_version: 1, run_id: $id, boot_id: "00000000-0000-0000-0000-000000000000",
          pid_namespace: "pid:[0]", pgid: "2147483647", kind: "session"}')"
    _nlz_run_cleanup
    _nlz_recover_stale
    jq -e '.status == "interrupted"' "$dir/result.json" >/dev/null
}

@test 'an orphan descendant keeps its run active even after the session leader exits' {
    start_running
    local dir=$_NLZ_RUN_DIR pgid
    pgid=$(setsid --wait bash -c '
        (touch -- "$1/alive"
        for ((attempt = 0; attempt < 200; attempt++)); do
            [[ -d $1 && ! -e $1/release ]] || exit 0
            sleep 0.05
        done) </dev/null >/dev/null 2>&1 3>&- &
        until [[ -e $1/alive ]]; do sleep 0.02; done
        printf "%s\n" "$BASHPID"
    ' bash "$BATS_TEST_TMPDIR" 3>&-)
    [[ ! -d /proc/$pgid ]]
    _nlz_recovery_record_worker "$pgid"
    _nlz_run_cleanup
    run _nlz_recover_stale
    [[ $status == 0 && ! -e $dir/result.json && -e $BATS_TEST_TMPDIR/alive ]]
    jq -e '.state == "running"' "$dir/state.json" >/dev/null
}

@test 'an absent worker group on this boot and a worker from a past boot are recovered' {
    start_running
    local current=$_NLZ_RUN_DIR pgid prior
    pgid=$(setsid --wait bash -c 'printf "%s\n" "$BASHPID"')
    _nlz_recovery_record_worker "$pgid"
    _nlz_run_cleanup
    start_running
    prior=$_NLZ_RUN_DIR
    _nlz_run_atomic_json "$prior/worker-identity.json" "$(jq -cn --arg id "$_NLZ_RUN_ID" --arg pgid "$BASHPID" \
        '{schema_version: 1, run_id: $id, boot_id: "00000000-0000-0000-0000-000000000000",
          pid_namespace: "pid:[0]", pgid: $pgid}')"
    _nlz_run_cleanup
    run _nlz_recover_stale
    [[ $status == 0 && -z $output ]]
    jq -e '.status == "interrupted"' "$current/result.json" "$prior/result.json" >/dev/null
    [[ -f $current/result.json && -f $prior/result.json ]]
}

@test 'unsafe ancestors, run paths, and lock files are refused without following links' {
    local target=$BATS_TEST_TMPDIR/target
    mkdir -m 700 -- "$target"
    ln -s -- "$target" "$XDG_STATE_HOME"
    run _nlz_recover_stale
    [[ $status == 77 && ! -e $target/$_NLZ_APP_ID ]]
    rm -- "$XDG_STATE_HOME"

    _nlz_run_create "$TASK"
    local dir=$_NLZ_RUN_DIR
    _nlz_run_cleanup
    ln -s -- "$target" "$RUNS/20261214T131700Z-a8c7d91e"
    mv -- "$dir/run.lock" "$target/lock"
    ln -s -- "$target/lock" "$dir/run.lock"
    run _nlz_recover_stale
    [[ $status == 77 && ! -e $dir/result.json && ! -s $target/lock ]]
    rm -- "$dir/run.lock" "$RUNS/20261214T131700Z-a8c7d91e"
    _nlz_recover_stale
    [[ ! -e $dir/result.json && ! -L $dir/run.lock ]]
}

@test 'unrecognized run IDs are ignored and mismatched state is reported without blocking other records' {
    _nlz_run_create "$TASK"
    local bad=$_NLZ_RUN_DIR good
    _nlz_run_cleanup
    mv -- "$bad" "$RUNS/not-a-run"
    mkdir -m 700 -- "$bad"
    cp -p -- "$RUNS/not-a-run/run.lock" "$bad/run.lock"
    _nlz_run_atomic_json "$bad/state.json" \
        '{"schema_version":1,"run_id":"not-a-run","state":"created","updated_at":"2026-12-14T13:17:04Z"}'
    _nlz_run_create "$TASK"
    good=$_NLZ_RUN_DIR
    _nlz_run_cleanup
    run _nlz_recover_stale
    [[ $status == 65 && $output == *"${bad##*/}"* && ! -e $bad/result.json && ! -e $RUNS/not-a-run/result.json ]]
    jq -e '.status == "interrupted"' "$good/result.json" >/dev/null
}
