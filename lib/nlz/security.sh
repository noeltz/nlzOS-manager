#!/usr/bin/env bash

# These pathname checks screen trusted code; they do not sandbox a plugin or
# pin the checked inode. Use the returned canonical path, and re-check before
# sourcing. Re-checking narrows but cannot eliminate a check/use race.
_nlz_plugin_reject() {
    local LC_ALL=C
    printf 'Unsafe plugin path %q: %s\n' "$1" "$2" >&2
    return 77
}

# Walk both the supplied path and any symlink targets from trusted directories.
# Canonicalizing first would hide links and directories used to reach a target.
_nlz_plugin_resolve() {
    local input=$1 origin=$2 allow_links=$3 kind=$4
    local -n resolved=$5
    local pending=$input candidate=/ assigned=''

    case $origin in
        system | app | user) ;;
        *)
            _nlz_plugin_reject "$input" 'invalid origin'
            return 77
            ;;
    esac
    case $allow_links in
        true | false) ;;
        *)
            _nlz_plugin_reject "$input" 'invalid symlink policy'
            return 77
            ;;
    esac
    if [[ -z $input ]]; then
        _nlz_plugin_reject "$input" 'empty path'
        return 77
    fi
    if [[ $pending != /* ]]; then
        if ! IFS= read -r -d '' pending < <(command realpath -ez -- . 2>/dev/null); then
            _nlz_plugin_reject "$input" 'cannot resolve working directory'
            return 77
        fi
        pending=${pending%/}/$input
    fi
    # A trailing slash on a file (including on a symlink target) requires a directory.
    if [[ $kind == file && $pending == */ ]]; then
        pending+=.
    fi
    while [[ $pending == /* ]]; do pending=${pending#/}; done
    if [[ $kind == directory ]]; then
        while [[ $pending == */ ]]; do pending=${pending%/}; done
    fi

    _nlz_plugin_walk "$candidate" "$pending" "$origin" "$allow_links" "$kind" false assigned || return 77
    # shellcheck disable=SC2034 # The caller reads the local named by this parameter.
    resolved=$assigned
}

