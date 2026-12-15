#!/usr/bin/env bats

# shellcheck disable=SC2016 # Fixture scripts expand variables in the worker.

setup() {
    local lib=$BATS_TEST_DIRNAME/../../lib/nlz
    LIB=$BATS_TEST_TMPDIR/lib
    RUN=$BATS_TEST_TMPDIR/test-run
    TASK_TMP=$BATS_TEST_TMPDIR/tmp
    TRUST=$BATS_TEST_TMPDIR/tasks
    TASK=$TRUST/$'test\nfile.sh'
    mkdir -m 700 -- "$LIB" "$RUN" "$TASK_TMP" "$TRUST"
    cp -- "$lib/worker.sh" "$lib/security.sh" "$LIB/"
    # Isolate worker tests from the task API's implementation.
    printf ':\n' >"$LIB/task-api.sh"
}

launch_worker() {
    env -i PATH=/usr/bin:/bin LC_ALL=C setsid --wait \
        /bin/bash --noprofile --norc "$LIB/worker.sh" \
        "$RUN" "$TASK_TMP" test-app test.task 0.4.0 plain 1 debug "$TRUST" user false "$TASK" "$TASK" 0 0 -- "$@"
}

assert_result() {
    jq -e --argjson code "$1" --arg origin "$2" --arg stage "$3" \
        '. == {exit_code: $code, exit_origin: $origin, stage: $stage}' "$RUN/worker-result.json"
}

@test 'worker gates sourcing and passes exact arguments and read-only context to both hooks' {
    printf '[[ $_NLZ_TASK_LOG_LEVEL == debug ]]\ntouch -- "$NLZ_TASK_TMP_DIR/api-loaded"\n' >"$LIB/task-api.sh"
    cat >"$TASK" <<'TASK'
[[ $NLZ_APP_ID == test-app && $NLZ_TASK_ID == test.task && $NLZ_RUN_ID == test-run ]]
[[ $NLZ_FRAMEWORK_VERSION == 0.4.0 && $NLZ_TASK_API_VERSION == 1 ]]
[[ $NLZ_OUTPUT_MODE == plain && $NLZ_NON_INTERACTIVE == 1 && $NLZ_DRY_RUN == 0 ]]
[[ $NLZ_TASK_TMP_DIR == "${NLZ_RUN_DIR%/*}/tmp" ]]
for name in NLZ_APP_ID NLZ_TASK_ID NLZ_RUN_ID NLZ_RUN_DIR NLZ_TASK_TMP_DIR NLZ_DRY_RUN \
    NLZ_NON_INTERACTIVE NLZ_OUTPUT_MODE NLZ_FRAMEWORK_VERSION NLZ_TASK_API_VERSION; do
    [[ $(declare -p "$name") == 'declare -r '* ]]
done
touch -- "$NLZ_TASK_TMP_DIR/plugin-loaded"
validate_task() {
    printf '%s\0' "$@" >"$NLZ_TASK_TMP_DIR/validate-args"
}
run_task() {
    [[ -f $NLZ_TASK_TMP_DIR/validate-args ]]
    printf '%s\0' "$@" >"$NLZ_TASK_TMP_DIR/run-args"
    printf 'task stdout\n'
    printf 'task stderr\n' >&2
}
TASK
    local -a arguments=('' 'two words' '*' '--' $'line\nbreak\n')
    launch_worker "${arguments[@]}" >"$RUN/stdout.log" 2>"$RUN/stderr.log" &
    local launcher=$! deadline=$((SECONDS + 3)) pid sid pgid
    until [[ -f $RUN/worker.ready ]] || ((SECONDS >= deadline)); do sleep 0.02; done
    IFS= read -r pid <"$RUN/worker.ready"
    [[ $pid =~ ^[0-9]+$ ]]
    read -r sid pgid < <(ps -p "$pid" -o sid= -o pgid=)
    [[ $sid == "$pid" && $pgid == "$pid" && $pid != "$$" ]]
    [[ $(stat -c '%a' "$RUN/worker.ready") == 600 ]]
    [[ ! -e $TASK_TMP/api-loaded && ! -e $TASK_TMP/plugin-loaded && ! -e $RUN/worker-result.json ]]
    touch -- "$RUN/worker.go"
    wait "$launcher"
    [[ -f $TASK_TMP/api-loaded && -f $TASK_TMP/plugin-loaded ]]
    printf '%s\0' "${arguments[@]}" >"$TASK_TMP/expected"
    cmp -- "$TASK_TMP/expected" "$TASK_TMP/validate-args"
    cmp -- "$TASK_TMP/expected" "$TASK_TMP/run-args"
    [[ $(<"$RUN/stdout.log") == 'task stdout' && $(<"$RUN/stderr.log") == 'task stderr' ]]
    [[ $(stat -c '%a' "$RUN/worker-result.json") == 600 ]]
    assert_result 0 task run
}

