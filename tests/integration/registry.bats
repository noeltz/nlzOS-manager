#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    app="$BATS_TEST_TMPDIR/Registry Test"
    export HOME="$BATS_TEST_TMPDIR/Home With Spaces"
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/Config" XDG_DATA_HOME="$BATS_TEST_TMPDIR/Data"
    export NLZ_TEST_MARKER="$BATS_TEST_TMPDIR/plugin-ran"
    # shellcheck disable=SC2016
    literal_title='$(touch ignored)'
    unset NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR
    umask 077
    mkdir -p -- "$app/tasks.d" "$XDG_DATA_HOME/nlz-registry-test/tasks.d"
    jq '.id = "nlz-registry-test"' "$root/application.json" >"$app/application.json"
}

run_app() {
    bash -c 'set -Eeuo pipefail; shopt -s inherit_errexit; umask 077; source -- "$1"; shift; nlz_main --application "$@"' bash \
        "$root/lib/nlz/bootstrap.sh" "$app/application.json" "$@"
}

make_task() {
    local file=$1 id=$2 order=${3:-100} api=${4:-1} requirement=${5:-}
    {
        printf '#!/usr/bin/env bash\n# NLZ-TASK: 1\n# ID: %s\n' "$id"
        printf '%s\n' "# TITLE: $literal_title" '# DESC: A metadata-only test.' '# VERSION: 1.0.0'
        printf '# API: %s\n# ORDER: %s\n# REQUIRES: %s\n' "$api" "$order" "$requirement"
        # shellcheck disable=SC2016
        printf '%s\n' '# SUDO: no' '# CONFIRM: no' '# RISK: read-only' '# END-METADATA' \
            'printf "bad" >"${NLZ_TEST_MARKER:?}"' 'run_task() { :; }'
    } >"$file"
}

@test 'discovery and validation do not execute plugins and identity does not depend on filenames' {
    local file="$app/tasks.d/"$'filename\nwith spaces.sh'
    make_task "$file" demo.first 2
    make_task "$app/tasks.d/a.sh" demo.other 1
    run --separate-stderr run_app tasks --json
    [[ $status == 0 && -z $stderr ]]
    jq -se 'length == 1 and (.[0].tasks | map(.id) == ["demo.other", "demo.first"] and all(.[]; .available and (has("path") | not)))' <<<"$output"
    run --separate-stderr run_app task show demo.first
    [[ $status == 0 && $output == *"$literal_title"* && -z $stderr ]]
    run --separate-stderr run_app task validate "$file"
    [[ $status == 0 && $output == *'static check only'* && -z $stderr ]]
    [[ ! -e $NLZ_TEST_MARKER ]]
}

@test 'duplicate IDs are disabled across origins and unsupported APIs and dependencies are reported' {
    make_task "$app/tasks.d/first.sh" demo.duplicate
    make_task "$XDG_DATA_HOME/nlz-registry-test/tasks.d/second.sh" demo.duplicate
    make_task "$app/tasks.d/old.sh" demo.old 100 2
    make_task "$app/tasks.d/missing.sh" demo.missing 100 1 nlz-test-command-not-installed
    run --separate-stderr run_app tasks --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '(.tasks | length == 4 and all(.[]; .available == false)) and
        ([.tasks[] | select(.id == "demo.duplicate") | .unavailable_reasons] == [["duplicate task ID"], ["duplicate task ID"]]) and
        ([.tasks[] | select(.id == "demo.old") | .unavailable_reasons] == [["unsupported task API"]]) and
        ([.tasks[] | select(.id == "demo.missing") | .unavailable_reasons] == [["missing dependency: nlz-test-command-not-installed"]])' <<<"$output"
    run --separate-stderr run_app task show demo.duplicate
    [[ $status == 64 && -z $output && $stderr == *'duplicate task ID'* ]]
    [[ ! -e $NLZ_TEST_MARKER ]]
}

@test 'unsafe or invalid tasks are excluded while doctor preserves discovery diagnostics' {
    make_task "$app/tasks.d/world-writable.sh" demo.unsafe
    chmod 666 -- "$app/tasks.d/world-writable.sh"
    ln -s -- world-writable.sh "$app/tasks.d/link.sh"
    printf '%s\n' 'invalid metadata' >"$app/tasks.d/bad.sh"
    make_task "$app/tasks.d/syntax.sh" demo.syntax
    printf '%s\n' 'if' >>"$app/tasks.d/syntax.sh"
    make_task "$app/tasks.d/dry-run.sh" demo.dry-run
    sed -i '/^# END-METADATA/i# DRY_RUN: yes' "$app/tasks.d/dry-run.sh"
    run --separate-stderr run_app tasks --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '.tasks == []' <<<"$output"
    # Skipped plugins never appear in the listing, so the text form must point at
    # the command that explains them.
    run --separate-stderr run_app tasks
    [[ $status == 0 && -z $stderr ]]
    [[ $output == *'5 plugin diagnostics hidden; run nlz doctor for details.'* ]]
    run --separate-stderr run_app doctor --json
    [[ $status == 64 && -z $stderr ]]
    jq -e '.plugin_registry.diagnostics | map(.detail) == ["invalid or unsupported plugin metadata", "invalid Bash syntax or task hook", "unsafe plugin file", "invalid Bash syntax or task hook", "unsafe plugin file"]' <<<"$output"
    run --separate-stderr run_app task show ../escape
    [[ $status == 2 && -z $output && $stderr == *'invalid task ID'* ]]
    [[ ! -e $NLZ_TEST_MARKER ]]
}
