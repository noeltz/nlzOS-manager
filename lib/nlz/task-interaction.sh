#!/usr/bin/env bash

# This API is enabled only by the authenticated foreground worker. Recheck
# terminal job control on every prompt: a task may have changed process group.
_nlz_task_tty_open() {
    local fields
    local -a stat
    [[ ${_NLZ_TASK_FOREGROUND:-0} == 1 && ${NLZ_NON_INTERACTIVE:-1} == 0 ]] || return 101
    { fields=$(<"/proc/$BASHPID/stat"); } 2>/dev/null || return 101
    IFS=' ' read -r -a stat <<<"${fields##*) }" || return 101
    [[ ${stat[4]:-0} != 0 && ${stat[2]:-} == "${stat[5]:-}" ]] || return 101
    exec {_nlz_task_tty}<>/dev/tty || return 101
    [[ -t $_nlz_task_tty ]] || {
        exec {_nlz_task_tty}>&-
        return 101
    }
}

_nlz_task_prompt_text() {
    local value=$1 LC_ALL=C
    value=${value//[[:cntrl:]]/ }
    value=${value//[![:print:]]/?}
    printf '%s' "$value"
}

task_confirm() (
    local _nlz_task_tty answer
    _nlz_task_tty_open || return "$?"
    (($# == 1)) || return 2
    printf '%s [y/N] ' "$(_nlz_task_prompt_text "$1")" >&"$_nlz_task_tty" || return 74
    IFS= read -r answer <&"$_nlz_task_tty" || return 1
    [[ $answer == [yY] || $answer == [yY][eE][sS] ]]
)

task_input() (
    local _nlz_task_tty answer
    _nlz_task_tty_open || return "$?"
    (($# == 2)) || return 2
    printf '%s ' "$(_nlz_task_prompt_text "$1")" >&"$_nlz_task_tty" || return 74
    IFS= read -r answer <&"$_nlz_task_tty" || return 1
    printf '%s\n' "${answer:-$2}"
)

task_secret() (
    local _nlz_task_tty answer
    _nlz_task_tty_open || return "$?"
    (($# == 1)) || return 2
    printf '%s ' "$(_nlz_task_prompt_text "$1")" >&"$_nlz_task_tty" || return 74
    if ! IFS= read -rs answer <&"$_nlz_task_tty"; then
        printf '\n' >&"$_nlz_task_tty" || :
        return 1
    fi
    printf '\n' >&"$_nlz_task_tty" || return 74
    printf '%s\n' "$answer"
)

task_choose() (
    local _nlz_task_tty prompt answer option i=0
    _nlz_task_tty_open || return "$?"
    (($# >= 2)) || return 2
    prompt=$1
    shift
    printf '%s\n' "$(_nlz_task_prompt_text "$prompt")" >&"$_nlz_task_tty" || return 74
    for option; do
        ((i += 1))
        printf '%d. %s\n' "$i" "$(_nlz_task_prompt_text "$option")" >&"$_nlz_task_tty" || return 74
    done
    printf 'Number (Enter cancels): ' >&"$_nlz_task_tty" || return 74
    IFS= read -r answer <&"$_nlz_task_tty" || return 1
    i=0
    for option; do
        ((i += 1))
        if [[ $answer == "$i" ]]; then
            printf '%s\n' "$option"
            return
        fi
    done
    return 1
)
