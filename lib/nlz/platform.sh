#!/usr/bin/env bash

_nlz_platform_check() {
    if [[ $OSTYPE != linux* ]]; then
        _nlz_error "$_NLZ_EXIT_UNSUPPORTED" 'NLZ CLI supports Linux only.'
        return "$?"
    fi
}

_nlz_platform_id() {
    local line id
    # os-release is data, never shell code. ID only allows lowercase ASCII
    # letters, digits, dot, underscore and hyphen, with optional quotes.
    local LC_ALL=C pattern='^ID=([a-z0-9._-]+|"[a-z0-9._-]+"|'\''[a-z0-9._-]+'\'')$'
    for id in /etc/os-release /usr/lib/os-release; do
        [[ -r $id ]] || continue
        while IFS= read -r line || [[ -n $line ]]; do
            if [[ $line =~ $pattern ]]; then
                line=${BASH_REMATCH[1]}
                line=${line#[\"\']}
                printf '%s\n' "${line%[\"\']}"
                return 0
            fi
        done <"$id"
        break
    done
    printf '%s\n' unknown
}
