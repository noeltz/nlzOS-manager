#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: system.updates
# TITLE: Available Updates
# DESC: Report available package updates. Task arguments after --: --refresh (refresh metadata first). The default query is read-only and nothing is ever installed or upgraded.
# CATEGORY: System
# VERSION: 0.1.0
# API: 1
# SUDO: no
# CONFIRM: yes
# RISK: modifying
# REQUIRES: jq
# PROGRESS: indeterminate
# INTERACTIVE: no
# DRY_RUN: yes
# ORDER: 30
# TAGS: system packages updates
# END-METADATA

# This task only refreshes metadata on request and only queries update lists.
# Installation and upgrades are out of scope by design.
declare -i _UPDATES_REFRESH=0
declare -i _UPDATES_ENTRY_LIMIT=20
declare -a _UPDATES_REFRESH_CMD=()
declare -a _UPDATES_QUERY_CMD=()

_updates_parse_args() {
    while (($#)); do
        case $1 in
            --refresh)
                if ((_UPDATES_REFRESH == 1)); then
                    task_error 'duplicate argument: --refresh'
                    return 2
                fi
                _UPDATES_REFRESH=1
                shift
                ;;
            *)
                task_error "unknown argument: $1"
                return 2
                ;;
        esac
    done
    return 0
}

# Print the canonical package manager identifier, or fail when none is usable.
_updates_detect() {
    if command -v zypper >/dev/null 2>&1; then
        printf 'zypper'
        return 0
    fi
    if command -v dnf >/dev/null 2>&1; then
        printf 'dnf'
        return 0
    fi
    if command -v apt-get >/dev/null 2>&1; then
        printf 'apt'
        return 0
    fi
    return 1
}

_updates_commands() {
    case $1 in
        zypper)
            _UPDATES_REFRESH_CMD=(zypper --non-interactive refresh)
            _UPDATES_QUERY_CMD=(zypper --non-interactive list-updates)
            ;;
        dnf)
            _UPDATES_REFRESH_CMD=(dnf --refresh makecache)
            _UPDATES_QUERY_CMD=(dnf --quiet check-update)
            ;;
        apt)
            _UPDATES_REFRESH_CMD=(apt-get update)
            _UPDATES_QUERY_CMD=(apt-get --quiet --just-print upgrade)
            ;;
    esac
}

# Print ok, locked, privileges or error for a failed invocation.
_updates_classify() {
    local manager=$1 status=$2 output=$3 lower=${3,,}

    case $manager in
        zypper)
            case $status in
                7 | 8) printf 'locked' ;;
                5) printf 'privileges' ;;
                *) printf 'error' ;;
            esac
            ;;
        dnf)
            if ((status == 1)) && [[ $lower == *lock* ]]; then
                printf 'locked'
            elif [[ $lower == *'permission denied'* || $lower == *'must be root'* ]]; then
                printf 'privileges'
            else
                printf 'error'
            fi
            ;;
        *)
            if [[ $output == *'/var/lib/dpkg/lock'* || $lower == *'could not get lock'* || $lower == *'unable to acquire'* ]]; then
                printf 'locked'
            elif [[ $lower == *'permission denied'* || $lower == *'are you root'* ]]; then
                printf 'privileges'
            else
                printf 'error'
            fi
            ;;
    esac
}

# Print the first usable line of a diagnostic, bounded, with no file contents.
_updates_summarize() {
    local text=$1 line

    while IFS= read -r line; do
        line=${line#"${line%%[![:space:]]*}"}
        [[ -n $line ]] || continue
        printf '%s' "${line:0:200}"
        return 0
    done <<<"$text"
    return 0
}

# Convert a word list into a JSON array of strings.
_updates_command_json() {
    local -a words=("$@")

    if ((${#words[@]} == 0)); then
        printf '[]'
        return 0
    fi
    printf '%s\n' "${words[@]}" | jq -Rsc 'split("\n") | map(select(length > 0))'
}

# Read a zypper list-updates table and print name/current/available/arch/repo.
_updates_zypper_table() {
    local line cell column current available arch repo
    local index=0
    local name_index=-1 current_index=-1 available_index=-1 arch_index=-1 repo_index=-1
    local -a cells=()

    while IFS= read -r line; do
        [[ $line == *'|'* ]] || continue
        IFS='|' read -r -a cells <<<"$line"
        for index in "${!cells[@]}"; do
            cell=${cells[index]}
            cell=${cell#"${cell%%[![:space:]]*}"}
            cell=${cell%"${cell##*[![:space:]]}"}
            cells[index]=$cell
        done
        if ((name_index < 0)); then
            for index in "${!cells[@]}"; do
                column=${cells[index]}
                case $column in
                    Name) name_index=$index ;;
                    'Current Version') current_index=$index ;;
                    'Available Version') available_index=$index ;;
                    Arch) arch_index=$index ;;
                    Repository) repo_index=$index ;;
                esac
            done
            # Without a known header the table layout is unknown.
            if ((name_index < 0)); then
                return 1
            fi
            continue
        fi
        # Skip the rule between the header and the first row.
        if [[ ${cells[0]} =~ ^[-+]+$ ]]; then
            continue
        fi
        current=''
        available=''
        arch=''
        repo=''
        if ((current_index >= 0)); then current=${cells[current_index]}; fi
        if ((available_index >= 0)); then available=${cells[available_index]}; fi
        if ((arch_index >= 0)); then arch=${cells[arch_index]}; fi
        if ((repo_index >= 0)); then repo=${cells[repo_index]}; fi
        printf '%s\t%s\t%s\t%s\t%s\n' "${cells[name_index]}" "$current" "$available" "$arch" "$repo"
    done
    return 0
}

