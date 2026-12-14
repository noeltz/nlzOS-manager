#!/usr/bin/env bash

# Sourced only by the isolated worker. The runner owns capture and rendering.
_nlz_task_event() (
    local level=$1 event=$2 message=$3 exit_code=${4:-null}
    local timestamp record fd events
    [[ -n ${NLZ_RUN_DIR:-} && -n ${NLZ_RUN_ID:-} ]] || return 70
    events=$NLZ_RUN_DIR/events.jsonl
    [[ -f $events && ! -L $events ]] || return 74

    TZ=UTC0 printf -v timestamp '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    record=$(printf '%s' "$message" | command jq -Rsc \
        --arg timestamp "$timestamp" --arg level "$level" --arg event "$event" \
        --arg run_id "$NLZ_RUN_ID" --argjson exit_code "$exit_code" '
        {timestamp: $timestamp, level: $level, source: "task", event: $event,
         message: ., run_id: $run_id}
        | if $exit_code == null then . else .exit_code = $exit_code end
    ') || return 70

    exec {fd}>>"$events" || return 74
    command flock -x "$fd" || return 74
    printf '%s\n' "$record" >&"$fd" || return 74
)

_nlz_task_level() {
    case $1 in
        debug) printf 0 ;;
        info) printf 1 ;;
        success) printf 2 ;;
        warn) printf 3 ;;
        error) printf 4 ;;
        *) return 70 ;;
    esac
}

