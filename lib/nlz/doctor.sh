#!/usr/bin/env bash

_nlz_doctor() {
    local status=0 optional_status=0 distro
    distro=$(_nlz_platform_id) || return "$?"
    printf 'NLZ CLI bootstrap diagnostics\n\n'
    printf 'Platform: Linux (%s)\nBash: %s\n' "$distro" "$BASH_VERSION"
    printf 'Framework: %q\n' "$_NLZ_ROOT"

    printf '\nRequired runtime dependencies:\n'
    _nlz_dependency_report 'GNU coreutils' readlink --version 'GNU coreutils' 8 32 0 || status=$?
    _nlz_dependency_report 'GNU findutils' find --version 'GNU findutils' 4 8 0 || status=$?
    _nlz_dependency_report jq jq --version 'jq-' 1 6 0 || status=$?
    _nlz_dependency_report util-linux setsid --version util-linux 2 37 0 || status=$?
    _nlz_dependency_report 'GNU sed' sed --version 'GNU sed' 4 8 0 || status=$?
    _nlz_dependency_report 'GNU grep' grep --version 'GNU grep' 3 6 0 || status=$?

    printf '\nInteractive dependencies (optional for direct commands):\n'
    _nlz_dependency_report Gum gum --version 'gum version' 0 14 5 || optional_status=$?
    ((optional_status == 0 || optional_status == _NLZ_EXIT_UNAVAILABLE)) || return "$optional_status"
    _nlz_dependency_report fzf fzf --version '' 0 48 0 || optional_status=$?
    ((optional_status == 0 || optional_status == _NLZ_EXIT_UNAVAILABLE)) || return "$optional_status"
    _nlz_dependency_report ncurses tput -V ncurses 6 2 0 || optional_status=$?
    ((optional_status == 0 || optional_status == _NLZ_EXIT_UNAVAILABLE)) || return "$optional_status"

    if ((status != 0)); then
        _nlz_log error 'resolve the required dependency issues above.'
    fi
    return "$status"
}

_nlz_doctor_paths() {
    local status=0 path kind
    printf 'Resolved paths (no files created):\n'
    for kind in config data state cache runtime system-config system-tasks; do
        if path=$(_nlz_path "$1" "$kind"); then
            printf '%s: %q\n' "$kind" "$path"
        elif [[ $kind == runtime ]]; then
            printf 'runtime: no absolute XDG_RUNTIME_DIR; private fallback needed for task runs\n'
        else
            printf '%s: unresolved; set an absolute HOME or XDG base path\n' "$kind"
            status=$_NLZ_EXIT_UNAVAILABLE
        fi
    done
    if ((status != 0)); then
        _nlz_log error 'resolve the application path issues above.'
    fi
    return "$status"
}

_nlz_cli_doctor() {
    local report paths paths_status=0 status=0 config=not_checked registry=null
    if [[ ${_NLZ_FLAGS[json]:-} == 1 ]]; then
        _nlz_require_jq || return "$?"
    fi
    report=$(_nlz_doctor) || status=$?
    if ((status == 0)); then
        if _nlz_application_load "$_NLZ_APPLICATION_FILE" && _NLZ_CONFIG=$(_nlz_application_config); then
            config=valid
            paths=$(_nlz_doctor_paths "$_NLZ_APP_ID") || paths_status=$?
            report+=$'\n\n'$paths
            if _NLZ_REGISTRY=$(_nlz_registry_load "$_NLZ_CONFIG"); then
                registry=$(jq -c '{
                    task_count: (.tasks | length),
                    unavailable_tasks: [.tasks[] | select(.available | not) | {id, unavailable_reasons}],
                    diagnostics: .diagnostics
                }' <<<"$_NLZ_REGISTRY") || return "$_NLZ_EXIT_INTERNAL"
                status=$(jq -r '.diagnostics[0].exit_code // (if any(.unavailable_tasks[]; .unavailable_reasons | index("duplicate task ID")) then 64 else 0 end)' <<<"$registry") || return "$_NLZ_EXIT_INTERNAL"
            else
                status=$?
                _nlz_log error 'could not inspect the plugin registry.'
            fi
        else
            status=$?
            config=invalid
        fi
    fi

    ((status != 0)) || status=$paths_status
    if [[ ${_NLZ_FLAGS[json]:-} == 1 ]]; then
        jq -n --arg report "$report" --arg config "$config" --argjson exit_code "$status" --argjson registry "$registry" \
            '{schema_version: 1, exit_code: $exit_code, configuration: $config, diagnostics: ($report | split("\n")), plugin_registry: $registry}' || return "$_NLZ_EXIT_IO"
    else
        printf '%s\n\nConfiguration: %s\n' "$report" "$config" || return "$_NLZ_EXIT_IO"
        if [[ $registry != null ]]; then
            jq -r '"Discovered tasks: \(.task_count)",
                (.unavailable_tasks[] | "  \(.id): \(.unavailable_reasons | join("; "))"),
                (.diagnostics[] | "  \(.origin) plugin \(.path | @json | gsub("[\u007f-\u009f]"; "?")): \(.detail)")' <<<"$registry" || return "$_NLZ_EXIT_IO"
        fi
    fi
    return "$status"
}
