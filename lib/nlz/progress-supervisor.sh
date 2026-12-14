#!/usr/bin/env bash

# Rendering can block on a terminal or filesystem. Keep it in a framework-owned
# child so it cannot delay cancellation or deadline checks in the supervisor.
_nlz_live_start() {
    local interval fd
    _nlz_live_begin "$@" || return 1
    ((_NLZ_LIVE_ACTIVE)) || return 0
    printf -v interval '%d.%03d' "$((_NLZ_LIVE_INTERVAL / 1000))" "$((_NLZ_LIVE_INTERVAL % 1000))"
    (
        trap '' INT HUP
        trap 'exit 0' TERM
        trap '_nlz_terminal_mark_resize' WINCH
        live_rc=0
        trap 'live_rc=$?; _nlz_live_end || live_rc=1; exit "$live_rc"' EXIT
        while :; do
            live_now=$(_nlz_run_now uptime) || exit 1
            _nlz_live_tick "$live_now" || exit 1
            command sleep "$interval" || exit 1
        done
    ) {_NLZ_RUN_LOCK_FD}>&- &
    _NLZ_LIVE_PID=$!
    # shellcheck disable=SC2153 # Assigned by _nlz_live_begin in progress.sh.
    fd=$_NLZ_LIVE_FD
    exec {fd}>&-
    _NLZ_LIVE_ACTIVE=0
}

_nlz_live_stop() {
    local i worker_exit=''
    [[ -n ${_NLZ_LIVE_PID:-} ]] || return 0
    if _nlz_worker_check "$_NLZ_LIVE_PID" no; then kill -TERM "$_NLZ_LIVE_PID" 2>/dev/null || :; fi
    for ((i = 0; i < 70; i++)); do
        if _nlz_supervision_reap "$_NLZ_LIVE_PID"; then
            _NLZ_LIVE_PID=''
            [[ $worker_exit == 0 ]] || {
                _NLZ_LIVE_FAILED=1
                return 1
            }
            return 0
        fi
        if ((i == 50)) && _nlz_worker_check "$_NLZ_LIVE_PID" no; then
            kill -KILL "$_NLZ_LIVE_PID" 2>/dev/null || :
            _NLZ_LIVE_FAILED=1
        fi
        command sleep 0.05 || break
    done
    _NLZ_LIVE_FAILED=1
    return 1
}
