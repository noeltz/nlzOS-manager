#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    ((EUID != 0)) || skip 'preview refuses running tasks as root'
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    app="$BATS_TEST_TMPDIR/history app"
    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config" XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
    export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state" XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
    unset NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR
    umask 077
    runs="$XDG_STATE_HOME/nlz-history-test/runs"
    mkdir -p -- "$app/tasks.d" "$HOME" "$XDG_CONFIG_HOME/nlz-history-test" "$XDG_STATE_HOME"
    jq '.id = "nlz-history-test" | .name = "History Test"' "$root/application.json" >"$app/application.json"
    printf '%s\n' '{"logging":{"max_runs":1000,"retention_days":30}}' \
        >"$XDG_CONFIG_HOME/nlz-history-test/config.json"
    chmod 600 "$XDG_CONFIG_HOME/nlz-history-test/config.json"
    chmod 700 "$XDG_CONFIG_HOME/nlz-history-test" "$XDG_CONFIG_HOME"
    plugin echoer <<'BASH'
run_task() {
    task_info 'visible on stdout'
    printf 'stdout line\n'
    printf 'stderr line\n' >&2
}
BASH
    plugin failing <<'BASH'
run_task() {
    printf 'failure detail\n' >&2
    return 9
}
BASH
    plugin other <<'BASH'
run_task() { task_info 'other task'; }
BASH
}

run_app() {
    bash -c 'set -Eeuo pipefail; shopt -s inherit_errexit; source -- "$1"; shift; nlz_main --application "$@"' bash \
        "$root/lib/nlz/bootstrap.sh" "$app/application.json" "$@"
}

plugin() {
    local name=$1
    {
        printf '#!/usr/bin/env bash\n# NLZ-TASK: 1\n# ID: test.%s\n' "$name"
        printf '%s\n' '# TITLE: History test' '# DESC: A local fixture.' '# CATEGORY: Test'
        printf '%s\n' '# VERSION: 1.0.0' '# API: 1' '# SUDO: no' '# CONFIRM: no'
        printf '%s\n' '# RISK: read-only' '# PROGRESS: indeterminate' '# INTERACTIVE: no'
        printf '%s\n' '# DRY_RUN: no' '# END-METADATA'
        command cat
    } >"$app/tasks.d/$name.sh"
}

# Write a finalized run directory that the history reader must accept.
fake_run() {
    local id=$1 app_id=${2:-nlz-history-test} status=${3:-success} mode=${4:-700}
    mkdir -p -- "$runs/$id"
    printf '{"schema_version":1,"run_id":"%s","application_id":"%s","task_id":"test.echoer","task_version":"1.0.0","framework_version":"0.9.0","status":"%s","exit_code":0,"exit_origin":"task","task_exit_code":0,"started_at":"2020-01-01T00:00:00Z","finished_at":"2020-01-01T00:00:01Z","duration_ms":1000,"dry_run":false,"progress":{"type":"indeterminate"},"message":"ok","data":null,"logs":{"stdout":"stdout.log","stderr":"stderr.log","combined":"output.log","events":"events.jsonl"}}\n' \
        "$id" "$app_id" "$status" >"$runs/$id/result.json"
    chmod "$mode" "$runs/$id"
    chmod 600 "$runs/$id/result.json"
}

@test 'history is empty and successful before any run' {
    run --separate-stderr run_app history
    [[ $status == 0 ]]
    [[ $output == *'no runs recorded'* ]]
    run --separate-stderr run_app history --json
    [[ $status == 0 ]]
    jq -e '.schema_version == 1 and .application_id == "nlz-history-test" and .limit == 20 and .runs == []' <<<"$output"
}

@test 'history reports finished runs newest first with status and task' {
    run --separate-stderr run_app run test.echoer
    [[ $status == 0 ]]
    run --separate-stderr run_app run test.failing
    [[ $status == 9 ]]
    run --separate-stderr run_app history --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '
        (.runs | length) == 2
        and (.runs[0].task_id == "test.failing" and .runs[0].status == "failed")
        and (.runs[1].task_id == "test.echoer" and .runs[1].status == "success")
        and (.runs[0].run_id != .runs[1].run_id)
    ' <<<"$output" || {
        printf 'history document: %s\n' "$output" >&3
        return 1
    }
    run --separate-stderr run_app history
    [[ $status == 0 ]]
    [[ $output == *'RUN_ID'* && $output == *'test.failing'* && $output == *'success'* ]]
}

@test 'history filters by limit, task and status and rejects invalid filters' {
    run_app run test.echoer >/dev/null 2>&1
    run --separate-stderr run_app run test.failing
    [[ $status == 9 ]]
    run_app run test.echoer >/dev/null 2>&1
    run --separate-stderr run_app history --json --limit 1
    jq -e '.limit == 1 and (.runs | length) == 1' <<<"$output"
    run --separate-stderr run_app history --json --task test.echoer
    jq -e '(.runs | length) == 2 and all(.runs[]; .task_id == "test.echoer")' <<<"$output"
    run --separate-stderr run_app history --json --status failed
    jq -e '(.runs | length) == 1 and .runs[0].status == "failed"' <<<"$output"
    run --separate-stderr run_app history --limit 0
    [[ $status == 2 ]]
    run --separate-stderr run_app history --status bogus
    [[ $status == 2 ]]
    run --separate-stderr run_app history --task '../escape'
    [[ $status == 2 ]]
    run --separate-stderr run_app history unexpected
    [[ $status == 2 ]]
    run --separate-stderr run_app tasks --limit 5
    [[ $status == 2 ]]
}

