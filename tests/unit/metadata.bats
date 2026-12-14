#!/usr/bin/env bats

setup() {
    source -- "$BATS_TEST_DIRNAME/../../lib/nlz/metadata.sh"
    source -- "$BATS_TEST_DIRNAME/../../lib/nlz/validation.sh"
    task="$BATS_TEST_TMPDIR/test plug-in.sh"
}

header() {
    printf '%s\n' '#!/usr/bin/env bash' "# NLZ-TASK: ${schema:-1}" \
        "# ID: ${id-demo.example-task}" "# TITLE: ${title-Example task}" \
        "# DESC: ${description-An example.}" "# VERSION: ${version-1.0.0}" \
        "# API: ${api-1}" "# SUDO: ${sudo-no}" "# CONFIRM: ${confirm-no}" "# RISK: ${risk-read-only}"
}

write_task() {
    {
        header
        if (($#)); then printf '%s\n' "$@"; fi
        printf '%s\n' '# END-METADATA' 'run_task() { :; }'
    } >"$task"
}

@test 'metadata is one canonical JSON object with all defaults' {
    write_task
    run _nlz_metadata_parse "$task"
    [[ $status == 0 && ${#lines[@]} == 1 ]]
    [[ $output == '{"api":1,"category":"General","confirmation":false,"description":"An example.","dry_run":false,"id":"demo.example-task","interactive":false,"order":100,"progress":"indeterminate","requires":[],"risk":"read-only","sudo":false,"tags":[],"title":"Example task","version":"1.0.0"}' ]]
}

@test 'accepts explicit fields and never interprets shell expressions as code' {
    # shellcheck disable=SC2016 # Intentional literal task metadata.
    local title='$(touch marker) `touch marker` "quoted" \path'
    cd -- "$BATS_TEST_TMPDIR"
    # shellcheck disable=SC2016 # Intentional literal tag.
    version=2.3.4-rc.2+build sudo=yes confirm=yes risk=modifying write_task \
        '# CATEGORY: System Tools' '# REQUIRES:  bash   jq g++ ' '# PROGRESS: determinate' \
        '# INTERACTIVE: yes' '# DRY_RUN: yes' '# ORDER: 008' '# TAGS:  one   two $(noop) '
    run _nlz_metadata_parse "$task"
    [[ $status == 0 && ! -e marker ]]
    jq -e --arg title "$title" '.title == $title and .category == "System Tools" and
        .version == "2.3.4-rc.2+build" and .sudo and .confirmation and .risk == "modifying" and
        .requires == ["bash", "jq", "g++"] and .progress == "determinate" and .interactive and
        .dry_run and .order == 8 and .tags == ["one", "two", "$(noop)"]' <<<"$output"
}

@test 'quotes and backslashes in titles and tags round-trip through JSON escaping' {
    local title='He said "hi" \\ and left' tag='back\\slash'
    title=$title write_task "# TAGS: $tag"
    run _nlz_metadata_parse "$task"
    [[ $status == 0 ]]
    jq -e --arg title "$title" --arg tag "$tag" '.title == $title and .tags == [$tag]' <<<"$output"
}

@test 'rejects malformed or duplicate fields, absent required fields and missing marker' {
    local field
    for field in '# TYPO: yes' '# ID: demo.other' '# SUDO: true' '# INTERACTIVE: 1' '# DRY_RUN: maybe' \
        '# PROGRESS: percent' '# ORDER: 10000' '# ORDER: -1' '# REQUIRES: /usr/bin/jq' '# TAGS no colon'; do
        write_task "$field"
        run _nlz_metadata_parse "$task"
        [[ $status == 64 && -z $output ]]
    done
    write_task
    sed -i '/^# TITLE:/d' "$task"
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
    header >"$task"
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
}

@test 'validates task IDs, SemVer, character lengths and risk confirmation' {
    local bad_id title description version
    for bad_id in System.Health 'system health' ../backup 'system;backup' system..health system-cache.health a; do
        run _nlz_task_id_valid "$bad_id"
        [[ $status == 1 ]]
    done
    printf -v bad_id '%063d' 0
    _nlz_task_id_valid "a.b${bad_id:0:61}"
    run _nlz_task_id_valid "a.b${bad_id:0:62}"
    [[ $status == 1 ]]
    for version in 1.0 01.0.0 1.0.0-01 1.0.0+; do
        write_task
        run _nlz_metadata_parse "$task"
        [[ $status == 64 ]]
    done
    version=1.0.0
    risk=destructive write_task
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
    printf -v title 'é%.0s' {1..100}
    printf -v description 'd%.0s' {1..500}
    version=0.1.0 write_task
    run _nlz_metadata_parse "$task"
    [[ $status == 0 ]]
    title=${title}é write_task
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
    description=${description}d write_task
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
}

@test 'REQUIRES is bounded so discovery cannot spawn unbounded probes' {
    local many=''
    local i
    for i in {1..16}; do many+="cmd$i "; done
    write_task "# REQUIRES: $many"
    run _nlz_metadata_parse "$task"
    [[ $status == 0 ]]
    jq -e '(.requires | length) == 16' <<<"$output"
    many+="cmd17 "
    write_task "# REQUIRES: $many"
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
    [[ -z $output ]]
}

@test 'metadata fields, markers, IDs and task declarations stay case-sensitive' {
    shopt -s nocasematch
    run _nlz_task_id_valid Demo.example
    [[ $status == 1 ]]
    write_task '# tags: one'
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
    {
        header
        printf '%s\n' '# End-Metadata' 'run_task() { :; }'
    } >"$task"
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
    {
        header
        printf '%s\n' '# END-METADATA' 'RUN_TASK() { :; }'
    } >"$task"
    run _nlz_task_static_validate "$task"
    [[ $status == 64 ]]
}

@test 'distinguishes malformed versions from unsupported API and header schema' {
    api=27 write_task
    run _nlz_metadata_parse "$task"
    [[ $status == 78 && ${#lines[@]} == 1 ]]
    jq -e '.api == 27 and .id == "demo.example-task"' <<<"$output"
    schema=2 write_task
    run _nlz_metadata_parse "$task"
    [[ $status == 78 && -z $output ]]
    api=2 write_task '# ORDER: 10000'
    run _nlz_metadata_parse "$task"
    [[ $status == 64 && -z $output ]]
    for api in 0 01 -1 1.0 x ''; do
        write_task
        run _nlz_metadata_parse "$task"
        [[ $status == 64 && -z $output ]]
    done
}

@test 'rejects NUL, tab, CR, DEL and C1 controls in the header' {
    local control
    for control in $'\t' $'\r' $'\x1b' $'\x7f' $'\xc2\x85'; do
        write_task "# TAGS: a${control}b"
        run _nlz_metadata_parse "$task"
        [[ $status == 64 ]]
    done
    {
        header
        printf '# TAGS: a\0b\n# END-METADATA\n'
    } >"$task"
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
    {
        header
        printf '# END-METADATA\0\n'
    } >"$task"
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
}

@test 'enforces a byte bound before scanning and ignores everything after the marker' {
    local base padding
    base=$({
        header
        printf '# TAGS: \n# END-METADATA\n'
    } | wc -c)
    padding=$((16384 - base))
    {
        header
        printf '# TAGS: %*s\n# END-METADATA\n' "$padding" ''
        printf '\0\t\r%32768s' ''
    } >"$task"
    run _nlz_metadata_parse "$task"
    [[ $status == 0 ]]
    {
        header
        printf '# TAGS: %*s\n# END-METADATA\n' "$((padding + 1))" ''
    } >"$task"
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
    {
        header
        printf '# TAGS: %*s\n# END-METADATAX\n' "$((padding + 1))" ''
    } >"$task"
    run _nlz_metadata_parse "$task"
    [[ $status == 64 ]]
}

@test 'static validation checks syntax and declarations without running plugin or startup hooks' {
    cd -- "$BATS_TEST_TMPDIR"
    printf 'touch startup\n' >startup.sh
    write_task '# DRY_RUN: yes'
    printf '%s\n' 'touch plugin' 'function plan_task ()' '{ :; }' >>"$task"
    BASH_ENV="$PWD/startup.sh" ENV="$PWD/startup.sh" run _nlz_task_static_validate "$task"
    [[ $status == 0 && ! -e startup && ! -e plugin ]]
    jq -e '.dry_run' <<<"$output"
    printf '%s\n' 'if true; then' >>"$task"
    run _nlz_task_static_validate "$task"
    [[ $status == 64 ]]
}

@test 'static validation rejects missing run and dry-run declarations' {
    write_task '# DRY_RUN: yes'
    printf '%s\n' '# plan_task() { :; }' 'printf "%s\n" "plan_task() { :; }"' >>"$task"
    run _nlz_task_static_validate "$task"
    [[ $status == 64 ]]
    {
        header
        printf '%s\n' '# END-METADATA' 'run_task { :; }'
    } >"$task"
    run _nlz_task_static_validate "$task"
    [[ $status == 64 ]]
    {
        header
        printf '%s\n' '# END-METADATA' 'run_task' 'function plan_task { :; }'
    } >"$task"
    run _nlz_task_static_validate "$task"
    [[ $status == 64 ]]
    api=2 write_task
    run _nlz_task_static_validate "$task"
    [[ $status == 78 && -z $output ]]
}
