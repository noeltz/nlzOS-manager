#!/usr/bin/env bash

# Linux proc stat has a parenthesized comm field that can itself contain ')'.
# Only accept a live child. GO additionally requires group/session leadership.
_nlz_worker_check() {
    local pid=$1 isolate=$2 fields
    local -a stat
    [[ $pid =~ ^[1-9][0-9]*$ && $pid != "$BASHPID" ]] || return 1
    { fields=$(<"/proc/$pid/stat"); } 2>/dev/null || return 1
    fields=${fields##*) }
    IFS=' ' read -r -a stat <<<"$fields" || return 1
    [[ ${stat[1]:-} == "$BASHPID" && ${stat[0]:-} != Z ]] || return 1
    [[ $isolate == no || (${stat[2]:-} == "$pid" && ${stat[3]:-} == "$pid") ]]
}

_nlz_worker_wait_ready() {
    local pid=$1 ready deadline=$((SECONDS + 5))
    while ((SECONDS < deadline)); do
        [[ -z $signal ]] || return 1
        if [[ -f $_NLZ_RUN_DIR/worker.ready ]]; then
            IFS= read -r ready <"$_NLZ_RUN_DIR/worker.ready" || return 1
            [[ $ready == "$pid" ]] && _nlz_worker_check "$pid" yes
            return "$?"
        fi
        kill -0 "$pid" 2>/dev/null || return 1
        sleep 0.02 || return 1
    done
    return 1
}

# Before GO only the verified direct child can have loaded framework code.
_nlz_worker_stop() {
    local pid=$1 i
    if _nlz_worker_check "$pid" no; then
        kill -KILL -- "$pid" 2>/dev/null || :
    fi
    for ((i = 0; i < 50; i++)); do
        if _nlz_supervision_reap "$pid"; then return 0; fi
        command sleep 0.02 || return 1
    done
    return 1
}

_nlz_supervision_cancelling() {
    local reason=$1 rc=0
    printf '%s\n' "${signal:-$reason}" >"$_NLZ_RUN_DIR/cancel.request" || rc=1
    _nlz_run_state cancelling || rc=1
    _nlz_runner_event cancelling "Cancellation requested (${signal:-$reason})." || rc=1
    return "$rc"
}

_nlz_runner_event() (
    local event=$1 message=$2 timestamp json fd
    TZ=UTC0 printf -v timestamp '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    json=$(jq -cn --arg timestamp "$timestamp" --arg id "$_NLZ_RUN_ID" \
        --arg event "$event" --arg message "$message" \
        '{timestamp: $timestamp, run_id: $id, source: "framework", level: "info", event: $event, message: $message}') || return "$_NLZ_EXIT_INTERNAL"
    exec {fd}>>"$_NLZ_RUN_DIR/events.jsonl" || return "$_NLZ_EXIT_IO"
    command flock -x -w 2 "$fd" || return "$_NLZ_EXIT_IO"
    printf '%s\n' "$json" >&"$fd" || return "$_NLZ_EXIT_IO"
)

_nlz_run_render() {
    local mode=$1 status=$2
    if [[ $mode == json ]]; then
        jq . -- "$_NLZ_RUN_DIR/result.json" || return "$_NLZ_EXIT_IO"
    else
        if [[ ${_NLZ_FLAGS[quiet]:-} != 1 ]]; then
            # Keep raw output in the log, not on the terminal. Strip control
            # bytes except newlines and tabs (including UTF-8 encoded C1).
            local controls=$'s/[\x01-\x08\x0b-\x1f\x7f]//g; s/(\xc2[\xa0-\xbf]|[\xc3-\xdf][\x80-\xbf]|[\xe0-\xef][\x80-\xbf]{2}|[\xf0-\xf4][\x80-\xbf]{3})|\xc2[\x80-\x9f]|[\x80-\x9f]/\\1/g'
            LC_ALL=C tr -d '\000' <"$_NLZ_RUN_DIR/stdout.log" | LC_ALL=C sed -E "$controls" || return "$_NLZ_EXIT_IO"
            LC_ALL=C tr -d '\000' <"$_NLZ_RUN_DIR/stderr.log" | LC_ALL=C sed -E "$controls" >&2 || return "$_NLZ_EXIT_IO"
        fi
        printf 'Run %s: %s\n' "$_NLZ_RUN_ID" "$status" >&2 || return "$_NLZ_EXIT_IO"
    fi
}

_nlz_run() {
    # Direct CLI execution must supervise in the launcher PID so a signal sent
    # to that PID reaches the active run, not a shell waiting on a subshell.
    local signal='' rc=0 monitor=0
    _NLZ_LAST_RUN_DIR='' _NLZ_LIVE_ACTIVE=0 _NLZ_LIVE_FAILED=0 _NLZ_LIVE_BROKEN=0 _NLZ_LIVE_PID=''
    local _NLZ_RUN_CLOCK _NLZ_RUN_DIR _NLZ_RUN_ID _NLZ_RUN_LOCK_FD _NLZ_RUN_METADATA
    local _NLZ_RUN_PREVIOUS _NLZ_RUN_STARTED _NLZ_RUN_START_MS _NLZ_RUN_TMP _NLZ_RUN_TMP_ID
    if [[ $- == *m* ]]; then
        monitor=1
        set +m
    fi
    trap 'signal=${signal:-130}' INT
    trap 'signal=${signal:-143}' TERM HUP
    trap '_nlz_terminal_mark_resize' WINCH
    _nlz_run_inner "$@" || rc=$?
    _nlz_live_stop || { ((rc != 0)) || rc=$_NLZ_EXIT_IO; }
    if ! _nlz_terminal_leave; then
        _nlz_log error 'could not restore the terminal.'
        ((rc != 0)) || rc=$_NLZ_EXIT_IO
    fi
    _nlz_run_cleanup || _nlz_log error 'could not completely clean up run resources.'
    trap - INT TERM HUP WINCH
    if ((monitor)); then set -m; fi
    return "$rc"
}

_nlz_run_inner() {
    local task=$1 id=$2 file dir entry origin allow_symlinks timeout log_level _NLZ_VERSION mode presentation
    local pid worker_exit stop_reason='' grace _nlz_supervision_start=''
    # worker is populated by the readiness helper in this dynamic scope.
    # shellcheck disable=SC2034
    local foreground=0 relay='' guardian='' worker='' ready=0 authenticated=0
    local status=failed code=70 exit_origin=framework task_exit=null
    local message='Worker did not report a valid exit result.' result render_code=0
    local interactive=0 noninteractive=1 sudo_allowed=0 dry_run=${_NLZ_FLAGS['dry-run']:-0}
    shift 2

    IFS= read -r _NLZ_VERSION <"$_NLZ_ROOT/VERSION" || return "$_NLZ_EXIT_IO"
    [[ $_NLZ_VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return "$_NLZ_EXIT_IO"
    # Name a missing or unusable jq instead of failing later as a config error.
    _nlz_require_jq || return "$?"
    mode=plain
    [[ ${_NLZ_FLAGS[json]:-} != 1 ]] || mode=json
    log_level=$(jq -er '.logging.level' <<<"$_NLZ_CONFIG") || return "$_NLZ_EXIT_CONFIG"
    timeout=$(jq -er '.execution.default_timeout_seconds' <<<"$_NLZ_CONFIG") || return "$_NLZ_EXIT_CONFIG"
    timeout=${_NLZ_FLAGS[timeout]:-$timeout}
    grace=$(jq -er '.execution.cancel_grace_seconds' <<<"$_NLZ_CONFIG") || return "$_NLZ_EXIT_CONFIG"
    allow_symlinks=$(jq -er '.security.allow_symlink_plugins | tostring' <<<"$_NLZ_CONFIG") || return "$_NLZ_EXIT_CONFIG"
    origin=$(jq -er '.origin' <<<"$task") || return "$_NLZ_EXIT_INTERNAL"
    file=$(jq -er '.path + "."' <<<"$task") || return "$_NLZ_EXIT_INTERNAL"
    dir=$(jq -er '.directory + "."' <<<"$task") || return "$_NLZ_EXIT_INTERNAL"
    entry=$(jq -er '.entry + "."' <<<"$task") || return "$_NLZ_EXIT_INTERNAL"
    file=${file%.} dir=${dir%.} entry=${entry%.}
    if _nlz_run_prompt_available; then
        interactive=1
        noninteractive=0
    fi
    _nlz_run_policy "$task" "$id" "$interactive" "$dry_run" || return "${signal:-$?}"
    if [[ $dry_run == 0 ]] && jq -e '.interactive' <<<"$task" >/dev/null; then
        foreground=1
        if ! _nlz_foreground_terminal_check || ! command -v script >/dev/null; then
            _nlz_error "$_NLZ_EXIT_UNAVAILABLE" 'foreground tasks require matching terminal descriptors and util-linux script.'
            return "$?"
        fi
        _nlz_terminal_snapshot || return "$_NLZ_EXIT_IO"
        if [[ -z $_NLZ_TERMINAL_STTY ]]; then
            _nlz_error "$_NLZ_EXIT_UNAVAILABLE" 'cannot save terminal settings.'
            return "$?"
        fi
    fi
    [[ -z $signal ]] || return "$signal"
    if ! command -v setsid >/dev/null || ! command -v flock >/dev/null; then
        _nlz_error "$_NLZ_EXIT_UNAVAILABLE" 'running tasks requires setsid and flock from util-linux.'
        return "$?"
    fi

    if [[ $dry_run == 0 ]] && jq -e '.sudo' <<<"$task" >/dev/null; then
        # A foreground task keeps the terminal where sudo cached its timestamp.
        _nlz_sudo_preflight "$interactive" "$((1 - foreground))" || return "${signal:-$?}"
        sudo_allowed=1
    fi
    [[ -z $signal ]] || return "$signal"
    _nlz_recover_stale || _nlz_log warn 'some previous run records could not be recovered.'
    [[ -z $signal ]] || return "$signal"
    _nlz_run_create "$task" || return "$?"
    _nlz_run_state validating && _nlz_run_state preparing || return "$?"
    _nlz_runner_event preparing 'Preparing isolated task worker.' || _nlz_log error 'could not record the run event.'
    # All worker startup paths use a clean environment and a closed run lock.
    if ((foreground)); then
        _nlz_foreground_start "$_NLZ_RUN_DIR" "$_NLZ_RUN_TMP" "$_NLZ_APP_ID" "$id" "$_NLZ_VERSION" "$mode" "$noninteractive" "$log_level" \
            "$dir" "$origin" "$allow_symlinks" "$entry" "$file" "$dry_run" "$sudo_allowed" -- "$@" || return "$?"
        if _nlz_foreground_wait_ready; then
            authenticated=1
            if _nlz_recovery_record_worker "$guardian" session; then ready=1; fi
        fi
    else
        command setsid -- env -i "PATH=${PATH:-/usr/bin:/bin}" "HOME=${HOME:-}" "LANG=${LANG:-C}" \
            /bin/bash --noprofile --norc "$_NLZ_ROOT/lib/nlz/worker.sh" \
            "$_NLZ_RUN_DIR" "$_NLZ_RUN_TMP" "$_NLZ_APP_ID" "$id" "$_NLZ_VERSION" "$mode" "$noninteractive" "$log_level" \
            "$dir" "$origin" "$allow_symlinks" "$entry" "$file" "$dry_run" "$sudo_allowed" -- "$@" \
            </dev/null >"$_NLZ_RUN_DIR/stdout.log" 2>"$_NLZ_RUN_DIR/stderr.log" {_NLZ_RUN_LOCK_FD}>&- &
        pid=$!
        if _nlz_worker_wait_ready "$pid" && _nlz_supervision_prepare "$pid" && _nlz_recovery_record_worker "$pid"; then ready=1; fi
    fi
    # Prepare optional rendering while the worker is still behind the GO gate.
    # Delaying supervision after GO could lose the session anchor of a fast task.
    if ((ready)) && [[ -z $signal && $foreground == 0 && ! ${_NLZ_FLAGS['no-progress']:-} &&
        ! ${_NLZ_FLAGS['non-interactive']:-} && ! ${_NLZ_FLAGS[quiet]:-} ]]; then
        { presentation=$(_nlz_output_mode 3); } 3>&1
        if [[ $presentation == styled ]]; then
            if ! _nlz_ui_load_theme "$_NLZ_CONFIG" || ! _nlz_live_start "$task" "$presentation" "$foreground"; then
                _NLZ_LIVE_FAILED=1
            fi
        fi
    fi
    if ((ready)) && _nlz_run_state running && [[ -z $signal ]] && : >"$_NLZ_RUN_DIR/worker.go"; then
        # Bash may print a job termination notice while inspecting its job table.
        if ((foreground)); then
            _nlz_supervise "$guardian" "$timeout" "$grace" "$relay" "$_NLZ_RUN_DIR" 2>/dev/null
        else
            _nlz_supervise "$pid" "$timeout" "$grace" 2>/dev/null
        fi
        _nlz_live_stop || _NLZ_LIVE_FAILED=1
        if [[ -z $stop_reason && -f $_NLZ_RUN_DIR/worker-result.json ]] \
            && result=$(jq -sce --argjson code "$worker_exit" 'select(length == 1) | .[0] |
                select(.exit_code == $code and (.exit_origin == "framework" or .exit_origin == "task")) |
                select(.exit_origin != "framework" or .exit_code != 0)' "$_NLZ_RUN_DIR/worker-result.json"); then
            code=$worker_exit
            exit_origin=$(jq -r '.exit_origin' <<<"$result") || return "$_NLZ_EXIT_INTERNAL"
            if [[ $exit_origin == task ]]; then
                task_exit=$code
                if ((code == 0)); then
                    status=success
                    message='Task completed successfully.'
                else
                    message='Task failed.'
                fi
            else
                message='Worker rejected the task before running a hook.'
            fi
        fi
    else
        if ((foreground)); then
            # Before GO a verified session can be stopped by identity; if
            # authentication failed, never signal an unverified process group.
            if ((authenticated)); then
                local -A _nlz_supervision_known=() _nlz_supervision_live=() _nlz_supervision_termed=()
                local _nlz_supervision_unverified=no _nlz_supervision_group_termed=no
                _nlz_supervision_known[$guardian]=$_nlz_supervision_start
                _nlz_supervision_emergency "$guardian" "$relay" 2>/dev/null || :
            else
                _nlz_worker_stop "$relay" 2>/dev/null || :
            fi
            stop_reason=uncertain
        elif _nlz_worker_stop "$pid" 2>/dev/null; then
            message='Could not establish an isolated worker before execution.'
            if [[ -n $signal ]]; then stop_reason=signal; fi
        else
            stop_reason=uncertain
        fi
    fi
    # A signal that arrives while the worker is finishing still means the
    # operator asked to stop, so a successful exit must not hide it. The run
    # may have completed, but it is recorded as cancelled, never as success.
    if [[ -z $stop_reason && -n ${signal:-} ]]; then
        stop_reason=signal
    fi
    if [[ $stop_reason == timeout || $stop_reason == signal ]] && [[ -e $_NLZ_RUN_DIR/privilege.request ]]; then
        stop_reason=uncertain
    fi
    case $stop_reason in
        timeout) status=timed_out code=124 message='Task timed out; managed processes stopped.' ;;
        signal)
            if [[ $_NLZ_RUN_PREVIOUS == running ]]; then _nlz_run_state cancelling || return "$?"; fi
            status=cancelled code=$signal
            if [[ $exit_origin == task && $task_exit == 0 ]]; then
                # The signal landed as the worker was already exiting; nothing
                # was stopped, so do not claim a kill that never happened.
                message='Task cancelled while it was finishing; it had already exited successfully.'
            else
                message='Task cancelled; managed processes stopped.'
            fi
            ;;
        uncertain)
            # Keep runtime data when a surviving process may still be using it.
            _NLZ_RUN_TMP=
            message='Task shutdown could not be confirmed; inspect the run logs.'
            ;;
    esac

    if [[ ${_NLZ_LIVE_FAILED:-0} == 1 && $code == 0 ]]; then
        status=failed code=$_NLZ_EXIT_IO exit_origin=framework
        message='Could not render execution feedback.'
    fi

    # Raw streams are preserved independently; M4 combines them in stream
    # order after the worker exits, without additional asynchronous loggers.
    if ! command cat -- "$_NLZ_RUN_DIR/stdout.log" "$_NLZ_RUN_DIR/stderr.log" >"$_NLZ_RUN_DIR/output.log"; then
        status=failed code=$_NLZ_EXIT_IO exit_origin=framework
        message='Could not assemble the combined output log.'
    fi
    if ((foreground)) && ! _nlz_terminal_leave; then
        status=failed code=$_NLZ_EXIT_IO exit_origin=framework task_exit=null
        message='Could not restore the terminal.'
    fi
    _nlz_runner_event "$status" "$message" || _nlz_log error 'could not record the final run event.'
    _nlz_run_finalize "$status" "$code" "$exit_origin" "$task_exit" "$message" || return "$?"
    _NLZ_LAST_RUN_DIR=$_NLZ_RUN_DIR
    # Retention runs only after the result is durable, so pruning can never
    # lose the evidence for the run that just happened.
    _nlz_history_retain || _nlz_log warn 'could not apply history retention.'
    _nlz_run_render "$mode" "$status" || render_code=$?
    ((code != 0)) && return "$code"
    return "$render_code"
}

_nlz_cli_run() {
    local id task
    if ((${#_NLZ_COMMAND_ARGS[@]} != 1)); then
        _nlz_error "$_NLZ_EXIT_USAGE" 'expected nlz run ID [-- TASK ARGUMENTS].'
        return "$?"
    fi
    id=${_NLZ_COMMAND_ARGS[0]}
    _nlz_registry_context || return "$?"
    task=$(_nlz_registry_find "$id") || return "$?"
    _nlz_run "$task" "$id" "${_NLZ_TASK_ARGS[@]}"
}
