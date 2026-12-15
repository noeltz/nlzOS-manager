#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    app="$BATS_TEST_TMPDIR/Application With Spaces"
    export HOME="$BATS_TEST_TMPDIR/home" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
    export XDG_DATA_HOME="$BATS_TEST_TMPDIR/data" XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
    export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/runtime"
    umask 077
    mkdir -p -- "$app/tasks.d" "$HOME/bin" "$XDG_RUNTIME_DIR"
    export PATH="$HOME/bin:$PATH" TERM=xterm-256color LANG=C.UTF-8
    unset NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR
    jq '.id = "dashboard-test"' "$root/application.json" >"$app/application.json"
    export NLZ_TEST_BOOTSTRAP="$root/lib/nlz/bootstrap.sh" NLZ_TEST_APP="$app/application.json"
    command cat >"$HOME/launch" <<'BASH'
set -Eeuo pipefail
shopt -s inherit_errexit
source -- "$NLZ_TEST_BOOTSTRAP"
nlz_main --application "$NLZ_TEST_APP" "$@"
BASH
}

fixture_task() {
    command cat >"$app/tasks.d/demo.sh" <<'BASH'
#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.task
# TITLE: Dashboard fixture
# DESC: Safe local fixture.
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# END-METADATA
run_task() { printf 'dashboard task ran\n'; touch "$HOME/executed"; }
BASH
}

fake_tools() {
    command cat >"$HOME/bin/gum" <<'BASH'
#!/usr/bin/env bash
if [[ ${1:-} == --version ]]; then printf 'gum version 0.14.5\n'; exit; fi
[[ $1 == choose ]] || exit 1
mapfile -t rows
count=0
[[ ! -e $HOME/gum-count ]] || count=$(<"$HOME/gum-count")
((count += 1)); printf '%s\n' "$count" >"$HOME/gum-count"
case $count in 1|2) printf '%s\n' "${rows[0]}" ;; 3) printf '%s\n' "${rows[1]}" ;; *) printf '%s\n' "${rows[5]}" ;; esac
BASH
    command cat >"$HOME/bin/fzf" <<'BASH'
#!/usr/bin/env bash
if [[ ${1:-} == --version ]]; then printf '0.48.0\n'; exit; fi
[[ -z ${FZF_DEFAULT_OPTS+x} && -z ${FZF_DEFAULT_OPTS_FILE+x} && $SHELL == /bin/bash ]] || exit 2
mapfile -t rows
if [[ -e $HOME/fzf-count ]]; then exit 130; fi
touch "$HOME/fzf-count"
printf '%s\n' "${rows[0]}"
BASH
    chmod 700 "$HOME/bin/gum" "$HOME/bin/fzf"
}

@test 'default without dashboard displays tasks and usage; explicit dashboard fails without a terminal' {
    fixture_task
    run bash "$HOME/launch"
    [[ $status == 0 && $output == *demo.task* && $output == *'nlz run ID'* ]]
    run bash "$HOME/launch" dashboard
    [[ $status == 69 && $output == *'dashboard requires'* ]]
    run bash "$HOME/launch" --json
    [[ $status == 0 ]]
    jq -e '.tasks | length == 1' <<<"$output"
}

