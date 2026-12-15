#!/usr/bin/env bats

# Runtime-sourced UI invokes these fixture functions indirectly.
# shellcheck disable=SC2329,SC2030,SC2031
# shellcheck source=/dev/null
setup() {
    _NLZ_ROOT=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)
    source "$_NLZ_ROOT/lib/nlz/constants.sh"
    source "$_NLZ_ROOT/lib/nlz/dependencies.sh"
    source "$_NLZ_ROOT/lib/nlz/output.sh"
    source "$_NLZ_ROOT/lib/nlz/ui.sh"
    _nlz_error() {
        printf '%s\n' "$2" >&2
        return "$1"
    }
    export TERM=xterm-256color LC_ALL=C.UTF-8
    COLUMNS=80
    _NLZ_CONFIG=$(<"$_NLZ_ROOT/config/defaults.json")
}

@test 'all packaged variants load the resolved theme and closed schema' {
    local id config
    for id in midnight daylight monochrome minimal; do
        config=$(jq -c --arg id "$id" '.ui.theme = $id' <<<"$_NLZ_CONFIG")
        _nlz_ui_load_theme "$config"
        [[ ${#_NLZ_UI_COLORS[@]} == 8 && ${#_NLZ_UI_SYMBOLS[@]} == 6 ]]
    done
    _nlz_ui_load_theme
    [[ ${_NLZ_UI_COLORS[primary]} == '#A78BFA' ]]
    [[ ${_NLZ_UI_LAYOUT[border]} == rounded ]]
}

@test 'unknown, traversal and malformed themes fail without keeping prior styles' {
    local original=$_NLZ_ROOT config
    _nlz_ui_load_theme
    config=$(jq -c '.ui.theme = "unknown"' <<<"$_NLZ_CONFIG")
    run _nlz_ui_load_theme "$config"
    [[ $status == 66 && $output == *'theme not found'* ]]
    run _nlz_ui_load_theme '{"ui":{"theme":"../midnight","color":"auto","unicode":"auto"}}'
    [[ $status == 65 ]]
    _NLZ_ROOT=$BATS_TEST_TMPDIR
    mkdir "$_NLZ_ROOT/themes" "$_NLZ_ROOT/schemas"
    cp "$original/schemas/theme.schema.json" "$_NLZ_ROOT/schemas/"
    jq '.symbols.success = "\u001b"' "$original/themes/midnight.json" >"$_NLZ_ROOT/themes/midnight.json"
    local load_status=0
    _nlz_ui_load_theme || load_status=$?
    [[ $load_status == 65 && ! ${_NLZ_UI_COLORS[primary]+set} ]]
}

@test 'semantic text is printable on pipes and preserves status in a narrow layout' {
    _nlz_ui_load_theme
    COLUMNS=20
    run nlz_ui_success $'done\e[31m\nnext and more'
    [[ $status == 0 && $output == 'OK +: done [31m n...' ]]
    run nlz_ui_progress '01' update
    [[ $status == 2 ]]
    run nlz_ui_progress 42 update
    [[ $status == 0 && $output == '42% update' ]]
}

@test 'Unicode rendering strips terminal and bidi controls and dumb forces ASCII' {
    _nlz_ui_load_theme
    local hostile
    # Byte escapes, not $'\uXXXX': bash only honours Unicode escapes when the
    # test file is parsed in a UTF-8 locale, and CI containers are not.
    hostile=$(printf 'caf\303\251\302\233\342\200\256\033\015!')
    _NLZ_UI_UNICODE=always
    run nlz_ui_success "$hostile"
    [[ $status == 0 && $output == 'OK ✓: café    !' ]]
    TERM=dumb run nlz_ui_success café
    [[ $status == 0 && $output != *✓* && $output != *é* ]]
}

@test 'semantic color mapping supports RGB, 256 and basic palettes' {
    [[ $(_nlz_ui_sgr rgb '#A78BFA') == '38;2;167;139;250' ]]
    [[ $(_nlz_ui_sgr 256 '#FFFFFF') == '38;5;231' ]]
    [[ $(_nlz_ui_sgr basic '#FF0000') == 91 ]]
    [[ $(_nlz_ui_sgr basic8 '#FF0000') == 31 ]]
    run _nlz_ui_color_level 1
    [[ $status == 1 && -z $output ]]
}

@test 'TTY width follows terminal resize instead of stale COLUMNS' {
    command -v script >/dev/null || skip 'util-linux script is required'
    # `script -c` runs the string with /bin/sh, which is not bash everywhere,
    # so the probe is a file that script starts with bash explicitly.
    local probe="$BATS_TEST_TMPDIR/pty-width.sh"
    command cat >"$probe" <<EOF
source "$_NLZ_ROOT/lib/nlz/ui.sh"
COLUMNS=120
stty cols 23
_nlz_ui_width 1
stty cols 51
_nlz_ui_width 1
EOF
    run script -qec "bash $probe" /dev/null </dev/null
    output=${output//$'\r'/}
    [[ $status == 0 && $output == $'23\n51' ]]
}

@test 'responsive bands follow the four plan breakpoints' {
    local width band expected
    for pair in 12:plain 39:plain 40:compact 79:compact 80:standard 119:standard \
        120:wide 240:wide; do
        width=${pair%%:*} expected=${pair##*:}
        band=$(_nlz_ui_band_of "$width")
        [[ $band == "$expected" ]] || fail "width $width gave '$band', expected '$expected'"
    done
    # A missing or nonsense width must not invent a band of its own.
    [[ $(_nlz_ui_band_of '') == standard ]]
    [[ $(_nlz_ui_band_of 'wide') == standard ]]
}

@test 'semantic renderer measures and styles the actual terminal' {
    command -v script >/dev/null || skip 'util-linux script is required'
    local probe="$BATS_TEST_TMPDIR/pty-render.sh"
    command cat >"$probe" <<EOF
source "$_NLZ_ROOT/lib/nlz/ui.sh"
COLUMNS=120
TERM=xterm-256color
_NLZ_UI_COLOR=always
_NLZ_UI_UNICODE=never
_NLZ_UI_COLORS[primary]="#FF0000"
stty cols 10
nlz_ui_header abcdefghijklmnop
EOF
    run script -qec "bash $probe" /dev/null </dev/null
    output=${output//$'\r'/}
    [[ $status == 0 && $output == *$'\e['* && $output == *'abcdefg...'* && $output != *hijkl* ]]
}

@test 'noninteractive prompts refuse without consuming input' {
    local answer
    {
        if nlz_ui_confirm Danger; then return 1; fi
        IFS= read -r answer
    } <<<yes
    [[ $answer == yes ]]
    run nlz_ui_input Prompt
    [[ $status == 1 && -z $output ]]
}

@test 'text confirmation requires affirmative input and defaults to no' {
    _nlz_ui_prompt_available() { return 0; }
    _nlz_ui_gum_available() { return 1; }
    run nlz_ui_confirm Danger <<<''
    [[ $status == 1 ]]
    run nlz_ui_confirm Danger </dev/null
    [[ $status == 1 ]]
    run nlz_ui_confirm Danger <<<no
    [[ $status == 1 ]]
    nlz_ui_confirm Danger <<<yes
}

@test 'text filter returns original index and blank selection never selects an item' {
    _nlz_ui_prompt_available() { return 0; }
    _nlz_ui_gum_available() { return 1; }
    local result
    result=$(nlz_ui_filter 'Pick a task' Alpha Beta beta <<<$'beta\n3')
    [[ $result == 3 ]]
    run nlz_ui_choose Choose Alpha Beta <<<''
    [[ $status == 1 ]]
}

@test 'Gum never gets metadata as argv and a backend failure does not retry' {
    _nlz_ui_prompt_available() { return 0; }
    _nlz_ui_gum_available() { return 0; }
    _nlz_ui_gum() {
        [[ $# == 3 && $1 == confirm && $2 == --default=false && $3 == 'Proceed?' ]] || return 88
        return 42
    }
    run nlz_ui_confirm $'--default=true\e[1m' <<<yes
    [[ $status == 42 && $output != *$'\e'* ]]
    _nlz_ui_gum() {
        [[ $# == 1 && $1 == filter ]] || return 88
        local first second
        IFS= read -r first && IFS= read -r second || return 89
        [[ $first == '1. --selected=*' && $second == '2. x [31m' ]] || return 90
        printf '%s\n' "$second"
    }
    local result
    result=$(nlz_ui_filter Filter '--selected=*' $'x\e[31m')
    [[ $result == 2 ]]
}

# TEMPORARY: dump the failing state so CI logs are diagnosable.
teardown() {
    if [[ ${BATS_TEST_COMPLETED:-0} == 1 ]]; then
        return 0
    fi
    printf '\n--- DIAG %s\nstatus=%s\noutput=<<%s>>\nrun: %s\n---\n' \
        "$BATS_TEST_NAME" "${status-}" "${output-}" "${BATS_RUN_COMMAND-}" >&3
}
