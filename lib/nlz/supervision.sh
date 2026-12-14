#!/usr/bin/env bash

# Runner contract (same shell that launched the worker, job control off):
#   local _nlz_supervision_start='' signal='' worker_exit stop_reason
#   _nlz_supervision_prepare "$pid"    # after READY, before GO; refuse GO on failure
#   _nlz_supervise "$pid" "$timeout" "$grace"  # immediately after GO
# Supervision observes the caller's signal (empty/130/143), leaving it intact for
# exit-code mapping. Traps should latch the first signal. worker_exit is the
# reaped status (empty if not obtained); stop_reason is empty, timeout, signal,
# or uncertain. Unexpected normal-exit leftovers are a failure (uncertain),
# even if cleaned up. The caller owns run finalization and pre-GO cleanup.
# If defined, _nlz_supervision_cancelling REASON is called once before TERM so
# the runner can record its transition. Failure does not prevent teardown.
# Requires _nlz_run_now from run-state.sh for the monotonic uptime clock.

# Read the entire stat record: comm can contain newlines, spaces, and ') '.
_nlz_supervision_stat() {
    local record=''
    # read -d '' returns 1 at EOF, but keeps the record it read.
    { IFS= read -r -d '' record <"/proc/$1/stat" || :; } 2>/dev/null
    [[ $record == "$1 ("*') '* ]] || return 1
    IFS=' ' read -r -a _nlz_proc <<<"${record##*) }" || return 1
    [[ ${_nlz_proc[19]:-} =~ ^[0-9]+$ ]]
}

_nlz_supervision_prepare() {
    local leader=$1
    local -a _nlz_proc
    _nlz_supervision_start=''
    [[ $leader =~ ^[1-9][0-9]*$ && $leader != "$BASHPID" ]] || return 1
    _nlz_supervision_stat "$leader" || return 1
    [[ ${_nlz_proc[1]} == "$BASHPID" && ${_nlz_proc[2]} == "$leader" && ${_nlz_proc[3]} == "$leader" && ${_nlz_proc[0]} != [ZXx] ]] || return 1
    _nlz_supervision_start=${_nlz_proc[19]}
}