_nlz_task_log() {
    (($# == 2)) || return 2
    local severity threshold
    severity=$(_nlz_task_level "$1") || return "$?"
    threshold=$(_nlz_task_level "${_NLZ_TASK_LOG_LEVEL:-info}") || return "$?"
    ((severity >= threshold)) || return 0
    _nlz_task_event "$1" log "$2"
}

task_debug() { _nlz_task_log debug "$@"; }
task_info() { _nlz_task_log info "$@"; }
task_success() { _nlz_task_log success "$@"; }
task_warn() { _nlz_task_log warn "$@"; }
task_error() { _nlz_task_log error "$@"; }

task_exec() {
    [[ -n ${1:-} ]] || return 2
    local status=0
    ("$@") || status=$?
    # Recording errors must not overwrite the command's status. Stderr is captured by the runner.
    if ! _nlz_task_event info command_exit 'Command exited' "$status"; then
        printf '%s\n' 'nlz: could not record command exit event' >&2 || return "$status"
    fi
    return "$status"
}

task_require() {
    (($# > 0)) || return 2
    local name
    for name; do
        [[ -n $name ]] || return 2
    done
    for name; do
        command -v -- "$name" >/dev/null || return 69
    done
}

# Stage the writer's output next to its destination. A failed write never replaces it.
_nlz_task_publish() (
    local filename=$1 writer=$2 tmp
    shift 2
    [[ -n ${NLZ_RUN_DIR:-} && -d $NLZ_RUN_DIR ]] || return 74
    umask 077
    tmp=$(command mktemp -- "$NLZ_RUN_DIR/.$filename.XXXXXXXX") || return 73
    trap 'command rm -f -- "$tmp"' EXIT
    "$writer" "$tmp" "$@" || return "$?"
    command mv -fT -- "$tmp" "$NLZ_RUN_DIR/$filename" || return 74
    trap - EXIT
)

_nlz_task_write_result() {
    local tmp=$1 json=$2 status string token
    printf '%s' "$json" >"$tmp" || return 74
    # jq checks structure, but accepts non-JSON numbers and replaces malformed UTF-8.
    # Skip quoted strings and valid bare tokens in a byte-oriented lexical check.
    string='"(?:[\x20-\x21\x23-\x5b\x5d-\x7f]++|\\["\\/bfnrt]|\\u[0-9A-Fa-f]{4}|'
    string+='[\xc2-\xdf][\x80-\xbf]|\xe0[\xa0-\xbf][\x80-\xbf]|[\xe1-\xec\xee-\xef][\x80-\xbf]{2}|\xed[\x80-\x9f][\x80-\xbf]|'
    string+='\xf0[\x90-\xbf][\x80-\xbf]{2}|[\xf1-\xf3][\x80-\xbf]{3}|\xf4[\x80-\x8f][\x80-\xbf]{2})*+"'
    token='(?:true|false|null|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)(?=[][{},:" \t\r]|$)'
    if LC_ALL=C command grep -aPq -- "$string(*SKIP)(*F)|$token(*SKIP)(*F)|[^][{},: \t\r]" "$tmp"; then
        return 65
    else
        status=$?
        ((status == 1)) || return 74
    fi
    # Do not let parser diagnostics reveal the submitted payload.
    command jq -es 'length == 1 and (.[0] | type == "object")' "$tmp" >/dev/null 2>&1 || return 65
}

task_result_json() {
    (($# == 1)) || return 2
    local LC_ALL=C
    ((${#1} <= 1048576)) || return 65
    _nlz_task_publish task-result.json _nlz_task_write_result "$1"
}

_nlz_task_write_progress() {
    local tmp=$1 percent=$2 stage=$3 prior=$NLZ_RUN_DIR/progress.json timestamp
    # Stage-only updates retain the previous percentage, or null until one is reported.
    if [[ -e $prior || -L $prior ]]; then
        [[ -f $prior && ! -L $prior ]] || return 74
    else
        prior=/dev/null
    fi
    TZ=UTC0 printf -v timestamp '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    command jq -cs --argjson percent "$percent" --arg stage "$stage" \
        --arg timestamp "$timestamp" --arg source "$prior" '
        (if $source == "/dev/null" then {sequence: 0, percent: null}
         elif length == 1 and (.[0] | type == "object" and .schema_version == 1
             and (.sequence | type == "number" and . >= 0 and . < 9007199254740991 and floor == .)
             and (.percent | . == null or (type == "number" and . >= 0 and . <= 100 and floor == .)))
         then .[0] else "" | halt_error(65) end) as $previous
        | if $percent != null and $previous.percent != null and $percent < $previous.percent
          then "" | halt_error(2)
          else {schema_version: 1, sequence: ($previous.sequence + 1),
                percent: ($percent // $previous.percent), stage: $stage, updated_at: $timestamp}
          end
    ' "$prior" >"$tmp" || return "$?"
}

_nlz_task_progress() {
    local percent=$1 stage=$2 LC_ALL=C
    ((${#stage} > 0 && ${#stage} <= 1024)) || return 2
    _nlz_task_publish progress.json _nlz_task_write_progress "$percent" "$stage" || return "$?"
    _nlz_task_event info stage "$stage"
}

task_progress() {
    (($# == 2)) || return 2
    [[ $1 =~ ^0*([0-9]{1,2}|100)$ ]] || return 2
    _nlz_task_progress "$((10#${BASH_REMATCH[1]}))" "$2"
}

task_stage() {
    (($# == 1)) || return 2
    _nlz_task_progress null "$1"
}

task_cancelled() {
    [[ -n ${NLZ_RUN_DIR:-} && -e $NLZ_RUN_DIR/cancel.request ]]
}

# The interaction module refuses calls unless the foreground worker enables it.
# shellcheck source=./lib/nlz/task-interaction.sh
source -- "${BASH_SOURCE[0]%/*}/task-interaction.sh"
task_sudo() {
    [[ -n ${1:-} ]] || return 2
    if [[ ${_NLZ_TASK_SUDO_ALLOWED:-0} != 1 || ${NLZ_DRY_RUN:-0} != 0 ]] || ! type -P sudo >/dev/null; then
        printf '%s\n' 'nlz: privilege elevation is unavailable for this invocation' >&2
        return 77
    fi
    local status=0
    # The supervisor cannot prove that all privileged descendants stopped.
    : >"$NLZ_RUN_DIR/privilege.request" || return 74
    command sudo -n -- "$@" </dev/null || status=$?
    _nlz_task_event info privilege_exit 'Privileged command exited' "$status" \
        || printf '%s\n' 'nlz: could not record privilege event' >&2
    return "$status"
}
