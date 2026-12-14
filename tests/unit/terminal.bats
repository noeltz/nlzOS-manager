#!/usr/bin/env bats

setup() {
    export NLZ_TEST_TERMINAL="$BATS_TEST_DIRNAME/../../lib/nlz/terminal.sh"
    export NLZ_TEST_PROBE="$BATS_TEST_TMPDIR/probe.sh"
    export NLZ_TEST_BIN="$BATS_TEST_TMPDIR/bin"
    export SHELL=/bin/bash TERM=xterm LC_ALL=C
    unset NO_COLOR COLORTERM
    mkdir -- "$NLZ_TEST_BIN"
    cat >"$NLZ_TEST_BIN/tput" <<'EOF'
#!/bin/bash
case $1 in
    colors) printf '%s\n' "${TEST_COLORS:-256}" ;;
    smcup) printf '<enter>' ;;
    rmcup) [[ ! ${TEST_UNPAIRED:-} ]] && printf '<exit>' ;;
    civis) printf '<hide>' ;;
    cnorm) [[ ! ${TEST_UNPAIRED:-} ]] && printf '<show>' ;;
    *) exit 1 ;;
esac
EOF
    chmod +x -- "$NLZ_TEST_BIN/tput"
}

terminal_pty() {
    command -v script >/dev/null || skip 'util-linux script is required for PTY coverage'
    # shellcheck disable=SC2016 # Expand the fixture path inside the PTY.
    run script -qec '/bin/bash -eu "$NLZ_TEST_PROBE"' /dev/null </dev/null
    output=${output//$'\r'/}
}

@test 'redirected sessions probe defaults and never change terminal state' {
    run /bin/bash -eu -c '
        source "$NLZ_TEST_TERMINAL"
        _nlz_terminal_probe
        [[ $_NLZ_TERMINAL_TTY == 0 && $_NLZ_TERMINAL_COLORS == 0 && $_NLZ_TERMINAL_UTF8 == 0 ]]
        [[ $_NLZ_TERMINAL_WIDTH == 80 && $_NLZ_TERMINAL_HEIGHT == 24 ]]
        _nlz_terminal_enter
        _nlz_terminal_leave
    ' </dev/null
    [[ $status == 0 && -z $output ]]
}

@test 'probe detects size and color, and the owner can defer WINCH work' {
    cat >"$NLZ_TEST_PROBE" <<'EOF'
source "$NLZ_TEST_TERMINAL"
export PATH="$NLZ_TEST_BIN:$PATH"
export LC_ALL=C.UTF-8
stty rows 35 cols 112
_nlz_terminal_probe
[[ $_NLZ_TERMINAL_TTY == 1 && $_NLZ_TERMINAL_UTF8 == 1 && $_NLZ_TERMINAL_COLORS == 256 ]]
[[ $_NLZ_TERMINAL_WIDTH == 112 && $_NLZ_TERMINAL_HEIGHT == 35 ]]
trap _nlz_terminal_mark_resize WINCH
stty rows 11 cols 39
kill -s WINCH "$$"
[[ $_NLZ_TERMINAL_RESIZED == 1 && $_NLZ_TERMINAL_WIDTH == 112 ]]
TEST_COLORS=16 _nlz_terminal_probe
[[ $_NLZ_TERMINAL_RESIZED == 0 && $_NLZ_TERMINAL_WIDTH == 39 && $_NLZ_TERMINAL_HEIGHT == 11 ]]
[[ $_NLZ_TERMINAL_COLORS == 16 ]]
TEST_COLORS=8 _nlz_terminal_probe
[[ $_NLZ_TERMINAL_COLORS == 8 ]]
COLORTERM=truecolor _nlz_terminal_probe
[[ $_NLZ_TERMINAL_COLORS == 16777216 ]]
NO_COLOR=1 COLORTERM=truecolor _nlz_terminal_probe
[[ $_NLZ_TERMINAL_COLORS == 0 && $_NLZ_TERMINAL_TTY == 1 ]]
EOF
    terminal_pty
    [[ $status == 0 && -z $output ]]
}

@test 'dumb, missing tools and unpaired capabilities keep plain prompting available' {
    export TEST_UNPAIRED=1
    cat >"$NLZ_TEST_PROBE" <<'EOF'
source "$NLZ_TEST_TERMINAL"
export PATH="$NLZ_TEST_BIN:$PATH"
_nlz_terminal_enter
[[ $_NLZ_TERMINAL_TTY == 1 ]]
_nlz_terminal_leave
unset TEST_UNPAIRED
export TERM=dumb COLORTERM=truecolor
_nlz_terminal_enter
[[ $_NLZ_TERMINAL_TTY == 1 && $_NLZ_TERMINAL_COLORS == 0 ]]
_nlz_terminal_leave
export TERM=xterm PATH=/nonexistent
unset COLORTERM
_nlz_terminal_enter
[[ $_NLZ_TERMINAL_TTY == 1 && $_NLZ_TERMINAL_COLORS == 0 && $_NLZ_TERMINAL_UTF8 == 0 ]]
[[ $_NLZ_TERMINAL_WIDTH == 80 && $_NLZ_TERMINAL_HEIGHT == 24 ]]
_nlz_terminal_leave
EOF
    terminal_pty
    [[ $status == 0 && -z $output ]]
}

@test 'enter and leave are idempotent and restore the snapshot through redirected FDs' {
    cat >"$NLZ_TEST_PROBE" <<'EOF'
source "$NLZ_TEST_TERMINAL"
export PATH="$NLZ_TEST_BIN:$PATH"
orig=$(stty -g)
_nlz_terminal_probe >/dev/null
[[ $_NLZ_TERMINAL_TTY == 0 ]]
_nlz_terminal_enter 2 >/dev/null
[[ $_NLZ_TERMINAL_TTY == 1 ]]
stty -echo
[[ $(stty -g) != "$orig" ]]
_nlz_terminal_enter
_nlz_terminal_leave </dev/null >/dev/null 2>/dev/null
_nlz_terminal_leave
[[ $(stty -g) == "$orig" ]]
EOF
    terminal_pty
    [[ $status == 0 && $output == '<enter><hide><exit><show>' ]]
}

@test 'foreground snapshot restores settings without changing screen or cursor' {
    cat >"$NLZ_TEST_PROBE" <<'EOF'
source "$NLZ_TEST_TERMINAL"
export PATH="$NLZ_TEST_BIN:$PATH"
orig=$(stty -g)
_nlz_terminal_snapshot
[[ -n $_NLZ_TERMINAL_STTY ]]
stty -echo
_nlz_terminal_leave
[[ $(stty -g) == "$orig" ]]
EOF
    terminal_pty
    [[ $status == 0 && -z $output ]]
}

@test 'owner traps restore the terminal on failure and TERM without replacing exit status' {
    cat >"$NLZ_TEST_PROBE" <<'EOF'
source "$NLZ_TEST_TERMINAL"
export PATH="$NLZ_TEST_BIN:$PATH"
orig=$(stty -g)
cleanup() {
    local rc=$?
    _nlz_terminal_leave || exit 99
    [[ $(stty -g) == "$orig" ]] || exit 98
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 143' TERM
_nlz_terminal_enter
stty -echo
if [[ ${TEST_TERM:-} ]]; then
    kill -s TERM "$$"
fi
false
EOF
    terminal_pty
    [[ $status == 1 && $output == '<enter><hide><exit><show>' ]]
    export TEST_TERM=1
    terminal_pty
    [[ $status == 143 && $output == '<enter><hide><exit><show>' ]]
}
