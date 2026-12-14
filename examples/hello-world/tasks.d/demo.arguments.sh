#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.arguments
# TITLE: Arguments
# DESC: Report the arguments forwarded by the caller and return them as JSON.
# CATEGORY: Demo
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# PROGRESS: none
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 60
# TAGS: demo arguments
# END-METADATA

run_task() {
    local index payload
    printf 'Received %d argument(s).\n' "$#"
    for ((index = 1; index <= $#; index++)); do
        printf 'Argument %d: %s\n' "$index" "${!index}"
    done
    # The explicit terminator keeps arguments such as -x out of jq's option parser.
    payload=$(command jq -cn --args \
        '{count: ($ARGS.positional | length), arguments: $ARGS.positional}' -- "$@") || return $?
    task_result_json "$payload" || return $?
    task_success 'Arguments reported.'
}
