#!/usr/bin/env bash

_nlz_foreground_terminal_check() {
    local input output error caller=$BASHPID
    [[ -t 0 && -t 1 && -t 2 ]] || return 1
    input=$(command stat -Lc '%d:%i' "/proc/$caller/fd/0") || return 1
    output=$(command stat -Lc '%d:%i' "/proc/$caller/fd/1") || return 1
    error=$(command stat -Lc '%d:%i' "/proc/$caller/fd/2") || return 1
    [[ $input == "$output" && $input == "$error" ]]
}

# Start a PTY relay with a fixed shell command. Task arguments are data in a
# private NUL-delimited file, not interpolated into the command string.
_nlz_foreground_start() {
    local args_file=$_NLZ_RUN_TMP/foreground.args launcher=$BASHPID
    local -a _nlz_proc
    _nlz_supervision_stat "$launcher" || return 70
    local launcher_start=${_nlz_proc[19]}
    printf '%s\0' "$@" >"$args_file" || return 74
    # The fixed command expands only the framework-owned entry in the relay.
    # shellcheck disable=SC2016
    command env -i "PATH=${PATH:-/usr/bin:/bin}" "HOME=${HOME:-}" "LANG=${LANG:-C}" \
        "TERM=${TERM:-dumb}" SHELL=/bin/bash \
        "NLZ_FOREGROUND_ARGS=$args_file" "NLZ_FOREGROUND_RUN=$_NLZ_RUN_DIR" \
        "NLZ_FOREGROUND_ROOT=$_NLZ_ROOT" "NLZ_FOREGROUND_ENTRY=$_NLZ_ROOT/lib/nlz/foreground-guardian.sh" \
        "NLZ_FOREGROUND_TRACE=${NLZ_FOREGROUND_TRACE:-}" "NLZ_FOREGROUND_LAUNCHER=$launcher" "NLZ_FOREGROUND_LAUNCHER_START=$launcher_start" \
        script -q -e -c 'exec env --default-signal=INT -- /bin/bash "$NLZ_FOREGROUND_ENTRY"' /dev/null \
        </dev/tty >/dev/tty 2>/dev/tty {_NLZ_RUN_LOCK_FD}>&- &
    relay=$!
}

_nlz_foreground_wait_ready() {
    local ready deadline=$((SECONDS + 5))
    while ((SECONDS < deadline)); do
        [[ -z $signal ]] || return 1
        if [[ -f $_NLZ_RUN_DIR/foreground.guardian && -f $_NLZ_RUN_DIR/foreground.worker && -f $_NLZ_RUN_DIR/worker.ready ]]; then
            IFS= read -r guardian <"$_NLZ_RUN_DIR/foreground.guardian" || return 1
            IFS= read -r worker <"$_NLZ_RUN_DIR/foreground.worker" || return 1
            IFS= read -r ready <"$_NLZ_RUN_DIR/worker.ready" || return 1
            [[ $ready == "$worker" ]] && _nlz_foreground_authenticate "$relay" "$guardian" "$worker"
            return "$?"
        fi
        kill -0 "$relay" 2>/dev/null || return 1
        sleep 0.02 || return 1
    done
    return 1
}

# Authenticate all links before GO. Caller is the shell that launched script;
# read identities from private readiness files but never trust those alone.
# On success, expose the verified session leader's start time to supervision.
_nlz_foreground_authenticate() {
    local relay=$1 guardian=$2 worker=$3 caller=$BASHPID caller_tty guardian_tty
    local -a _nlz_proc
    [[ $relay =~ ^[1-9][0-9]*$ && $guardian =~ ^[1-9][0-9]*$ && $worker =~ ^[1-9][0-9]*$ ]] || return 1
    _nlz_supervision_stat "$caller" || return 1
    caller_tty=${_nlz_proc[4]}
    [[ $caller_tty != 0 && ${_nlz_proc[2]} == "${_nlz_proc[5]}" ]] || return 1
    _nlz_supervision_stat "$relay" || return 1
    [[ ${_nlz_proc[1]} == "$caller" && ${_nlz_proc[0]} != [ZXx] ]] || return 1
    _nlz_supervision_stat "$guardian" || return 1
    [[ $guardian != "$caller" && ${_nlz_proc[1]} == "$relay" &&
        ${_nlz_proc[2]} == "$guardian" && ${_nlz_proc[3]} == "$guardian" &&
        ${_nlz_proc[5]} == "$guardian" && ${_nlz_proc[0]} != [ZXx] ]] || return 1
    guardian_tty=${_nlz_proc[4]}
    [[ $guardian_tty != 0 && $guardian_tty != "$caller_tty" ]] || return 1
    _nlz_supervision_start=${_nlz_proc[19]}
    _nlz_supervision_stat "$worker" || return 1
    [[ ${_nlz_proc[1]} == "$guardian" &&
        ${_nlz_proc[2]} == "$guardian" && ${_nlz_proc[3]} == "$guardian" &&
        ${_nlz_proc[4]} == "$guardian_tty" && ${_nlz_proc[5]} == "$guardian" &&
        ${_nlz_proc[0]} != [ZXx] ]]
}
