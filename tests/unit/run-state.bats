#!/usr/bin/env bats

setup() {
    _NLZ_ROOT=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    source -- "$_NLZ_ROOT/lib/nlz/constants.sh"
    source -- "$_NLZ_ROOT/lib/nlz/paths.sh"
    source -- "$_NLZ_ROOT/lib/nlz/security.sh"
    source -- "$_NLZ_ROOT/lib/nlz/metadata.sh"
    source -- "$_NLZ_ROOT/lib/nlz/run-state.sh"
    export HOME="$BATS_TEST_TMPDIR/Home With Spaces"
    export XDG_STATE_HOME="$BATS_TEST_TMPDIR/State With Spaces"
    export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/runtime"
    mkdir -m 700 -- "$HOME" "$XDG_RUNTIME_DIR"
    _NLZ_APP_ID=test-app
    TASK='{"id":"system.health","version":"2.0.0","dry_run":true}'
}

teardown() {
    _nlz_run_cleanup
}

start_running() {
    _nlz_run_create "$TASK" && _nlz_run_state validating && _nlz_run_state preparing && _nlz_run_state running
}

@test 'create private state and runtime storage, lock it, and clean up only runtime data' {
    umask 777
    _nlz_run_create "$TASK"
    umask 022
    [[ $_NLZ_RUN_ID =~ ^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}$ ]]
    [[ $_NLZ_RUN_DIR == "$XDG_STATE_HOME/$_NLZ_APP_ID/runs/$_NLZ_RUN_ID" ]]
    [[ $_NLZ_RUN_TMP == "$XDG_RUNTIME_DIR/$_NLZ_APP_ID/"* ]]
    [[ $_NLZ_RUN_DIR != "$_NLZ_RUN_TMP" ]]
    local dir file tmp=$_NLZ_RUN_TMP
    for dir in "$XDG_STATE_HOME/$_NLZ_APP_ID" "${_NLZ_RUN_DIR%/*}" "$_NLZ_RUN_DIR" "$_NLZ_RUN_TMP"; do
        [[ $(stat -c '%u %a' -- "$dir") == "$EUID 700" ]]
    done
    for file in metadata.json state.json stdout.log stderr.log output.log events.jsonl run.lock; do
        [[ $(stat -c '%u %a' -- "$_NLZ_RUN_DIR/$file") == "$EUID 600" ]]
    done
    jq -e --arg id "$_NLZ_RUN_ID" '.schema_version == 1 and .run_id == $id and .state == "created"' \
        "$_NLZ_RUN_DIR/state.json" >/dev/null
    run flock -n -E 75 "$_NLZ_RUN_DIR/run.lock" true
    [[ $status == 75 ]]
    _nlz_run_cleanup
    _nlz_run_cleanup
    [[ ! -e $tmp && -f $_NLZ_RUN_DIR/stdout.log ]]
    flock -n "$_NLZ_RUN_DIR/run.lock" true
}

@test 'unavailable XDG runtime falls back to a unique private directory under sticky /tmp' {
    unset XDG_RUNTIME_DIR
    export TMPDIR="$BATS_TEST_TMPDIR/unused"
    _nlz_run_create "$TASK"
    local first=$_NLZ_RUN_TMP
    [[ $first == /tmp/nlz-run.* && $(stat -c %a -- "$first") == 700 ]]
    _nlz_run_cleanup
    _nlz_run_create "$TASK"
    [[ $_NLZ_RUN_TMP == /tmp/nlz-run.* && $_NLZ_RUN_TMP != "$first" && ! -e $first ]]
}

