#!/usr/bin/env bash

# Compare the entry itself, not a symlink target. Check the directory chain
# separately before creating or reopening private storage.
_nlz_run_private_dir() {
    local info
    [[ -d $1 && ! -L $1 ]] || return 77
    info=$(command stat -c '%u %a' -- "$1") || return 74
    [[ $info == "$EUID 700" ]] || return 77
}

_nlz_run_ensure_dir() {
    local path=$1 private=$2 parent checked
    if [[ ! -e $path && ! -L $path ]]; then
        parent=${path%/*}
        _nlz_run_ensure_dir "${parent:-/}" false || return "$?"
        # A concurrent run may have created this component first.
        if ! command mkdir -m 700 -- "$path" 2>/dev/null && [[ ! -e $path && ! -L $path ]]; then
            return 73
        fi
    fi
    _nlz_plugin_resolve "$path" app false directory checked || return "$?"
    if [[ $private == true ]]; then
        _nlz_run_private_dir "$checked" || return "$?"
    fi
}

_nlz_run_tmp_create() (
    umask 077
    local runtime base info
    if runtime=$(_nlz_path "$_NLZ_APP_ID" runtime); then
        base=${runtime%/*}
        base=${base:-/}
        [[ $base/ != */../* && $base/ != */./* ]] || return 77
        if [[ -e $base || -L $base ]]; then
            _nlz_run_private_dir "$base" || return "$?"
            _nlz_run_ensure_dir "$runtime" true || return "$?"
            command mktemp -d -- "$runtime/run.XXXXXXXXXX" || return 73
            return 0
        fi
    fi
    # Do not let TMPDIR choose a shared or otherwise untrusted location.
    [[ -d /tmp && ! -L /tmp && -k /tmp ]] || return 77
    info=$(command stat -c '%u' -- /tmp) || return 74
    [[ $info == 0 ]] || return 77
    command mktemp -d -- /tmp/nlz-run.XXXXXXXXXX || return 73
)

_nlz_run_now() {
    local seconds fraction up
    if [[ $1 == uptime ]]; then
        IFS=' ' read -r up _ </proc/uptime || return 1
    else
        up=$EPOCHREALTIME
    fi
    [[ $up =~ ^([0-9]+)[.,]([0-9]{2,6})$ ]] || return 1
    seconds=${BASH_REMATCH[1]}
    fraction=${BASH_REMATCH[2]}000
    printf '%s\n' "$((10#$seconds * 1000 + 10#${fraction:0:3}))"
}

_nlz_run_atomic_json() {
    local destination=$1 temporary
    temporary=$(
        umask 077
        command mktemp -- "${destination%/*}/.json.XXXXXXXXXX"
    ) || return 73
    if ! printf '%s\n' "$2" >|"$temporary" || ! command mv -fT -- "$temporary" "$destination"; then
        command rm -f -- "$temporary" || return 74
        return 74
    fi
}

_nlz_run_init() {
    local file
    _NLZ_RUN_TMP=$(_nlz_run_tmp_create) || return "$?"
    _NLZ_RUN_TMP_ID=$(command stat -c '%d:%i' -- "$_NLZ_RUN_TMP") || return 74

    (
        umask 077
        for file in run.lock stdout.log stderr.log output.log events.jsonl; do
            : >|"$_NLZ_RUN_DIR/$file" || exit 73
        done
    ) || return "$?"
    exec {_NLZ_RUN_LOCK_FD}<>"$_NLZ_RUN_DIR/run.lock" || return 73
    command flock -n -E 75 "$_NLZ_RUN_LOCK_FD" || return "$?"
    _nlz_run_atomic_json "$_NLZ_RUN_DIR/metadata.json" "$_NLZ_RUN_METADATA" || return "$?"
    _nlz_run_state created
}

_nlz_run_create() {
    local task=${1-} version=${_NLZ_VERSION:-} state_root runs suffix timestamp rc attempt id
    local dry_run=false
    [[ -z ${_NLZ_RUN_LOCK_FD:-} && -z ${_NLZ_RUN_TMP:-} ]] || return 70
    if [[ -z $version ]]; then
        IFS= read -r version <"$_NLZ_ROOT/VERSION" || return 74
    fi
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 74
    if declare -p _NLZ_FLAGS >/dev/null 2>&1 && [[ ${_NLZ_FLAGS["dry-run"]:-} == 1 ]]; then
        dry_run=true
    fi
    state_root=$(_nlz_path "$_NLZ_APP_ID" state) || return "$?"
    [[ $state_root == /* && $state_root/ != */../* && $state_root/ != */./* ]] || return 77

    _NLZ_RUN_CLOCK=uptime
    if ! _NLZ_RUN_START_MS=$(_nlz_run_now uptime); then
        _NLZ_RUN_CLOCK=wall
        _NLZ_RUN_START_MS=$(_nlz_run_now wall) || return 74
    fi
    _NLZ_RUN_STARTED=$(command date -u +%Y-%m-%dT%H:%M:%SZ) || return 74
    timestamp=${_NLZ_RUN_STARTED//[-:]/}
    _NLZ_RUN_PREVIOUS=
    _NLZ_RUN_DIR=
    _NLZ_RUN_ID=
    # Validate task identity before creating any directories.
    task=$(jq -ces 'select(length == 1) | .[0] | select(type == "object") |
        select(.id | type == "string" and length > 0) |
        select(.version | type == "string" and length > 0) |
        {task_id: .id, task_version: .version}' <<<"$task" 2>/dev/null) || return 65
    id=$(jq -er '.task_id + "."' <<<"$task") || return 65
    _nlz_task_id_valid "${id%.}" || return 65

    _nlz_run_ensure_dir "$state_root" true || return "$?"
    runs=$state_root/runs
    _nlz_run_ensure_dir "$runs" true || return "$?"
    for ((attempt = 0; attempt < 16; attempt++)); do
        printf -v suffix '%04x%04x' "$((RANDOM * 2 + RANDOM % 2))" "$((RANDOM * 2 + RANDOM % 2))"
        suffix=$timestamp-$suffix
        if command mkdir -m 700 -- "$runs/$suffix" 2>/dev/null; then
            _NLZ_RUN_ID=$suffix
            _NLZ_RUN_DIR=$runs/$suffix
            break
        fi
        [[ -e $runs/$suffix || -L $runs/$suffix ]] || return 73
    done
    [[ -n $_NLZ_RUN_DIR ]] || return 75

    if _NLZ_RUN_METADATA=$(jq -ce --arg id "$_NLZ_RUN_ID" --arg app "$_NLZ_APP_ID" \
        --arg version "$version" --arg started "$_NLZ_RUN_STARTED" --argjson dry_run "$dry_run" \
        '. + {schema_version: 1, run_id: $id, application_id: $app, framework_version: $version,
              started_at: $started, dry_run: $dry_run}' <<<"$task") && _nlz_run_init; then
        return 0
    else
        rc=$?
        _nlz_run_cleanup || rc=$?
        command rm -rf -- "$_NLZ_RUN_DIR" || rc=74
        _NLZ_RUN_DIR=
        _NLZ_RUN_ID=
        return "$rc"
    fi
}

# Interrupted runs belong to stale-run recovery, not the live state machine.
_nlz_run_transition_allowed() (
    shopt -u nocasematch
    case $1:$2 in
        :created | created:validating | validating:preparing | preparing:running | running:cancelling | \
            running:success | cancelling:timed_out | cancelling:cancelled | \
            created:failed | validating:failed | preparing:failed | running:failed | cancelling:failed | \
            created:rejected | validating:rejected | preparing:rejected | preparing:skipped | \
            created:cancelled | validating:cancelled | preparing:cancelled) return 0 ;;
        *) return 70 ;;
    esac
)

_nlz_run_state() {
    local next=${1-} updated document
    [[ -n ${_NLZ_RUN_LOCK_FD:-} ]] || return 70
    _nlz_run_transition_allowed "$_NLZ_RUN_PREVIOUS" "$next" || return "$?"
    updated=$(command date -u +%Y-%m-%dT%H:%M:%SZ) || return 74
    document=$(jq -cn --arg id "$_NLZ_RUN_ID" --arg state "$next" --arg updated "$updated" \
        '{schema_version: 1, run_id: $id, state: $state, updated_at: $updated}') || return 70
    _nlz_run_atomic_json "$_NLZ_RUN_DIR/state.json" "$document" || return "$?"
    _NLZ_RUN_PREVIOUS=$next
}

# The parent only reads snapshots after workers have been reaped. Bound both
# the file size and the read, and require a single JSON object (no JSON stream).
_nlz_run_snapshot() (
    set -o pipefail
    local file=$1 limit=$2 kind=$3 info
    if [[ ! -e $file && ! -L $file ]]; then
        if [[ $kind == data ]]; then printf '{}\n'; else printf 'null\n'; fi
        return 0
    fi
    [[ -f $file && ! -L $file ]] || return 77
    info=$(command stat -c '%u %a %s' -- "$file") || return 74
    [[ $info == "$EUID 600 "* ]] || return 77
    ((${info##* } <= limit)) || return 65
    command head -c "$((limit + 1))" -- "$file" | jq -Rsc --argjson limit "$limit" --arg kind "$kind" '
        if utf8bytelength > $limit then error("oversized run snapshot") else fromjson end |
        if type != "object" then error("expected a run snapshot object")
        elif $kind == "data" then .
        elif .schema_version == 1 and has("percent")
            and (.sequence | type == "number" and . >= 1 and . <= 9007199254740991 and floor == .)
            and (.stage | type == "string" and (utf8bytelength > 0 and utf8bytelength <= 1024))
            and (.updated_at | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z"))
            and (.percent | . == null or (type == "number" and . >= 0 and . <= 100 and floor == .))
        then .percent else error("invalid progress snapshot") end' 2>/dev/null || return 65
)

_nlz_run_finalize() {
    local next=${1-} code=${2-} origin=${3-} task_code=${4-} message=${5-}
    local finished end_ms duration data progress document
    [[ -n ${_NLZ_RUN_LOCK_FD:-} && ! -e $_NLZ_RUN_DIR/result.json && ! -L $_NLZ_RUN_DIR/result.json ]] || return 70
    case $next in success | failed | cancelled | timed_out | skipped | rejected) ;; *) return 70 ;; esac
    if [ "$_NLZ_RUN_PREVIOUS" != "$next" ]; then
        _nlz_run_transition_allowed "$_NLZ_RUN_PREVIOUS" "$next" || return "$?"
    fi
    [[ $code =~ ^(0|[1-9][0-9]{0,2})$ && $code -le 255 ]] || return 70
    [[ $task_code == null || ($task_code =~ ^(0|[1-9][0-9]{0,2})$ && $task_code -le 255) ]] || return 70
    case $origin in task | framework) ;; *) return 70 ;; esac
    if [[ $next == success ]]; then
        [[ $code == 0 && $task_code == 0 && $origin == task ]] || return 70
    else
        [[ $code != 0 ]] || return 70
    fi

    # Broken optional snapshots must not hide a task's actual exit status.
    # Record their rejection without printing or persisting their raw contents.
    if ! data=$(_nlz_run_snapshot "$_NLZ_RUN_DIR/task-result.json" 1048576 data); then
        message+=' (Discarded invalid or unsafe task data snapshot.)'
        data='{}'
    fi
    if ! progress=$(_nlz_run_snapshot "$_NLZ_RUN_DIR/progress.json" 65536 progress); then
        message+=' (Discarded invalid or unsafe progress snapshot.)'
        progress=null
    fi
    finished=$(command date -u +%Y-%m-%dT%H:%M:%SZ) || return 74
    end_ms=$(_nlz_run_now "$_NLZ_RUN_CLOCK") || return 74
    duration=$((end_ms - _NLZ_RUN_START_MS))
    if ((duration < 0)); then duration=0; fi
    # Pass snapshots via stdin, not argv (a valid task result can exceed ARG_MAX).
    document=$(printf '%s\n' "$_NLZ_RUN_METADATA" "$data" "$progress" | jq -cs \
        --arg status "$next" --argjson code "$code" --arg origin "$origin" --argjson task_code "$task_code" \
        --arg finished "$finished" --argjson duration "$duration" --arg message "$message" \
        '.[0] + {status: $status, exit_code: $code, exit_origin: $origin, task_exit_code: $task_code,
          finished_at: $finished, duration_ms: $duration, progress: .[2], message: $message, data: .[1],
          logs: {stdout: "stdout.log", stderr: "stderr.log", combined: "output.log", events: "events.jsonl"}}') || return 70
    # Publish the authoritative record before exposing a terminal state.
    _nlz_run_atomic_json "$_NLZ_RUN_DIR/result.json" "$document" || return "$?"
    if [ "$_NLZ_RUN_PREVIOUS" != "$next" ]; then
        _nlz_run_state "$next" || return "$?"
    fi
}

_nlz_run_cleanup() {
    local info checked rc=0
    if [[ -n ${_NLZ_RUN_TMP:-} ]]; then
        if [[ -e $_NLZ_RUN_TMP || -L $_NLZ_RUN_TMP ]]; then
            if ! _nlz_plugin_resolve "$_NLZ_RUN_TMP" user false directory checked \
                || ! _nlz_run_private_dir "$checked"; then
                rc=77
            elif ! info=$(command stat -c '%d:%i' -- "$checked"); then
                rc=74
            elif [[ $info != "${_NLZ_RUN_TMP_ID:-}" ]]; then
                rc=77
            else
                command rm -rf -- "$checked" || rc=74
            fi
        fi
        _NLZ_RUN_TMP=
        _NLZ_RUN_TMP_ID=
    fi
    if [[ -n ${_NLZ_RUN_LOCK_FD:-} ]]; then
        command flock -u "$_NLZ_RUN_LOCK_FD" || rc=74
        exec {_NLZ_RUN_LOCK_FD}>&- || rc=74
        unset _NLZ_RUN_LOCK_FD
    fi
    return "$rc"
}
