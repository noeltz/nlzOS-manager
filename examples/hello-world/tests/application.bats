#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    ((EUID != 0)) || skip 'the framework refuses running tasks as root'
    root=$(cd -- "$BATS_TEST_DIRNAME/../../.." && pwd -P)
    app=$(cd -- "$BATS_TEST_DIRNAME/.." && pwd -P)
    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
    export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
    unset XDG_DATA_HOME XDG_CACHE_HOME XDG_RUNTIME_DIR NO_COLOR
    # Start from a clean framework environment.
    while IFS= read -r name; do
        unset -- "$name"
    done < <(compgen -e NLZ_ || :)
    umask 077
    mkdir -p -- "$HOME"
}

run_app() {
    bash -c 'set -Eeuo pipefail; shopt -s inherit_errexit; umask 077; source -- "$1"; shift; nlz_main --application "$@"' bash \
        "$root/lib/nlz/bootstrap.sh" "$app/application.json" "$@"
}

@test 'all nine demonstration tasks pass static metadata validation' {
    local file count=0
    for file in "$app"/tasks.d/*.sh; do
        run --separate-stderr run_app task validate "$file" --json
        if [[ $status != 0 ]]; then
            printf 'validation failed for %s: %s\n' "$file" "$stderr"
            return 1
        fi
        if ! jq -e '.valid == true' <<<"$output"; then
            printf 'unexpected validation result for %s: %s\n' "$file" "$output"
            return 1
        fi
        count=$((count + 1))
    done
    [[ $count == 9 ]]
}

@test 'the task listing reports all nine demonstration IDs' {
    local id
    run --separate-stderr run_app tasks --plain
    [[ $status == 0 && -z $stderr ]]
    [[ $(grep -c '^demo\.' <<<"$output") == 9 ]]
    for id in \
        demo.hello demo.progress demo.spinner demo.failure demo.cancel \
        demo.arguments demo.json demo.confirm demo.dryrun; do
        if ! grep -q "^$id  " <<<"$output"; then
            printf 'missing task %s in listing:\n%s\n' "$id" "$output"
            return 1
        fi
    done
}

@test 'a successful demonstration task exits zero in plain and JSON modes' {
    run --separate-stderr run_app run demo.hello --plain
    [[ $status == 0 && $stderr == *'Run '*': success'* ]]

    run --separate-stderr run_app run demo.hello --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '.status == "success" and .task_id == "demo.hello" and .exit_origin == "task" and .task_exit_code == 0' <<<"$output"
}

@test 'the failure demonstration preserves status 42 through the framework' {
    run --separate-stderr run_app run demo.failure --plain
    [[ $status == 42 && $stderr == *'Run '*': failed'* ]]

    run --separate-stderr run_app run demo.failure --json
    [[ $status == 42 && -z $stderr ]]
    jq -e '.status == "failed" and .exit_origin == "task" and .task_exit_code == 42' <<<"$output"
}

@test 'the JSON demonstration returns one document and nothing on stdout itself' {
    run --separate-stderr run_app run demo.json --json
    [[ $status == 0 && -z $stderr ]]
    jq -se 'length == 1
        and (.[0] | .status == "success"
            and .task_id == "demo.json"
            and .data == {example: true, message: "Hello, structured world."})' <<<"$output"
}

@test 'arguments reach the task unchanged and appear in the JSON result' {
    run --separate-stderr run_app run demo.arguments --json -- 'two words' '' -x $'one\ntwo'
    [[ $status == 0 && -z $stderr ]]
    jq -e '.status == "success"
        and .data.count == 4
        and .data.arguments == ["two words", "", "-x", "one\ntwo"]' <<<"$output"
}

@test 'a confirmed read-only task refuses automation until approved' {
    run --separate-stderr run_app run demo.confirm --json
    [[ $status == 77 && -z $output && $stderr == *'requires confirmation'* ]]

    run --separate-stderr run_app run demo.confirm --plain --yes
    [[ $status == 0 && $output == *'Approval was observed before this task ran.'* ]]
}

@test 'a dry run plans without running and a normal run performs the steps' {
    run --separate-stderr run_app run demo.dryrun --plain --dry-run
    [[ $status == 0 && $output == *'Planned step 1'* && $output != *'Performed step 1'* ]]

    run --separate-stderr run_app run demo.dryrun --json --dry-run
    [[ $status == 0 && -z $stderr ]]
    jq -e '.dry_run == true and .data == {steps: ["greet", "report", "finish"]}' <<<"$output"

    run --separate-stderr run_app run demo.dryrun --plain
    [[ $status == 0 && $output == *'Performed step 1'* && $output != *'Planned step 1'* ]]

    run --separate-stderr run_app run demo.dryrun --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '.dry_run == false and .data == {performed: true}' <<<"$output"
}
