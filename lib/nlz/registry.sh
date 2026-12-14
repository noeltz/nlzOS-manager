#!/usr/bin/env bash

_nlz_registry_diagnostic() {
    jq -cn --arg origin "$1" --arg path "$2" --arg detail "$3" --argjson status "$4" \
        '{diagnostic: {origin: $origin, path: $path, detail: $detail, exit_code: $status}}'
}

# Status 1 denotes an absent directory, not an inaccessible ancestor.
_nlz_registry_dir_present() {
    local dir=$1 parent=$1
    [[ ! -e $dir && ! -L $dir ]] || return 0
    while [[ $parent == */* && $parent != / ]]; do
        parent=${parent%/*}
        parent=${parent:-/}
        [[ -e $parent || -L $parent ]] || continue
        [[ -d $parent && -x $parent ]] || return "$_NLZ_EXIT_PERMISSION"
        break
    done
    return 1
}

_nlz_registry_load() {
    local config=$1 system_dir user_dir allow_user allow_symlinks
    local index origin dir safe_dir file safe_file metadata api_status dry_run requires command_name record status
    local quoted separator
    local -a dirs origins files reasons records=()
    system_dir=$(_nlz_path "$_NLZ_APP_ID" system-tasks) || return "$?"
    allow_user=$(jq -er '.execution.allow_user_plugins | tostring' <<<"$config") || return "$_NLZ_EXIT_CONFIG"
    allow_symlinks=$(jq -er '.security.allow_symlink_plugins | tostring' <<<"$config") || return "$_NLZ_EXIT_CONFIG"
    dirs=("$_NLZ_APP_TASKS" "$system_dir")
    origins=(app system)
    if [[ $allow_user == true ]]; then
        user_dir=$(_nlz_path "$_NLZ_APP_ID" data) || {
            _nlz_error "$_NLZ_EXIT_CONFIG" 'cannot resolve the user plugin directory.'
            return "$?"
        }
        dirs+=("$user_dir")
        origins+=(user)
    fi

    for index in "${!dirs[@]}"; do
        dir=${dirs[$index]}
        origin=${origins[$index]}
        if _nlz_registry_dir_present "$dir"; then
            :
        else
            status=$?
            ((status != 1)) || continue
            record=$(_nlz_registry_diagnostic "$origin" "$dir" 'inaccessible plugin directory' "$status") || return "$_NLZ_EXIT_INTERNAL"
            records+=("$record")
            continue
        fi
        # Preserve a trailing newline in a legal symlink target from Bash's
        # command-substitution trimming. The check itself appends one newline.
        if ! safe_dir=$(_nlz_plugin_dir_check "$dir" "$origin" "$allow_symlinks" 2>/dev/null && printf '.'); then
            record=$(_nlz_registry_diagnostic "$origin" "$dir" 'unsafe plugin directory' "$_NLZ_EXIT_PERMISSION") || return "$_NLZ_EXIT_INTERNAL"
            records+=("$record")
            continue
        fi

        safe_dir=${safe_dir%$'\n.'}

        # All entries are NUL-delimited. An empty entry signals find failure
        # because process substitution does not propagate find's exit status.
        mapfile -d '' -t files < <(
            if ! find -P "$safe_dir" -mindepth 1 -maxdepth 1 -name '*.sh' \( -type f -o -type l \) -print0 2>/dev/null; then
                printf '\0'
            fi
        )
        for file in "${files[@]}"; do
            if [[ -z $file ]]; then
                record=$(_nlz_registry_diagnostic "$origin" "$dir" 'cannot enumerate plugins' "$_NLZ_EXIT_IO") || return "$_NLZ_EXIT_INTERNAL"
                records+=("$record")
                continue
            fi
            if ! safe_file=$(_nlz_plugin_file_check "$file" "$safe_dir" "$origin" "$allow_symlinks" "$safe_dir" 2>/dev/null && printf '.'); then
                record=$(_nlz_registry_diagnostic "$origin" "$file" 'unsafe plugin file' "$_NLZ_EXIT_PERMISSION") || return "$_NLZ_EXIT_INTERNAL"
                records+=("$record")
                continue
            fi

            safe_file=${safe_file%$'\n.'}

            api_status=0
            metadata=$(_nlz_metadata_parse "$safe_file" 2>/dev/null) || api_status=$?
            if ((api_status != 0)) && { ((api_status != _NLZ_EXIT_UNSUPPORTED)) || [[ -z $metadata ]]; }; then
                record=$(_nlz_registry_diagnostic "$origin" "$file" 'invalid or unsupported plugin metadata' "$api_status") || return "$_NLZ_EXIT_INTERNAL"
                records+=("$record")
                continue
            fi
            # The metadata object is canonical jq output, and command names are
            # restricted to an unquoted-safe alphabet, so these two fields need
            # no second jq process per task. Keep in step with metadata.sh.
            dry_run=${metadata#*\"dry_run\":}
            dry_run=${dry_run%%,*}
            requires=${metadata#*\"requires\":[}
            requires=${requires%%]*}
            requires=${requires//\",\"/$'\n'}
            requires=${requires//\"/}
            if ((api_status == 0)) && ! _nlz_task_static_validate_metadata "$safe_file" "$metadata" "$dry_run" >/dev/null 2>&1; then
                record=$(_nlz_registry_diagnostic "$origin" "$file" 'invalid Bash syntax or task hook' "$_NLZ_EXIT_MANIFEST") || return "$_NLZ_EXIT_INTERNAL"
                records+=("$record")
                continue
            fi

            reasons=()
            if ((api_status == _NLZ_EXIT_UNSUPPORTED)); then
                reasons+=('unsupported task API')
            fi
            if [[ -n $requires ]]; then
                while IFS= read -r command_name; do
                    if ! command -v -- "$command_name" >/dev/null; then
                        reasons+=("missing dependency: $command_name")
                    fi
                done <<<"$requires"
            fi
            # Assemble the record here rather than in a per-task jq process; the
            # full registry pass below is still one jq call. Paths and reasons
            # are quoted through the shared helper, which keeps jq for anything
            # a shell pattern cannot prove safe.
            record="{\"task\":${metadata%\}}"
            _nlz_json_quote "$safe_file" quoted || return "$_NLZ_EXIT_INTERNAL"
            record+=",\"path\":$quoted"
            _nlz_json_quote "$origin" quoted || return "$_NLZ_EXIT_INTERNAL"
            record+=",\"origin\":$quoted"
            _nlz_json_quote "$dir" quoted || return "$_NLZ_EXIT_INTERNAL"
            record+=",\"directory\":$quoted"
            _nlz_json_quote "${dir%/}/${file##*/}" quoted || return "$_NLZ_EXIT_INTERNAL"
            record+=",\"entry\":$quoted,\"unavailable_reasons\":["
            separator=''
            for reason in ${reasons[@]+"${reasons[@]}"}; do
                _nlz_json_quote "$reason" quoted || return "$_NLZ_EXIT_INTERNAL"
                record+=$separator$quoted
                separator=,
            done
            record+=']}}'
            records+=("$record")
        done
    done

    printf '%s\n' "${records[@]}" | jq -cs '
        [.[].task | values] as $tasks
        | ($tasks | group_by(.id) | map(select(length > 1) | .[0].id)) as $duplicates
        | {
            schema_version: 1,
            tasks: ($tasks | map(.id as $id
                | if ($duplicates | index($id)) != null then .unavailable_reasons += ["duplicate task ID"] else . end
                | .available = (.unavailable_reasons | length == 0))
                | sort_by(.order, .category, .id, .origin, .path)),
            diagnostics: ([.[].diagnostic | values] | sort_by(.origin, .path, .detail))
        }'
}

_nlz_registry_context() {
    _nlz_application_load "$_NLZ_APPLICATION_FILE" || return "$?"
    _NLZ_CONFIG=$(_nlz_application_config) || return "$?"
    _NLZ_REGISTRY=$(_nlz_registry_load "$_NLZ_CONFIG") || return "$?"
}

_nlz_registry_list() {
    if [[ ${_NLZ_FLAGS[json]:-} == 1 ]]; then
        jq 'del(.diagnostics) | .tasks[] |= del(.path, .origin, .directory, .entry)' <<<"$_NLZ_REGISTRY"
    else
        jq -r 'if (.tasks | length) == 0 then "No tasks available."
            else .tasks[] | "\(.id)  \(.title)" +
                (if .available then "" else " [unavailable: \(.unavailable_reasons | join("; "))]" end)
            end' <<<"$_NLZ_REGISTRY"
        # Skipped plugins are invisible in the listing; point at the command that
        # explains them instead of dropping the diagnostic silently.
        local diagnostics
        diagnostics=$(jq -er '.diagnostics | length' <<<"$_NLZ_REGISTRY") || return "$?"
        if ((diagnostics > 0)); then
            printf '\n%d plugin diagnostics hidden; run nlz doctor for details.\n' "$diagnostics"
        fi
    fi
}

_nlz_registry_find() {
    local task_id=$1 matches length
    if ! _nlz_task_id_valid "$task_id"; then
        _nlz_error "$_NLZ_EXIT_USAGE" 'invalid task ID.'
        return "$?"
    fi
    matches=$(jq -c --arg id "$task_id" '[.tasks[] | select(.id == $id)]' <<<"$_NLZ_REGISTRY") || return "$_NLZ_EXIT_INTERNAL"
    length=$(jq 'length' <<<"$matches") || return "$_NLZ_EXIT_INTERNAL"
    case $length in
        0) _nlz_error "$_NLZ_EXIT_NOT_FOUND" "task not found: $task_id" ;;
        1) jq -c '.[0]' <<<"$matches" ;;
        *) _nlz_error "$_NLZ_EXIT_MANIFEST" "duplicate task ID: $task_id (see nlz tasks or nlz doctor)" ;;
    esac
}

_nlz_registry_show() {
    local task
    task=$(_nlz_registry_find "$1") || return "$?"
    if [[ ${_NLZ_FLAGS[json]:-} == 1 ]]; then
        jq 'del(.path, .origin, .directory, .entry)' <<<"$task"
    else
        jq -r '"\(.title) (\(.id))\n\(.description)\n\nCategory: \(.category)\nVersion: \(.version)\nRisk: \(.risk)\nAvailable: \(.available)" +
            (if .available then "" else " (\(.unavailable_reasons | join("; ")))" end)' <<<"$task"
    fi
}
