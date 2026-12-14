#!/usr/bin/env bash

# A bounded, parent-owned renderer. It never interprets worker output as
# terminal control sequences and is disabled for plain/JSON/foreground work.
_nlz_live_begin() {
    local task=$1 mode=$2 foreground=$3 interval lines progress
    _NLZ_LIVE_ACTIVE=0 _NLZ_LIVE_FAILED=0 _NLZ_LIVE_BROKEN=0 _NLZ_LIVE_FD=''
    [[ $mode == styled && $foreground == 0 && ! ${_NLZ_FLAGS['no-progress']:-} &&
        ! ${_NLZ_FLAGS['non-interactive']:-} && ! ${_NLZ_FLAGS[quiet]:-} && -t 2 ]] || return 0
    interval=$(jq -er '.ui.refresh_interval_ms' <<<"$_NLZ_CONFIG") || return 1
    lines=$(jq -er '.ui.log_preview_lines' <<<"$_NLZ_CONFIG") || return 1
    progress=$(jq -er '.progress' <<<"$task") || return 1
    [[ $interval =~ ^[0-9]+$ && $lines =~ ^[0-9]+$ ]] || return 1
    ((interval >= 100 && interval <= 2000 && lines >= 1 && lines <= 50)) || return 1
    [[ $progress == determinate || $progress == indeterminate || $progress == none ]] || return 1
    _nlz_terminal_snapshot 2 || return 1
    [[ -n $_NLZ_TERMINAL_STTY ]] || return 1
    _NLZ_LIVE_STARTED=$(_nlz_run_now uptime) || return 1
    exec {_NLZ_LIVE_FD}>&2 || return 1
    _NLZ_LIVE_INTERVAL=$interval _NLZ_LIVE_LINES=$lines _NLZ_LIVE_MODE=$progress
    _NLZ_LIVE_NEXT=0 _NLZ_LIVE_FRAME='' _NLZ_LIVE_HEIGHT=0 _NLZ_LIVE_SNAPSHOT=''
    _NLZ_LIVE_PERCENT='?' _NLZ_LIVE_STAGE='Starting task' _NLZ_LIVE_LOG=''
    _NLZ_LIVE_STDOUT_SIZE=-1 _NLZ_LIVE_STDERR_SIZE=-1 _NLZ_LIVE_LOG_LIMIT=0
    _NLZ_LIVE_ACTIVE=1
}

