#!/usr/bin/env bats

setup() {
    export FG_BASE="$BATS_TEST_TMPDIR"
    export FG_GUARDIAN="$BATS_TEST_DIRNAME/../../lib/nlz/foreground-guardian.sh"
    export FG_SUPERVISION="$BATS_TEST_DIRNAME/../../lib/nlz/supervision.sh" FG_AUTH="$BATS_TEST_DIRNAME/../../lib/nlz/foreground.sh"
    export FG_RUN_STATE="$BATS_TEST_DIRNAME/../../lib/nlz/run-state.sh"
    mkdir -m 700 "$FG_BASE/run" "$FG_BASE/root" "$FG_BASE/root/lib" "$FG_BASE/root/lib/nlz"
    cat >"$FG_BASE/root/lib/nlz/worker.sh" <<'EOF'
printf '%s\0' "$@" >"$NLZ_FOREGROUND_RUN/args.seen"
printf '%s\n' "$BASHPID" >"$NLZ_FOREGROUND_RUN/worker.ready"
while [[ ! -e $NLZ_FOREGROUND_RUN/worker.go ]]; do sleep 0.02; done
printf 'separate stdout\n'
printf 'separate stderr\n' >&2
if [[ ${FG_HANG:-0} == 1 ]]; then trap '' TERM; sleep 20; fi
exit 7
EOF
    printf '%s\0' one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen >"$FG_BASE/args"
    cp -- "$FG_GUARDIAN" "$FG_BASE/root/lib/nlz/foreground-guardian.sh"
    export NLZ_FOREGROUND_ARGS="$FG_BASE/args" NLZ_FOREGROUND_RUN="$FG_BASE/run" NLZ_FOREGROUND_ROOT="$FG_BASE/root"
}

@test 'launcher sends an exact argument vector without shell evaluation' {
    command -v script >/dev/null || skip 'util-linux script is required'
    cat >"$FG_BASE/outer-start" <<'EOF'
set -eu
source "$FG_SUPERVISION"
source "$FG_AUTH"
source "$FG_RUN_STATE"
_NLZ_ROOT=$FG_BASE/root _NLZ_RUN_DIR=$FG_BASE/run _NLZ_RUN_TMP=$FG_BASE
exec {_NLZ_RUN_LOCK_FD}>"$FG_BASE/lock"
signal=''
_nlz_foreground_start one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen '$HOME; touch /tmp/not-executed'
trap '[[ -z ${relay:-} ]] || kill "$relay" 2>/dev/null || :' EXIT
_nlz_foreground_wait_ready
[[ -n $_nlz_supervision_start ]]
touch "$NLZ_FOREGROUND_RUN/worker.go"
_nlz_supervise "$guardian" 5 1 "$relay" "$NLZ_FOREGROUND_RUN"
[[ -z $stop_reason && $worker_exit == 7 ]]
printf '%s\0' one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen '$HOME; touch /tmp/not-executed' >"$FG_BASE/expected"
cmp "$FG_BASE/expected" "$NLZ_FOREGROUND_RUN/args.seen"
relay=''
EOF
    # shellcheck disable=SC2016
    run script -qec '/bin/bash "$FG_BASE/outer-start"' /dev/null </dev/null
    [[ $status == 0 ]]
}

@test 'guardian holds a foreground PTY session until the supervisor releases it' {
    command -v script >/dev/null || skip 'util-linux script is required'
    cat >"$FG_BASE/outer" <<'EOF'
set -eu
trap '[[ -z ${relay:-} ]] || kill "$relay" 2>/dev/null || :' EXIT
script -qec 'exec env --default-signal=INT -- /bin/bash "$FG_GUARDIAN"' /dev/null </dev/tty &
relay=$!
for ((i = 0; i < 200; i++)); do
    [[ -e $NLZ_FOREGROUND_RUN/worker.ready && -e $NLZ_FOREGROUND_RUN/foreground.guardian && -e $NLZ_FOREGROUND_RUN/foreground.worker ]] && break
    sleep 0.02
done
read -r guardian <"$NLZ_FOREGROUND_RUN/foreground.guardian"
read -r worker <"$NLZ_FOREGROUND_RUN/foreground.worker"
source "$FG_SUPERVISION"
source "$FG_AUTH"
_nlz_foreground_authenticate "$relay" "$guardian" "$worker"
[[ $_nlz_supervision_start =~ ^[0-9]+$ ]]
if _nlz_foreground_authenticate "$relay" "$worker" "$guardian"; then exit 90; fi
read -r state ppid pgid sid tty tpgid rest < <(awk '{sub(/^.*\) /, ""); print}' "/proc/$guardian/stat")
[[ $ppid == "$relay" && $pgid == "$guardian" && $sid == "$guardian" && $tpgid == "$guardian" && $tty != 0 ]]
read -r state ppid pgid sid tty tpgid rest < <(awk '{sub(/^.*\) /, ""); print}' "/proc/$worker/stat")
[[ $ppid == "$guardian" && $pgid == "$guardian" && $sid == "$guardian" && $tpgid == "$guardian" ]]
touch "$NLZ_FOREGROUND_RUN/worker.go"
source "$FG_RUN_STATE"
signal=''
if [[ ${FG_HANG:-0} == 1 ]]; then
    _nlz_supervise "$guardian" 1 1 "$relay" "$NLZ_FOREGROUND_RUN"
    if [[ $stop_reason != timeout ]]; then printf 'stop=%s exit=%s\n' "$stop_reason" "$worker_exit"; exit 1; fi
else
    _nlz_supervise "$guardian" 5 1 "$relay" "$NLZ_FOREGROUND_RUN"
    [[ -z $stop_reason && $worker_exit == 7 && $(<"$NLZ_FOREGROUND_RUN/foreground.done") == 7 ]]
fi
relay=''
[[ $(<"$NLZ_FOREGROUND_RUN/stdout.log") == 'separate stdout' ]]
[[ $(<"$NLZ_FOREGROUND_RUN/stderr.log") == 'separate stderr'* ]]
EOF
    # The outer script supplies an actual terminal to the nested relay.
    # shellcheck disable=SC2016
    run script -qec '/bin/bash "$FG_BASE/outer"' /dev/null </dev/null
    [[ $status == 0 ]]
    export FG_HANG=1
    rm -f -- "${FG_BASE:?}/run/"*
    # shellcheck disable=SC2016
    run script -qec '/bin/bash "$FG_BASE/outer"' /dev/null </dev/null
    [[ $status == 0 ]]
}

# TEMPORARY: dump the failing state so CI logs are diagnosable.
teardown() {
    if [[ ${BATS_TEST_COMPLETED:-0} == 1 ]]; then
        return 0
    fi
    printf '\n--- DIAG %s\nstatus=%s\noutput=<<%s>>\nrun: %s\n---\n' \
        "$BATS_TEST_NAME" "${status-}" "${output-}" "${BATS_RUN_COMMAND-}" >&3
}
