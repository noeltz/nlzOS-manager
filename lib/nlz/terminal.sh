#!/usr/bin/env bash

# Probe in the UI shell, not a subshell. Optional argument: output FD (default 1).
# WIDTH/HEIGHT are columns/rows (80x24 when unknown). COLORS is 0, 8, 16,
# 256, or 16777216 (RGB). UTF8 and TTY are 0/1; TTY means stdin and output
# are terminals, independent of styling support or optional tools.
# RESIZED is set by the owner's WINCH trap and cleared when a probe starts.
# All six globals use the _NLZ_TERMINAL_ prefix.
_NLZ_TERMINAL_RESIZED=0
_NLZ_TERMINAL_INPUT_FD=
_NLZ_TERMINAL_OUTPUT_FD=
_NLZ_TERMINAL_STTY=
_NLZ_TERMINAL_SCREEN_EXIT=
_NLZ_TERMINAL_CURSOR_SHOW=

_nlz_terminal_mark_resize() {
    _NLZ_TERMINAL_RESIZED=1
}

_nlz_terminal_probe() {
    local output_fd=${1:-1} size rows cols colors charmap colorterm=${COLORTERM:-}
    _NLZ_TERMINAL_RESIZED=0
    _NLZ_TERMINAL_WIDTH=80
    _NLZ_TERMINAL_HEIGHT=24
    _NLZ_TERMINAL_COLORS=0
    _NLZ_TERMINAL_UTF8=0
    _NLZ_TERMINAL_TTY=0

    if charmap=$(command locale charmap 2>/dev/null) && [[ ${charmap^^} == UTF-8 ]]; then
        _NLZ_TERMINAL_UTF8=1
    fi
    if [[ ! -t 0 || ! -t $output_fd ]]; then
        return 0
    fi
    _NLZ_TERMINAL_TTY=1
    if size=$(command stty size 2>/dev/null) <&"$output_fd"; then
        read -r rows cols <<<"$size"
        if [[ $rows =~ ^[1-9][0-9]*$ ]]; then
            _NLZ_TERMINAL_HEIGHT=$rows
        fi
        if [[ $cols =~ ^[1-9][0-9]*$ ]]; then
            _NLZ_TERMINAL_WIDTH=$cols
        fi
    fi
    if [[ -z ${TERM:-} || $TERM == dumb || -n ${NO_COLOR:-} ]]; then
        return 0
    fi
    if [[ ${colorterm,,} == truecolor || ${colorterm,,} == 24bit ]]; then
        _NLZ_TERMINAL_COLORS=16777216
    elif colors=$(command tput colors 2>/dev/null) && [[ $colors =~ ^[1-9][0-9]{0,8}$ ]]; then
        if ((colors >= 16777216)); then
            _NLZ_TERMINAL_COLORS=16777216
        elif ((colors >= 256)); then
            _NLZ_TERMINAL_COLORS=256
        elif ((colors >= 16)); then
            _NLZ_TERMINAL_COLORS=16
        elif ((colors >= 8)); then
            _NLZ_TERMINAL_COLORS=8
        fi
    fi
    return 0
}

# Capture state without changing the screen. The owner installs traps and
# calls leave on every exit path. FDs remain valid across later redirections.
_nlz_terminal_snapshot() {
    local output_fd=${1:-1} input_copy output_copy saved
    if [[ -n $_NLZ_TERMINAL_INPUT_FD ]]; then
        return 0
    fi
    _nlz_terminal_probe "$output_fd"
    if ((!_NLZ_TERMINAL_TTY)) || ! saved=$(command stty -g 2>/dev/null) || [[ -z $saved ]]; then
        return 0
    fi
    exec {input_copy}<&0 || return 1
    if ! exec {output_copy}>&"$output_fd"; then
        exec {input_copy}<&-
        return 1
    fi
    _NLZ_TERMINAL_INPUT_FD=$input_copy
    _NLZ_TERMINAL_OUTPUT_FD=$output_copy
    _NLZ_TERMINAL_STTY=$saved
}

# Only the full-screen UI uses these screen and cursor capabilities. A
# foreground task can snapshot and restore without hiding its terminal.
_nlz_terminal_enter() {
    local output_fd=${1:-1} enter_screen exit_screen hide_cursor show_cursor
    [[ -z $_NLZ_TERMINAL_INPUT_FD ]] || return 0
    _nlz_terminal_snapshot "$output_fd" || return "$?"
    [[ -n $_NLZ_TERMINAL_INPUT_FD ]] || return 0
    local output_copy=$_NLZ_TERMINAL_OUTPUT_FD
    if [[ -z ${TERM:-} || $TERM == dumb ]]; then
        return 0
    fi
    if enter_screen=$(command tput smcup 2>/dev/null) && exit_screen=$(command tput rmcup 2>/dev/null) \
        && [[ -n $enter_screen && -n $exit_screen ]]; then
        _NLZ_TERMINAL_SCREEN_EXIT=$exit_screen
        printf '%s' "$enter_screen" >&"$output_copy" || return 1
    fi
    if hide_cursor=$(command tput civis 2>/dev/null) && show_cursor=$(command tput cnorm 2>/dev/null) \
        && [[ -n $hide_cursor && -n $show_cursor ]]; then
        _NLZ_TERMINAL_CURSOR_SHOW=$show_cursor
        printf '%s' "$hide_cursor" >&"$output_copy" || return 1
    fi
    return 0
}

# Idempotent. Try all cleanup steps even if one fails; return their combined
# status. The owner is responsible for preserving the application's exit code.
_nlz_terminal_leave() {
    local status=0
    [[ -n $_NLZ_TERMINAL_INPUT_FD ]] || return 0
    if [[ -n $_NLZ_TERMINAL_SCREEN_EXIT ]]; then
        printf '%s' "$_NLZ_TERMINAL_SCREEN_EXIT" >&"$_NLZ_TERMINAL_OUTPUT_FD" || status=1
    fi
    if [[ -n $_NLZ_TERMINAL_CURSOR_SHOW ]]; then
        printf '%s' "$_NLZ_TERMINAL_CURSOR_SHOW" >&"$_NLZ_TERMINAL_OUTPUT_FD" || status=1
    fi
    command stty "$_NLZ_TERMINAL_STTY" <&"$_NLZ_TERMINAL_INPUT_FD" || status=1
    exec {_NLZ_TERMINAL_OUTPUT_FD}>&- {_NLZ_TERMINAL_INPUT_FD}<&- || status=1
    _NLZ_TERMINAL_INPUT_FD=
    _NLZ_TERMINAL_OUTPUT_FD=
    _NLZ_TERMINAL_STTY=
    _NLZ_TERMINAL_SCREEN_EXIT=
    _NLZ_TERMINAL_CURSOR_SHOW=
    return "$status"
}