_nlz_live_read_progress() {
    local snapshot parsed percent stage sequence LC_ALL=C
    [[ -f $_NLZ_RUN_DIR/progress.json && ! -L $_NLZ_RUN_DIR/progress.json ]] || return 0
    # The API permits 1024 bytes of stage text, which can expand sixfold
    # when JSON-escaped. Bound the full serialized snapshot accordingly.
    snapshot=$(head -c 8193 -- "$_NLZ_RUN_DIR/progress.json") || return 1
    ((${#snapshot} <= 8192)) || return 0
    [[ $snapshot != "$_NLZ_LIVE_SNAPSHOT" ]] || return 0
    parsed=$(jq -cer 'select(type == "object" and .schema_version == 1 and
        (.sequence | type == "number" and floor == . and . >= 0) and
        (.percent | . == null or (type == "number" and floor == . and . >= 0 and . <= 100)) and
        (.stage | type == "string" and length > 0 and length <= 1024))' <<<"$snapshot" 2>/dev/null) || return 0
    # The writer enforces monotonicity, but a restored or stale snapshot must not
    # move the display backwards.
    sequence=$(jq -r '.sequence' <<<"$parsed") || return 1
    if [[ $sequence =~ ^[0-9]+$ ]] && ((10#$sequence < ${_NLZ_LIVE_SEQUENCE:-0})); then
        return 0
    fi
    percent=$(jq -r 'if .percent == null then "?" else (.percent | tostring) end' <<<"$parsed") || return 1
    stage=$(jq -r '.stage' <<<"$parsed") || return 1
    _NLZ_LIVE_PERCENT=$percent _NLZ_LIVE_STAGE=$stage _NLZ_LIVE_SNAPSHOT=$snapshot \
        _NLZ_LIVE_SEQUENCE=$((10#$sequence))
}

_nlz_live_read_logs() {
    local out_size err_size line label text='' index start count limit=$1 tail_output
    local -a out_records=() err_records=() batch=() records=()
    out_size=$(stat -c %s -- "$_NLZ_RUN_DIR/stdout.log") || return 1
    err_size=$(stat -c %s -- "$_NLZ_RUN_DIR/stderr.log") || return 1
    [[ $out_size != "$_NLZ_LIVE_STDOUT_SIZE" || $err_size != "$_NLZ_LIVE_STDERR_SIZE" || $limit != "$_NLZ_LIVE_LOG_LIMIT" ]] || return 0
    for label in stdout stderr; do
        tail_output=$(tail -c 8192 -- "$_NLZ_RUN_DIR/$label.log") || return 1
        batch=()
        if [[ -n $tail_output ]]; then mapfile -t batch <<<"$tail_output"; fi
        for line in "${batch[@]}"; do
            if [[ $label == stdout ]]; then out_records+=("stdout | $line"); else err_records+=("stderr | $line"); fi
        done
    done
    # Reserve room for both active streams; their exact cross-stream order is
    # unknowable because the worker captures them independently.
    local out_limit=$limit err_limit=0
    if ((${#err_records[@]})); then
        if ((${#out_records[@]})); then out_limit=$(((limit + 1) / 2)); else out_limit=0; fi
        err_limit=$((limit - out_limit))
        ((${#err_records[@]} >= err_limit)) || out_limit=$((limit - ${#err_records[@]}))
        ((${#out_records[@]} >= out_limit)) || err_limit=$((limit - ${#out_records[@]}))
    fi
    for label in stdout stderr; do
        if [[ $label == stdout ]]; then batch=("${out_records[@]}") count=$out_limit; else batch=("${err_records[@]}") count=$err_limit; fi
        start=$((${#batch[@]} > count ? ${#batch[@]} - count : 0))
        for ((index = start; index < ${#batch[@]} && count > 0; index++)); do records+=("${batch[index]}"); done
    done
    for ((index = 0; index < ${#records[@]}; index++)); do
        line=$(_nlz_ui_text "${records[index]}" "$_NLZ_LIVE_FD") || return 1
        text+="$line"$'\n'
    done
    _NLZ_LIVE_LOG=$text _NLZ_LIVE_STDOUT_SIZE=$out_size _NLZ_LIVE_STDERR_SIZE=$err_size _NLZ_LIVE_LOG_LIMIT=$limit
}

_nlz_live_tick() {
    local now=$1 width height elapsed title frame line safe count=0 indicator resized=$_NLZ_TERMINAL_RESIZED
    ((_NLZ_LIVE_ACTIVE && !_NLZ_LIVE_BROKEN)) || return 0
    ((now >= _NLZ_LIVE_NEXT || _NLZ_TERMINAL_RESIZED)) || return 0
    _NLZ_LIVE_NEXT=$((now + _NLZ_LIVE_INTERVAL))
    if ((resized)); then _nlz_terminal_probe "$_NLZ_LIVE_FD"; fi
    width=$_NLZ_TERMINAL_WIDTH height=$_NLZ_TERMINAL_HEIGHT
    ((height >= 4 && width >= 2)) || return 0
    # Avoid writing the last column, which can trigger terminal auto-wrap.
    ((width -= 1))
    local max_lines=$_NLZ_LIVE_LINES
    ((max_lines <= height - 3)) || max_lines=$((height - 3))
    _nlz_live_read_progress && _nlz_live_read_logs "$max_lines" || return 1
    elapsed=$(((now - _NLZ_LIVE_STARTED) / 1000))
    ((elapsed >= 0)) || elapsed=0
    safe=$(_nlz_ui_text "$_NLZ_LIVE_STAGE" "$_NLZ_LIVE_FD") || return 1
    case $_NLZ_LIVE_MODE in
        determinate)
            if [[ $_NLZ_LIVE_PERCENT == '?' ]]; then indicator='Progress: pending'; else indicator="Progress: ${_NLZ_LIVE_PERCENT}%"; fi
            indicator+=" | ${elapsed}s"
            ;;
        indeterminate)
            local -a spinner=('|' '/' '-' "\\")
            indicator="${spinner[(now / _NLZ_LIVE_INTERVAL) % 4]} Running | ${elapsed}s"
            ;;
        none) indicator='Running' ;;
    esac
    title=$(_nlz_ui_clip "$safe" "$width")
    frame="$title"$'\n'"$(_nlz_ui_clip "$indicator" "$width")"$'\n'
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        ((count < max_lines)) || break
        frame+="$(_nlz_ui_clip "$line" "$width")"$'\n'
        ((count += 1))
    done <<<"$_NLZ_LIVE_LOG"
    if [[ $frame != "$_NLZ_LIVE_FRAME" || $resized == 1 ]]; then
        # Terminal reflow makes the old frame height unknowable after resize.
        # Leave it in scrollback rather than clearing unrelated output.
        if ((resized)); then _NLZ_LIVE_HEIGHT=0; fi
        if ((_NLZ_LIVE_HEIGHT > 0)); then printf '\033[%dA\r\033[J' "$_NLZ_LIVE_HEIGHT" >&"$_NLZ_LIVE_FD" || return 1; fi
        printf '%s' "$frame" >&"$_NLZ_LIVE_FD" || return 1
        _NLZ_LIVE_FRAME=$frame _NLZ_LIVE_HEIGHT=$((count + 2))
    fi
}

_nlz_live_end() {
    ((_NLZ_LIVE_ACTIVE)) || return 0
    _NLZ_LIVE_ACTIVE=0
    if ((_NLZ_LIVE_HEIGHT > 0)); then
        printf '\033[%dA\r\033[J' "$_NLZ_LIVE_HEIGHT" >&"$_NLZ_LIVE_FD" || _NLZ_LIVE_FAILED=1
    fi
    exec {_NLZ_LIVE_FD}>&- || _NLZ_LIVE_FAILED=1
    ((_NLZ_LIVE_FAILED == 0))
}
