#!/usr/bin/env bash

nlz_main() {
    local module bootstrap _NLZ_ROOT _NLZ_APPLICATION_FILE
    if [[ ${1:-} != --application || -z ${2:-} ]]; then
        printf 'nlz: the launcher must supply an application manifest.\n' >&2
        return 70
    fi
    _NLZ_APPLICATION_FILE=$2
    shift 2
    if ! bootstrap=$(readlink -e -- "${BASH_SOURCE[0]}"); then
        printf 'nlz: cannot resolve the framework bootstrap location.\n' >&2
        return 74
    fi
    _NLZ_ROOT=${bootstrap%/lib/nlz/bootstrap.sh}

    for module in constants logging errors platform paths dependencies arguments output config application security metadata validation registry run-state recovery policy supervision terminal ui progress progress-supervisor foreground runner history scaffold completion doctor dashboard cli; do
        # All paths are under the resolved framework root, not supplied by the caller.
        # shellcheck source=/dev/null
        if ! source -- "$_NLZ_ROOT/lib/nlz/$module.sh"; then
            printf 'nlz: cannot load framework module %s.\n' "$module" >&2
            return 70
        fi
    done

    _nlz_platform_check || return "$?"
    _nlz_cli "$@"
}
