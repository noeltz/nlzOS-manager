#!/usr/bin/env bash

# stdout: metadata JSON only on success. Metadata failures retain their status;
# Bash syntax or a missing conventional declaration returns 64.
# This is a textual convention check, not a Bash AST or a security audit. It
# cannot distinguish e.g. a declaration in a here-document or inactive branch,
# and does not recognize dynamically defined hooks. The worker must check the
# actual functions after loading trusted code.
_nlz_task_static_validate() (
    local file=${1-} metadata
    [[ $file != -* ]] || file=./$file
    metadata=$(_nlz_metadata_parse "$file") || return "$?"
    _nlz_task_static_validate_metadata "$file" "$metadata"
)

# Internal helper: metadata must be the successful parse of this file.
_nlz_task_static_validate_metadata() (
    local file=$1 metadata=$2 line dry_run=${3-} body=0 has_run=0 has_plan=0
    local declaration='^[[:blank:]]*(function[[:blank:]]+)?(run_task|plan_task)([[:blank:]]*\([[:blank:]]*\))?([[:blank:]]*([({]|$)|[[:blank:]]+#)'
    shopt -u nocasematch
    [[ $file != -* ]] || file=./$file
    # Ignore startup files, imported functions and environment-controlled Bash
    # options such as BASH_ENV, ENV, SHELLOPTS and BASHOPTS.
    (exec -c /bin/bash --noprofile --norc -n -- "$file") || return 64
    if [[ -z $dry_run ]]; then
        dry_run=$(command jq -r '.dry_run' <<<"$metadata") || return 70
    fi

    while IFS= read -r line || [[ -n $line ]]; do
        if ((!body)); then
            [[ $line != '# END-METADATA' ]] || body=1
            continue
        fi
        [[ $line =~ $declaration ]] || continue
        [[ -n ${BASH_REMATCH[1]} || -n ${BASH_REMATCH[3]} ]] || continue
        case ${BASH_REMATCH[2]} in
            run_task) has_run=1 ;;
            plan_task) has_plan=1 ;;
        esac
        if ((has_run)) && { [[ $dry_run == false ]] || ((has_plan)); }; then
            printf '%s\n' "$metadata" || return 74
            return 0
        fi
    done <"$file"
    return 64
)
