#!/usr/bin/env bash

# Resolve paths without creating them. The caller supplies a trusted app ID
# and prints or consumes the resulting path; configuration remains passive.
_nlz_path() {
    local LC_ALL=C app_id=$1 kind=$2 base fallback suffix=$1
    [[ $app_id =~ ^[a-z][a-z0-9]*(-[a-z0-9]+)*$ ]] || return "$_NLZ_EXIT_USAGE"

    case $kind in
        config)
            base=${XDG_CONFIG_HOME:-}
            fallback=.config
            ;;
        data)
            base=${XDG_DATA_HOME:-}
            fallback=.local/share
            suffix+=/tasks.d
            ;;
        state)
            base=${XDG_STATE_HOME:-}
            fallback=.local/state
            ;;
        cache)
            base=${XDG_CACHE_HOME:-}
            fallback=.cache
            ;;
        runtime)
            base=${XDG_RUNTIME_DIR:-}
            # The runner will allocate a private temporary directory on demand.
            [[ $base == /* ]] || return "$_NLZ_EXIT_UNAVAILABLE"
            ;;
        system-config)
            printf '/etc/%s/config.json\n' "$app_id"
            return 0
            ;;
        system-tasks)
            printf '/etc/%s/tasks.d\n' "$app_id"
            return 0
            ;;
        *) return "$_NLZ_EXIT_USAGE" ;;
    esac

    if [[ $base != /* ]]; then
        [[ ${HOME:-} == /* ]] || return "$_NLZ_EXIT_UNAVAILABLE"
        base=${HOME%/}/$fallback
    fi
    printf '%s/%s\n' "${base%/}" "$suffix"
}
