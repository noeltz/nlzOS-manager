#!/usr/bin/env bash

# Runner contract: spawn workers no earlier than 'preparing'. After validating
# session/group leadership and while holding run.lock, call this with the
# worker leader's PID, before transitioning to 'running' or opening the GO gate.
# A missing snapshot is intentionally inconclusive once startup can have begun.
_nlz_recovery_record_worker() {
    local pgid=$1 kind=${2:-group} boot namespace document
    [[ $kind == group || $kind == session ]] || return 70
    _nlz_recovery_pgid_valid "$pgid" || return 70
    boot=$(_nlz_recovery_boot_id) || return 74
    namespace=$(command readlink -- /proc/self/ns/pid) || return 74
    [[ $namespace =~ ^pid:\[[0-9]+\]$ ]] || return 74
    document=$(jq -cn --arg id "$_NLZ_RUN_ID" --arg boot "$boot" --arg ns "$namespace" --arg pgid "$pgid" --arg kind "$kind" \
        '{schema_version: 1, run_id: $id, boot_id: $boot, pid_namespace: $ns, pgid: $pgid, kind: $kind}') || return 70
    _nlz_run_atomic_json "$_NLZ_RUN_DIR/worker-identity.json" "$document"
}

_nlz_recovery_boot_id() {
    local id
    IFS= read -r id </proc/sys/kernel/random/boot_id || return 74
    [[ $id =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || return 74
    printf '%s\n' "$id"
}

_nlz_recovery_pgid_valid() {
    [[ $1 =~ ^[1-9][0-9]{0,9}$ ]] && ((10#$1 > 1 && 10#$1 <= 2147483647))
}

# 0 means definitely gone; 75 means live or not provably gone. The group
# remains allocated even if its original leader exits while children survive.
# Probe with signal 0 only (nothing is delivered); EPERM and all unrecognized
# failures are inconclusive. A reused group number only postpones recovery.
_nlz_recovery_worker_gone() {
    local LC_ALL=C dir=$1 id=$2 identity field boot namespace pgid kind error
    [[ -e $dir/worker-identity.json || -L $dir/worker-identity.json ]] || return 75
    identity=$(_nlz_run_snapshot "$dir/worker-identity.json" 4096 data) || return "$?"
    field=$(jq -er --arg id "$id" '
        select(.schema_version == 1 and .run_id == $id) |
        select(.boot_id | type == "string" and test("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\\z")) |
        select(.pid_namespace | type == "string" and test("^pid:\\[[0-9]+\\]\\z")) |
        select(.pgid | type == "string" and test("^[1-9][0-9]{0,9}\\z")) |
        select((.kind // "group") == "group" or (.kind // "group") == "session") |
        [.boot_id, .pid_namespace, .pgid, (.kind // "group")] | join(" ")' <<<"$identity") || return 65
    IFS=' ' read -r boot namespace pgid kind <<<"$field" || return 65
    _nlz_recovery_pgid_valid "$pgid" || return 65
    field=$(_nlz_recovery_boot_id) || return 74
    [ "$field" = "$boot" ] || return 0
    # A session can contain descendants in other groups. On the same boot,
    # without a live anchor, a scan cannot disprove SID reuse.
    [[ $kind != session ]] || return 75
    field=$(command readlink -- /proc/self/ns/pid) || return 74
    [ "$field" = "$namespace" ] || return 75
    if error=$(builtin kill -0 -- "-$pgid" 2>&1); then
        return 75
    fi
    [[ $error == *"kill: (-$pgid) - No such process" ]] || return 75
}

# Resolve existing paths without creating them. Before treating a missing
# directory as an empty history, validate the nearest existing ancestor too.
_nlz_recovery_runs_dir() {
    local root=$1 ancestor checked
    [[ $root == /* && $root/ != */../* && $root/ != */./* ]] || return 77
    ancestor=$root/runs
    while [[ ! -e $ancestor && ! -L $ancestor ]]; do
        ancestor=${ancestor%/*}
        ancestor=${ancestor:-/}
    done
    _nlz_plugin_resolve "$ancestor" app false directory checked || return "$?"
    [[ -x $checked ]] || return 77
    if [[ -e $root || -L $root ]]; then
        _nlz_run_private_dir "$root" && [[ -x $root ]] || return 77
    fi
    [[ $ancestor == "$root/runs" ]] || return 66
    _nlz_run_private_dir "$checked" || return "$?"
    printf '%s\n' "$checked"
}

_nlz_recovery_private_file() {
    local info
    [[ -f $1 && ! -L $1 ]] || return 77
    info=$(command stat -c '%u %a %h' -- "$1") || return 74
    [[ $info == "$EUID 600 1" ]] || return 77
}

_nlz_recovery_one() (
    local dir=$1 id=${1##*/} fd rc state metadata progress updated duration result next message
    _nlz_run_private_dir "$dir" || return "$?"
    [[ -x $dir ]] || return 77
    # A missing lock can be a run still initializing. Never open it with > or <>.
    [[ -e $dir/run.lock || -L $dir/run.lock ]] || return 0
    # Do not contend with a new run between lock creation and acquisition.
    [[ -e $dir/state.json || -L $dir/state.json ]] || return 0
    _nlz_recovery_private_file "$dir/run.lock" || return "$?"
    exec {fd}<"$dir/run.lock" || return 74
    command flock -xn -E 75 "$fd" || {
        rc=$?
        if ((rc == 75)); then return 0; fi
        return 74
    }

    # The result is authoritative, even if the previous manager died before
    # publishing its final state. Never replace or edit an existing result.
    if [[ -e $dir/result.json || -L $dir/result.json ]]; then
        _nlz_recovery_private_file "$dir/result.json"
        return "$?"
    fi
    [[ -e $dir/state.json || -L $dir/state.json ]] || return 0
    state=$(_nlz_run_snapshot "$dir/state.json" 4096 data) || return "$?"
    next=$(jq -er --arg id "$id" '
        select(.schema_version == 1 and .run_id == $id) |
        select(.updated_at | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z")) |
        .state | strings | select(test("^[a-z_]+\\z"))' <<<"$state") || return 65
    case $next in
        success | failed | cancelled | timed_out | skipped | rejected | interrupted) return 0 ;;
        created | validating) ;;
        preparing | running | cancelling)
            _nlz_recovery_worker_gone "$dir" "$id" || {
                rc=$?
                if ((rc == 75)); then return 0; fi
                return "$rc"
            }
            ;;
        *) return 65 ;;
    esac

    metadata=$(_nlz_run_snapshot "$dir/metadata.json" 65536 data) || return "$?"
    metadata=$(jq -ce --arg id "$id" --arg app "$_NLZ_APP_ID" '
        select(.schema_version == 1 and .run_id == $id and .application_id == $app) |
        select(.task_id | type == "string" and length > 0) |
        select(.task_version | type == "string" and length > 0) |
        select(.framework_version | type == "string" and length > 0) |
        select(.started_at | type == "string") | select(.dry_run | type == "boolean") |
        {schema_version, run_id, application_id, task_id, task_version, framework_version, started_at, dry_run}' \
        <<<"$metadata") || return 65
    # The actual exit time is unknown. Use elapsed wall time only up to the
    # last recorded transition, not the potentially much later recovery time.
    duration=$(printf '%s\n' "$metadata" "$state" | jq -ser '
        [0, ((.[1].updated_at | fromdateiso8601) - (.[0].started_at | fromdateiso8601))] | max * 1000') || return 65
    message='Previous run did not finalize; duration ends at the last recorded state transition.'
    if ! progress=$(_nlz_run_snapshot "$dir/progress.json" 65536 progress); then
        message+=' (Discarded invalid or unsafe progress snapshot.)'
        progress=null
    fi
    updated=$(command date -u +%Y-%m-%dT%H:%M:%SZ) || return 74
    result=$(jq -c --arg updated "$updated" --argjson duration "$duration" --argjson progress "$progress" --arg message "$message" '
        . + {status: "interrupted", exit_code: 1, exit_origin: "framework", task_exit_code: null,
          finished_at: $updated, duration_ms: $duration, progress: $progress, data: {}, message: $message,
          logs: {stdout: "stdout.log", stderr: "stderr.log", combined: "output.log", events: "events.jsonl"}}' \
        <<<"$metadata") || return 70
    state=$(jq -cn --arg id "$id" --arg updated "$updated" \
        '{schema_version: 1, run_id: $id, state: "interrupted", updated_at: $updated}') || return 70
    _nlz_run_atomic_json "$dir/result.json" "$result" || return "$?"
    _nlz_run_atomic_json "$dir/state.json" "$state"
)

# Call after application context is loaded. No stdout; return the first error
# after scanning, so an unsafe record does not mask other interrupted runs.
_nlz_recover_stale() (
    local LC_ALL=C root runs dir rc first=0
    shopt -u failglob nocasematch
    shopt -s nullglob
    unset GLOBIGNORE
    root=$(_nlz_path "$_NLZ_APP_ID" state) || return "$?"
    runs=$(_nlz_recovery_runs_dir "$root") || {
        rc=$?
        if ((rc == 66)); then return 0; fi
        printf 'nlz: cannot inspect run history (exit %d).\n' "$rc" >&2
        return "$rc"
    }
    for dir in "$runs"/*; do
        [[ ${dir##*/} =~ ^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}$ ]] || continue
        _nlz_recovery_one "$dir" || {
            rc=$?
            printf 'nlz: cannot recover run %s (exit %d).\n' "${dir##*/}" "$rc" >&2
            if ((first == 0)); then first=$rc; fi
        }
    done
    return "$first"
)
