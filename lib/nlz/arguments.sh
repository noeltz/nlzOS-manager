#!/usr/bin/env bash

# Command names and operands are routed by the caller. If explicit command
# aliases are introduced, normalize them before parsing run-specific options.
_nlz_arguments_parse() {
    local arg flag value run_option='' command_seen=0
    local LC_ALL=C
    declare -g _NLZ_COMMAND=''
    declare -ga _NLZ_COMMAND_ARGS=() _NLZ_TASK_ARGS=()
    declare -gA _NLZ_FLAGS=()

    while (($#)); do
        arg=$1
        shift
        case $arg in
            --)
                run_option=--
                _NLZ_TASK_ARGS=("$@")
                break
                ;;
            -h) arg=--help ;;
            -y) arg=--yes ;;
        esac

        flag=${arg%%=*}
        case $flag in
            --help | --version | --plain | --json | --non-interactive | --no-color | --verbose | --debug | --quiet | --yes | --dry-run | --no-progress)
                if [[ $arg != "$flag" ]]; then
                    _nlz_error "$_NLZ_EXIT_USAGE" "$flag does not take a value."
                    return "$?"
                fi
                _NLZ_FLAGS[${flag#--}]=1
                ;;
            --color | --theme | --config | --timeout | --acknowledge-risk | --limit | --task | --status | --stream | --lines)
                flag=${flag#--}
                if [[ -n ${_NLZ_FLAGS[$flag]+set} ]]; then
                    _nlz_error "$_NLZ_EXIT_USAGE" "duplicate option --$flag."
                    return "$?"
                fi
                if [[ $arg == *=* ]]; then
                    value=${arg#*=}
                elif (($#)) && [[ $1 != -* ]]; then
                    value=$1
                    shift
                else
                    value=''
                fi
                if [[ -z $value ]]; then
                    _nlz_error "$_NLZ_EXIT_USAGE" "--$flag requires a value."
                    return "$?"
                fi
                case $flag in
                    color)
                        case $value in
                            auto | always | never) ;;
                            *)
                                _nlz_error "$_NLZ_EXIT_USAGE" '--color must be auto, always or never.'
                                return "$?"
                                ;;
                        esac
                        ;;
                    timeout)
                        # Validate ASCII decimal before stripping leading zeros.
                        # Only evaluate a bounded, validated decimal magnitude.
                        if [[ $value =~ ^[0-9]+$ ]]; then
                            value=${value#"${value%%[!0]*}"}
                            value=${value:-0}
                        fi
                        if [[ ! $value =~ ^[0-9]{1,5}$ ]] \
                            || ((10#$value > 86400)); then
                            _nlz_error "$_NLZ_EXIT_USAGE" '--timeout must be an integer from 0 to 86400 seconds.'
                            return "$?"
                        fi
                        ;;
                    limit | lines)
                        if [[ $flag == lines && $value == all ]]; then
                            :
                        elif [[ ! $value =~ ^[0-9]{1,5}$ ]] || ((10#$value < 1)); then
                            if [[ $flag == lines ]]; then
                                _nlz_error "$_NLZ_EXIT_USAGE" '--lines must be a positive integer or all.'
                            else
                                _nlz_error "$_NLZ_EXIT_USAGE" '--limit must be a positive integer.'
                            fi
                            return "$?"
                        fi
                        ;;
                    status)
                        case $value in
                            success | failed | cancelled | timed_out | skipped | rejected) ;;
                            *)
                                _nlz_error "$_NLZ_EXIT_USAGE" '--status must be success, failed, cancelled, timed_out, skipped or rejected.'
                                return "$?"
                                ;;
                        esac
                        ;;
                    stream)
                        case $value in
                            stdout | stderr | combined | events) ;;
                            *)
                                _nlz_error "$_NLZ_EXIT_USAGE" '--stream must be stdout, stderr, combined or events.'
                                return "$?"
                                ;;
                        esac
                        ;;
                esac
                _NLZ_FLAGS[$flag]=$value
                ;;
            *)
                if [[ $arg == -?* ]]; then
                    printf -v flag '%q' "$flag"
                    _nlz_error "$_NLZ_EXIT_USAGE" "unknown option $flag."
                    return "$?"
                fi
                if ((command_seen)); then
                    _NLZ_COMMAND_ARGS+=("$arg")
                elif [[ -n $arg ]]; then
                    _NLZ_COMMAND=$arg
                    command_seen=1
                else
                    _nlz_error "$_NLZ_EXIT_USAGE" 'empty command name; see nlz --help.'
                    return "$?"
                fi
                ;;
        esac
    done

    if [[ $_NLZ_COMMAND != run ]]; then
        for flag in yes dry-run timeout no-progress acknowledge-risk; do
            if [[ ${_NLZ_FLAGS[$flag]:-} ]]; then
                run_option=--$flag
                break
            fi
        done
        if [[ -n $run_option ]]; then
            _nlz_error "$_NLZ_EXIT_USAGE" "$run_option is only valid with run."
            return "$?"
        fi
    fi
    if [[ $_NLZ_COMMAND != history ]]; then
        for flag in limit task status; do
            if [[ -n ${_NLZ_FLAGS[$flag]+set} ]]; then
                _nlz_error "$_NLZ_EXIT_USAGE" "--$flag is only valid with history."
                return "$?"
            fi
        done
    fi
    if [[ $_NLZ_COMMAND != logs ]]; then
        for flag in stream lines; do
            if [[ -n ${_NLZ_FLAGS[$flag]+set} ]]; then
                _nlz_error "$_NLZ_EXIT_USAGE" "--$flag is only valid with logs."
                return "$?"
            fi
        done
    fi
    if [[ ${_NLZ_FLAGS[plain]:-} && ${_NLZ_FLAGS[json]:-} ]]; then
        _nlz_error "$_NLZ_EXIT_USAGE" '--plain and --json are mutually exclusive.'
        return "$?"
    fi
    if [[ ${_NLZ_FLAGS[quiet]:-} && (${_NLZ_FLAGS[verbose]:-} || ${_NLZ_FLAGS[debug]:-}) ]]; then
        _nlz_error "$_NLZ_EXIT_USAGE" '--quiet cannot be combined with --verbose or --debug.'
        return "$?"
    fi
    if [[ ${_NLZ_FLAGS[json]:-} ]]; then
        _NLZ_FLAGS['non-interactive']=1
    fi
}