@test 'logs show stored streams with bounded control stripping' {
    run --separate-stderr run_app run test.echoer
    run --separate-stderr run_app history --json
    run_id=$(jq -er '.runs[0].run_id' <<<"$output")
    run --separate-stderr run_app logs "$run_id"
    [[ $status == 0 && -z $stderr ]]
    [[ $output == *'stdout line'* && $output == *'stderr line'* ]]
    run --separate-stderr run_app logs "$run_id" --stream stdout
    [[ $output == *'stdout line'* && $output != *'stderr line'* ]]
    run --separate-stderr run_app logs "$run_id" --stream stderr
    [[ $output == *'stderr line'* && $output != *'stdout line'* ]]
    run --separate-stderr run_app logs "$run_id" --lines 1
    [[ $status == 0 ]]
    [[ $output == *'stderr line'* ]]
    run --separate-stderr run_app logs "$run_id" --stream events
    [[ $status == 0 ]]
    [[ $output == *'"event"'* && $output == *'visible on stdout'* ]]
    run --separate-stderr run_app logs "$run_id" --stream all
    [[ $status == 2 ]]
    run --separate-stderr run_app logs "$run_id" --json
    [[ $status == 2 ]]
}

@test 'logs neutralise C1, bidi and malformed bytes a hostile task writes' {
    fake_run 20200101T000000Z-c0ffee00
    printf 'plain \033[31mred\302\233c1\342\200\256bidi\377bad end\n' \
        >"$runs/20200101T000000Z-c0ffee00/stdout.log"
    chmod 600 "$runs/20200101T000000Z-c0ffee00/stdout.log"
    run --separate-stderr run_app logs 20200101T000000Z-c0ffee00 --stream stdout
    [[ $status == 0 && -z $stderr ]]
    [[ $output == *'plain [31mredc1bidibad end'* ]]
    for byte in $'\033' $'\302\233' $'\342\200\256' $'\377'; do
        [[ $output != *"$byte"* ]] || fail "unsanitised byte survived: $byte"
    done
}

@test 'logs refuse unknown runs, foreign runs and traversal' {
    run --separate-stderr run_app logs 20200101T000000Z-deadbeef
    [[ $status == 66 ]]
    fake_run 20200101T000000Z-deadbeef other-app
    run --separate-stderr run_app logs 20200101T000000Z-deadbeef
    [[ $status == 66 ]]
    run --separate-stderr run_app history --json
    jq -e '.runs == []' <<<"$output"
    run --separate-stderr run_app logs ../../etc
    [[ $status == 2 ]]
    run --separate-stderr run_app logs ''
    [[ $status == 2 ]]
}

@test 'history ignores writable run directories and foreign records' {
    fake_run 20200101T000000Z-aaaaaaaa
    fake_run 20200101T000000Z-bbbbbbbb other-app
    fake_run 20200101T000000Z-cccccccc nlz-history-test success 755
    run --separate-stderr run_app history --json
    [[ $status == 0 ]]
    jq -e '[.runs[].run_id] == ["20200101T000000Z-aaaaaaaa"]' <<<"$output"
}

@test 'retention removes only finalized runs beyond the limits' {
    fake_run 20200101T000000Z-aaaaaaaa
    fake_run 20200102T000000Z-bbbbbbbb
    fake_run 20200103T000000Z-cccccccc
    mkdir -p -- "$runs/20200104T000000Z-dddddddd"
    run bash -c '
        source "$1/lib/nlz/constants.sh"; source "$1/lib/nlz/errors.sh"
        source "$1/lib/nlz/paths.sh"; source "$1/lib/nlz/history.sh"
        _NLZ_APP_ID=nlz-history-test
        _nlz_history_enforce 3650 2
    ' bash "$root"
    [[ $status == 0 ]]
    [[ $output == '1' ]]
    [[ -d $runs/20200103T000000Z-cccccccc ]]
    [[ -d $runs/20200104T000000Z-dddddddd ]]
    [[ ! -e $runs/20200101T000000Z-aaaaaaaa ]]
    [[ -d $runs/20200102T000000Z-bbbbbbbb ]]
    run bash -c '
        source "$1/lib/nlz/constants.sh"; source "$1/lib/nlz/errors.sh"
        source "$1/lib/nlz/paths.sh"; source "$1/lib/nlz/history.sh"
        _NLZ_APP_ID=nlz-history-test
        _nlz_history_enforce 30 1000
    ' bash "$root"
    [[ $status == 0 && $output == '2' ]]
    [[ -d $runs/20200104T000000Z-dddddddd ]]
    [[ ! -e $runs/20200102T000000Z-bbbbbbbb && ! -e $runs/20200103T000000Z-cccccccc ]]
}

@test 'a finished run is durable before retention prunes anything' {
    printf '%s\n' '{"logging":{"max_runs":1,"retention_days":3650}}' \
        >"$XDG_CONFIG_HOME/nlz-history-test/config.json"
    # Two runs prune the first one; a failure here is an I/O error in the run
    # path, so keep the message instead of discarding it.
    run run_app run test.echoer
    [[ $status == 0 ]] || {
        printf '%s\n' "$output" >&2
        return 1
    }
    run run_app run test.echoer
    [[ $status == 0 ]] || {
        printf '%s\n' "$output" >&2
        return 1
    }
    run --separate-stderr run_app history --json
    jq -e '(.runs | length) == 1' <<<"$output"
    [[ $(find "$runs" -maxdepth 1 -type d | wc -l) == 2 ]]
}
