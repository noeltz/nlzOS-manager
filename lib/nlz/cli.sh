#!/usr/bin/env bash

_nlz_help_text() {
    case $1 in
        config) printf 'Usage: nlz config show [--config FILE] [--json]\n' ;;
        doctor) printf 'Usage: nlz doctor [--config FILE] [--json]\n' ;;
        tasks) printf 'Usage: nlz tasks [--json]\n' ;;
        run)
            printf '%s\n' 'Usage: nlz run ID [--plain | --json] [--timeout SECONDS]' \
                '                  [--dry-run | --yes [--acknowledge-risk ID]] [-- TASK ARGUMENTS]'
            ;;
        task) printf 'Usage: nlz task show ID [--json]\n       nlz task validate FILE [--json]\n       nlz task new TASK_ID\n' ;;
        history) printf 'Usage: nlz history [--limit N] [--task ID] [--status STATUS] [--json]\n' ;;
        logs) printf 'Usage: nlz logs RUN_ID [--stream stdout|stderr|combined|events] [--lines N|all]\n' ;;
        init) printf 'Usage: nlz init APP_ID\n' ;;
        validate) printf 'Usage: nlz validate PATH [--json]\n' ;;
        completion) printf 'Usage: nlz completion bash|zsh|fish\n' ;;
        *)
            printf '%s\n' \
                'nlz - nlzOS manager' \
                '' \
                'Usage: nlz [GLOBAL FLAGS] [COMMAND]' \
                '' \
                '  -h, --help    Show this help' \
                '  --version     Show the framework version' \
                '  dashboard     Open the interactive task menu' \
                '  doctor        Check the environment and task registry' \
                '  config show   Show the effective JSON configuration' \
                '  tasks         List discovered tasks' \
                '  run ID        Run a trusted task' \
                '  history       Show finished runs, newest first' \
                '  logs RUN_ID   Show the stored output of a run' \
                '  task show ID  Show task metadata' \
                '  task new ID   Generate a not-implemented task' \
                '  task validate FILE  Check metadata and Bash syntax without running the script' \
                '  init APP_ID   Generate a new application' \
                '  validate PATH Check an application manifest, config and task files' \
                '  completion bash|zsh|fish  Print shell completion' \
                '' \
                'Global flags: --plain, --json, --non-interactive, --no-color,' \
                '  --color MODE, --theme NAME, --config FILE, --verbose, --debug, --quiet.'
            ;;
    esac
}

_nlz_help() {
    local text
    if [[ ${_NLZ_FLAGS[json]:-} == 1 ]]; then
        _nlz_require_jq || return "$?"
        text=$(_nlz_help_text "$1") || return "$?"
        jq -n --arg help "$text" '{schema_version: 1, help: $help}'
    else
        _nlz_help_text "$1"
    fi
}

_nlz_cli_version() {
    local framework app=
    if ! IFS= read -r framework <"$_NLZ_ROOT/VERSION" || [[ ! $framework =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        _nlz_error "$_NLZ_EXIT_IO" 'cannot read a valid framework VERSION file.'
        return "$?"
    fi
    if [[ $_NLZ_APPLICATION_FILE != "$_NLZ_ROOT/application.json" ]]; then
        _nlz_application_load "$_NLZ_APPLICATION_FILE" || return "$?"
        app=$_NLZ_APP_VERSION
    fi
    if [[ ${_NLZ_FLAGS[json]:-} == 1 ]]; then
        _nlz_require_jq || return "$?"
        jq -n --arg framework "$framework" --arg app "$app" \
            '{schema_version: 1, framework_version: $framework} + (if $app == "" then {} else {application_version: $app} end)'
    elif [[ -n $app ]]; then
        printf '%s (NLZ CLI %s)\n' "$app" "$framework"
    else
        printf '%s\n' "$framework"
    fi
}

_nlz_cli_task() {
    local status message
    if ((${#_NLZ_COMMAND_ARGS[@]} != 2)); then
        _nlz_error "$_NLZ_EXIT_USAGE" 'expected nlz task show ID or nlz task validate FILE.'
        return "$?"
    fi
    case ${_NLZ_COMMAND_ARGS[0]} in
        show)
            _nlz_registry_context || return "$?"
            _nlz_registry_show "${_NLZ_COMMAND_ARGS[1]}"
            ;;
        validate)
            _nlz_require_jq || return "$?"
            if _nlz_task_static_validate "${_NLZ_COMMAND_ARGS[1]}" >/dev/null 2>&1; then
                :
            else
                status=$?
                case $status in
                    64) message='invalid metadata, Bash syntax, or hook declaration; see PLAN.md §12.' ;;
                    78) message='unsupported task metadata schema or API version.' ;;
                    *) message='cannot complete static task validation.' ;;
                esac
                _nlz_error "$status" "$message"
                return "$?"
            fi
            if [[ ${_NLZ_FLAGS[json]:-} == 1 ]]; then
                printf '%s\n' '{"schema_version":1,"valid":true}'
            else
                printf '%s\n' 'Valid metadata and Bash syntax (static check only).'
            fi
            ;;
        new)
            if [[ ! -f $PWD/application.json ]]; then
                _nlz_error "$_NLZ_EXIT_NOT_FOUND" 'run nlz task new inside an application directory.'
                return "$?"
            fi
            _nlz_scaffold_task "${_NLZ_COMMAND_ARGS[1]}" "$PWD"
            ;;
        *) _nlz_error "$_NLZ_EXIT_USAGE" 'expected nlz task show ID or nlz task validate FILE.' ;;
    esac
}

