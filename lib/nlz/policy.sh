#!/usr/bin/env bash

_nlz_run_prompt_available() {
    local fields
    local -a stat
    _nlz_interactive_available && [[ -t 2 ]] || return 1
    IFS= read -r fields </proc/self/stat || return 1
    fields=${fields##*) }
    IFS=' ' read -r -a stat <<<"$fields" || return 1
    [[ ${stat[2]:-} == "${stat[5]:-}" && ${stat[5]:-} =~ ^[1-9][0-9]*$ ]]
}

_nlz_run_policy() {
    local task=$1 id=$2 interactive=$3 dry_run=$4
    local risk confirmation answer ack=${_NLZ_FLAGS['acknowledge-risk']:-} yes=${_NLZ_FLAGS[yes]:-}
    if ((EUID == 0)); then
        _nlz_error "$_NLZ_EXIT_PERMISSION" 'running tasks as root is disabled.'
        return "$?"
    fi
    if jq -e '.available | not' <<<"$task" >/dev/null; then
        local reasons
        reasons=$(jq -r '.unavailable_reasons | join("; ")' <<<"$task") || return "$_NLZ_EXIT_INTERNAL"
        if [[ $reasons == *'unsupported task API'* ]]; then
            _nlz_error "$_NLZ_EXIT_UNSUPPORTED" "$reasons"
        else
            _nlz_error "$_NLZ_EXIT_UNAVAILABLE" "$reasons"
        fi
        return "$?"
    fi
    risk=$(jq -er '.risk' <<<"$task") || return "$_NLZ_EXIT_INTERNAL"
    confirmation=$(jq -r '.confirmation' <<<"$task") || return "$_NLZ_EXIT_INTERNAL"
    if [[ -n $ack ]] && { [ "$risk" != destructive ] || [ "$ack" != "$id" ]; }; then
        _nlz_error "$_NLZ_EXIT_USAGE" '--acknowledge-risk must exactly match a destructive task ID.'
        return "$?"
    fi
    if [[ $dry_run == 1 ]]; then
        if jq -e '.dry_run == true' <<<"$task" >/dev/null; then return 0; fi
        _nlz_error "$_NLZ_EXIT_UNAVAILABLE" 'this task does not support a dry run.'
        return "$?"
    fi
    if jq -e '.interactive' <<<"$task" >/dev/null && [[ $interactive != 1 ]]; then
        _nlz_error "$_NLZ_EXIT_UNAVAILABLE" 'this task requires a foreground interactive terminal.'
        return "$?"
    fi
    case $risk in
        destructive)
            if [[ $interactive == 1 ]]; then
                printf 'Destructive operation. Type %s to proceed: ' "$id" >&2 || return "$_NLZ_EXIT_IO"
                if IFS= read -r answer && [[ -z $signal ]] && [ "$answer" = "$id" ]; then return 0; fi
            elif [[ $yes == 1 ]] && [ "$ack" = "$id" ]; then
                return 0
            fi
            _nlz_error "$_NLZ_EXIT_PERMISSION" 'destructive task requires typed confirmation or non-interactive --yes --acknowledge-risk TASK_ID.'
            ;;
        read-only | modifying)
            if [[ $risk == read-only && $confirmation == false ]]; then return 0; fi
            if [[ $yes == 1 && ($risk == modifying || $interactive == 0) ]]; then return 0; fi
            if [[ $interactive == 1 ]]; then
                printf 'Run %s (%s)? [y/N] ' "$id" "$risk" >&2 || return "$_NLZ_EXIT_IO"
                if IFS= read -r answer && [[ -z $signal && ($answer == y || $answer == yes) ]]; then return 0; fi
            fi
            _nlz_error "$_NLZ_EXIT_PERMISSION" 'task requires confirmation.'
            ;;
        *) return "$_NLZ_EXIT_INTERNAL" ;;
    esac
}

# Called only after approval. stdout remains reserved for the CLI result.
_nlz_sudo_preflight() {
    local interactive=$1 detached=${2:-1}
    if ! type -P sudo >/dev/null; then
        _nlz_error "$_NLZ_EXIT_UNAVAILABLE" 'this task requires sudo.'
        return "$?"
    fi
    if [[ $interactive == 1 ]]; then
        command sudo -v >&2 || {
            _nlz_error "$_NLZ_EXIT_PERMISSION" 'sudo authentication was unavailable or denied.'
            return "$?"
        }
        # sudo commonly caches per terminal (timestamp_type=tty). The task runs in
        # a detached session with no terminal, where such a timestamp is invisible,
        # so a successful prompt here would still make every task_sudo call fail.
        # Probe a detached session rather than starting a keepalive process.
        if [[ $detached == 0 ]]; then return 0; fi
        if command setsid -w -- sudo -n -v </dev/null >/dev/null 2>&1; then return 0; fi
        _nlz_error "$_NLZ_EXIT_PERMISSION" \
            'sudo cached credentials for this terminal only; a detached task cannot use them. Set timestamp_type=global or run the task in the foreground.'
        return "$?"
    fi
    command sudo -n -v </dev/null >&2 && return 0
    _nlz_error "$_NLZ_EXIT_PERMISSION" 'sudo authentication was unavailable or denied.'
}
