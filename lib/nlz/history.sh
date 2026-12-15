#!/usr/bin/env bash

# History is derived from finalized run directories. There is no shared index:
# each run's result.json is authoritative, so history reads are sorted and
# filtered on demand (PLAN.md §19.5).

_nlz_run_id_valid() {
    [[ $1 =~ ^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}$ ]]
}

_nlz_history_root() {
    local state
    state=$(_nlz_path "$_NLZ_APP_ID" state) || return "$?"
    printf '%s/runs\n' "${state%/}"
}

# Batched mode/owner/type inspection. One stat call covers every candidate so
# history stays linear without a fork per entry.
_nlz_history_scan() {
    local runs=$1 entry info mode uid kind name id
    local -a entries=() names=()
    shopt -s nullglob
    entries=("$runs"/*)
    shopt -u nullglob
    for entry in "${entries[@]}"; do
        name=${entry##*/}
        _nlz_run_id_valid "$name" || continue
        names+=("$name")
    done
    ((${#names[@]})) || return 0
    entries=()
    for name in "${names[@]}"; do
        entries+=("$runs/$name" "$runs/$name/result.json")
    done
    # %a is the octal permission mask; the file type comes from %F. stat
    # reports on the entry itself unless a symlink target is requested.
    command stat --printf='%a\t%u\t%F\t%n\0' -- "${entries[@]}" 2>/dev/null \
        | while IFS= read -r -d '' info; do
            IFS=$'\t' read -r mode uid kind name <<<"$info" || continue
            id=${name%/result.json}
            id=${id##*/}
            # Only entries already private to the caller are reported, so the
            # caller never has to trust a writable-by-others directory.
            ((8#$mode & 8#077)) && continue
            if [[ $kind == directory ]]; then
                printf '%s\t%s\tdir\t%s\n' "$mode" "$uid" "$id"
            elif [[ $kind == 'regular file' || $kind == 'regular empty file' ]]; then
                [[ $name == */result.json ]] || continue
                printf '%s\t%s\trecord\t%s\n' "$mode" "$uid" "$id"
            fi
        done
}

# Enumerate trustworthy finalized run IDs, newest first. A run needs a private
# directory with the same private result.json, both owned by the caller.
_nlz_history_runs() {
    local runs line mode uid kind name
    local -A dirs=() records=()
    runs=$(_nlz_history_root) || return "$?"
    if [[ ! -e $runs ]]; then return 0; fi
    [[ -d $runs && ! -L $runs ]] || return "$_NLZ_EXIT_PERMISSION"
    while IFS= read -r line; do
        IFS=$'\t' read -r mode uid kind name <<<"$line" || continue
        [[ $uid == "$EUID" ]] || continue
        case $kind in
            dir) dirs[$name]=1 ;;
            record) records[${name%/result.json}]=1 ;;
        esac
    done < <(_nlz_history_scan "$runs") || return "$?"
    local id
    for id in "${!dirs[@]}"; do
        [[ -n ${records[$id]:-} ]] || continue
        printf '%s\n' "$id"
    done | LC_ALL=C command sort -r
}

# Read one result document, refusing entries that are not this application's.
_nlz_history_record() {
    local file=$1 size
    size=$(command stat --printf='%s' -- "$file" 2>/dev/null) || return 1
    ((size <= 2097152)) || return 1
    command head -c 2097152 -- "$file" 2>/dev/null \
        | command jq -ce --arg app "$_NLZ_APP_ID" '
            select(type == "object")
            | select(.schema_version == 1 and .application_id == $app)
            | select(.status == "success" or .status == "failed" or .status == "cancelled"
                or .status == "timed_out" or .status == "skipped" or .status == "rejected")
            | select((.task_id | type == "string") and (.started_at | type == "string"))
            | select(.run_id | type == "string")
        ' 2>/dev/null
}

# Canonical history document for the current application.
# Usage: _nlz_history_document [LIMIT] [TASK_ID] [STATUS]
_nlz_history_document() {
    local limit=${1:-20} task=${2:-} status=${3:-} root runs id records='[]'
    local -a ids=() files=()
    _nlz_require_jq || return "$?"
    [[ $limit =~ ^[0-9]{1,5}$ ]] || return "$_NLZ_EXIT_USAGE"
    limit=$((10#$limit))
    ((limit >= 1)) || return "$_NLZ_EXIT_USAGE"
    if [[ -n $task ]]; then _nlz_task_id_valid "$task" || return "$_NLZ_EXIT_USAGE"; fi
    if [[ -n $status ]]; then
        case $status in success | failed | cancelled | timed_out | skipped | rejected) ;; *) return "$_NLZ_EXIT_USAGE" ;; esac
    fi

    runs=$(_nlz_history_runs) || return "$?"
    if [[ -n $runs ]]; then
        root=$(_nlz_history_root) || return "$?"
        mapfile -t ids <<<"$runs"
        for id in "${ids[@]}"; do
            [[ -n $id ]] || continue
            files+=("$root/$id/result.json")
        done
    fi
    if ((${#files[@]})); then
        records=$(command jq -cs --arg app "$_NLZ_APP_ID" --arg task "$task" \
            --arg status "$status" --argjson limit "$limit" '
            map(select(type == "object")
                | select(.schema_version == 1 and .application_id == $app)
                | select(.status == "success" or .status == "failed" or .status == "cancelled"
                    or .status == "timed_out" or .status == "skipped" or .status == "rejected")
                | select(($task == "" or .task_id == $task) and ($status == "" or .status == $status)))
            | sort_by([.started_at, .finished_at, .run_id]) | reverse | .[0:$limit]
        ' "${files[@]}" 2>/dev/null) || records=''
        if [[ -z $records ]]; then
            # One unreadable record must not hide the rest. Fall back to
            # per-record validation, which skips entries the batch rejected.
            local -a valid=()
            for id in "${ids[@]}"; do
                [[ -n $id ]] || continue
                if _nlz_history_record "$root/$id/result.json" >/dev/null; then
                    valid+=("$root/$id/result.json")
                fi
            done
            records='[]'
            if ((${#valid[@]})); then
                records=$(command jq -cs --arg app "$_NLZ_APP_ID" --arg task "$task" \
                    --arg status "$status" --argjson limit "$limit" '
                    map(select(type == "object")
                        | select(.schema_version == 1 and .application_id == $app)
                        | select(($task == "" or .task_id == $task) and ($status == "" or .status == $status)))
                    | sort_by([.started_at, .finished_at, .run_id]) | reverse | .[0:$limit]
                ' "${valid[@]}" 2>/dev/null) || records='[]'
            fi
        fi
    fi
    command jq -ce --arg app "$_NLZ_APP_ID" --argjson limit "$limit" \
        '{schema_version: 1, application_id: $app, limit: $limit, runs: .}' <<<"${records:-[]}"
}

_nlz_history_render() {
    local document=$1 count text line header
    local -a rows=()
    count=$(command jq '.runs | length' <<<"$document") || return "$_NLZ_EXIT_INTERNAL"
    if [[ $count == 0 ]]; then
        nlz_ui_info 'no runs recorded for this application yet.' || return "$?"
        return 0
    fi
    text=$(command jq -r '
        .runs[]
        | [.run_id, (.started_at[:19] | gsub("T"; " ")),
           ((((.duration_ms // 0) / 1000 * 10) | floor) / 10 | tostring) + "s",
           .status, .task_id] | @tsv
    ' <<<"$document") || return "$_NLZ_EXIT_INTERNAL"
    if command -v column >/dev/null; then
        text=$(printf '%s\n' "$text" | LC_ALL=C command column -t -s $'\t')
    fi
    printf -v header '%s\t%s\t%s\t%s\t%s' RUN_ID 'STARTED (UTC)' DURATION STATUS TASK
    rows+=("$header")
    while IFS= read -r line; do
        rows+=("$line")
    done <<<"$text"
    nlz_ui_table "${rows[@]}" || return "$?"
}

# Map a stream name to the file the runner already wrote (PLAN.md §19.1).
_nlz_logs_file() {
    case $1 in
        stdout) printf 'stdout.log\n' ;;
        stderr) printf 'stderr.log\n' ;;
        combined) printf 'output.log\n' ;;
        events) printf 'events.jsonl\n' ;;
        *) return "$_NLZ_EXIT_USAGE" ;;
    esac
}

# Display a stored stream. Raw files are never modified; what reaches the
# terminal is stripped of control bytes so a task cannot drive the caller's
# terminal, and the read is bounded (PLAN.md §26.2).
_nlz_logs_show() {
    local run_id=$1 stream=$2 lines=$3 root file count limit_bytes
    _nlz_run_id_valid "$run_id" || return "$_NLZ_EXIT_USAGE"
    file=$(_nlz_logs_file "$stream") || return "$?"
    root=$(_nlz_history_root) || return "$?"
    if [[ ! -d $root/$run_id || -L $root/$run_id ]]; then
        _nlz_error "$_NLZ_EXIT_NOT_FOUND" "no run recorded with ID $run_id."
        return "$?"
    fi
    _nlz_history_runs | command grep -qxF -- "$run_id" || {
        _nlz_error "$_NLZ_EXIT_PERMISSION" 'that run directory is not a trustworthy finalized run.'
        return "$?"
    }
    if [[ ! -f $root/$run_id/$file || -L $root/$run_id/$file ]]; then
        _nlz_error "$_NLZ_EXIT_NOT_FOUND" "this run has no $stream output."
        return "$?"
    fi
    if [[ $lines == all ]]; then
        count=0
        limit_bytes=0
    else
        [[ $lines =~ ^[0-9]{1,5}$ ]] || return "$_NLZ_EXIT_USAGE"
        ((10#$lines >= 1)) || return "$_NLZ_EXIT_USAGE"
        count=$((10#$lines))
        # Bound the bytes read before the line tail is applied.
        limit_bytes=$((count * 8192))
        ((${#limit_bytes} <= 6)) || limit_bytes=8388608
    fi
    if ((limit_bytes > 0)); then
        command tail -c "$limit_bytes" -- "$root/$run_id/$file" 2>/dev/null \
            | command tail -n "$count" \
            | _nlz_ui_sanitize_stream
        return 0
    fi
    _nlz_ui_sanitize_stream <"$root/$run_id/$file" || return "$_NLZ_EXIT_IO"
}

# Remove finalized runs beyond the retention policy. Active runs have no
# result.json and are never candidates; nothing outside a validated run
# directory is touched (PLAN.md §19.7).
_nlz_history_enforce() {
    local days=$1 max=$2 root cutoff id kept=0 removed=0 current=${_NLZ_RUN_ID:-}
    local budget
    local -a ids=()
    [[ $days =~ ^[0-9]{1,4}$ && $max =~ ^[0-9]{1,6}$ ]] || return "$_NLZ_EXIT_CONFIG"
    ((10#$max >= 1)) || return "$_NLZ_EXIT_CONFIG"
    root=$(_nlz_history_root) || return "$?"
    if [[ ! -d $root ]]; then return 0; fi
    cutoff=$(command date -u -d "$((10#$days)) days ago" +%Y%m%dT%H%M%SZ 2>/dev/null) || return 0
    mapfile -t ids < <(_nlz_history_runs) || return 0
    # The run finalizing in this process holds one of the slots: two runs can
    # share a timestamp, so ordering alone could evict the newest run before
    # its own output is rendered. Everything else competes for what is left.
    budget=$((10#$max))
    if [[ -n $current ]]; then
        for id in "${ids[@]}"; do
            [[ $id == "$current" ]] || continue
            budget=$((budget - 1))
            break
        done
    fi
    ((budget >= 0)) || budget=0
    for id in "${ids[@]}"; do
        [[ -n $id ]] || continue
        if [[ -n $current && $id == "$current" ]]; then
            continue
        fi
        kept=$((kept + 1))
        if ((kept <= budget)) && [[ ${id:0:16} > $cutoff || ${id:0:16} == "$cutoff" ]]; then
            continue
        fi
        # Re-check immediately before removal: the check and the removal must
        # apply to the same trusted entry.
        if _nlz_history_runs | command grep -qxF -- "$id" \
            && [[ $root/$id == "$root"/[0-9]* ]]; then
            command rm -rf -- "$root/$id" || return "$_NLZ_EXIT_IO"
            removed=$((removed + 1))
        fi
    done
    printf '%s\n' "$removed"
}

_nlz_cli_history() {
    local document limit task status
    if ((${#_NLZ_COMMAND_ARGS[@]})); then
        _nlz_error "$_NLZ_EXIT_USAGE" 'unexpected history arguments; see nlz history --help.'
        return "$?"
    fi
    limit=${_NLZ_FLAGS[limit]:-20}
    task=${_NLZ_FLAGS[task]:-}
    status=${_NLZ_FLAGS[status]:-}
    _nlz_application_load "$_NLZ_APPLICATION_FILE" || return "$?"
    document=$(_nlz_history_document "$limit" "$task" "$status") || return "$?"
    if [[ ${_NLZ_FLAGS[json]:-} == 1 ]]; then
        printf '%s\n' "$document"
        return 0
    fi
    _nlz_history_render "$document"
}

_nlz_cli_logs() {
    local run_id stream lines
    if ((${#_NLZ_COMMAND_ARGS[@]} != 1)); then
        _nlz_error "$_NLZ_EXIT_USAGE" 'expected nlz logs RUN_ID [--stream STREAM].'
        return "$?"
    fi
    if [[ ${_NLZ_FLAGS[json]:-} == 1 ]]; then
        # Logs are a raw byte stream; wrapping them in JSON would misrepresent
        # multi-line output. History has the structured form.
        _nlz_error "$_NLZ_EXIT_USAGE" 'nlz logs prints text; use nlz history --json for structured data.'
        return "$?"
    fi
    run_id=${_NLZ_COMMAND_ARGS[0]}
    stream=${_NLZ_FLAGS[stream]:-combined}
    lines=${_NLZ_FLAGS[lines]:-2000}
    _nlz_application_load "$_NLZ_APPLICATION_FILE" || return "$?"
    _nlz_logs_show "$run_id" "$stream" "$lines"
}

# Apply the configured retention policy after a run is durable. Failures are
# reported by the caller and never invalidate the run itself.
_nlz_history_retain() {
    local days max
    [[ -n ${_NLZ_CONFIG:-} ]] || return 0
    _nlz_require_jq >/dev/null 2>&1 || return 0
    IFS=$'\t' read -r days max < <(
        command jq -r '[(.logging.retention_days // 30), (.logging.max_runs // 1000)] | @tsv' \
            <<<"$_NLZ_CONFIG" 2>/dev/null
    ) || return 0
    [[ $days =~ ^[0-9]{1,4}$ && $max =~ ^[0-9]{1,6}$ ]] || return 0
    _nlz_history_enforce "$days" "$max" >/dev/null
}