@test 'a run directory collision is retried without modifying the existing entry' {
    export MOCK_MKDIR_REAL
    MOCK_MKDIR_REAL=$(type -P mkdir)
    export MOCK_MKDIR_COLLISION="$BATS_TEST_TMPDIR/collision"
    mkdir -m 700 -- "$BATS_TEST_TMPDIR/bin"
    cat >"$BATS_TEST_TMPDIR/bin/mkdir" <<'MOCK'
#!/usr/bin/env bash
path=${!#}
if [[ $path == */runs/* && ! -e $MOCK_MKDIR_COLLISION ]]; then
    "$MOCK_MKDIR_REAL" "$@" || exit
    printf '%s\n' "$path" >"$MOCK_MKDIR_COLLISION"
    exit 1
fi
exec "$MOCK_MKDIR_REAL" "$@"
MOCK
    chmod +x -- "$BATS_TEST_TMPDIR/bin/mkdir"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" _nlz_run_create "$TASK"
    local collision
    IFS= read -r collision <"$MOCK_MKDIR_COLLISION"
    [[ $collision != "$_NLZ_RUN_DIR" && -d $collision && ! -e $collision/run.lock ]]
}

@test 'unsafe state or runtime directories are refused without following symlinks' {
    mkdir -m 700 -- "$XDG_STATE_HOME"
    ln -s -- "$HOME" "$XDG_STATE_HOME/$_NLZ_APP_ID"
    run _nlz_run_create "$TASK"
    [[ $status == 77 && ! -e $HOME/runs ]]
    rm -- "$XDG_STATE_HOME/$_NLZ_APP_ID"
    mkdir -m 777 -- "$XDG_STATE_HOME/$_NLZ_APP_ID"
    run _nlz_run_create "$TASK"
    [[ $status == 77 && ! -e $XDG_STATE_HOME/$_NLZ_APP_ID/runs ]]
    rm -d -- "$XDG_STATE_HOME/$_NLZ_APP_ID"
    rmdir -- "$XDG_RUNTIME_DIR"
    ln -s -- "$HOME" "$XDG_RUNTIME_DIR"
    run _nlz_run_create "$TASK"
    [[ $status == 77 && ! -e $HOME/$_NLZ_APP_ID ]]
    [[ -z $(find "$XDG_STATE_HOME/$_NLZ_APP_ID/runs" -mindepth 1 -print) ]]
}

@test 'legal transitions publish new state inodes while invalid transitions preserve state' {
    _nlz_run_create "$TASK"
    local state_file=$_NLZ_RUN_DIR/state.json old_inode
    old_inode=$(stat -c %i -- "$state_file")
    run _nlz_run_state running
    [[ $status == 70 && $(stat -c %i -- "$state_file") == "$old_inode" ]]
    _nlz_run_state validating
    [[ $(stat -c %i -- "$state_file") != "$old_inode" ]]
    _nlz_run_state preparing
    _nlz_run_state running
    _nlz_run_state cancelling
    _nlz_run_finalize timed_out 124 framework null 'Timed out.'
    run _nlz_run_state running
    [[ $status == 70 ]]
    jq -e '.state == "timed_out"' "$state_file" >/dev/null
    jq -e '.status == "timed_out" and .task_exit_code == null and .data == {} and .progress == null' \
        "$_NLZ_RUN_DIR/result.json" >/dev/null
}

@test 'authoritative result preserves task exit origin, bounded data, and last progress' {
    local -A _NLZ_FLAGS=(["dry-run"]=1)
    _NLZ_VERSION=3.0.0
    start_running
    (
        umask 077
        jq -n '{payload: ("x" * 200000)}' >"$_NLZ_RUN_DIR/task-result.json"
        printf '%s\n' '{"schema_version":1,"sequence":1,"percent":86,"stage":"Collecting","updated_at":"2026-12-14T13:17:04Z"}' \
            >"$_NLZ_RUN_DIR/progress.json"
    )
    _nlz_run_finalize failed 69 task 69 'Task failed.' >"$BATS_TEST_TMPDIR/finalize.out"
    [[ ! -s $BATS_TEST_TMPDIR/finalize.out ]]
    [[ $(stat -c %a -- "$_NLZ_RUN_DIR/result.json") == 600 ]]
    jq -e --arg id "$_NLZ_RUN_ID" --arg start "$_NLZ_RUN_STARTED" '
        . == {schema_version: 1, run_id: $id, application_id: "test-app", task_id: "system.health",
              task_version: "2.0.0", framework_version: "3.0.0", status: "failed", exit_code: 69,
              exit_origin: "task", task_exit_code: 69, started_at: $start, finished_at: .finished_at,
              duration_ms: .duration_ms, dry_run: true, progress: 86, message: "Task failed.",
              data: .data, logs: {stdout: "stdout.log", stderr: "stderr.log", combined: "output.log", events: "events.jsonl"}}
        and (.duration_ms | type == "number" and . >= 0)
        and (.finished_at | test("^[0-9-]+T[0-9:]+Z$")) and (.data.payload | length == 200000)
    ' "$_NLZ_RUN_DIR/result.json" >/dev/null
    run _nlz_run_finalize failed 69 task 69 'Another result.'
    [[ $status == 70 ]]
}

@test 'a rejected invocation records framework origin and the bootstrap VERSION fallback' {
    local expected
    IFS= read -r expected <"$_NLZ_ROOT/VERSION"
    unset _NLZ_VERSION
    _nlz_run_create "$TASK"
    _nlz_run_state validating
    _nlz_run_finalize rejected 69 framework null 'Dependency missing.'
    jq -e --arg version "$expected" '.framework_version == $version and .status == "rejected" and .exit_code == 69
        and .exit_origin == "framework" and .task_exit_code == null and .dry_run == false' \
        "$_NLZ_RUN_DIR/result.json" >/dev/null
}

@test 'finalize discards bad snapshots without discarding the task exit status' {
    local data progress issue
    umask 077
    for issue in malformed oversized symlink incomplete; do
        start_running
        data=$_NLZ_RUN_DIR/task-result.json
        progress=$_NLZ_RUN_DIR/progress.json
        case $issue in
            malformed) printf '{} {}\n' >"$data" ;;
            oversized) truncate -s 1048577 -- "$data" ;;
            symlink) ln -s -- "$_NLZ_RUN_DIR/metadata.json" "$data" ;;
            incomplete) printf '%s\n' '{"schema_version":1,"percent":20}' >"$progress" ;;
        esac
        _nlz_run_finalize failed 42 task 42 'Task failed.'
        jq -e '.status == "failed" and .exit_code == 42 and .exit_origin == "task" and .task_exit_code == 42
            and .data == {} and .progress == null and (.message | contains("Discarded"))' \
            "$_NLZ_RUN_DIR/result.json" >/dev/null
        _nlz_run_cleanup
    done
}

@test 'a stage-only progress snapshot is valid and does not fabricate a percentage' {
    umask 077
    start_running
    printf '%s\n' '{"schema_version":1,"sequence":1,"percent":null,"stage":"Collecting","updated_at":"2026-12-14T13:17:04Z"}' \
        >"$_NLZ_RUN_DIR/progress.json"
    _nlz_run_finalize success 0 task 0 'Done.'
    jq -e '.status == "success" and .progress == null and .message == "Done."' "$_NLZ_RUN_DIR/result.json" >/dev/null
}

@test 'a failed result publication does not advance state to terminal' {
    start_running
    export MOCK_MV_REAL
    MOCK_MV_REAL=$(type -P mv)
    mkdir -m 700 -- "$BATS_TEST_TMPDIR/bin"
    cat >"$BATS_TEST_TMPDIR/bin/mv" <<'MOCK'
#!/usr/bin/env bash
[[ ${!#} != */result.json ]] || exit 1
exec "$MOCK_MV_REAL" "$@"
MOCK
    chmod +x -- "$BATS_TEST_TMPDIR/bin/mv"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" run _nlz_run_finalize success 0 task 0 'Done.'
    [[ $status == 74 && ! -e $_NLZ_RUN_DIR/result.json ]]
    jq -e '.state == "running"' "$_NLZ_RUN_DIR/state.json" >/dev/null
    _nlz_run_finalize success 0 task 0 'Done.'
    jq -e '.state == "success"' "$_NLZ_RUN_DIR/state.json" >/dev/null
}

@test 'cleanup does not delete a replacement runtime directory' {
    _nlz_run_create "$TASK"
    local path=$_NLZ_RUN_TMP
    mv -- "$path" "$path.saved"
    mkdir -m 700 -- "$path"
    local rc=0
    _nlz_run_cleanup || rc=$?
    [[ $rc == 77 ]]
    [[ -d $path && -d $path.saved && -f $_NLZ_RUN_DIR/state.json ]]
    flock -n "$_NLZ_RUN_DIR/run.lock" true
}
