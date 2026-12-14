#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: system.info
# TITLE: System Information
# DESC: Report OS, kernel, hostname, CPU and memory from the running host.
# CATEGORY: System
# VERSION: 0.1.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# REQUIRES: jq uname
# PROGRESS: none
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 10
# TAGS: system report readonly
# END-METADATA

# Read one assignment out of /etc/os-release. The file is parsed as data and is
# never sourced, so a hostile or broken file cannot execute code.
_info_os_release() {
    local key=$1 line value

    [[ -r /etc/os-release ]] || return 1

    while IFS= read -r line; do
        [[ $line == "$key="* ]] || continue
        value=${line#*=}
        if ((${#value} >= 2)); then
            case $value in
                \"*\" | \'*\') value=${value:1:${#value}-2} ;;
            esac
        fi
        printf '%s' "$value"
        return 0
    done </etc/os-release

    return 1
}

_info_trim() {
    local value=$1

    value=${value#"${value%%[![:space:]]*}"}
    value=${value%"${value##*[![:space:]]}"}
    printf '%s' "$value"
}

run_task() {
    local unavailable='unavailable'
    local os_name='' os_version='' os_id=''
    local kernel='' architecture='' hostname=''
    local cpu_model='' cpu_count=0
    local mem_total_kib='' memory_bytes=null mem_human=$unavailable
    local line value

    os_name=$(_info_os_release NAME) || os_name=$unavailable
    os_version=$(_info_os_release VERSION_ID) || os_version=$unavailable
    os_id=$(_info_os_release ID) || os_id=$unavailable

    kernel=$(uname -r 2>/dev/null) || kernel=$unavailable
    architecture=$(uname -m 2>/dev/null) || architecture=$unavailable
    hostname=$(uname -n 2>/dev/null) || hostname=$unavailable

    if [[ -r /proc/cpuinfo ]]; then
        while IFS= read -r line; do
            case $line in
                processor*) cpu_count=$((cpu_count + 1)) ;;
                'model name'*)
                    if [[ -z $cpu_model ]]; then
                        cpu_model=$(_info_trim "${line#*:}")
                    fi
                    ;;
            esac
        done </proc/cpuinfo
    fi
    if ((cpu_count == 0)) && command -v nproc >/dev/null 2>&1; then
        value=$(nproc 2>/dev/null) || value=''
        if [[ $value =~ ^[0-9]+$ ]]; then
            cpu_count=$value
        fi
    fi
    if [[ $cpu_model != unavailable && -z $cpu_model ]]; then
        cpu_model=$unavailable
    fi
    if ((cpu_count == 0)); then
        task_warn 'the logical CPU count is unavailable'
    fi

    if [[ -r /proc/meminfo ]]; then
        while IFS= read -r line; do
            case $line in
                'MemTotal:'*)
                    value=${line#*:}
                    value=${value//[[:space:]]/}
                    mem_total_kib=${value%kB}
                    ;;
            esac
        done </proc/meminfo
    fi
    if [[ $mem_total_kib =~ ^[0-9]+$ ]] && ((mem_total_kib > 0)); then
        memory_bytes=$((mem_total_kib * 1024))
        value=$((mem_total_kib * 10 / 1048576))
        printf -v mem_human '%d.%d GiB' "$((value / 10))" "$((value % 10))"
    else
        mem_total_kib=''
        task_warn 'the total memory size is unavailable'
    fi

    task_info "OS: ${os_name} ${os_version} (${os_id})"
    task_info "Kernel: ${kernel} on ${architecture}; host ${hostname}"
    task_info "CPU: ${cpu_model} with ${cpu_count} logical processors"
    task_info "Memory: ${mem_human} total"

    local count_json=null
    if ((cpu_count > 0)); then
        count_json=$cpu_count
    fi

    local json
    json=$(jq -n \
        --arg os_name "$os_name" \
        --arg os_version "$os_version" \
        --arg os_id "$os_id" \
        --arg kernel "$kernel" \
        --arg architecture "$architecture" \
        --arg hostname "$hostname" \
        --arg cpu_model "$cpu_model" \
        --argjson cpu_count "$count_json" \
        --argjson memory_bytes "$memory_bytes" \
        '{os: {name: $os_name, version: $os_version, id: $os_id},
          kernel: $kernel,
          architecture: $architecture,
          hostname: $hostname,
          cpu: {model: $cpu_model, logical_count: $cpu_count},
          memory: {total_bytes: $memory_bytes}}') || {
        task_error 'failed to build the result document'
        return 70
    }

    task_result_json "$json" || return $?
    return 0
}
