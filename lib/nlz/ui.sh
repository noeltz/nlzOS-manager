#!/usr/bin/env bash

declare -gA _NLZ_UI_COLORS=() _NLZ_UI_SYMBOLS=() _NLZ_UI_LAYOUT=()

# CONFIG_JSON is the resolved _nlz_application_config output. The selected ID
# (including the manifest default) names a packaged theme under _NLZ_ROOT;
# neither XDG config nor application metadata supplies a theme file path.
_nlz_ui_load_theme() {
    local config=${1:-${_NLZ_CONFIG:-}} settings id file data group key value
    _NLZ_UI_COLORS=() _NLZ_UI_SYMBOLS=() _NLZ_UI_LAYOUT=()
    _NLZ_UI_COLOR=never _NLZ_UI_UNICODE=never
    _nlz_require_jq || return "$?"
    if ! settings=$(jq -ers '
        def mode: . == "auto" or . == "always" or . == "never";
        select(length == 1) | .[0].ui
        | select((.theme | test("\\A[a-z][a-z0-9]*(-[a-z0-9]+)*\\z")) and (.color | mode) and (.unicode | mode))
        | [.theme, .color, .unicode] | join(" ")
    ' <<<"$config" 2>/dev/null); then
        _nlz_error "$_NLZ_EXIT_CONFIG" 'invalid UI configuration.'
        return "$?"
    fi
    local color unicode
    IFS=' ' read -r id color unicode <<<"$settings"
    file=$_NLZ_ROOT/themes/$id.json
    if [[ ! -f $file ]]; then
        _nlz_error "$_NLZ_EXIT_NOT_FOUND" "theme not found: $id"
        return "$?"
    fi
    if ! data=$(jq -ers --slurpfile schema "$_NLZ_ROOT/schemas/theme.schema.json" --arg id "$id" '
        def valid($s):
            . as $v | ($s.type == null or $s.type == type or ($s.type == "integer" and type == "number" and isfinite and floor == .))
            and (if $s | has("const") then . == $s.const else true end)
            and (if $s.enum then ($s.enum | index($v)) != null else true end)
            and (if $s.pattern then test("\\A" + ($s.pattern | .[1:-1]) + "\\z") else true end)
            and (if $s.minLength then length >= $s.minLength and length <= $s.maxLength else true end)
            and (if $s | has("minimum") then . >= $s.minimum and . <= $s.maximum else true end)
            and (if $s.type == "object" then
                all($s.required[]; . as $key | $v | has($key))
                and all(to_entries[]; . as $entry |
                    (if $s.propertyNames then .key | valid($s.propertyNames) else true end)
                    and ($entry.value | if $s.properties[$entry.key] then valid($s.properties[$entry.key])
                         elif $s.additionalProperties == false then false else valid($s.additionalProperties) end))
            else true end);
        select(length == 1 and ($schema | length) == 1) | .[0] | select(.id == $id and valid($schema[0]))
        | to_entries[] | select(.key == "colors" or .key == "symbols" or .key == "layout")
        | .key as $group | .value | to_entries[] | [$group, .key, (.value | tostring)] | join("\t")
    ' <"$file" 2>/dev/null); then
        _nlz_error "$_NLZ_EXIT_CONFIG" "invalid version 1 theme: $id"
        return "$?"
    fi
    while IFS=$'\t' read -r group key value; do
        case $group in
            colors) _NLZ_UI_COLORS[$key]=$value ;;
            symbols) _NLZ_UI_SYMBOLS[$key]=$value ;;
            # Layout tokens are available to panel/dashboard renderers later.
            layout) _NLZ_UI_LAYOUT[$key]=$value ;;
        esac
    done <<<"$data"
    _NLZ_UI_COLOR=$color _NLZ_UI_UNICODE=$unicode
}

_nlz_ui_plain() {
    [[ ${TERM:-} == dumb ]] \
        || [[ ${_NLZ_FLAGS[*]+set} && (${_NLZ_FLAGS[plain]:-} || ${_NLZ_FLAGS[json]:-}) ]]
}

