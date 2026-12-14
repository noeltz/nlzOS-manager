#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: system.backup
# TITLE: Configuration Backup
# DESC: Archive configuration directories into a verified tar.gz. Task arguments after --: --destination DIR (default state dir), --source DIR (repeatable), --force. Sensitive files are excluded.
# CATEGORY: System
# VERSION: 0.1.0
# API: 1
# SUDO: no
# CONFIRM: yes
# RISK: modifying
# REQUIRES: gzip jq mktemp realpath stat tar
# PROGRESS: determinate
# INTERACTIVE: no
# DRY_RUN: yes
# ORDER: 40
# TAGS: system backup files
# END-METADATA

# Sensitive material is never archived, and it is never printed either.
_BACKUP_EXCLUDE_PATTERNS=(
    '*.key'
    '*.pem'
    'id_rsa*'
    'secrets'
    '*/secrets/*'
    'keyrings'
    '*/keyrings/*'
    '*[Ll]ogin [Dd]ata*'
)

_BACKUP_DESTINATION=''
_BACKUP_FORCE=0
_BACKUP_SOURCES=()
_BACKUP_RESOLVED_SOURCES=()
_BACKUP_RESOLVED_DESTINATION=''

_backup_parse_args() {
    _BACKUP_DESTINATION=''
    _BACKUP_FORCE=0
    _BACKUP_SOURCES=()

    while (($#)); do
        case $1 in
            --destination)
                if (($# < 2)); then
                    task_error '--destination requires a directory'
                    return 2
                fi
                if [[ -n $_BACKUP_DESTINATION ]]; then
                    task_error 'duplicate argument: --destination'
                    return 2
                fi
                _BACKUP_DESTINATION=$2
                shift 2
                ;;
            --source)
                if (($# < 2)); then
                    task_error '--source requires a directory'
                    return 2
                fi
                _BACKUP_SOURCES+=("$2")
                shift 2
                ;;
            --force)
                if ((_BACKUP_FORCE == 1)); then
                    task_error 'duplicate argument: --force'
                    return 2
                fi
                _BACKUP_FORCE=1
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

# A path may only be archived or written inside the home or an XDG base dir.
_backup_inside_allowed() {
    local path=$1 root

    if [[ -z ${HOME:-} || $HOME != /* || $HOME == / ]]; then
        return 1
    fi
    for root in "$HOME" "${XDG_CONFIG_HOME:-}" "${XDG_DATA_HOME:-}" "${XDG_STATE_HOME:-}"; do
        [[ -n $root && $root == /* ]] || continue
        root=${root%/}
        [[ -n $root ]] || continue
        if [[ $path == "$root" || $path == "$root/"* ]]; then
            return 0
        fi
    done
    return 1
}

_backup_resolve() {
    local path resolved name destination
    local -a candidates=()
    local -A seen=()

    _BACKUP_RESOLVED_SOURCES=()
    _BACKUP_RESOLVED_DESTINATION=''

    if [[ -z ${HOME:-} || $HOME != /* || $HOME == / ]]; then
        task_error 'HOME must be an absolute directory other than /'
        return 2
    fi

    if ((${#_BACKUP_SOURCES[@]} > 0)); then
        candidates=("${_BACKUP_SOURCES[@]}")
    else
        if [[ -n ${XDG_CONFIG_HOME:-} ]]; then
            candidates+=("$XDG_CONFIG_HOME")
        fi
        candidates+=("$HOME/.config")
    fi

    for path in "${candidates[@]}"; do
        if [[ $path != /* ]]; then
            if ((${#_BACKUP_SOURCES[@]} == 0)); then
                task_warn "ignoring a relative default source: ${path}"
                continue
            fi
            task_error "source must be an absolute path: ${path}"
            return 2
        fi
        if ! resolved=$(realpath -e -- "$path" 2>/dev/null); then
            if ((${#_BACKUP_SOURCES[@]} == 0)); then
                task_warn "default source does not exist and was skipped: ${path}"
                continue
            fi
            task_error "source does not exist: ${path}"
            return 2
        fi
        if [[ ! -d $resolved ]]; then
            task_error "source is not a directory: ${path}"
            return 2
        fi
        if [[ ! -r $resolved || ! -x $resolved ]]; then
            task_error "source is not readable: ${path}"
            return 2
        fi
        if ! _backup_inside_allowed "$resolved"; then
            task_error "source is outside the home and XDG directories: ${path}"
            return 2
        fi
        if [[ -n ${seen[$resolved]:-} ]]; then
            continue
        fi
        name=${resolved##*/}
        if [[ -n ${seen["name:$name"]:-} ]]; then
            task_error "two sources would share the archive name ${name}: ${seen["name:$name"]} and ${resolved}"
            return 2
        fi
        seen["$resolved"]=1
        seen["name:$name"]=$resolved
        _BACKUP_RESOLVED_SOURCES+=("$resolved")
    done

    if ((${#_BACKUP_RESOLVED_SOURCES[@]} == 0)); then
        task_error 'no readable source directory remains to archive'
        return 2
    fi

    destination=${_BACKUP_DESTINATION:-${XDG_STATE_HOME:-$HOME/.local/state}/nlz-admin/backups}
    if [[ $destination != /* ]]; then
        task_error "destination must be an absolute path: ${destination}"
        return 2
    fi
    if ! resolved=$(realpath -e -- "$destination" 2>/dev/null); then
        task_error "destination does not exist: ${destination}"
        return 2
    fi
    if [[ ! -d $resolved ]]; then
        task_error "destination is not a directory: ${destination}"
        return 2
    fi
    if [[ ! -w $resolved || ! -x $resolved ]]; then
        task_error "destination is not writable: ${destination}"
        return 2
    fi
    if ! _backup_inside_allowed "$resolved"; then
        task_error "destination is outside the home and XDG directories: ${destination}"
        return 2
    fi
    for path in "${_BACKUP_RESOLVED_SOURCES[@]}"; do
        if [[ $resolved == "$path" || $resolved == "$path/"* ]]; then
            task_error "destination must not be inside a source directory: ${destination}"
            return 2
        fi
    done

    _BACKUP_RESOLVED_DESTINATION=$resolved
    return 0
}

_backup_archive_name() {
    local stamp

    stamp=$(date -u +%Y%m%dT%H%M%SZ 2>/dev/null) || return 1
    [[ $stamp =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || return 1
    printf 'nlz-config-%s.tar.gz' "$stamp"
}

_backup_json_array() {
    local -a values=("$@")

    if ((${#values[@]} == 0)); then
        printf '[]'
        return 0
    fi
    printf '%s\n' "${values[@]}" | jq -Rsc 'split("\n") | map(select(length > 0))'
}

_backup_first_line() {
    local text=$1 line

    while IFS= read -r line; do
        line=${line#"${line%%[![:space:]]*}"}
        [[ -n $line ]] || continue
        printf '%s' "${line:0:200}"
        return 0
    done <<<"$text"
    return 0
}

# Remove a temporary archive; never leave a partial file behind.
_backup_cleanup() {
    local path=${1:-}

    if [[ -n $path && (-e $path || -L $path) ]]; then
        command rm -f -- "$path" || task_warn "cannot remove the temporary archive ${path}"
    fi
    return 0
}

plan_task() {
    _backup_parse_args "$@" || return $?
    _backup_resolve || return $?

    local name='' archive='' force=false conflict=false
    local sources='[]' excludes='[]' json=''

    name=$(_backup_archive_name) || {
        task_error 'cannot determine the archive name'
        return 70
    }
    archive=$_BACKUP_RESOLVED_DESTINATION/$name
    if [[ -e $archive || -L $archive ]]; then
        conflict=true
    fi
    if ((_BACKUP_FORCE == 1)); then
        force=true
    fi

    sources=$(_backup_json_array "${_BACKUP_RESOLVED_SOURCES[@]}") || return 70
    excludes=$(_backup_json_array "${_BACKUP_EXCLUDE_PATTERNS[@]}") || return 70

    task_info "Dry run: would create ${archive}"
    task_info "Dry run: would archive ${#_BACKUP_RESOLVED_SOURCES[@]} source director(y/ies) and exclude sensitive files"
    if [[ $conflict == true && $force == false ]]; then
        task_warn "Dry run: an archive already exists at ${archive}; a run would refuse without --force"
    fi

    json=$(jq -n --arg destination "$_BACKUP_RESOLVED_DESTINATION" --arg archive "$archive" \
        --argjson sources "$sources" --argjson excludes "$excludes" \
        --argjson force "$force" --argjson conflict "$conflict" \
        '{dry_run: true, destination: $destination, archive: $archive, sources: $sources,
          excluded_patterns: $excludes, force: $force, existing_archive: $conflict,
          verification: "tar readability after writing, no restore test"}') || return 70

    task_result_json "$json" || return $?
    return 0
}

run_task() {
    # The worker installs the only EXIT trap, so every failure path cleans up
    # its temporary archive explicitly instead of relying on a trap here.
    set +e

    _backup_parse_args "$@" || return $?
    _backup_resolve || return $?

    local status=0 name='' archive='' force=false
    local tmp='' log='' size=0 source=''
    local entry_count=0 overwrote=false
    local sources='[]' excludes='[]' json=''
    local -a tar_args=() entries=()

    task_progress 15 'Validated sources and destination' || return 74

    name=$(_backup_archive_name) || {
        task_error 'cannot determine the archive name'
        return 70
    }
    archive=$_BACKUP_RESOLVED_DESTINATION/$name

    if [[ -e $archive || -L $archive ]]; then
        if ((_BACKUP_FORCE == 0)); then
            task_error "an archive already exists at ${archive}; pass --force to replace it"
            json=$(jq -n --arg archive "$archive" \
                '{outcome: "refused", archive: $archive, overwrote: false}') || return 70
            task_result_json "$json" || return $?
            return 73
        fi
        overwrote=true
    fi

    task_progress 45 'Creating the archive' || return 74
    tmp=$(mktemp -- "$_BACKUP_RESOLVED_DESTINATION/.nlz-backup.XXXXXXXX") || {
        task_error "cannot create a temporary archive in ${_BACKUP_RESOLVED_DESTINATION}"
        return 73
    }

    tar_args=(--create --gzip --file "$tmp")
    for source in "${_BACKUP_EXCLUDE_PATTERNS[@]}"; do
        tar_args+=("--exclude=$source")
    done
    for source in "${_BACKUP_RESOLVED_SOURCES[@]}"; do
        tar_args+=(-C "${source%/*}" "${source##*/}")
    done

    log=$(tar "${tar_args[@]}" 2>&1) || status=$?
    if ((status != 0)); then
        _backup_cleanup "$tmp"
        task_error "tar failed to create the archive (exit ${status}): $(_backup_first_line "$log")"
        return 1
    fi

    task_progress 75 'Verifying the archive' || return 74
    log=$(tar --list --gzip --file "$tmp" 2>&1) || status=$?
    if ((status != 0)); then
        _backup_cleanup "$tmp"
        task_error "the archive cannot be read back (exit ${status}): $(_backup_first_line "$log")"
        return 1
    fi
    if [[ -n $log ]]; then
        mapfile -t entries <<<"$log"
    fi
    entry_count=${#entries[@]}
    if ((entry_count == 0)); then
        _backup_cleanup "$tmp"
        task_error 'the archive contains no entries; nothing was backed up'
        return 1
    fi

    size=$(stat -c %s -- "$tmp") || {
        _backup_cleanup "$tmp"
        task_error 'cannot measure the new archive'
        return 1
    }

    if ((_BACKUP_FORCE == 1)); then
        if ! mv -fT -- "$tmp" "$archive"; then
            _backup_cleanup "$tmp"
            task_error "cannot move the archive into place at ${archive}"
            return 1
        fi
    else
        if ! mv -nT -- "$tmp" "$archive"; then
            _backup_cleanup "$tmp"
            task_error "cannot move the archive into place at ${archive}"
            return 1
        fi
        if [[ -e $tmp || -L $tmp ]]; then
            # Another process created the target after the existence check.
            _backup_cleanup "$tmp"
            task_error "an archive appeared at ${archive}; pass --force to replace it"
            return 73
        fi
    fi

    task_progress 90 'Recording the result' || return 74

    if ((_BACKUP_FORCE == 1)); then
        force=true
    fi
    sources=$(_backup_json_array "${_BACKUP_RESOLVED_SOURCES[@]}") || return 70
    excludes=$(_backup_json_array "${_BACKUP_EXCLUDE_PATTERNS[@]}") || return 70

    json=$(jq -n --arg destination "$_BACKUP_RESOLVED_DESTINATION" --arg archive "$archive" \
        --arg name "$name" --argjson size "$size" --argjson entries "$entry_count" \
        --argjson sources "$sources" --argjson excludes "$excludes" \
        --argjson force "$force" --argjson overwrote "$overwrote" \
        '{destination: $destination, archive: $archive, archive_name: $name,
          size_bytes: $size, entry_count: $entries, sources: $sources,
          excluded_patterns: $excludes, force: $force, overwrote: $overwrote,
          verification: {method: "tar --list --gzip --file", readable: true,
                         restore_tested: false}}') || {
        task_error 'failed to build the result document'
        return 70
    }

    task_success "created ${archive}"
    task_info "size ${size} bytes, ${entry_count} entries"
    task_info "sources: ${_BACKUP_RESOLVED_SOURCES[*]}"
    task_info "excluded patterns: ${_BACKUP_EXCLUDE_PATTERNS[*]}"
    task_info 'verification only proves that tar can read the archive; it is not a restore test'
    if [[ $overwrote == true ]]; then
        task_warn "replaced the existing archive at ${archive}"
    fi

    task_result_json "$json" || return $?
    task_progress 100 'Backup complete' || return 74
    return 0
}
