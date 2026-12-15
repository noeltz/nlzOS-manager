#!/usr/bin/env bash

# Internal PTY session leader, launched only by the runner through script(1).
# The private argument file is NUL-delimited, never a shell command string.
set -Eeuo pipefail
shopt -s inherit_errexit
umask 077

: "${NLZ_FOREGROUND_ARGS:?}" "${NLZ_FOREGROUND_RUN:?}" "${NLZ_FOREGROUND_ROOT:?}"
[[ $NLZ_FOREGROUND_ARGS == /* && $NLZ_FOREGROUND_RUN == /* && $NLZ_FOREGROUND_ROOT == /* ]] || exit 70
[[ -f $NLZ_FOREGROUND_ARGS && -d $NLZ_FOREGROUND_RUN ]] || exit 70
mapfile -d '' -t args <"$NLZ_FOREGROUND_ARGS"
((${#args[@]} >= 16)) || exit 70

# Opt-in diagnosis: a supervisor that loses this session leaves nothing behind
# but the run directory, so the trace lives beside it and stays inert unless a
# test creates the marker file first.
trace() {
    local path=${NLZ_FOREGROUND_TRACE:-}
    [[ -n $path ]] || path=$NLZ_FOREGROUND_RUN/foreground.debug
    [[ -e $path ]] || return 0
    printf '%s %s\n' "$BASHPID" "$*" >>"$path" 2>/dev/null || :
}

publish() {
    local name=$1 value=$2 temporary
    temporary=$(mktemp -- "$NLZ_FOREGROUND_RUN/.$name.XXXXXX") || return 1
    if printf '%s\n' "$value" >"$temporary" && mv -fT -- "$temporary" "$NLZ_FOREGROUND_RUN/$name"; then return 0; fi
    rm -f -- "$temporary"
    return 1
}

# The guardian remains alive to anchor the session identity while the runner
# verifies and stops descendants. Interrupts notify the runner; its supervisor
# performs termination and determines whether it was complete.
interrupted=0
trap 'interrupted=1' INT
trap 'interrupted=1' TERM
# HUP means the terminal is gone: no supervisor remains to report or stop the
# session, and util-linux script may kill this shell moments later, so reap the
# members from the handler instead of waiting for the next poll.
trap 'trace hup; stop_orphaned_session || :; trace "exit 70 after hup"; exit 70' HUP
trap 'trace "exit $?"' EXIT
# A traced session names the command that aborted it under set -e.
[[ -z ${NLZ_FOREGROUND_TRACE:-} ]] || trap 'trace "err $? cmd=$BASH_COMMAND"' ERR
command env --default-signal=INT -- NLZ_INTERNAL_FOREGROUND=1 /bin/bash --noprofile --norc \
    "$NLZ_FOREGROUND_ROOT/lib/nlz/worker.sh" "${args[@]}" \
    </dev/tty >"$NLZ_FOREGROUND_RUN/stdout.log" 2>"$NLZ_FOREGROUND_RUN/stderr.log" &
worker=$!
trace "started worker=$worker ppid=$PPID launcher=${NLZ_FOREGROUND_LAUNCHER:-none} args=$#"
publish foreground.guardian "$BASHPID" || {
    trace "publish guardian failed $?"
    exit 70
}
publish foreground.worker "$worker" || {
    trace "publish worker failed $?"
    exit 70
}
trace 'published'

# If the launcher dies, script may remain alive without anyone to release this
# session. Check both the launcher's start time and relay parentage, avoiding
# PID-reuse assumptions. Tests that launch the guardian directly omit these.
launcher_alive() {
    local fields
    local -a stat
    [[ -n ${NLZ_FOREGROUND_LAUNCHER:-} && -n ${NLZ_FOREGROUND_LAUNCHER_START:-} ]] || return 0
    [[ $NLZ_FOREGROUND_LAUNCHER =~ ^[1-9][0-9]*$ && $NLZ_FOREGROUND_LAUNCHER_START =~ ^[0-9]+$ ]] || return 1
    { fields=$(<"/proc/$NLZ_FOREGROUND_LAUNCHER/stat"); } 2>/dev/null || return 1
    read -r -a stat <<<"${fields##*) }"
    [[ ${stat[19]:-} == "$NLZ_FOREGROUND_LAUNCHER_START" && ${stat[0]:-} != [ZXx] ]] || return 1
    { fields=$(<"/proc/$PPID/stat"); } 2>/dev/null || return 1
    read -r -a stat <<<"${fields##*) }"
    [[ ${stat[1]:-} == "$NLZ_FOREGROUND_LAUNCHER" && ${stat[0]:-} != [ZXx] ]]
}

# If the launcher disappears, this still-live session leader anchors the SID.
# Signal every verified member, including descendants in separate groups.
stop_orphaned_session() {
    local fields path pid start iteration signal
    local -a stat again
    fields=$(<"/proc/$BASHPID/stat") || return 1
    read -r -a stat <<<"${fields##*) }"
    # Session leadership is the anchor this process published and the runner
    # authenticated. util-linux releases differ in whether the PTY leader is
    # also its own process-group leader, so the group check is not part of the
    # anchor; refusing for it left a whole session unstopped on some hosts.
    trace "stop_orphaned_session sid=${stat[3]:-unknown}"
    if [[ ${stat[3]:-} != "$BASHPID" ]]; then
        trace 'refused: not the session anchor'
        printf 'nlz: foreground guardian is not the session anchor (sid %s, pid %s)\n' \
            "${stat[3]:-unknown}" "$BASHPID" >&2
        return 1
    fi
    # util-linux script can forcibly kill its shell shortly after hangup, so
    # escalate promptly rather than spending the grace period scanning /proc.
    for ((iteration = 0; iteration < 5; iteration++)); do
        signal=TERM
        ((iteration < 1)) || signal=KILL
        for path in /proc/[0-9]*/stat; do
            pid=${path#/proc/}
            pid=${pid%/stat}
            [[ $pid != "$BASHPID" ]] || continue
            { fields=$(<"$path"); } 2>/dev/null || continue
            read -r -a stat <<<"${fields##*) }"
            [[ ${stat[3]:-} == "$BASHPID" && ${stat[0]:-} != [ZXx] ]] || continue
            start=${stat[19]:-}
            { fields=$(<"$path"); } 2>/dev/null || continue
            read -r -a again <<<"${fields##*) }"
            [[ ${again[3]:-} == "$BASHPID" && ${again[19]:-} == "$start" ]] || continue
            kill -s "$signal" "$pid" 2>/dev/null || :
        done
        trace "round=$iteration signal=$signal"
        sleep 0.05 || :
    done
}

running=() pid='' worker_running=no
trace 'entering loop'
# A bare `[[ ... ]] && assignment` inside this loop aborted the shell from
# under errexit on hosts where a second job appeared in the table, and a
# supervisor that dies silently leaves the session unstopped. Every command
# below is checked explicitly, so the poll loop runs without errexit.
set +e
while :; do
    if ((interrupted)); then
        trace 'interrupted'
        publish foreground.interrupt 130 || exit 70
        interrupted=0
    fi
    if ! launcher_alive; then
        trace 'launcher lost'
        stop_orphaned_session || :
        trace 'exiting after launcher loss'
        exit 70
    fi
    # Never poll with a command substitution here: the subshell it creates is a
    # real child in this session, and a supervisor that scans /proc while one
    # exists sees two live members instead of one and treats a finished worker
    # as an uncertain outcome. Write to a private file instead.
    {
        jobs -pr
        jobs -ps
    } >"$NLZ_FOREGROUND_RUN/foreground.active" || :
    mapfile -t running <"$NLZ_FOREGROUND_RUN/foreground.active" || :
    worker_running=no
    for pid in "${running[@]}"; do
        if [[ $pid == "$worker" ]]; then worker_running=yes; fi
    done
    trace "iter seen=${running[*]:-none} worker=$worker running=$worker_running"
    if [[ $worker_running != yes ]]; then break; fi
    sleep 0.05 || :
done
set -e
status=0
wait "$worker" || status=$?
trace "worker finished status=$status"
# A builtin timed read avoids spawning housekeeping children after publishing
# completion: the supervisor must be able to identify real task descendants.
wait_fifo=$NLZ_FOREGROUND_ARGS.wait
mkfifo -m 600 -- "$wait_fifo" || exit 70
exec {waitfd}<>"$wait_fifo" || exit 70
rm -f -- "$wait_fifo" || exit 70
publish foreground.done "$status" || {
    trace 'publish done failed'
    exit 70
}
trace 'published done'
# The parent owns session cleanup and releases this anchor only after checking
# for remaining session members. The guardian also handles launcher loss.
while [[ ! -e $NLZ_FOREGROUND_RUN/foreground.release ]]; do
    if ! launcher_alive; then
        stop_orphaned_session || :
        exit 70
    fi
    if ((interrupted)); then
        publish foreground.interrupt 130 || exit 70
        interrupted=0
    fi
    IFS= read -r -t 0.05 _ <&"$waitfd" || :
done
exit "$status"