_updates_dnf_table() {
    local line base arch repo
    local -a fields=()

    while IFS= read -r line; do
        [[ -n $line ]] || continue
        if [[ $line == [[:space:]]* ]]; then
            continue
        fi
        case $line in
            'Last metadata'* | 'Obsoleting'*) continue ;;
        esac
        IFS=' ' read -r -a fields <<<"$line"
        ((${#fields[@]} >= 3)) || continue
        base=${fields[0]}
        repo=${fields[2]}
        arch=''
        if [[ $base == *.* ]]; then
            arch=${base##*.}
            base=${base%.*}
        fi
        printf '%s\t\t%s\t%s\t%s\n' "$base" "${fields[1]}" "$arch" "$repo"
    done
    return 0
}

_updates_apt_table() {
    local line name current available
    local -a fields=()

    while IFS= read -r line; do
        case $line in
            'Inst '*) : ;;
            *) continue ;;
        esac
        IFS=' ' read -r -a fields <<<"$line"
        ((${#fields[@]} >= 4)) || continue
        name=${fields[1]}
        current=${fields[2]//[/}
        current=${current//]/}
        available=${fields[3]//(/}
        available=${available//)/}
        printf '%s\t%s\t%s\t\t\n' "$name" "$current" "$available"
    done
    return 0
}

# Print the update rows for a listing, one tab-separated record per update.
_updates_entries() {
    local manager=$1 listing=$2

    case $manager in
        zypper)
            if [[ $listing != *'|'* ]]; then
                return 0
            fi
            printf '%s\n' "$listing" | _updates_zypper_table
            ;;
        dnf)
            printf '%s\n' "$listing" | _updates_dnf_table
            ;;
        *)
            printf '%s\n' "$listing" | _updates_apt_table
            ;;
    esac
}

# Report a failed metadata refresh or update query and publish its result.
_updates_fail() {
    local manager=$1 stage=$2 outcome=$3 code=$4 output=$5
    local message='' json=''

    case $outcome in
        locked) message="${manager} reports that another package operation holds the lock; retry once it finished" ;;
        privileges) message="${manager} refused to ${stage} without root privileges; this task never elevates" ;;
        *) message="${manager} failed to ${stage} (exit ${code})" ;;
    esac

    task_error "$message"
    if [[ -n $output ]]; then
        task_info "reported: $(_updates_summarize "$output")"
    fi

    json=$(jq -n --arg manager "$manager" --arg stage "$stage" --arg outcome "$outcome" \
        --arg message "$message" --argjson code "$code" \
        '{package_manager: $manager, stage: $stage, outcome: $outcome, message: $message,
          exit_code: $code, update_count: 0, updates: []}') || return 70
    task_result_json "$json" || return $?

    case $outcome in
        locked) return 75 ;;
        privileges) return 77 ;;
        *) return 1 ;;
    esac
}

plan_task() {
    _updates_parse_args "$@" || return $?

    local manager='' refresh=false
    local refresh_json='[]' query_json='' json=''

    manager=$(_updates_detect) || {
        task_error 'no supported package manager found (zypper, dnf, apt-get)'
        task_result_json '{"dry_run":true,"outcome":"unavailable","installs":false,"upgrades":false}' || return $?
        return 69
    }

    _updates_commands "$manager"
    if ((_UPDATES_REFRESH == 1)); then
        refresh=true
    fi

    refresh_json=$(_updates_command_json "${_UPDATES_REFRESH_CMD[@]}") || return 70
    query_json=$(_updates_command_json "${_UPDATES_QUERY_CMD[@]}") || return 70

    task_info "Dry run: refresh ${manager} metadata with: ${_UPDATES_REFRESH_CMD[*]} (only with --refresh)"
    task_info "Dry run: query with: ${_UPDATES_QUERY_CMD[*]}"
    task_info 'Dry run: installs nothing, upgrades nothing and changes no package'

    json=$(jq -n --arg manager "$manager" --argjson refresh "$refresh" \
        --argjson refresh_json "$refresh_json" --argjson query_json "$query_json" \
        '{dry_run: true, package_manager: $manager, refresh: $refresh,
          changes_metadata: $refresh, installs: false, upgrades: false,
          planned_commands: {refresh: $refresh_json, query: $query_json}}') || return 70

    task_result_json "$json" || return $?
    return 0
}

