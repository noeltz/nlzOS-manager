#!/usr/bin/env bats

# The sudo preflight is the only place the framework decides whether a task that
# declares SUDO: yes may start, so it is tested directly with a stubbed sudo.

bats_require_minimum_version 1.5.0

setup() {
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p -- "$HOME/bin"
    export PATH="$HOME/bin:$PATH"
    source "$root/lib/nlz/constants.sh"
    source "$root/lib/nlz/logging.sh"
    source "$root/lib/nlz/errors.sh"
    source "$root/lib/nlz/policy.sh"
    _NLZ_LOG_LEVEL=error
}

# $1 is the status used when sudo runs without a terminal, which is how a
# terminal-scoped timestamp behaves in a detached session.
stub_sudo() {
    command cat >"$HOME/bin/sudo" <<'BASH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"@CALLS@"
[[ $1 == -v || $1 == -n ]] || exit 99
[[ -t 0 ]] || exit @DETACHED@
exit 0
BASH
    sed -i -e "s|@CALLS@|$HOME/sudo.calls|" -e "s|@DETACHED@|${1:-0}|" -- "$HOME/bin/sudo"
    chmod 700 -- "$HOME/bin/sudo"
}

# A stand-in for util-linux setsid that keeps the detached behaviour: no
# terminal, standard input from /dev/null.
stub_setsid() {
    command cat >"$HOME/bin/setsid" <<'BASH'
#!/usr/bin/env bash
[[ ${1:-} == -w ]] && shift
[[ ${1:-} == -- ]] && shift
exec "$@" </dev/null
BASH
    chmod 700 -- "$HOME/bin/setsid"
}

sourced_preflight() {
    printf 'source %q; source %q; source %q; source %q; _nlz_sudo_preflight %s\n' \
        "$root/lib/nlz/constants.sh" "$root/lib/nlz/logging.sh" \
        "$root/lib/nlz/errors.sh" "$root/lib/nlz/policy.sh" "$*"
}

@test 'non-interactive preflight accepts an existing sudo timestamp' {
    stub_sudo 0
    run _nlz_sudo_preflight 0 1
    [[ $status == 0 ]]
}

@test 'non-interactive preflight reports denied authentication' {
    stub_sudo 1
    run --separate-stderr _nlz_sudo_preflight 0 1
    [[ $status == 77 ]]
    [[ $stderr == *'sudo authentication was unavailable or denied.'* ]]
}

@test 'missing sudo is reported before any authentication attempt' {
    # A PATH with nothing in it proves sudo is absent even on a host that has it.
    local empty=$BATS_TEST_TMPDIR/empty
    mkdir -p -- "$empty"
    run --separate-stderr env PATH="$empty" "$BASH" -c "$(sourced_preflight 0 1)"
    [[ $status == 69 ]]
    [[ $stderr == *'this task requires sudo.'* ]]
    [[ ! -e $HOME/sudo.calls ]]
}

@test 'a terminal-scoped credential is refused for a detached task' {
    # Model timestamp_type=tty: `sudo -v` works on a terminal, but the credential
    # is invisible to a session that has no terminal.
    stub_sudo 1
    stub_setsid
    run script -qec "$BASH -c $(printf '%q' "$(sourced_preflight 1 1)")" /dev/null
    [[ $output == *'cached credentials for this terminal only'* ]]
}

@test 'a global credential is accepted for a detached task' {
    stub_sudo 0
    stub_setsid
    run script -qec "$BASH -c $(printf '%q' "$(sourced_preflight 1 1)")" /dev/null
    [[ $output != *'cached credentials'* ]]
}

# TEMPORARY: dump the failing state so CI logs are diagnosable.
teardown() {
    if [[ ${BATS_TEST_COMPLETED:-0} == 1 ]]; then
        return 0
    fi
    printf '\n--- DIAG %s\nstatus=%s\noutput=<<%s>>\nrun: %s\n---\n' \
        "$BATS_TEST_NAME" "${status-}" "${output-}" "${BATS_RUN_COMMAND-}" >&3
}
