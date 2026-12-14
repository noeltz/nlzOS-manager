#!/usr/bin/env bash

# The interactive dashboard owns its terminal and never changes run policy.
_nlz_dashboard_usable() {
    _nlz_interactive_available 1 && [[ -t 2 && ${TERM:-} != dumb && -n ${TERM:-} ]] \
        && [[ ! ${_NLZ_FLAGS[plain]:-} ]] && _nlz_foreground_terminal_check || return 1
    _nlz_terminal_probe
    ((_NLZ_TERMINAL_HEIGHT >= 12)) || return 1
    _nlz_dependency_report Gum gum --version 'gum version' 0 14 5 >/dev/null \
        && _nlz_dependency_report fzf fzf --version '' 0 48 0 >/dev/null
}

_nlz_dashboard_signal() {
    _NLZ_DASHBOARD_SIGNAL=$1
    if [[ ${_NLZ_DASHBOARD_CHILD:-} =~ ^[1-9][0-9]*$ ]]; then
        kill -TERM "$_NLZ_DASHBOARD_CHILD" 2>/dev/null || :
    fi
}

_nlz_dashboard_install_traps() {
    trap '_nlz_dashboard_signal 130' INT
    trap '_nlz_dashboard_signal 143' TERM
    trap '_nlz_dashboard_signal 129' HUP
    trap '_nlz_terminal_mark_resize' WINCH
}

# Direct children let the parent interrupt active UI tools on termination.
_nlz_dashboard_child() {
    local input=$1 output=$2 status=0 attempt
    shift 2
    env -i "HOME=${HOME:-}" "PATH=${PATH:-/usr/bin:/bin}" "TERM=${TERM:-}" \
        "LANG=${LANG:-C}" SHELL=/bin/bash "$@" <"$input" >"$output" &
    _NLZ_DASHBOARD_CHILD=$!
    wait "$_NLZ_DASHBOARD_CHILD" || status=$?
    if ((_NLZ_DASHBOARD_SIGNAL != 0)); then
        kill -TERM "$_NLZ_DASHBOARD_CHILD" 2>/dev/null || :
        for ((attempt = 0; attempt < 20; attempt++)); do
            kill -0 "$_NLZ_DASHBOARD_CHILD" 2>/dev/null || break
            command sleep 0.05 || break
        done
        kill -KILL "$_NLZ_DASHBOARD_CHILD" 2>/dev/null || :
        wait "$_NLZ_DASHBOARD_CHILD" 2>/dev/null || :
        status=$_NLZ_DASHBOARD_SIGNAL
    fi
    _NLZ_DASHBOARD_CHILD=
    return "$status"
}