run_task() {
    _updates_parse_args "$@" || return $?

    local manager='' status=0 output='' outcome='' listing='' query_status=0
    local refresh=false refreshed=false truncated=false
    local count=0 limit=0 entries_text='' limited_text='' entries='[]'
    local refresh_json='[]' query_json='' json=''
    local name='' current='' available='' arch='' repo=''
    local -a lines=()

    manager=$(_updates_detect) || {
        task_error 'no supported package manager found (zypper, dnf, apt-get)'
        task_result_json '{"outcome":"unavailable","update_count":0,"updates":[]}' || return $?
        return 69
    }

    _updates_commands "$manager"

    if ((_UPDATES_REFRESH == 1)); then
        refresh=true
        task_info "Refreshing ${manager} package metadata with: ${_UPDATES_REFRESH_CMD[*]}"
        output=$(LC_ALL=C "${_UPDATES_REFRESH_CMD[@]}" 2>&1) || status=$?
        if ((status != 0)); then
            outcome=$(_updates_classify "$manager" "$status" "$output") || return 70
            _updates_fail "$manager" 'refresh metadata' "$outcome" "$status" "$output"
            return $?
        fi
        refreshed=true
        task_success 'package metadata refreshed'
    fi

    task_info "Querying available updates with: ${_UPDATES_QUERY_CMD[*]}"
    listing=$(LC_ALL=C "${_UPDATES_QUERY_CMD[@]}" 2>&1) || query_status=$?
    if ((query_status != 0)); then
        if [[ $manager == dnf ]] && ((query_status == 100)); then
            # dnf uses exit status 100 to report that updates are available.
            query_status=0
        else
            outcome=$(_updates_classify "$manager" "$query_status" "$listing") || return 70
            _updates_fail "$manager" 'query updates' "$outcome" "$query_status" "$listing"
            return $?
        fi
    fi

    if ! entries_text=$(_updates_entries "$manager" "$listing"); then
        task_error "cannot parse the ${manager} update list"
        return 1
    fi

    if [[ -n $entries_text ]]; then
        mapfile -t lines <<<"$entries_text"
    fi
    count=${#lines[@]}
    limit=$count
    if ((limit > _UPDATES_ENTRY_LIMIT)); then
        limit=$_UPDATES_ENTRY_LIMIT
        truncated=true
    fi
    if ((limit > 0)); then
        limited_text=$(printf '%s\n' "${lines[@]:0:limit}") || return 70
        entries=$(printf '%s\n' "$limited_text" | jq -Rsc '
            split("\n") | map(select(length > 0) | split("\t")
              | {name: .[0], current_version: .[1], available_version: .[2],
                 architecture: .[3], repository: .[4]})') || {
            task_error 'failed to build the update list'
            return 70
        }
    fi

    if ((count == 0)); then
        task_success 'no updates are available'
    else
        task_warn "${count} update(s) are available for ${manager}; this task never installs or upgrades them"
        while IFS=$'\t' read -r name current available arch repo; do
            [[ -n $name ]] || continue
            task_info "${name}: ${current:-unknown} -> ${available:-unknown} (${repo:-unknown repository})"
        done <<<"$limited_text"
        if [[ $truncated == true ]]; then
            task_info "only the first ${_UPDATES_ENTRY_LIMIT} of ${count} entries are listed"
        fi
    fi

    refresh_json=$(_updates_command_json "${_UPDATES_REFRESH_CMD[@]}") || return 70
    query_json=$(_updates_command_json "${_UPDATES_QUERY_CMD[@]}") || return 70

    json=$(jq -n \
        --arg manager "$manager" \
        --argjson refresh "$refresh" \
        --argjson refreshed "$refreshed" \
        --argjson count "$count" \
        --argjson entries "$entries" \
        --argjson truncated "$truncated" \
        --argjson refresh_json "$refresh_json" \
        --argjson query_json "$query_json" \
        '{package_manager: $manager, refresh: $refresh, metadata_refreshed: $refreshed,
          outcome: "ok", update_count: $count, updates: $entries, truncated: $truncated,
          commands: {refresh: $refresh_json, query: $query_json}}') || {
        task_error 'failed to build the result document'
        return 70
    }

    task_result_json "$json" || return $?
    return 0
}