# Independent of the terminal lifecycle module. Never emit ANSI to a pipe or
# plain/JSON output; NO_COLOR changes auto, not an explicit color=always.
_nlz_ui_color_level() {
    local count
    [[ -t $1 ]] && ! _nlz_ui_plain && [[ ${_NLZ_UI_COLOR:-auto} != never ]] || return 1
    [[ ${_NLZ_UI_COLOR:-auto} == always || -z ${NO_COLOR:-} ]] || return 1
    if [[ ${COLORTERM:-} == truecolor || ${COLORTERM:-} == 24bit ]]; then
        printf 'rgb\n'
    elif [[ ${TERM:-} == *256color* ]]; then
        printf '256\n'
    elif count=$(command tput colors 2>/dev/null) && [[ $count =~ ^[0-9]{1,6}$ ]] && ((10#$count >= 16)); then
        printf 'basic\n'
    elif [[ ${count:-} =~ ^[0-9]{1,6}$ ]] && ((10#$count >= 8)); then
        printf 'basic8\n'
    elif [[ ${_NLZ_UI_COLOR:-auto} == always ]]; then
        printf 'basic\n'
    else
        return 1
    fi
}

_nlz_ui_unicode() {
    local locale=${LC_ALL:-${LC_CTYPE:-${LANG:-C}}}
    ! _nlz_ui_plain || return 1
    case ${_NLZ_UI_UNICODE:-auto} in
        always) return 0 ;;
        auto) [[ -t $1 && ${locale,,} =~ utf-?8 ]] ;;
        *) return 1 ;;
    esac
}

# Convert metadata to a single printable line. In UTF-8 mode discard malformed
# bytes before allowing Unicode, then remove C1, line separators and bidi controls.
_nlz_ui_text() {
    local value=$1 unicode=no
    _nlz_ui_unicode "$2" && unicode=yes
    local LC_ALL=C
    value=${value//[[:cntrl:]]/ }
    if [[ $value == *[![:print:]]* ]]; then
        if [[ $unicode == yes ]] && value=$(printf '%s' "$value" | command iconv -c -f UTF-8 -t UTF-8); then
            # Filter by bytes, not characters: the result must not depend on a
            # UTF-8 locale being installed, and LC_ALL=C above is already in
            # force. Each removed code point is replaced by a single space.
            value=${value//$'\xc2'[$'\x80'-$'\x9f']/ }     # C1 controls
            value=${value//$'\xd8'$'\x9c'/ }               # ARABIC LETTER MARK
            value=${value//$'\xe2\x80'[$'\x8e'-$'\x8f']/ } # LRM, RLM
            value=${value//$'\xe2\x80'[$'\xa8'-$'\xae']/ } # LINE/PARA SEP, LRE..RLO
            value=${value//$'\xe2\x81'[$'\xa6'-$'\xa9']/ } # LRI..PDI
        else
            value=${value//[![:print:]]/?}
        fi
    fi
    printf '%s' "$value"
}

# Sanitise a byte stream for display: drop C0 controls except newline and tab,
# drop malformed UTF-8, then drop the UTF-8 encodings of C1 controls and bidi
# overrides. The persistent log path and the live preview must agree: a hostile
# task can write any byte, and a terminal acts on escapes it receives.
_nlz_ui_sanitize_stream() {
    # LC_ALL must be exported to the children: a bare `local LC_ALL=C` would
    # only affect the shell, and sed rejects \xHH ranges in a UTF-8 locale.
    LC_ALL=C command tr -d '\000-\010\013-\037\177' \
        | { command iconv -c -f UTF-8 -t UTF-8 2>/dev/null || command cat; } \
        | LC_ALL=C command sed -e 's/\xC2[\x80-\x9F]//g' \
            -e 's/\xE2\x80[\x8E\x8F\xA8-\xAE]//g' \
            -e 's/\xE2\x81[\xA6-\xA9]//g' \
            -e 's/\xD8\x9C//g'
}

_nlz_ui_width() {
    local width=${COLUMNS:-} measured fd
    if [[ -t $1 ]] && exec {fd}<&"$1"; then
        if measured=$(command stty size <&"$fd" 2>/dev/null); then
            measured=${measured##* }
            if [[ $measured =~ ^[1-9][0-9]{0,3}$ ]]; then width=$measured; fi
        fi
        exec {fd}<&-
    fi
    [[ $width =~ ^[1-9][0-9]{0,3}$ ]] || width=80
    printf '%s\n' "$width"
}

# PLAN section 20.5: one band per layout, so callers never invent their own
# breakpoints. The band of a width is pure; the band of a terminal follows the
# same descriptor convention as _nlz_ui_width.
_nlz_ui_band_of() {
    local width=${1:-80}
    [[ $width =~ ^[0-9]{1,4}$ ]] || width=80
    if ((width < 40)); then
        printf 'plain\n'
    elif ((width < 80)); then
        printf 'compact\n'
    elif ((width < 120)); then
        printf 'standard\n'
    else
        printf 'wide\n'
    fi
}

_nlz_ui_band() {
    local width
    { width=$(_nlz_ui_width "${1:-3}"); } 3>&1
    _nlz_ui_band_of "$width"
}

_nlz_ui_clip() {
    local LC_ALL=C.UTF-8 value=$1 limit=$2
    # Printable ASCII is one cell; budget conservatively for other codepoints.
    if [[ $value == *[!$'\x20'-$'\x7e']* ]]; then
        limit=$((limit / 2))
    fi
    if ((${#value} <= limit)); then
        printf '%s' "$value"
    elif ((limit > 3)); then
        printf '%s...' "${value:0:limit-3}"
    else
        printf '%s' "${value:0:limit}"
    fi
}

_nlz_ui_sgr() {
    local level=$1 hex=$2 r g b index bright=0
    r=$((16#${hex:1:2})) g=$((16#${hex:3:2})) b=$((16#${hex:5:2}))
    case $level in
        rgb) printf '38;2;%d;%d;%d' "$r" "$g" "$b" ;;
        256)
            if ((r == g && g == b && r >= 8 && r <= 238)); then
                index=$((232 + (r - 3) / 10))
            else
                index=$((16 + 36 * ((r * 5 + 127) / 255) + 6 * ((g * 5 + 127) / 255) + (b * 5 + 127) / 255))
            fi
            printf '38;5;%d' "$index"
            ;;
        basic | basic8)
            if [[ $level == basic ]] && ((r > 191 || g > 191 || b > 191)); then bright=60; fi
            printf '%d' "$((30 + bright + (r >= 96) + 2 * (g >= 96) + 4 * (b >= 96)))"
            ;;
    esac
}

_nlz_ui_symbol() {
    local name=$1 fd=$2 ascii=$3
    if _nlz_ui_unicode "$fd" && [[ -n ${_NLZ_UI_SYMBOLS[$name]:-} ]]; then
        printf '%s' "${_NLZ_UI_SYMBOLS[$name]}"
    else
        printf '%s' "$ascii"
    fi
}

_nlz_ui_line() {
    local fd=$1 role=$2 label=$3 detail color width line hex
    {
        detail=$(_nlz_ui_text "$4" 3)
        width=$(_nlz_ui_width 3)
    } 3>&"$fd"
    line=$(_nlz_ui_clip "$label$detail" "$width")
    hex=${_NLZ_UI_COLORS[$role]:-}
    if [[ $hex =~ ^#[0-9A-Fa-f]{6}$ ]] && { color=$(_nlz_ui_color_level 3); } 3>&"$fd"; then
        printf '\033[%sm%s\033[0m\n' "$(_nlz_ui_sgr "$color" "$hex")" "$line" >&"$fd"
    else
        printf '%s\n' "$line" >&"$fd"
    fi
}

nlz_ui_header() { _nlz_ui_line 1 primary '' "${1:-}"; }
nlz_ui_section() { _nlz_ui_line 1 primary '== ' "${1:-}"; }
nlz_ui_info() { _nlz_ui_line 1 secondary 'INFO: ' "${1:-}"; }
nlz_ui_success() {
    local symbol
    { symbol=$(_nlz_ui_symbol success 3 +); } 3>&1
    _nlz_ui_line 1 success "OK $symbol: " "${1:-}"
}
nlz_ui_warn() {
    local symbol
    { symbol=$(_nlz_ui_symbol warning 3 '!'); } 3>&2
    _nlz_ui_line 2 warning "WARNING $symbol: " "${1:-}"
}
nlz_ui_error() {
    local symbol
    { symbol=$(_nlz_ui_symbol error 3 x); } 3>&2
    _nlz_ui_line 2 error "ERROR $symbol: " "${1:-}"
}
nlz_ui_result() { _nlz_ui_line 1 text 'RESULT: ' "${1:-}"; }

# One row per argument, suitable even for compact terminals.
nlz_ui_table() {
    local row
    for row; do _nlz_ui_line 1 text '' "$row" || return "$?"; done
}

# Determinate, single-frame progress. Redraw policies belong to the caller.
nlz_ui_progress() {
    local percent=${1:-} full empty bar='' i band
    [[ $percent =~ ^(0|[1-9][0-9]?|100)$ ]] || return "$_NLZ_EXIT_USAGE"
    { band=$(_nlz_ui_band 3); } 3>&1
    if [[ $band != plain ]] && [[ -t 1 ]] && ! _nlz_ui_plain; then
        {
            full=$(_nlz_ui_symbol progress_full 3 '#')
            empty=$(_nlz_ui_symbol progress_empty 3 '-')
        } 3>&1
        for ((i = 1; i <= 10; i++)); do
            if ((i * 10 <= percent)); then bar+=$full; else bar+=$empty; fi
        done
        bar="[$bar] "
    fi
    _nlz_ui_line 1 primary "$percent% " "${bar}${2:-}"
}

_nlz_ui_prompt_available() { _nlz_interactive_available 2; }

_nlz_ui_gum_available() {
    local band
    band=$(_nlz_ui_band 2)
    [[ $band != plain ]] && _nlz_ui_unicode 2 && _nlz_ui_color_level 2 >/dev/null \
        && _nlz_dependency_report Gum gum --version 'gum version' 0 14 5 >/dev/null
}

# Only fixed, framework-authored argv reaches Gum. Shell environment styling
# cannot override prompt defaults, and sanitized options are passed via stdin.
_nlz_ui_gum() (
    if [[ -n ${!GUM_*} ]]; then unset "${!GUM_@}" || return 1; fi
    command gum "$@"
)

# Prompt output is on stderr. A nonzero status (including Gum failure, EOF or
# interruption) is never approval and never retries via another input backend.
nlz_ui_confirm() {
    local answer
    _nlz_ui_prompt_available || return 1
    if _nlz_ui_gum_available; then
        _nlz_ui_line 2 text '' "${1:-Proceed?}" || return 1
        _nlz_ui_gum confirm --default=false 'Proceed?' >/dev/null
    else
        _nlz_ui_line 2 text '' "${1:-Proceed?}" || return 1
        printf '[y/N] ' >&2 || return 1
        IFS= read -r answer && [[ $answer == [yY] || $answer == [yY][eE][sS] ]]
    fi
}

# Input and secret return the entered value on stdout; the secret is not echoed
# by the text backend and is masked by Gum. Callers must capture it, not log it.
_nlz_ui_read() {
    local kind=$1 prompt=$2 answer
    _nlz_ui_prompt_available || return 1
    _nlz_ui_line 2 text '' "$prompt" || return 1
    if _nlz_ui_gum_available; then
        if [[ $kind == secret ]]; then _nlz_ui_gum input --password; else _nlz_ui_gum input; fi
    elif [[ $kind == secret ]]; then
        if ! IFS= read -rs answer; then
            printf '\n' >&2
            return 1
        fi
        printf '\n' >&2
        printf '%s\n' "$answer"
    else
        IFS= read -r answer || return 1
        printf '%s\n' "$answer"
    fi
}

nlz_ui_input() { _nlz_ui_read input "${1:-Enter text:}"; }
nlz_ui_secret() { _nlz_ui_read secret "${1:-Enter secret:}"; }

# Choose/filter take PROMPT OPTION... and return the original one-based index,
# never the display label. Numbering disambiguates duplicates and clipping.
_nlz_ui_select() {
    local kind=$1 prompt=$2 option safe result query='' i n=0 width
    local -a labels=() indices=()
    shift 2
    (($#)) && _nlz_ui_prompt_available || return 1
    _nlz_ui_line 2 text '' "$prompt" || return 1
    width=$(_nlz_ui_width 2)
    if _nlz_ui_gum_available; then
        i=0
        for option; do
            ((i += 1))
            safe=$(_nlz_ui_text "$option" 2)
            labels+=("$i. $(_nlz_ui_clip "$safe" "$((width - ${#i} - 6))")")
        done
        result=$(printf '%s\n' "${labels[@]}" | _nlz_ui_gum "$kind") || return "$?"
        for i in "${!labels[@]}"; do
            if [[ $result == "${labels[i]}" ]]; then
                printf '%s\n' "$((i + 1))"
                return
            fi
        done
        return 1
    fi
    if [[ $kind == filter ]]; then
        printf 'Search (Enter lists all): ' >&2 || return 1
        IFS= read -r query || return 1
    fi
    for option; do
        ((n += 1))
        safe=$(_nlz_ui_text "$option" 2)
        [[ ${safe,,} == *"${query,,}"* ]] || continue
        indices+=("$n")
        _nlz_ui_line 2 text "$n. " "$safe" || return 1
    done
    ((${#indices[@]})) || return 1
    printf 'Number (Enter cancels): ' >&2 || return 1
    IFS= read -r result || return 1
    for i in "${indices[@]}"; do
        if [[ $result == "$i" ]]; then
            printf '%s\n' "$i"
            return
        fi
    done
    return 1
}

nlz_ui_choose() { _nlz_ui_select choose "${1:-Choose an option:}" "${@:2}"; }
nlz_ui_filter() { _nlz_ui_select filter "${1:-Choose an option:}" "${@:2}"; }

nlz_ui_pause() {
    local answer
    _nlz_ui_prompt_available || return 1
    _nlz_ui_line 2 muted '' "${1:-Press Enter to continue.}" || return 1
    IFS= read -r answer
}