# The walk itself runs from an assumed-clean absolute position, so a caller
# that already verified a directory with the same spelling does not pay for
# the ancestors twice. `_walk_candidate` must be absolute with no trailing
# slash unless it is the root, and `_walk_pending` holds the components still
# to inspect, relative to it. `_walk_assumed_clean` starts the inspection at
# the first pending component instead of rechecking that directory.
_nlz_plugin_walk() {
    local _walk_candidate=$1 _walk_pending=$2 _walk_origin=$3 _walk_allow_links=$4
    local _walk_kind=$5 _walk_assumed_clean=$6 _walk_sticky=false _walk_links=0
    local -n _walk_result=$7
    local _walk_info _walk_owner _walk_mode _walk_target _walk_component

    if [[ $_walk_assumed_clean == true && -n $_walk_pending ]]; then
        # The caller verified this directory in the same pass, so inspect the
        # entry instead of paying for the ancestor walk a second time.
        _walk_component=${_walk_pending%%/*}
        if [[ $_walk_pending == */* ]]; then _walk_pending=${_walk_pending#*/}; else _walk_pending=; fi
        _walk_candidate=${_walk_candidate%/}/$_walk_component
    fi

    while :; do
        if ! _walk_info=$(command stat --format='%u %f' -- "$_walk_candidate" 2>/dev/null); then
            _nlz_plugin_reject "$_walk_candidate" 'cannot inspect entry'
            return 77
        fi
        _walk_owner=${_walk_info%% *}
        _walk_mode=$((16#${_walk_info#* }))
        if [[ $_walk_owner != 0 && ($_walk_origin == system || $_walk_owner != "$EUID") ]] \
            || [[ -z $_walk_pending && $_walk_origin == user && $_walk_owner != "$EUID" ]]; then
            _nlz_plugin_reject "$_walk_candidate" 'untrusted owner'
            return 77
        fi

        if (((_walk_mode & 0170000) == 0120000)); then
            if [[ $_walk_allow_links != true || $_walk_sticky == true ]]; then
                _nlz_plugin_reject "$_walk_candidate" 'symlink not allowed here'
                return 77
            fi
            _walk_links=$((_walk_links + 1))
            if ((_walk_links > 40)) \
                || ! IFS= read -r -d '' _walk_target < <(command readlink -z -- "$_walk_candidate" 2>/dev/null); then
                _nlz_plugin_reject "$_walk_candidate" 'cannot resolve symlink'
                return 77
            fi
            _walk_candidate=${_walk_candidate%/*}
            if [[ $_walk_target == /* ]]; then _walk_candidate=/; fi
            _walk_candidate=${_walk_candidate:-/}
            if [[ -n $_walk_pending ]]; then
                _walk_target+=$_walk_pending
            elif [[ $_walk_kind == file && $_walk_target == */ ]]; then
                _walk_target+=.
            fi
            _walk_pending=$_walk_target
            _walk_sticky=false
            continue
        fi

        if [[ -z $_walk_pending && $_walk_kind == file ]]; then
            if (((_walk_mode & 0170000) != 0100000)); then
                _nlz_plugin_reject "$_walk_candidate" 'not a regular file'
                return 77
            fi
        elif (((_walk_mode & 0170000) != 0040000)); then
            _nlz_plugin_reject "$_walk_candidate" 'not a directory'
            return 77
        fi

        _walk_sticky=false
        if ((_walk_mode & 0022)); then
            if [[ -n $_walk_pending ]] && ((_walk_mode & 01000)); then
                # The next entry must be owned by root/EUID per origin and not a link.
                _walk_sticky=true
            else
                _nlz_plugin_reject "$_walk_candidate" 'group/world writable'
                return 77
            fi
        fi
        if [[ -z $_walk_pending ]]; then
            # Command substitution strips trailing newlines from the public result.
            if [[ $_walk_candidate == *$'\n' ]]; then
                _nlz_plugin_reject "$_walk_candidate" 'canonical path ends in a newline'
                return 77
            fi
            # shellcheck disable=SC2034 # The caller reads the local named by this parameter.
            _walk_result=$_walk_candidate
            return 0
        fi
        if [[ ! -x $_walk_candidate ]]; then
            _nlz_plugin_reject "$_walk_candidate" 'cannot traverse directory'
            return 77
        fi

        _walk_component=${_walk_pending%%/*}
        if [[ $_walk_pending == */* ]]; then _walk_pending=${_walk_pending#*/}; else _walk_pending=; fi
        case $_walk_component in
            '' | .) ;;
            ..)
                _walk_candidate=${_walk_candidate%/*}
                _walk_candidate=${_walk_candidate:-/}
                ;;
            *) _walk_candidate=${_walk_candidate%/}/$_walk_component ;;
        esac
    done
}

_nlz_plugin_dir_check() {
    local checked_dir
    _nlz_plugin_resolve "${1-}" "${2-}" "${3-false}" directory checked_dir || return 77
    printf '%s\n' "$checked_dir"
}

# The optional fifth argument is a directory this caller already canonicalized
# for the identical spelling. It is used only when the entry's parent name is
# exactly that spelling, so it can never widen a check to another directory.
_nlz_plugin_file_check() {
    local file=${1-} dir=${2-} origin=${3-} allow_links=${4-false} known_dir=${5-}
    local checked_dir entry_dir checked_file parent prefix name
    if [[ -z $file || $file == */ ]]; then
        _nlz_plugin_reject "$file" 'not a task entry'
        return 77
    fi
    parent=.
    if [[ $file == */* ]]; then
        parent=${file%/*}
        parent=${parent:-/}
    fi
    if [[ -n $known_dir ]] && [ "$parent" = "$dir" ] && [ "$known_dir" = "$dir" ]; then
        checked_dir=$known_dir
    else
        _nlz_plugin_resolve "$dir" "$origin" "$allow_links" directory checked_dir || return 77
    fi
    if [ "$parent" != "$dir" ]; then
        _nlz_plugin_resolve "$parent" "$origin" "$allow_links" directory entry_dir || return 77
        if [ "$entry_dir" != "$checked_dir" ]; then
            _nlz_plugin_reject "$file" 'not a direct registry entry'
            return 77
        fi
    fi
    name=${file##*/}
    _nlz_plugin_walk "$checked_dir" "$name" "$origin" "$allow_links" file true checked_file || return 77
    prefix=${checked_dir%/}/
    # Path membership must be case-sensitive even with nocasematch enabled, so
    # compare a substring rather than a parameter-expansion pattern match.
    if [ "${checked_file:0:${#prefix}}" != "$prefix" ]; then
        _nlz_plugin_reject "$file" 'target outside registry directory'
        return 77
    fi
    printf '%s\n' "$checked_file"
}
