#!/usr/bin/env bash

# The optional descriptor lets callers preserve stdout before capturing mode:
# { mode=$(_nlz_output_mode 3); } 3>&1
_nlz_output_mode() {
    if [[ ${_NLZ_FLAGS[*]+set} && ${_NLZ_FLAGS[json]:-} ]]; then
        printf '%s\n' json
    elif [[ ${_NLZ_FLAGS[*]+set} && ${_NLZ_FLAGS[plain]:-} ]] \
        || [[ ! -t 0 || ! -t ${1:-1} || ${TERM:-} == dumb ]] \
        || ! _nlz_dependency_report Gum gum --version 'gum version' 0 14 5 >/dev/null \
        || ! _nlz_dependency_report fzf fzf --version '' 0 48 0 >/dev/null; then
        printf '%s\n' plain
    else
        printf '%s\n' styled
    fi
}

# Text prompts need a terminal, not the optional styling dependencies.
_nlz_interactive_available() {
    if [[ ${_NLZ_FLAGS[*]+set} && (${_NLZ_FLAGS['non-interactive']:-} || ${_NLZ_FLAGS[json]:-}) ]]; then
        return 1
    fi
    [[ -t 0 && -t ${1:-1} ]]
}
