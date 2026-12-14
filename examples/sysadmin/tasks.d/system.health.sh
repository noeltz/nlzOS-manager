#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: system.health
# TITLE: System Health
# DESC: Check disk usage, memory pressure and failed systemd units without changing anything.
# CATEGORY: System
# VERSION: 0.1.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# REQUIRES: jq
# PROGRESS: determinate
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 20
# TAGS: system health readonly
# END-METADATA

# Findings are reported, never fatal: a healthy host, a host with problems, a
# missing diagnostic and a broken diagnostic all produce a report.
_HEALTH_DISK_PERCENT_LIMIT=90
_HEALTH_MEMORY_PERCENT_LIMIT=10

# Map a severity rank to the reported status name.
_health_status_name() {
    case $1 in
        0) printf 'ok' ;;
        1) printf 'problem' ;;
        2) printf 'unavailable' ;;
        *) printf 'error' ;;
    esac
}

# Emit one check object. Arguments: name, status, detail, extra JSON object.
_health_json_check() {
    local name=$1 status=$2 detail=$3 extra=${4:-'{}'}

    jq -n --arg name "$name" --arg status "$status" --arg detail "$detail" --argjson extra "$extra" \
        '{name: $name, status: $status, detail: $detail} + $extra'
}

_health_disk() {
    local worst=0 detail='' path listing line capacity
    local filesystem='' blocks='' used='' available='' mountpoint=''
    local usage='[]'
    local -a paths=(/) rows=()

    if [[ -n ${HOME:-} && $HOME == /* && $HOME != / ]]; then
        paths+=("$HOME")
    fi

    if ! command -v df >/dev/null 2>&1; then
        _health_json_check disk unavailable 'df is not installed' '{"usage": []}'
        return 0
    fi

    for path in "${paths[@]}"; do
        if ! listing=$(df -P -- "$path" 2>/dev/null); then
            task_error "df failed to report ${path}"
            worst=3
            continue
        fi
        line=${listing##*$'\n'}
        if [[ -z $line ]]; then
            task_error "df returned no output for ${path}"
            worst=3
            continue
        fi
        read -r filesystem blocks used available capacity mountpoint <<<"$line"
        capacity=${capacity%\%}
        if [[ ! $capacity =~ ^[0-9]{1,3}$ ]]; then
            task_error "df returned an unreadable row for ${path}"
            worst=3
            continue
        fi
        capacity=$((10#$capacity))
        rows+=("$(jq -n --arg path "$path" --arg filesystem "$filesystem" --arg mount "${mountpoint:-unknown}" \
            --arg blocks "$blocks" --arg used "$used" --argjson capacity "$capacity" \
            '{path: $path, filesystem: $filesystem, mount: $mount, capacity_percent: $capacity,
              total_kib: ($blocks | tonumber?), used_kib: ($used | tonumber?)}')") || {
            task_error 'failed to build the disk report'
            return 70
        }
        if [[ -n $detail ]]; then
            detail+=', '
        fi
        detail+="${path} ${capacity}% used"
        if ((capacity >= _HEALTH_DISK_PERCENT_LIMIT && worst < 1)); then
            worst=1
        fi
    done

    if ((${#rows[@]} == 0)); then
        worst=3
        detail='df produced no usable rows'
    else
        usage=$(printf '%s\n' "${rows[@]}" | jq -sc .) || {
            task_error 'failed to build the disk report'
            return 70
        }
    fi
    if ((worst == 1)); then
        task_warn "disk usage is at or above ${_HEALTH_DISK_PERCENT_LIMIT}%"
    fi

    _health_json_check disk "$(_health_status_name "$worst")" "$detail" \
        "$(jq -n --argjson usage "$usage" '{usage: $usage}')"
}

_health_memory() {
    local line key value total='' available=''
    local detail='' worst=0 percent=null

    if [[ ! -r /proc/meminfo ]]; then
        _health_json_check memory unavailable '/proc/meminfo is not readable' \
            '{"total_kib": null, "available_kib": null, "available_percent": null}'
        return 0
    fi

    while IFS= read -r line; do
        key=${line%%:*}
        value=${line#*:}
        value=${value//[[:space:]]/}
        case $key in
            MemTotal) total=${value%kB} ;;
            MemAvailable) available=${value%kB} ;;
        esac
    done </proc/meminfo

    if [[ ! $total =~ ^[0-9]+$ ]] || ((10#$total <= 0)); then
        _health_json_check memory unavailable 'MemTotal is missing from /proc/meminfo' \
            '{"total_kib": null, "available_kib": null, "available_percent": null}'
        return 0
    fi
    if [[ ! $available =~ ^[0-9]+$ ]]; then
        _health_json_check memory unavailable 'MemAvailable is missing from /proc/meminfo' \
            "$(jq -n --argjson total "$((10#$total))" \
                '{total_kib: $total, available_kib: null, available_percent: null}')"
        return 0
    fi

    percent=$((10#$available * 100 / 10#$total))
    detail="MemAvailable is ${percent}% of MemTotal"
    if ((percent < _HEALTH_MEMORY_PERCENT_LIMIT)); then
        worst=1
        task_warn "less than ${_HEALTH_MEMORY_PERCENT_LIMIT}% of the total memory is available"
    fi

    _health_json_check memory "$(_health_status_name "$worst")" "$detail" \
        "$(jq -n --argjson total "$((10#$total))" --argjson available "$((10#$available))" \
            --argjson percent "$percent" \
            '{total_kib: $total, available_kib: $available, available_percent: $percent}')"
}

_health_services() {
    local output='' line field detail='' units='[]'
    local worst=0
    local -a fields=() failed=()

    if ! command -v systemctl >/dev/null 2>&1; then
        _health_json_check services unavailable 'systemctl is not available' \
            '{"failed_units": []}'
        return 0
    fi
    if [[ ! -d /run/systemd/system ]]; then
        _health_json_check services unavailable 'systemd is not the running init system' \
            '{"failed_units": []}'
        return 0
    fi
    if ! output=$(systemctl --failed --no-legend --no-pager 2>/dev/null); then
        _health_json_check services error 'systemctl --failed exited unsuccessfully' \
            '{"failed_units": []}'
        return 0
    fi

    while IFS= read -r line; do
        [[ -n $line ]] || continue
        IFS=' ' read -r -a fields <<<"$line"
        for field in "${fields[@]}"; do
            case $field in
                *.service | *.socket | *.mount | *.timer | *.path | *.target | *.slice | *.swap)
                    failed+=("$field")
                    break
                    ;;
            esac
        done
    done <<<"$output"

    if ((${#failed[@]} > 0)); then
        worst=1
        detail="${#failed[@]} failed systemd unit(s)"
        units=$(printf '%s\n' "${failed[@]}" | jq -Rsc 'split("\n") | map(select(length > 0))') || {
            task_error 'failed to build the service report'
            return 70
        }
        task_warn "${#failed[@]} failed systemd unit(s) reported"
    else
        detail='no failed systemd units'
    fi

    _health_json_check services "$(_health_status_name "$worst")" "$detail" \
        "$(jq -n --argjson units "$units" '{failed_units: $units}')"
}

run_task() {
    local disk='' memory='' services='' json='' notices=''
    local name='' status='' detail=''

    task_progress 10 'Checking disk usage' || return $?
    disk=$(_health_disk) || return $?
    task_progress 40 'Checking memory pressure' || return $?
    memory=$(_health_memory) || return $?
    task_progress 70 'Checking systemd units' || return $?
    services=$(_health_services) || return $?
    task_progress 85 'Summarizing results' || return $?

    json=$(jq -n --argjson disk "$disk" --argjson memory "$memory" --argjson services "$services" '
        [$disk, $memory, $services] as $checks
        | {checks: $checks,
           summary: (reduce $checks[] as $c ({ok: 0, problem: 0, unavailable: 0, error: 0};
                     .[$c.status] += 1)),
           failed_units: ($services.failed_units // [])}') || {
        task_error 'failed to build the health report'
        return 70
    }

    notices=$(jq -r '.checks[] | select(.status != "ok") | [.name, .status, .detail] | @tsv' <<<"$json") || {
        task_error 'failed to read the health report'
        return 70
    }
    while IFS=$'\t' read -r name status detail; do
        case $status in
            problem) task_warn "${name}: ${detail}" ;;
            unavailable) task_info "${name}: unavailable (${detail})" ;;
            error) task_error "${name}: ${detail}" ;;
        esac
    done <<<"$notices"

    task_info "$(jq -r '.summary | "ok=\(.ok) problem=\(.problem) unavailable=\(.unavailable) error=\(.error)"' <<<"$json")"

    task_result_json "$json" || return $?
    task_progress 100 'Health report complete' || return $?
    return 0
}
