#!/usr/bin/env bats

# shellcheck disable=SC2016 # Literal inputs and PTY commands expand only in their intended context.
# shellcheck disable=SC1091 # Bats resolves these modules at runtime.
source -- "$BATS_TEST_DIRNAME/../../lib/nlz/constants.sh"
source -- "$BATS_TEST_DIRNAME/../../lib/nlz/logging.sh"
source -- "$BATS_TEST_DIRNAME/../../lib/nlz/errors.sh"
source -- "$BATS_TEST_DIRNAME/../../lib/nlz/arguments.sh"
source -- "$BATS_TEST_DIRNAME/../../lib/nlz/output.sh"

@test 'parse interleaved globals and run flags with canonical keys under nounset' {
    set -u
    _nlz_arguments_parse --theme midnight run --config='path with spaces' backup -h --help \
        --color always -y --yes --dry-run --timeout=00008 --no-progress --version \
        --no-color --verbose --debug --plain --non-interactive
    [[ $_NLZ_COMMAND == run && ${_NLZ_COMMAND_ARGS[*]} == backup ]]
    [[ ${#_NLZ_TASK_ARGS[@]} == 0 && ${#_NLZ_FLAGS[@]} == 14 ]]
    [[ ${_NLZ_FLAGS[theme]} == midnight && ${_NLZ_FLAGS[config]} == 'path with spaces' ]]
    [[ ${_NLZ_FLAGS[color]} == always && ${_NLZ_FLAGS[timeout]} == 8 ]]
    local key
    for key in help yes dry-run no-progress version no-color verbose debug plain non-interactive; do
        [[ ${_NLZ_FLAGS[$key]} == 1 ]]
    done
}

@test 'preserve positional and task argument boundaries without interpreting the task tail' {
    _nlz_arguments_parse run '' 'two words' - -- '' ' leading *' -- --json $'two\nlines'
    [[ ${#_NLZ_COMMAND_ARGS[@]} == 3 && ${#_NLZ_TASK_ARGS[@]} == 5 ]]
    [[ ${_NLZ_COMMAND_ARGS[0]} == '' && ${_NLZ_COMMAND_ARGS[1]} == 'two words' && ${_NLZ_COMMAND_ARGS[2]} == - ]]
    [[ ${_NLZ_TASK_ARGS[0]} == '' && ${_NLZ_TASK_ARGS[1]} == ' leading *' && ${_NLZ_TASK_ARGS[2]} == -- ]]
    [[ ${_NLZ_TASK_ARGS[3]} == --json && ${_NLZ_TASK_ARGS[4]} == $'two\nlines' && ! ${_NLZ_FLAGS[json]:-} ]]
    run _nlz_arguments_parse '' run
    [[ $status == 2 && $output == *'empty command name'* ]]
}

@test 'parse resets previous state and JSON implies non-interactive mode' {
    set -u
    _nlz_arguments_parse run backup --yes -- destination
    _nlz_arguments_parse --json history
    [[ $_NLZ_COMMAND == history && ${#_NLZ_COMMAND_ARGS[@]} == 0 && ${#_NLZ_TASK_ARGS[@]} == 0 ]]
    [[ ${#_NLZ_FLAGS[@]} == 2 && ${_NLZ_FLAGS[json]} == 1 && ${_NLZ_FLAGS['non-interactive']} == 1 ]]
    _nlz_arguments_parse
    [[ $_NLZ_COMMAND == '' && ${#_NLZ_FLAGS[@]} == 0 ]]
}

@test 'reject unknown options, boolean values, and missing or duplicate values' {
    local flag
    for flag in --unknown -hy --help=1; do
        run _nlz_arguments_parse "$flag"
        [[ $status == 2 && -n $output ]]
    done
    for flag in --config --theme --color --timeout; do
        run _nlz_arguments_parse run "$flag"
        [[ $status == 2 && $output == *'requires a value'* ]]
        run _nlz_arguments_parse run "$flag="
        [[ $status == 2 && $output == *'requires a value'* ]]
        run _nlz_arguments_parse run "$flag" ''
        [[ $status == 2 && $output == *'requires a value'* ]]
        run _nlz_arguments_parse run "$flag" --
        [[ $status == 2 && $output == *'requires a value'* ]]
    done
    run _nlz_arguments_parse --config first --config=second
    [[ $status == 2 && $output == *'duplicate option --config'* ]]
    run _nlz_arguments_parse run --timeout=0 --timeout 1
    [[ $status == 2 && $output == *'duplicate option --timeout'* ]]
    _nlz_arguments_parse --config=-filename
    [[ ${_NLZ_FLAGS[config]} == -filename ]]
}

@test 'reject conflicting flags and restrict run flags and separator to run' {
    local flag
    for flag in --verbose --debug; do
        run _nlz_arguments_parse "$flag" --quiet
        [[ $status == 2 && $output == *'--quiet cannot be combined'* ]]
    done
    run _nlz_arguments_parse --json --plain
    [[ $status == 2 && $output == *'mutually exclusive'* ]]
    for flag in -y --yes --dry-run --no-progress --timeout=1 --; do
        run _nlz_arguments_parse tasks "$flag"
        [[ $status == 2 && $output == *'only valid with run'* ]]
    done
    run _nlz_arguments_parse -y
    [[ $status == 2 && $output == *'only valid with run'* ]]
    _nlz_arguments_parse -y run backup --
    [[ ${_NLZ_FLAGS[yes]} == 1 && ${#_NLZ_TASK_ARGS[@]} == 0 ]]
}

@test 'validate color and bounded decimal timeouts without evaluating input' {
    local value
    run _nlz_arguments_parse --color sometimes
    [[ $status == 2 && $output == *'--color must be'* ]]
    for value in -1 +1 1.2 1e1 86401 18446744073709551616 'a[$(printf INJECTED >&2)]'; do
        run _nlz_arguments_parse run "--timeout=$value"
        [[ $status == 2 && $output == *'--timeout must be'* && $output != *INJECTED* ]]
    done
    _nlz_arguments_parse run --timeout 000 --color=auto
    [[ ${_NLZ_FLAGS[timeout]} == 0 ]]
    _nlz_arguments_parse run --timeout=86400 --color never
    [[ ${_NLZ_FLAGS[timeout]} == 86400 ]]
}

@test 'redirected mode is plain by default; JSON wins without a terminal or UI dependencies' {
    set -u
    run _nlz_output_mode </dev/null
    [[ $status == 0 && $output == plain ]]
    run _nlz_interactive_available </dev/null
    [[ $status == 1 ]]
    _nlz_arguments_parse --json
    run _nlz_output_mode </dev/null
    [[ $status == 0 && $output == json ]]
    run _nlz_interactive_available </dev/null
    [[ $status == 1 ]]
}

@test 'PTY mode separates styling, optional tool versions, and prompt eligibility' {
    command -v script >/dev/null || skip 'util-linux script is required for PTY coverage'
    export NLZ_TEST_LIB="$BATS_TEST_DIRNAME/../../lib/nlz"
    export NLZ_TEST_PROBE="$BATS_TEST_TMPDIR/probe.sh"
    export NLZ_TEST_BIN="$BATS_TEST_TMPDIR/bin"
    export SHELL=/bin/bash TERM=xterm
    mkdir -- "$NLZ_TEST_BIN"
    printf '#!/bin/bash\nprintf "%%s\\n" "gum version 0.14.5"\n' >"$NLZ_TEST_BIN/gum"
    printf '#!/bin/bash\nprintf "%%s\\n" "0.48.0"\n' >"$NLZ_TEST_BIN/fzf"
    chmod +x -- "$NLZ_TEST_BIN/gum" "$NLZ_TEST_BIN/fzf"
    printf '%s\n' \
        'set -eu' \
        'for m in constants dependencies arguments output; do source "$NLZ_TEST_LIB/$m.sh"; done' \
        'export PATH=$NLZ_TEST_BIN' \
        '_nlz_arguments_parse "$@"' \
        '{ mode=$(_nlz_output_mode 3); } 3>&1' \
        'prompts=no; if _nlz_interactive_available; then prompts=yes; fi' \
        'printf "%s %s\n" "$mode" "$prompts"' >"$NLZ_TEST_PROBE"

    run script -qec '/bin/bash "$NLZ_TEST_PROBE"' /dev/null </dev/null
    [[ $status == 0 && ${output//$'\r'/} == 'styled yes' ]]
    run script -qec '/bin/bash "$NLZ_TEST_PROBE" --plain' /dev/null </dev/null
    [[ $status == 0 && ${output//$'\r'/} == 'plain yes' ]]
    run script -qec '/bin/bash "$NLZ_TEST_PROBE" --non-interactive' /dev/null </dev/null
    [[ $status == 0 && ${output//$'\r'/} == 'styled no' ]]
    run script -qec '/bin/bash "$NLZ_TEST_PROBE" --json' /dev/null </dev/null
    [[ $status == 0 && ${output//$'\r'/} == 'json no' ]]
    run script -qec 'TERM=dumb /bin/bash "$NLZ_TEST_PROBE"' /dev/null </dev/null
    [[ $status == 0 && ${output//$'\r'/} == 'plain yes' ]]
    run script -qec '/bin/bash "$NLZ_TEST_PROBE" </dev/null' /dev/null </dev/null
    [[ $status == 0 && ${output//$'\r'/} == 'plain no' ]]
    run script -qec '/bin/bash "$NLZ_TEST_PROBE" >"$NLZ_TEST_BIN/result"' /dev/null </dev/null
    [[ $status == 0 && $(<"$NLZ_TEST_BIN/result") == 'plain no' ]]

    printf '#!/bin/bash\nprintf "%%s\\n" "0.47.0"\n' >"$NLZ_TEST_BIN/fzf"
    run script -qec '/bin/bash "$NLZ_TEST_PROBE"' /dev/null </dev/null
    [[ $status == 0 && ${output//$'\r'/} == 'plain yes' ]]
    rm -- "$NLZ_TEST_BIN/gum"
    run script -qec '/bin/bash "$NLZ_TEST_PROBE"' /dev/null </dev/null
    [[ $status == 0 && ${output//$'\r'/} == 'plain yes' ]]
}