@test 'dashboard browses and runs through the shared worker without fzf environment injection' {
    ((EUID != 0)) || skip 'runner refuses root'
    fixture_task
    fake_tools
    # shellcheck disable=SC2016
    export FZF_DEFAULT_OPTS='--bind=enter:execute(touch "$HOME/injected")'
    export FZF_DEFAULT_OPTS_FILE="$HOME/evil-options"
    # shellcheck disable=SC2016
    run script -qec '/bin/bash "$HOME/launch"' /dev/null </dev/null
    [[ $status == 0 && -e $HOME/executed && ! -e $HOME/injected ]]
    [[ $output == *'Dashboard fixture'* && $output == *'dashboard task ran'* ]]
    local -a records=("$XDG_STATE_HOME/dashboard-test/runs"/*/result.json)
    [[ ${#records[@]} == 1 ]]
    jq -e '.status == "success" and .task_id == "demo.task" and .exit_origin == "task"' "${records[0]}"
}

@test 'real Gum can navigate and exit the dashboard in a PTY' {
    command -v python3 >/dev/null || skip 'python3 is needed for the PTY fixture'
    command -v gum >/dev/null || skip 'real Gum is not installed'
    command -v fzf >/dev/null || skip 'real fzf is not installed'
    run python3 - "$HOME/launch" <<'PY'
import fcntl, os, pty, select, signal, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    os.execv('/bin/bash', ['/bin/bash', sys.argv[1]])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack('HHHH', 30, 120, 0, 0))
out = b''
sent = False
deadline = time.monotonic() + 10
while time.monotonic() < deadline:
    ready, _, _ = select.select([fd], [], [], .1)
    if ready:
        try:
            part = os.read(fd, 65536)
        except OSError:
            part = b''
        if not part:
            _, status = os.waitpid(pid, 0)
            sys.stdout.buffer.write(out)
            sys.exit(0 if sent and os.waitstatus_to_exitcode(status) == 0 else 1)
        out += part
        if b'Browse and run tasks' in out and not sent:
            os.write(fd, b'\x1b[B' * 5 + b'\r')
            sent = True
    ended, status = os.waitpid(pid, os.WNOHANG)
    if ended:
        sys.stdout.buffer.write(out)
        sys.exit(0 if sent and os.waitstatus_to_exitcode(status) == 0 else 1)
os.kill(pid, signal.SIGKILL)
os.waitpid(pid, 0)
sys.stdout.buffer.write(out)
sys.exit(1)
PY
    [[ $status == 0 ]]
}

@test 'real fzf executes the fixed preview safely with hostile data and spaced paths' {
    ((EUID != 0)) || skip 'runner refuses root'
    command -v python3 >/dev/null || skip 'python3 is needed for the PTY fixture'
    local real_fzf
    real_fzf=$(command -v fzf) || skip 'real fzf is not installed'
    fixture_task
    fake_tools
    rm -f -- "$HOME/bin/fzf"
    printf '%s\n' "$real_fzf" >"$HOME/real-fzf"
    # The description is data, never shell source.
    python3 - "$app/tasks.d/demo.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read().replace('Safe local fixture.', 'literal $(touch injected) marker.')
open(p, 'w').write(s)
PY
    export TMPDIR="$BATS_TEST_TMPDIR/temporary space;touch injected"
    mkdir -m 700 -- "$TMPDIR"
    # Choose the dashboard rather than opening a second real fzf session.
    python3 - "$HOME/bin/gum" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read().replace('3) printf \'%s\\n\' "${rows[1]}"', '3) printf \'%s\\n\' "${rows[2]}"')
open(p, 'w').write(s)
PY
    run python3 - "$HOME/launch" <<'PY'
import fcntl, os, pty, select, signal, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    os.execv('/bin/bash', ['/bin/bash', sys.argv[1]])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack('HHHH', 30, 120, 0, 0))
out = b''
sent = False
deadline = time.monotonic() + 15
while time.monotonic() < deadline:
    ready, _, _ = select.select([fd], [], [], .1)
    if ready:
        try:
            part = os.read(fd, 65536)
        except OSError:
            part = b''
        if not part:
            _, status = os.waitpid(pid, 0)
            sys.stdout.buffer.write(out)
            sys.exit(0 if sent and os.waitstatus_to_exitcode(status) == 0 else 1)
        out += part
        if b'touch injected' in out and not sent:
            os.write(fd, b'\r')
            sent = True
    ended, status = os.waitpid(pid, os.WNOHANG)
    if ended:
        sys.stdout.buffer.write(out)
        sys.exit(0 if sent and os.waitstatus_to_exitcode(status) == 0 else 1)
os.kill(pid, signal.SIGKILL)
os.waitpid(pid, 0)
sys.stdout.buffer.write(out)
sys.exit(1)
PY
    [[ $status == 0 && -e $HOME/executed && ! -e injected && ! -e $HOME/injected ]]
}

@test 'a task changed after inspection must be inspected again rather than executed' {
    ((EUID != 0)) || skip 'runner refuses root'
    fixture_task
    fake_tools
    printf '%s\n' "$app/tasks.d/demo.sh" >"$HOME/taskpath"
    command cat >"$HOME/bin/gum" <<'BASH'
#!/usr/bin/env bash
if [[ ${1:-} == --version ]]; then printf 'gum version 0.14.5\n'; exit; fi
mapfile -t rows
count=0
[[ ! -e $HOME/gum-count ]] || count=$(<"$HOME/gum-count")
((count += 1)); printf '%s\n' "$count" >"$HOME/gum-count"
if ((count == 2)); then printf '\n# changed after inspection\n' >>"$(<"$HOME/taskpath")"; fi
if ((count <= 2)); then printf '%s\n' "${rows[0]}"; else printf '%s\n' "${rows[5]}"; fi
BASH
    chmod 700 "$HOME/bin/gum"
    # shellcheck disable=SC2016
    run script -qec '/bin/bash "$HOME/launch"' /dev/null </dev/null
    [[ $status == 0 && ! -e $HOME/executed && $output == *'task changed'* ]]
}

@test 'TERM during browser or task action stops the UI child and restores the terminal' {
    fixture_task
    fake_tools
    export NLZ_TEST_TASK="$app/tasks.d/demo.sh"
    command cat >"$HOME/signal-launch" <<'BASH'
set -Eeuo pipefail
shopt -s inherit_errexit
source -- "$NLZ_TEST_BOOTSTRAP"
before=$(stty -g)
printf '%s\n' "$BASHPID" >"$HOME/launcher-pid"
status=0
nlz_main --application "$NLZ_TEST_APP" dashboard || status=$?
[[ $status == 143 && $(stty -g) == "$before" ]]
printf 'TERMINAL-RESTORED\n'
BASH
    for phase in browser action; do
        rm -f -- "$HOME/gum-count" "$HOME/fzf-count" "$HOME/ready" "$HOME/launcher-pid"
        fake_tools
        if [[ $phase == browser ]]; then
            command cat >"$HOME/bin/fzf" <<'BASH'
#!/usr/bin/env bash
if [[ ${1:-} == --version ]]; then printf '0.48.0\n'; exit; fi
touch "$HOME/ready"
exec sleep 30
BASH
            chmod 700 "$HOME/bin/fzf"
        else
            command cat >"$HOME/bin/gum" <<'BASH'
#!/usr/bin/env bash
if [[ ${1:-} == --version ]]; then printf 'gum version 0.14.5\n'; exit; fi
mapfile -t rows
if [[ ! -e $HOME/gum-count ]]; then touch "$HOME/gum-count"; printf '%s\n' "${rows[0]}"; exit; fi
touch "$HOME/ready"
exec sleep 30
BASH
            chmod 700 "$HOME/bin/gum"
        fi
        # shellcheck disable=SC2016
        run bash -c '
            script -qec '\''/bin/bash "$HOME/signal-launch"'\'' /dev/null </dev/null >"$HOME/signal-output" 2>&1 &
            relay=$!
            for ((i=0;i<1250;i++)); do [[ -e "$HOME/ready" ]] && break; sleep .02; done
            [[ -e "$HOME/ready" ]] || { kill "$relay" 2>/dev/null || :; exit 1; }
            kill -TERM "$(<"$HOME/launcher-pid")"
            for ((i=0;i<1000;i++)); do kill -0 "$relay" 2>/dev/null || break; sleep .02; done
            if kill -0 "$relay" 2>/dev/null; then kill -KILL "$relay"; exit 1; fi
            wait "$relay" && grep -q TERMINAL-RESTORED "$HOME/signal-output"
        '
        if [[ $status != 0 || -e $HOME/executed ]]; then
            printf 'phase %s failed (status %s, ran the task: %s)\n%s\n' \
                "$phase" "$status" "$([[ -e $HOME/executed ]] && echo yes || echo no)" "$output" >&3
            printf 'launcher output:\n%s\n' "$(command cat "$HOME/signal-output" 2>/dev/null)" >&3
            return 1
        fi
    done
}

@test 'preview helper reads data without evaluating metadata and rejects unknown IDs' {
    local snapshot="$BATS_TEST_TMPDIR/registry with spaces.json"
    jq -n --arg title '$(touch injected) [31m' '{tasks:[{id:"demo.task",title:$title,description:"literal",category:"test",risk:"read-only",sudo:false,confirmation:false,progress:"none",available:true,unavailable_reasons:[]}]}' >"$snapshot"
    run bash "$root/lib/nlz/preview.sh" "$snapshot" demo.task
    # shellcheck disable=SC2016
    [[ $status == 0 && $output == *'$(touch injected)'* && $output != *$'\e'* && ! -e injected ]]
    run bash "$root/lib/nlz/preview.sh" "$snapshot" no.such-task
    [[ $status != 0 ]]
}

# TEMPORARY: dump the failing state so CI logs are diagnosable.
teardown() {
    if [[ ${BATS_TEST_COMPLETED:-0} == 1 ]]; then
        return 0
    fi
    printf '\n--- DIAG %s\nstatus=%s\noutput=<<%s>>\nrun: %s\n---\n' \
        "$BATS_TEST_NAME" "${status-}" "${output-}" "${BATS_RUN_COMMAND-}" >&3
}