_nlz_cli() {
    _nlz_arguments_parse "$@" || return "$?"
    case $_NLZ_COMMAND in
        '' | dashboard | config | doctor | tasks | task | run | history | logs | init | validate | completion) ;;
        *)
            _nlz_error "$_NLZ_EXIT_USAGE" 'unknown command or option; see nlz --help.'
            return "$?"
            ;;
    esac
    if [[ ${_NLZ_FLAGS[version]:-} == 1 ]]; then
        if [[ -n $_NLZ_COMMAND || ${_NLZ_FLAGS[help]:-} == 1 ]]; then
            _nlz_error "$_NLZ_EXIT_USAGE" '--version is only valid without a command or --help.'
            return "$?"
        fi
        _nlz_cli_version
        return "$?"
    fi
    if [[ ${_NLZ_FLAGS[help]:-} == 1 ]]; then
        _nlz_help "$_NLZ_COMMAND"
        return "$?"
    fi
    if [[ -z $_NLZ_COMMAND ]]; then
        _nlz_application_load "$_NLZ_APPLICATION_FILE" || return "$?"
        if [[ $_NLZ_APP_DEFAULT == dashboard ]] && _nlz_dashboard_usable; then
            _nlz_dashboard
        else
            _nlz_registry_context || return "$?"
            _nlz_registry_list || return "$?"
            if [[ ${_NLZ_FLAGS[json]:-} != 1 ]]; then
                printf '\nUse nlz run ID to run a task, or nlz --help for commands.\n'
            fi
        fi
        return "$?"
    fi

    case $_NLZ_COMMAND in
        dashboard)
            if ((${#_NLZ_COMMAND_ARGS[@]} != 0)); then
                _nlz_error "$_NLZ_EXIT_USAGE" 'unexpected dashboard arguments.'
                return "$?"
            fi
            _nlz_dashboard
            ;;
        config)
            if ((${#_NLZ_COMMAND_ARGS[@]} != 1)) || [[ ${_NLZ_COMMAND_ARGS[0]} != show ]]; then
                _nlz_error "$_NLZ_EXIT_USAGE" 'expected nlz config show.'
                return "$?"
            fi
            _nlz_application_load "$_NLZ_APPLICATION_FILE" || return "$?"
            _nlz_application_config
            ;;
        doctor)
            if ((${#_NLZ_COMMAND_ARGS[@]} != 0)); then
                _nlz_error "$_NLZ_EXIT_USAGE" 'unexpected doctor arguments; see nlz doctor --help.'
                return "$?"
            fi
            _nlz_cli_doctor
            ;;
        tasks)
            if ((${#_NLZ_COMMAND_ARGS[@]} != 0)); then
                _nlz_error "$_NLZ_EXIT_USAGE" 'unexpected tasks arguments; see nlz tasks --help.'
                return "$?"
            fi
            _nlz_registry_context || return "$?"
            _nlz_registry_list
            ;;
        task) _nlz_cli_task ;;
        run) _nlz_cli_run ;;
        history) _nlz_cli_history ;;
        logs) _nlz_cli_logs ;;
        init) _nlz_cli_init ;;
        validate) _nlz_cli_validate ;;
        completion) _nlz_cli_completion ;;
    esac
}