_nlz_dashboard_choose() {
    local prompt=$1 temp option safe width index=0 result='' status=0
    local -a labels=()
    shift
    ((_NLZ_DASHBOARD_SIGNAL == 0)) || return "$_NLZ_DASHBOARD_SIGNAL"
    _nlz_ui_line 2 text '' "$prompt" || return 74
    width=$(_nlz_ui_width 2)
    for option; do
        ((index += 1))
        safe=$(_nlz_ui_text "$option" 2)
        labels+=("$index. $(_nlz_ui_clip "$safe" "$((width - ${#index} - 6))")")
    done
    temp=$(mktemp -d "${TMPDIR:-/tmp}/nlz-menu.XXXXXXXX") || return 74
    printf '%s\n' "${labels[@]}" >"$temp/input" || {
        rm -rf -- "$temp"
        return 74
    }
    _nlz_dashboard_child "$temp/input" "$temp/output" gum choose || status=$?
    [[ ! -f $temp/output ]] || IFS= read -r result <"$temp/output" || :
    rm -rf -- "$temp" || return 74
    ((status == 0)) || return "$status"
    for index in "${!labels[@]}"; do
        if [[ $result == "${labels[index]}" ]]; then
            _NLZ_DASHBOARD_CHOICE=$((index + 1))
            return 0
        fi
    done
    return 70
}

_nlz_dashboard_preview_rows() {
    local task id title category risk tags available safe
    while IFS= read -r task; do
        id=$(jq -r '.id' <<<"$task") || return 70
        _nlz_task_id_valid "$id" || return 70
        title=$(jq -r '.title' <<<"$task") || return 70
        category=$(jq -r '.category' <<<"$task") || return 70
        risk=$(jq -r '.risk' <<<"$task") || return 70
        tags=$(jq -r '.tags | join(" ")' <<<"$task") || return 70
        available=$(jq -r 'if .available then "available" else "unavailable" end' <<<"$task") || return 70
        safe=$(_nlz_ui_text "$title | $category | $risk | $available | $tags" 2) || return 70
        printf '%s\t%s\n' "$id" "$safe" || return 74
    done < <(jq -c '.tasks[]' <<<"$_NLZ_REGISTRY")
}

_nlz_dashboard_details() {
    local task=$1 lines line
    lines=$(jq -r '"\(.title) (\(.id))\n\(.description)\n\nCategory: \(.category)\nRisk: \(.risk)\nSudo: \(.sudo)\nConfirmation: \(.confirmation)\nProgress: \(.progress)\nAvailable: \(.available)" +
        (if .available then "" else "\nReasons: \(.unavailable_reasons | join("; "))" end)' <<<"$task") || return 70
    while IFS= read -r line; do _nlz_ui_line 1 text '' "$line" || return 74; done <<<"$lines"
}

_nlz_dashboard_result() {
    local code=$1 line safe
    if [[ -n ${_NLZ_LAST_RUN_DIR:-} && -f $_NLZ_LAST_RUN_DIR/result.json ]]; then
        safe=$(jq -r '"\(.status) (exit \(.exit_code))"' "$_NLZ_LAST_RUN_DIR/result.json") || return 74
        nlz_ui_result "$safe"
    else
        nlz_ui_result "No run was recorded (exit $code)."
    fi
    while ((_NLZ_DASHBOARD_SIGNAL == 0)); do
        local result_status=0
        _nlz_dashboard_choose 'Result:' 'View full logs' 'Run another task' 'Return to dashboard' || result_status=$?
        if ((result_status != 0)); then
            ((_NLZ_DASHBOARD_SIGNAL == 0)) || return "$_NLZ_DASHBOARD_SIGNAL"
            case $result_status in 1 | 130) return 10 ;; *) return "$result_status" ;; esac
        fi
        case $_NLZ_DASHBOARD_CHOICE in
            1)
                if [[ -n ${_NLZ_LAST_RUN_DIR:-} && -f $_NLZ_LAST_RUN_DIR/output.log ]]; then
                    while IFS= read -r line || [[ -n $line ]]; do
                        safe=$(_nlz_ui_text "$line" 1) || return 74
                        printf '%s\n' "$safe" || return 74
                    done <"$_NLZ_LAST_RUN_DIR/output.log"
                else
                    nlz_ui_info 'No log is available for this attempt.'
                fi
                nlz_ui_pause || :
                ;;
            2) return 0 ;;
            3) return 10 ;;
        esac
    done
    return "$_NLZ_DASHBOARD_SIGNAL"
}