# Record candidates in the original session, including processes that changed
# group without leaving the session. Trust new identities only if a previously
# verified member still exists after the snapshot: its session membership
# prevents reuse of the numeric SID throughout the scan. A reparented member
# can anchor subsequent scans; parent PID alone cannot identify survivors.
_nlz_supervision_scan() {
    local leader=$1 path member anchored=no unreadable=no
    local -a _nlz_proc
    local -A candidates=() next=()
    _nlz_supervision_live=()
    _nlz_supervision_unverified=no
    _nlz_supervision_stat "$BASHPID" || return 1
    for path in /proc/[0-9]*/stat; do
        member=${path%/stat} member=${member##*/}
        if ! _nlz_supervision_stat "$member"; then
            # A vanished entry is expected. An extant unreadable entry might
            # be a survivor (e.g. procfs mounted with restrictive visibility).
            [[ ! -d /proc/$member ]] || unreadable=yes
            continue
        fi
        [[ ${_nlz_proc[3]} == "$leader" ]] || continue
        [[ ${_nlz_proc[0]} == [ZXx] ]] || candidates[$member]=${_nlz_proc[19]}
    done
    for member in "${!_nlz_supervision_known[@]}"; do
        if _nlz_supervision_stat "$member" && [[ ${_nlz_proc[3]} == "$leader" && ${_nlz_proc[19]} == "${_nlz_supervision_known[$member]}" ]]; then
            anchored=yes
            next[$member]=${_nlz_proc[19]}
            # Include an anchor that became visible after the initial scan.
            if [[ ${_nlz_proc[0]} != [ZXx] ]]; then
                candidates[$member]=${_nlz_proc[19]}
            else
                unset 'candidates[$member]'
            fi
        fi
    done
    if [[ $anchored == yes ]]; then
        for member in "${!candidates[@]}"; do
            next[$member]=${candidates[$member]}
            _nlz_supervision_live[$member]=${candidates[$member]}
        done
    elif ((${#candidates[@]})); then
        _nlz_supervision_unverified=yes
    fi
    _nlz_supervision_known=()
    for member in "${!next[@]}"; do
        _nlz_supervision_known[$member]=${next[$member]}
    done
    [[ $unreadable == no ]]
}

_nlz_supervision_send() {
    local leader=$1 kind=$2 member start group_sent=no
    local -a _nlz_proc
    # A verified leader lets TERM cover children forked after the scan.
    # Once the leader exits, fall back to revalidated individual identities.
    if [[ $kind == TERM && ${_nlz_supervision_group_termed:-no} == no ]] \
        && _nlz_supervision_stat "$leader" \
        && [[ ${_nlz_proc[2]} == "$leader" && ${_nlz_proc[3]} == "$leader" &&
            ${_nlz_proc[19]} == "${_nlz_supervision_start:-}" && ${_nlz_proc[0]} != [ZXx] ]] \
        && kill -TERM -- "-$leader" 2>/dev/null; then
        _nlz_supervision_group_termed=yes group_sent=yes
    fi
    for member in "${!_nlz_supervision_live[@]}"; do
        start=${_nlz_supervision_live[$member]}
        if [[ $kind == TERM && ${_nlz_supervision_termed[$member]:-} == "$start" ]]; then
            continue
        fi
        # Never signal a bare PGID or a PID taken only from the snapshot.
        if _nlz_supervision_stat "$member" && [[ ${_nlz_proc[3]} == "$leader" && ${_nlz_proc[19]} == "$start" && ${_nlz_proc[0]} != [ZXx] ]]; then
            if [[ $group_sent == yes && ${_nlz_proc[2]} == "$leader" ]]; then
                _nlz_supervision_termed[$member]=$start
            elif kill -s "$kind" -- "$member" 2>/dev/null && [[ $kind == TERM ]]; then
                _nlz_supervision_termed[$member]=$start
            fi
            # Neither a successful send nor a send error proves exit. The
            # bounded rescans decide if a live member remains.
        fi
    done
}

_nlz_supervision_reap() {
    local leader=$1 jobs_active status=0
    # Guard wait with Bash's own child table, not a missing /proc entry alone.
    # A stopped child is still live. The caller launches a single background
    # command (not a pipeline), so its jobs -p value is its child PID.
    jobs_active=$(
        jobs -pr
        jobs -ps
    ) || return 1
    [[ $'\n'$jobs_active$'\n' != *$'\n'"$leader"$'\n'* ]] || return 1
    wait -f "$leader" 2>/dev/null || status=$?
    # A trap can interrupt even a wait on a completed child. Reading its
    # cached status again is nonblocking and preserves real 130/143 exits.
    if [[ $status == 130 || $status == 143 ]]; then
        status=0
        wait -f "$leader" 2>/dev/null || status=$?
    fi
    worker_exit=$status
}

# On a broken clock or polling primitive, make a bounded best effort to stop
# authenticated session members and reap the direct child. The caller retains
# an uncertain outcome even if this succeeds.
_nlz_supervision_emergency() {
    local leader=$1 child=$2 iteration
    for ((iteration = 0; iteration < 40; iteration++)); do
        _nlz_supervision_reap "$child" || :
        _nlz_supervision_scan "$leader" || :
        if [[ -n ${worker_exit:-} && $_nlz_supervision_unverified == no ]] && ((${#_nlz_supervision_live[@]} == 0)); then return 0; fi
        if ((iteration < 20)); then
            _nlz_supervision_send "$leader" TERM
        else
            _nlz_supervision_send "$leader" KILL
        fi
        command sleep 0.05 || :
    done
    return 1
}

# stop_reason is an output in the caller's dynamic scope.
# shellcheck disable=SC2034
_nlz_supervise() {
    local leader=$1 timeout_seconds=$2 grace_seconds=$3 child=${4:-$1} foreground=${5:-}
    local now deadline grace_deadline=0 kill_deadline=0 unverified_deadline=0 settle_deadline=0
    local foreground_status='' foreground_released=no
    local reason='' unreliable=no scan_ok term_attempted=no foreground_problem=no _nlz_supervision_group_termed=no
    local -A _nlz_supervision_known=() _nlz_supervision_live=() _nlz_supervision_termed=()
    worker_exit='' stop_reason=uncertain
    [[ $leader =~ ^[1-9][0-9]*$ && $leader != "$BASHPID" && $timeout_seconds =~ ^(0|[1-9][0-9]{0,4})$ && $grace_seconds =~ ^(0|[1-9][0-9]?)$ ]] || return 0
    ((timeout_seconds <= 86400 && grace_seconds <= 30)) || return 0
    if [[ ${_nlz_supervision_start:-} =~ ^[0-9]+$ ]]; then
        _nlz_supervision_known[$leader]=$_nlz_supervision_start
    else
        # Direct callers may still authenticate a live leader after GO, but
        # a fast exit can leave no identity available to anchor survivors.
        local _nlz_supervision_start
        if _nlz_supervision_prepare "$leader"; then
            _nlz_supervision_known[$leader]=$_nlz_supervision_start
        fi
    fi
    now=$(_nlz_run_now uptime) || {
        _nlz_supervision_emergency "$leader" "$child" || :
        return 0
    }
    deadline=$((now + timeout_seconds * 1000))
    while :; do
        if [[ -z $worker_exit ]]; then
            _nlz_supervision_reap "$child" || :
        fi
        scan_ok=yes
        _nlz_supervision_scan "$leader" || scan_ok=no
        now=$(_nlz_run_now uptime) || {
            _nlz_supervision_emergency "$leader" "$child" || :
            return 0
        }
        if [[ -n $foreground && -e $foreground/foreground.interrupt && -z ${signal:-} ]]; then
            signal=130
        fi
        if [[ -z $reason && -n $foreground && $foreground_released == no && -e $foreground/foreground.done ]]; then
            if [[ -z $foreground_status ]]; then
                IFS= read -r foreground_status <"$foreground/foreground.done" || foreground_problem=yes
                if [[ ! $foreground_status =~ ^([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])$ ]]; then
                    foreground_problem=yes
                else
                    # The worker has finished, but a helper it forked may still
                    # be exiting. Give the session one grace period to settle
                    # before declaring leftovers, instead of killing a task
                    # that already succeeded.
                    settle_deadline=$((now + (grace_seconds + 1) * 1000))
                fi
            fi
            if [[ $foreground_problem == no ]]; then
                if [[ $scan_ok == yes && $_nlz_supervision_unverified == no && ${#_nlz_supervision_live[@]} == 1 && ${_nlz_supervision_live[$leader]:-} == "$_nlz_supervision_start" && -z ${signal:-} ]]; then
                    if : >"$foreground/foreground.release"; then foreground_released=yes; else foreground_problem=yes; fi
                elif ((now >= settle_deadline)); then
                    foreground_problem=yes
                fi
            fi
        fi
        if [[ -z $reason ]]; then
            if [[ ${signal:-} == 130 || ${signal:-} == 143 ]]; then
                reason=signal
            elif ((timeout_seconds && now >= deadline)) && [[ -z $worker_exit ]]; then
                reason='timeout'
            elif [[ $foreground_problem == yes || $scan_ok == no ]]; then
                reason=uncertain
            elif [[ $_nlz_supervision_unverified == yes ]]; then
                # An exited leader can leave helpers that exited with it, so a
                # session that only holds unanchored descendants is not yet
                # proof of a survivor. Never signal those: the session id may
                # already be reusable. Give managed helpers time to finish.
                if [[ ! ${_nlz_supervision_start:-} =~ ^[0-9]+$ ]]; then
                    reason=uncertain
                elif ((unverified_deadline == 0)); then
                    unverified_deadline=$((now + (grace_seconds + 1) * 1000))
                elif ((now >= unverified_deadline)); then
                    reason=uncertain
                fi
            elif [[ -n $worker_exit ]]; then
                if ((${#_nlz_supervision_live[@]} == 0)); then
                    if [[ -z $foreground || ($foreground_released == yes && $worker_exit == "$foreground_status") ]]; then
                        stop_reason=''
                    fi
                    return 0
                fi
                reason=uncertain
            fi
            if [[ -n $reason ]]; then
                if declare -F _nlz_supervision_cancelling >/dev/null; then
                    _nlz_supervision_cancelling "$reason" || unreliable=yes
                fi
                now=$(_nlz_run_now uptime) || {
                    _nlz_supervision_emergency "$leader" "$child" || :
                    return 0
                }
                grace_deadline=$((now + grace_seconds * 1000))
            fi
        fi
        if [[ -n $reason ]]; then
            if [[ -n $worker_exit && $scan_ok == yes && $_nlz_supervision_unverified == no ]] && ((${#_nlz_supervision_live[@]} == 0)); then
                [[ $unreliable == yes ]] || stop_reason=$reason
                return 0
            elif ((kill_deadline && now >= kill_deadline)); then
                break
            elif ((now >= grace_deadline)) && [[ ${term_attempted:-no} == yes ]]; then
                if ((kill_deadline == 0)); then
                    kill_deadline=$((now + 1000))
                fi
                _nlz_supervision_send "$leader" KILL
            else
                _nlz_supervision_send "$leader" TERM
                term_attempted=yes
            fi
        fi
        command sleep 0.05 || {
            _nlz_supervision_emergency "$leader" "$child" || :
            return 0
        }
    done
}