@test 'validation failure preserves the task status and prevents the run hook' {
    cat >"$TASK" <<'TASK'
validate_task() {
    /bin/bash -c 'exit 70'
    touch -- "$NLZ_TASK_TMP_DIR/validated"
}
run_task() {
    touch -- "$NLZ_TASK_TMP_DIR/ran"
}
TASK
    touch -- "$RUN/worker.go"
    run launch_worker
    [[ $status == 70 && ! -e $TASK_TMP/validated && ! -e $TASK_TMP/ran ]]
    assert_result 70 task validate
}

@test 'run keeps errexit active within command substitutions and preserves failures' {
    cat >"$TASK" <<'TASK'
run_task() {
    local value
    value=$(/bin/bash -c 'exit 64'; printf 'must not run')
    printf '%s\n' "$value" >"$NLZ_TASK_TMP_DIR/ran"
}
TASK
    touch -- "$RUN/worker.go"
    run launch_worker
    [[ $status == 64 && ! -e $TASK_TMP/ran ]]
    assert_result 64 task run
}

@test 'missing run hook is a framework loading failure' {
    printf 'validate_task() { touch -- "$NLZ_TASK_TMP_DIR/validated"; }\n' >"$TASK"
    touch -- "$RUN/worker.go"
    run launch_worker
    [[ $status == 64 && ! -e $TASK_TMP/validated ]]
    assert_result 64 framework loading
}

@test 'framework sources fail in strict mode before loading a plugin' {
    printf 'false\ntouch -- "$NLZ_TASK_TMP_DIR/not-strict"\n' >"$LIB/task-api.sh"
    printf 'touch -- "$NLZ_TASK_TMP_DIR/loaded"\n' >"$TASK"
    touch -- "$RUN/worker.go"
    run launch_worker
    [[ $status == 64 && ! -e $TASK_TMP/not-strict && ! -e $TASK_TMP/loaded ]]
    assert_result 64 framework loading
}

@test 'worker rejects a task with unsafe permissions without sourcing it' {
    printf 'touch -- "$NLZ_TASK_TMP_DIR/loaded"\n' >"$TASK"
    chmod g+w -- "$TASK"
    touch -- "$RUN/worker.go"
    run launch_worker
    [[ $status == 77 && ! -e $TASK_TMP/loaded ]]
    assert_result 77 framework loading
}

@test 'worker rejects a canonical path that differs only by a trailing newline' {
    # Simulate the checker returning a different filename (plus its delimiter).
    printf '_nlz_plugin_file_check() { printf "%%s\\n\\n" "$1"; }\n' >"$LIB/security.sh"
    printf 'touch -- "$NLZ_TASK_TMP_DIR/loaded"\n' >"$TASK"
    touch -- "$RUN/worker.go"
    run launch_worker
    [[ $status == 77 && ! -e $TASK_TMP/loaded ]]
    assert_result 77 framework loading
}

@test 'worker rechecks Bash syntax before sourcing any part of the task' {
    printf '%s\n' 'touch -- "$NLZ_TASK_TMP_DIR/loaded"' 'run_task() { :; }' 'if' >"$TASK"
    touch -- "$RUN/worker.go"
    run launch_worker
    [[ $status == 64 && ! -e $TASK_TMP/loaded ]]
    assert_result 64 framework loading
}

@test 'worker times out waiting for the gate without loading the task API or plugin' {
    printf 'touch -- "$NLZ_TASK_TMP_DIR/api-loaded"\n' >"$LIB/task-api.sh"
    printf 'touch -- "$NLZ_TASK_TMP_DIR/plugin-loaded"\n' >"$TASK"
    run timeout 12s env -i PATH=/usr/bin:/bin LC_ALL=C /bin/bash --noprofile --norc "$LIB/worker.sh" \
        "$RUN" "$TASK_TMP" test-app test.task 0.4.0 plain 1 debug "$TRUST" user false "$TASK" "$TASK" 0 0 --
    [[ $status == 70 && -f $RUN/worker.ready ]]
    [[ ! -e $TASK_TMP/api-loaded && ! -e $TASK_TMP/plugin-loaded ]]
    assert_result 70 framework loading
}

# TEMPORARY: dump the failing state so CI logs are diagnosable.
teardown() {
    if [[ ${BATS_TEST_COMPLETED:-0} == 1 ]]; then
        return 0
    fi
    printf '\n--- DIAG %s\nstatus=%s\noutput=<<%s>>\nrun: %s\n---\n' \
        "$BATS_TEST_NAME" "${status-}" "${output-}" "${BATS_RUN_COMMAND-}" >&3
}