# fzf invokes only a fixed helper in a clean environment. Metadata is never
# inserted into shell command text or used to select a plugin file.
_nlz_dashboard_browse() {
    local temp snapshot rows preview helper selected id task status choice width original hash new_hash file
    while :; do
        ((_NLZ_DASHBOARD_SIGNAL == 0)) || return "$_NLZ_DASHBOARD_SIGNAL"
        _nlz_registry_context || return "$?"
        rows=$(_nlz_dashboard_preview_rows) || return "$?"
        if [[ -z $rows ]]; then
            nlz_ui_info 'No tasks are available.'
            nlz_ui_pause || :
            return 0
        fi
        temp=$(mktemp -d "${TMPDIR:-/tmp}/nlz-browser.XXXXXXXX") || return 74
        snapshot=$temp/registry.json
        if ! jq 'del(.diagnostics) | .tasks[] |= del(.path, .origin, .directory, .entry)' <<<"$_NLZ_REGISTRY" >"$snapshot"; then
            rm -rf -- "$temp"
            return 74
        fi
        printf -v helper '%q' "$_NLZ_ROOT/lib/nlz/preview.sh"
        printf -v preview '%q' "$snapshot"
        preview="/bin/bash $helper $preview {1}"
        _nlz_terminal_probe
        # PLAN section 20.5: previews sit below the list in the plain and compact
        # bands and beside it from the standard band up.
        case $(_nlz_ui_band_of "$_NLZ_TERMINAL_WIDTH") in
            plain | compact) width=down:50% ;;
            *) width=right:50% ;;
        esac
        printf '%s\n' "$rows" >"$temp/rows" || {
            rm -rf -- "$temp"
            return 74
        }
        status=0 selected=''
        _nlz_dashboard_child "$temp/rows" "$temp/selection" fzf --no-multi --prompt='Tasks > ' --preview "$preview" --preview-window "$width" || status=$?
        [[ ! -f $temp/selection ]] || IFS= read -r selected <"$temp/selection" || :
        rm -rf -- "$temp" || return 74
        if ((_NLZ_DASHBOARD_SIGNAL != 0)); then return "$_NLZ_DASHBOARD_SIGNAL"; fi
        case $status in
            0) ;;
            1 | 130) return 0 ;;
            *)
                _nlz_log error "task browser failed (exit $status)."
                return "$status"
                ;;
        esac
        # Accept only an exact row generated by the framework, then validate
        # and resolve its ID from the trusted registry.
        if [[ $'\n'$rows$'\n' != *$'\n'"$selected"$'\n'* ]]; then
            _nlz_log error 'task browser returned an unknown selection.'
            return 70
        fi
        id=${selected%%$'\t'*}
        _nlz_task_id_valid "$id" || return 70
        if ! task=$(_nlz_registry_find "$id"); then
            nlz_ui_warn 'The selected task ID is ambiguous or unavailable.'
            nlz_ui_pause || :
            continue
        fi
        _nlz_dashboard_details "$task" || return "$?"
        if ! jq -e '.available' <<<"$task" >/dev/null; then
            nlz_ui_pause || :
            continue
        fi
        original=$task
        file=$(jq -er '.path' <<<"$task") || return 70
        hash=$(sha256sum -- "$file") || return 74
        status=0
        _nlz_dashboard_choose 'Task action:' 'Run task' 'Back to tasks' || status=$?
        if ((status != 0)); then
            ((_NLZ_DASHBOARD_SIGNAL == 0)) || return "$_NLZ_DASHBOARD_SIGNAL"
            case $status in 1 | 130) continue ;; *) return "$status" ;; esac
        fi
        choice=$_NLZ_DASHBOARD_CHOICE
        [[ $choice == 1 ]] || continue
        # Redisplay and require fresh selection if metadata or code changed.
        _nlz_registry_context || return "$?"
        task=$(_nlz_registry_find "$id") || {
            nlz_ui_pause || :
            continue
        }
        new_hash=$(sha256sum -- "$file") || new_hash=''
        if [[ $task != "$original" || $hash != "$new_hash" ]]; then
            nlz_ui_warn 'The task changed; inspect it again before running.'
            nlz_ui_pause || :
            continue
        fi
        status=0
        _nlz_run "$task" "$id" || status=$?
        _nlz_dashboard_install_traps
        # _nlz_run restores any prior snapshot; establish dashboard ownership
        # again before another menu or task can touch the terminal.
        _nlz_terminal_snapshot || return 74
        if ((status == 129 || status == 143)); then return "$status"; fi
        choice=$status
        status=0
        _nlz_dashboard_result "$choice" || status=$?
        case $status in
            0) ;;
            10) return 0 ;;
            *) return "$status" ;;
        esac
    done
}

# Interactive history: recent runs first, then the stored streams of the
# selected run. It reads only finalized records through the history module, so
# it can never show or run an unvalidated directory.
_nlz_dashboard_history() {
    local document count index choice status run_id summary safe
    local -a ids=() labels=()
    document=$(_nlz_history_document 20) || return "$?"
    count=$(jq '.runs | length' <<<"$document") || return 70
    if ((count == 0)); then
        nlz_ui_info 'No runs have been recorded for this application yet.'
        nlz_ui_pause || :
        return 0
    fi
    while IFS=$'\t' read -r run_id safe; do
        ids+=("$run_id")
        labels+=("$(_nlz_ui_text "$safe" 2)")
    done < <(jq -r '.runs[] | [
            .run_id,
            (.started_at[:16] | gsub("T"; " ")), .status, .task_id,
            ((((.duration_ms // 0) / 1000 * 10) | floor) / 10 | tostring) + "s"
        ] | @tsv' <<<"$document") || return 70
    labels+=('Back')
    while :; do
        status=0
        _nlz_dashboard_choose 'Recent runs (newest first):' "${labels[@]}" || status=$?
        if ((status != 0)); then
            ((_NLZ_DASHBOARD_SIGNAL == 0)) || return "$_NLZ_DASHBOARD_SIGNAL"
            case $status in 1 | 130) return 0 ;; *) return "$status" ;; esac
        fi
        choice=$_NLZ_DASHBOARD_CHOICE
        ((choice <= count)) || return 0
        index=$((choice - 1))
        run_id=${ids[index]}
        summary=$(_nlz_history_record "$(_nlz_history_root)/$run_id/result.json") || {
            nlz_ui_warn 'That run record is no longer readable.'
            nlz_ui_pause || :
            continue
        }
        safe=$(jq -r '"Run \(.run_id)\nTask: \(.task_id) \(.task_version // "")\nStarted: \(.started_at)\nFinished: \(.finished_at // "unknown")\nStatus: \(.status) (exit \(.exit_code), origin \(.exit_origin))\nDry run: \(if .dry_run then "yes" else "no" end)"' <<<"$summary") || return 70
        nlz_ui_result "$safe"
        while :; do
            status=0
            _nlz_dashboard_choose 'Stored output:' 'Combined output' 'Standard error' 'Structured events' 'Back to runs' || status=$?
            if ((status != 0)); then
                ((_NLZ_DASHBOARD_SIGNAL == 0)) || return "$_NLZ_DASHBOARD_SIGNAL"
                case $status in 1 | 130) return 0 ;; *) return "$status" ;; esac
            fi
            case $_NLZ_DASHBOARD_CHOICE in
                1) _nlz_dashboard_show_stream "$run_id" combined ;;
                2) _nlz_dashboard_show_stream "$run_id" stderr ;;
                3) _nlz_dashboard_show_stream "$run_id" events ;;
                4) break ;;
            esac
        done
    done
}

# One bounded, sanitized stream view inside the dashboard.
_nlz_dashboard_show_stream() {
    local run_id=$1 stream=$2 status=0
    _nlz_logs_show "$run_id" "$stream" 2000 || status=$?
    if ((status != 0)); then
        nlz_ui_warn "No $stream output is available for this run."
    fi
    nlz_ui_pause || :
    return "$status"
}

_nlz_dashboard() {
    local status=0 choice action name description
    local -a actions=(browse history information diagnostics help exit)
    if ! _nlz_dashboard_usable; then
        _nlz_error "$_NLZ_EXIT_UNAVAILABLE" 'dashboard requires a foreground terminal (at least 12 rows), Gum 0.14.5+, and fzf 0.48.0+; use nlz tasks or nlz run ID otherwise.'
        return "$?"
    fi
    _nlz_registry_context || return "$?"
    _nlz_ui_load_theme "$_NLZ_CONFIG" || return "$?"
    _nlz_terminal_snapshot || return 74
    [[ -n $_NLZ_TERMINAL_STTY ]] || return 74
    _NLZ_DASHBOARD_SIGNAL=0 _NLZ_DASHBOARD_CHILD='' _NLZ_DASHBOARD_CHOICE=0
    _nlz_dashboard_install_traps
    name=$(jq -r '.name' <<<"$_NLZ_APP_MANIFEST") || status=70
    description=$(jq -r '.description' <<<"$_NLZ_APP_MANIFEST") || status=70
    while ((status == 0 && _NLZ_DASHBOARD_SIGNAL == 0)); do
        nlz_ui_header "$name"
        nlz_ui_info "$description"
        status=0
        _nlz_dashboard_choose 'Choose an action:' 'Browse and run tasks' 'Execution history' 'Application information' 'Environment diagnostics' 'Help' 'Exit' || status=$?
        if ((status != 0)); then
            if ((_NLZ_DASHBOARD_SIGNAL == 0)) && ((status == 1 || status == 130)); then status=0; fi
            break
        fi
        choice=$_NLZ_DASHBOARD_CHOICE
        action=${actions[choice - 1]:-}
        case $action in
            browse) _nlz_dashboard_browse || status=$? ;;
            history) _nlz_dashboard_history || status=$? ;;
            information)
                nlz_ui_info "$description"
                nlz_ui_info "Version: $_NLZ_APP_VERSION"
                nlz_ui_pause || :
                ;;
            diagnostics)
                _nlz_cli_doctor || :
                nlz_ui_pause || :
                ;;
            help)
                _nlz_help_text ''
                nlz_ui_pause || :
                ;;
            exit) break ;;
            *) status=70 ;;
        esac
    done
    ((_NLZ_DASHBOARD_SIGNAL == 0)) || status=$_NLZ_DASHBOARD_SIGNAL
    _nlz_terminal_leave || { ((status != 0)) || status=74; }
    trap - INT TERM HUP WINCH
    return "$status"
}
