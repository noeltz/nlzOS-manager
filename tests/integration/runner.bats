#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    ((EUID != 0)) || skip 'preview refuses running tasks as root'
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    app="$BATS_TEST_TMPDIR/Runner Test"
    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config" XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
    export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state" XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/runtime"
    runs="$XDG_STATE_HOME/nlz-runner-test/runs"
    unset NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR
    umask 077
    mkdir -p -- "$app/tasks.d" "$HOME/bin" "$XDG_RUNTIME_DIR"
    export PATH="$HOME/bin:$PATH"
    jq '.id = "nlz-runner-test"' "$root/application.json" >"$app/application.json"
}

run_app() {
    bash -c 'set -Eeuo pipefail; shopt -s inherit_errexit; source -- "$1"; shift; nlz_main --application "$@"' bash \
        "$root/lib/nlz/bootstrap.sh" "$app/application.json" "$@"
}

plugin() {
    local name=$1 risk=${2:-read-only} sudo=${3:-no} dry_run=${4:-no} confirm=${5:-no}
    [[ $risk == read-only ]] || confirm=yes
    {
        printf '#!/usr/bin/env bash\n# NLZ-TASK: 1\n# ID: demo.%s\n' "$name"
        printf '%s\n' '# TITLE: Runner test' '# DESC: A local fixture.' '# VERSION: 1.0.0' '# API: 1'
        printf '# SUDO: %s\n# DRY_RUN: %s\n# CONFIRM: %s\n# RISK: %s\n# END-METADATA\n' "$sudo" "$dry_run" "$confirm" "$risk"
        command cat
    } >"$app/tasks.d/$name.sh"
}

@test 'JSON is a single authoritative result and worker receives exact arguments in its own session' {
    export RUNNER_FIXTURE_SECRET='sensitive ambient value'
    plugin json <<'BASH'
validate_task() { [[ $# == 4 && $1 == 'two words' && -z $2 && $3 == -x && $4 == *$'\n'* ]]; }
run_task() {
    [[ ! -v RUNNER_FIXTURE_SECRET ]]
    ! read -r line
    local fields
    fields=$(<"/proc/$BASHPID/stat")
    fields=${fields##*) }
    local -a stat
    read -r -a stat <<<"$fields"
    [[ ${stat[2]} == "$BASHPID" && ${stat[3]} == "$BASHPID" ]]
    task_exec printf '%s\n' "$@"
    printf 'diagnostic\n' >&2
    task_result_json '{"count":4}'
}
BASH
    run --separate-stderr run_app run demo.json --json -- 'two words' '' -x $'one\ntwo'
    [[ $status == 0 && -z $stderr ]]
    jq -se 'length == 1 and (.[0] | .status == "success" and .task_id == "demo.json" and .exit_origin == "task" and .task_exit_code == 0 and .data == {count:4})' <<<"$output"
    local dir
    dir="$runs/$(jq -er .run_id <<<"$output")"
    jq -e --argjson result "$output" '. == $result' "$dir/result.json"
    diff -u <(printf '%s\n' 'two words' '' -x $'one\ntwo') "$dir/stdout.log"
    diff -u <(printf 'diagnostic\n') "$dir/stderr.log"
    [[ $(stat -c '%a' "$dir") == 700 && $(stat -c '%a' "$dir/result.json") == 600 ]]
}

@test 'plain mode preserves task exit codes and persists raw output while stripping terminal controls' {
    plugin failure <<'BASH'
run_task() {
    printf '\e[31mhello π\n'
    printf 'problem\n' >&2
    return 69
}
BASH
    run --separate-stderr run_app run demo.failure --plain
    [[ $status == 69 && $output == '[31mhello π' && $stderr == *'problem'* && $stderr == *failed* ]]
    local -a records=("$runs"/*/result.json)
    [[ ${#records[@]} == 1 ]]
    jq -e '.status == "failed" and .exit_origin == "task" and .task_exit_code == 69' "${records[0]}"
    diff -u <(printf '\e[31mhello π\n') "${records[0]%/*}/stdout.log"
    diff -u <(printf '\e[31mhello π\nproblem\n') "${records[0]%/*}/output.log"
}

@test 'styled runs show reported live progress and bounded sanitized output before failure' {
    command -v python3 >/dev/null || skip 'python3 is needed for the PTY fixture'
    command -v gum >/dev/null || skip 'Gum is not installed'
    command -v fzf >/dev/null || skip 'fzf is not installed'
    plugin live <<'BASH'
run_task() {
    printf '\033]unsafe-control\a visible-live-line\n'
    task_progress 50 'Halfway through' || return $?
    for ((i = 0; i < 200; i++)); do [[ -e $HOME/release ]] && break; sleep .05; done
    [[ -e $HOME/release ]] || return 8
    task_progress 100 'Work reported complete' || return $?
    return 7
}
BASH
    sed -i '/# END-METADATA/i # PROGRESS: determinate' "$app/tasks.d/live.sh"
    export TERM=xterm-256color LANG=C.UTF-8 NLZ_TEST_BOOTSTRAP="$root/lib/nlz/bootstrap.sh" NLZ_TEST_APP="$app/application.json"
    command cat >"$HOME/live-launch" <<'BASH'
set -Eeuo pipefail
shopt -s inherit_errexit
source -- "$NLZ_TEST_BOOTSTRAP"
status=0
nlz_main --application "$NLZ_TEST_APP" run demo.live || status=$?
exit "$status"
BASH
    run python3 - "$HOME/live-launch" <<'PY'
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
            sys.exit(0 if sent and os.waitstatus_to_exitcode(status) == 7 else 1)
        out += part
        if b'50%' in out and b'visible-live-line' in out and not sent:
            open(os.path.join(os.environ['HOME'], 'release'), 'w').close()
            sent = True
    ended, status = os.waitpid(pid, os.WNOHANG)
    if ended:
        sys.stdout.buffer.write(out)
        sys.exit(0 if sent and os.waitstatus_to_exitcode(status) == 7 else 1)
os.kill(pid, signal.SIGKILL)
os.waitpid(pid, 0)
sys.stdout.buffer.write(out)
sys.exit(1)
PY
    [[ $status == 0 && $output == *'Halfway through'* && $output != *$'\e]unsafe-control'* && $output == *failed* ]]
    local -a records=("$runs"/*/result.json)
    jq -e '.status == "failed" and .task_exit_code == 7 and .progress == 100' "${records[0]}"
    [[ $(<"${records[0]%/*}/stdout.log") == *$'\e]unsafe-control\a'* ]]
}

@test 'no-progress suppresses live redraws even on a terminal' {
    command -v script >/dev/null || skip 'util-linux script is needed for the PTY fixture'
    plugin quietprogress <<'BASH'
run_task() { task_progress 50 'Halfway hidden'; sleep .4; printf 'finished\n'; }
BASH
    sed -i '/# END-METADATA/i # PROGRESS: determinate' "$app/tasks.d/quietprogress.sh"
    export TERM=xterm-256color LANG=C.UTF-8 NLZ_TEST_BOOTSTRAP="$root/lib/nlz/bootstrap.sh" NLZ_TEST_APP="$app/application.json"
    command cat >"$HOME/no-progress-launch" <<'BASH'
set -Eeuo pipefail
shopt -s inherit_errexit
source -- "$NLZ_TEST_BOOTSTRAP"
nlz_main --application "$NLZ_TEST_APP" run demo.quietprogress --no-progress
BASH
    # shellcheck disable=SC2016 # Expanded by the login shell inside the PTY.
    run script -qefc 'bash "$HOME/no-progress-launch"' /dev/null
    [[ $status == 0 && $output == *finished* && $output != *'Halfway hidden'* && $output != *$'\e['* ]]
}

@test 'a failing validation hook prevents operation without losing its status' {
    plugin validation <<'BASH'
validate_task() { return 12; }
run_task() { printf 'should not execute\n'; }
BASH
    run --separate-stderr run_app run demo.validation --json
    [[ $status == 12 && -z $stderr ]]
    jq -e '.task_exit_code == 12 and .exit_origin == "task" and .status == "failed"' <<<"$output"
    [[ ! -s $runs/$(jq -er .run_id <<<"$output")/stdout.log ]]
}

@test 'opt-in symlinks are rechecked against the registry directory including nested targets' {
    plugin hello <<'BASH'
run_task() { printf 'hello\n'; }
BASH
    mkdir -- "$app/tasks.d/nested"
    mv -- "$app/tasks.d/hello.sh" "$app/tasks.d/nested/hello.sh"
    ln -s -- nested/hello.sh "$app/tasks.d/link.sh"
    printf '%s\n' '{"schema_version":1,"security":{"allow_symlink_plugins":true}}' >"$app/settings.json"
    run --separate-stderr run_app run demo.hello --config "$app/settings.json" --plain
    [[ $status == 0 && $output == hello && $stderr == *success* ]]
}

@test 'modifying and confirmed read-only tasks refuse automation without --yes' {
    plugin modifying modifying <<'BASH'
run_task() { printf 'approved\n'; }
BASH
    plugin readconfirm read-only no no yes <<'BASH'
run_task() { :; }
BASH
    run --separate-stderr run_app run demo.modifying --json
    [[ $status == 77 && -z $output && $stderr == *'requires confirmation'* && ! -e $runs ]]
    run --separate-stderr run_app run demo.readconfirm --json
    [[ $status == 77 && -z $output && ! -e $runs ]]
    run --separate-stderr run_app run demo.unknown --json
    [[ $status == 66 && -z $output && ! -e $runs ]]
    run --separate-stderr run_app run demo.modifying --non-interactive --yes --plain
    [[ $status == 0 && $output == approved ]]
}

@test 'destructive automation requires both --yes and the exact task ID before sudo preflight' {
    command cat >"$HOME/bin/sudo" <<'BASH'
#!/bin/bash
printf '%s\n' "$*" >>"$HOME/sudo.calls"
[[ $* == '-n -v' ]] && exit 0
[[ $1 == -n && $2 == -- && $3 == example && $4 == 'two words' ]] || exit 99
exit 42
BASH
    chmod 700 -- "$HOME/bin/sudo"
    plugin destroy destructive yes <<'BASH'
run_task() { task_sudo example 'two words'; }
BASH
    plugin hello <<'BASH'
run_task() { :; }
BASH
    run --separate-stderr run_app run demo.destroy --yes --json
    [[ $status == 77 && ! -e $HOME/sudo.calls ]]
    run --separate-stderr run_app run demo.destroy --acknowledge-risk demo.destroy --json
    [[ $status == 77 && ! -e $HOME/sudo.calls ]]
    run --separate-stderr run_app run demo.destroy --yes --acknowledge-risk demo.Destroy --json
    [[ $status == 2 && ! -e $HOME/sudo.calls ]]
    run --separate-stderr run_app run demo.hello --yes --acknowledge-risk demo.hello --json
    [[ $status == 2 && ! -e $HOME/sudo.calls ]]
    run --separate-stderr run_app run demo.destroy --yes --acknowledge-risk demo.destroy --json
    [[ $status == 42 && -z $stderr ]]
    jq -e '.status == "failed" and .task_exit_code == 42' <<<"$output"
    diff -u <(printf '%s\n' '-n -v' '-n -- example two words') "$HOME/sudo.calls"
}

@test 'interactive worker runs in a foreground PTY and retains separate logs' {
    plugin interactive <<'BASH'
run_task() {
    local fields answer
    fields=$(<"/proc/$BASHPID/stat")
    read -r -a stat <<<"${fields##*) }"
    [[ ${stat[2]} == "${stat[5]}" && ${stat[4]} != 0 && -t 0 ]]
    touch "$HOME/prompt-ready"
    answer=$(task_input 'Your answer:' default)
    [[ $answer == hello ]]
    printf 'worker stdout\n'
    printf 'worker stderr\n' >&2
}
BASH
    sed -i '/# END-METADATA/i # INTERACTIVE: yes' "$app/tasks.d/interactive.sh"
    export NLZ_TEST_BOOTSTRAP="$root/lib/nlz/bootstrap.sh" NLZ_TEST_APP="$app/application.json"
    command cat >"$HOME/interactive-run" <<'BASH'
set -Eeuo pipefail
shopt -s inherit_errexit
source -- "$NLZ_TEST_BOOTSTRAP"
nlz_main --application "$NLZ_TEST_APP" run demo.interactive --plain
BASH
    # Feed input only after the task announces its prompt.
    # shellcheck disable=SC2016
    run bash -c '(for ((i=0;i<500;i++)); do [[ -e "$HOME/prompt-ready" ]] && break; sleep .02; done; printf "hello\n") | script -qec '\''/bin/bash "$HOME/interactive-run"'\'' /dev/null'
    [[ $status == 0 && $output == *'Your answer:'* && $output == *'worker stdout'* && $output == *'worker stderr'* ]]
    local -a records=("$runs"/*/result.json)
    [[ ${#records[@]} == 1 ]]
    jq -e '.status == "success" and .task_exit_code == 0' "${records[0]}"
    [[ $(<"${records[0]%/*}/stdout.log") == 'worker stdout' && $(<"${records[0]%/*}/stderr.log") == 'worker stderr' ]]
}

@test 'interactive worker refuses noninteractive execution and dry runs stay detached' {
    plugin interactive read-only no yes <<'BASH'
plan_task() { printf 'planned\n'; }
run_task() { touch "$HOME/should-not-run"; }
BASH
    sed -i '/# END-METADATA/i # INTERACTIVE: yes' "$app/tasks.d/interactive.sh"
    run --separate-stderr run_app run demo.interactive --json
    [[ $status == 69 && ! -e $HOME/should-not-run ]]
    run --separate-stderr run_app run demo.interactive --json --dry-run
    [[ $status == 0 && ! -e $HOME/should-not-run ]]
    jq -e '.status == "success" and .dry_run == true' <<<"$output"
}

@test 'foreground timeout stops the PTY worker and restores terminal settings' {
    plugin hang <<'BASH'
run_task() { trap '' TERM; sleep 20; }
BASH
    sed -i '/# END-METADATA/i # INTERACTIVE: yes' "$app/tasks.d/hang.sh"
    printf '%s\n' '{"schema_version":1,"execution":{"cancel_grace_seconds":1}}' >"$app/settings.json"
    export NLZ_TEST_BOOTSTRAP="$root/lib/nlz/bootstrap.sh" NLZ_TEST_APP="$app/application.json" NLZ_TEST_SETTINGS="$app/settings.json"
    command cat >"$HOME/interactive-timeout" <<'BASH'
set -Eeuo pipefail
shopt -s inherit_errexit
source -- "$NLZ_TEST_BOOTSTRAP"
before=$(stty -g)
status=0
nlz_main --application "$NLZ_TEST_APP" run demo.hang --plain --timeout 1 --config "$NLZ_TEST_SETTINGS" || status=$?
[[ $(stty -g) == "$before" && $status == 124 ]]
BASH
    # shellcheck disable=SC2016
    run script -qec '/bin/bash "$HOME/interactive-timeout"' /dev/null </dev/null
    [[ $status == 0 ]]
    local -a records=("$runs"/*/result.json)
    [[ ${#records[@]} == 1 ]]
    jq -e '.status == "timed_out" and .exit_code == 124 and .exit_origin == "framework"' "${records[0]}"
}

@test 'terminal Ctrl-C cancels foreground work and restores terminal settings' {
    plugin interrupt <<'BASH'
run_task() { touch "$HOME/task-ready"; trap '' INT; sleep 20; }
BASH
    sed -i '/# END-METADATA/i # INTERACTIVE: yes' "$app/tasks.d/interrupt.sh"
    printf '%s\n' '{"schema_version":1,"execution":{"cancel_grace_seconds":1}}' >"$app/settings.json"
    export NLZ_TEST_BOOTSTRAP="$root/lib/nlz/bootstrap.sh" NLZ_TEST_APP="$app/application.json" NLZ_TEST_SETTINGS="$app/settings.json"
    command cat >"$HOME/interactive-interrupt" <<'BASH'
set -Eeuo pipefail
shopt -s inherit_errexit
source -- "$NLZ_TEST_BOOTSTRAP"
before=$(stty -g)
status=0
nlz_main --application "$NLZ_TEST_APP" run demo.interrupt --plain --config "$NLZ_TEST_SETTINGS" || status=$?
[[ $(stty -g) == "$before" && $status == 130 ]]
BASH
    # shellcheck disable=SC2016
    run bash -c '(for ((i=0;i<500;i++)); do [[ -e "$HOME/task-ready" ]] && break; sleep .02; done; printf "\003"; sleep 4) | script -qec '\''/bin/bash "$HOME/interactive-interrupt"'\'' /dev/null'
    [[ $status == 0 ]]
    local -a records=("$runs"/*/result.json)
    [[ ${#records[@]} == 1 ]]
    jq -e '.status == "cancelled" and .exit_code == 130 and .exit_origin == "framework"' "${records[0]}"
}

@test 'foreground secret input is not echoed or persisted in run artifacts' {
    plugin secret <<'BASH'
run_task() {
    local secret
    touch "$HOME/task-ready"
    secret=$(task_secret 'Secret:')
    [[ $secret == obscure-sentinel-value ]]
    printf 'accepted\n'
}
BASH
    sed -i '/# END-METADATA/i # INTERACTIVE: yes' "$app/tasks.d/secret.sh"
    export NLZ_TEST_BOOTSTRAP="$root/lib/nlz/bootstrap.sh" NLZ_TEST_APP="$app/application.json"
    command cat >"$HOME/interactive-secret" <<'BASH'
set -Eeuo pipefail
shopt -s inherit_errexit
source -- "$NLZ_TEST_BOOTSTRAP"
nlz_main --application "$NLZ_TEST_APP" run demo.secret --plain
BASH
    # shellcheck disable=SC2016
    run bash -c '(for ((i=0;i<500;i++)); do [[ -e "$HOME/task-ready" ]] && break; sleep .02; done; sleep .3; printf "obscure-sentinel-value\n") | script -qec '\''/bin/bash "$HOME/interactive-secret"'\'' /dev/null'
    [[ $status == 0 && $output == *accepted* && $output != *obscure-sentinel-value* ]]
    run grep -R -F -- 'obscure-sentinel-value' "$runs"
    [[ $status == 1 ]]
}

@test 'guardian stops other process groups when the launcher is killed' {
    plugin orphan <<'BASH'
run_task() {
    set -m
    (trap '' TERM HUP; while :; do sleep 1; done) &
    printf '%s\n' "$!" >"$HOME/descendant"
    wait
}
BASH
    sed -i '/# END-METADATA/i # INTERACTIVE: yes' "$app/tasks.d/orphan.sh"
    export NLZ_TEST_BOOTSTRAP="$root/lib/nlz/bootstrap.sh" NLZ_TEST_APP="$app/application.json"
    command cat >"$HOME/interactive-loss" <<'BASH'
set -Eeuo pipefail
shopt -s inherit_errexit
source -- "$NLZ_TEST_BOOTSTRAP"
printf '%s\n' "$BASHPID" >"$HOME/launcher"
nlz_main --application "$NLZ_TEST_APP" run demo.orphan --plain
BASH
    # shellcheck disable=SC2016
    NLZ_TEST_RUNS=$runs NLZ_FOREGROUND_TRACE=$HOME/trace run bash -c '
        : >"$HOME/trace"
        script -qec '\''/bin/bash "$HOME/interactive-loss"'\'' /dev/null </dev/null >"$HOME/transcript" 2>&1 &
        relay=$!
        for ((i=0;i<1250;i++)); do [[ -s "$HOME/descendant" ]] && break; sleep .02; done
        [[ -s "$HOME/descendant" ]] || { kill "$relay" 2>/dev/null || :; printf "no descendant marker\n" >&3; exit 2; }
        descendant=$(<"$HOME/descendant")
        for run in "$NLZ_TEST_RUNS"/*/; do [[ -d $run ]] && : >"$run/foreground.debug"; done
        kill -KILL "$(<"$HOME/launcher")"
        for ((i=0;i<1000;i++)); do
            if [[ ! -r /proc/$descendant/stat ]]; then exit 0; fi
            fields=$(<"/proc/$descendant/stat") || exit 0
            [[ ${fields##*) } == [ZXx]* ]] && exit 0
            sleep .02
        done
        printf "descendant %s survived the launcher kill\n" "$descendant" >&3
        printf "descendant stat: %s\n" "$(command sed -n "s/^[0-9]*) //p" "/proc/$descendant/stat" 2>/dev/null)" >&3
        command ps -e -o pid=,ppid=,pgid=,sid=,stat=,args= >&3 2>&1 || :
        kill -KILL "$descendant" "$relay" 2>/dev/null || :
        exit 3
    '
    # 2 means the interactive task never started, 3 that the guardian left the
    # descendant running; both are reported instead of a bare status mismatch.
    [[ $status == 0 ]] || {
        printf 'guardian test exited %s: 2 = the interactive task never started, 3 = the descendant survived\n' "$status" >&3
        printf 'script: %s\n' "$(command script --version 2>&1 | head -n 1)" >&3
        printf 'guardian trace:\n%s\n' "$(command cat "$HOME/trace" "$NLZ_TEST_RUNS"/*/foreground.debug 2>/dev/null)"
        printf 'guardian pid: %s\n' "$(command cat "$NLZ_TEST_RUNS"/*/foreground.guardian 2>/dev/null)"
        printf 'worker pid: %s\n' "$(command cat "$NLZ_TEST_RUNS"/*/foreground.worker 2>/dev/null)"
        printf 'transcript:\n%s\n' "$(command cat "$HOME/transcript" 2>/dev/null)" >&3
        return 1
    }
}

@test 'foreground destructive confirmation cannot be bypassed by automation flags' {
    plugin destroy destructive <<'BASH'
run_task() { touch -- "$HOME/operation"; }
BASH
    export NLZ_TEST_BOOTSTRAP="$root/lib/nlz/bootstrap.sh" NLZ_TEST_APP="$app/application.json"
    command cat >"$HOME/interactive" <<'BASH'
set -Eeuo pipefail
shopt -s inherit_errexit
source -- "$NLZ_TEST_BOOTSTRAP"
nlz_main --application "$NLZ_TEST_APP" run demo.destroy --plain --yes --acknowledge-risk demo.destroy
BASH
    # The inner shell expands HOME inside the PTY.
    # shellcheck disable=SC2016
    run script -qec '/bin/bash "$HOME/interactive"' /dev/null <<<demo.Destroy
    [[ $status == 77 && $output == *'Type demo.destroy'* && ! -e $HOME/operation ]]
    # shellcheck disable=SC2016
    run script -qec '/bin/bash "$HOME/interactive"' /dev/null <<<demo.destroy
    [[ $status == 0 && $output == *'Type demo.destroy'* && -e $HOME/operation ]]
}

@test 'timeout stops a TERM-resistant worker and records a framework timeout' {
    plugin timeout <<'BASH'
run_task() {
    trap '' TERM
    printf '%s\n' "$BASHPID"
    sleep 10
}
BASH
    printf '%s\n' '{"schema_version":1,"execution":{"cancel_grace_seconds":1}}' >"$app/settings.json"
    run --separate-stderr run_app run demo.timeout --json --timeout 1 --config "$app/settings.json"
    [[ $status == 124 && -z $stderr ]]
    jq -e '.status == "timed_out" and .exit_origin == "framework" and .task_exit_code == null' <<<"$output"
    local dir worker
    dir="$runs/$(jq -er .run_id <<<"$output")"
    IFS= read -r worker <"$dir/stdout.log"
    [[ $worker =~ ^[0-9]+$ && ! -e /proc/$worker && $(<"$dir/cancel.request") == timeout ]]
}

@test 'TERM delivered to the launcher PID cancels the active run' {
    plugin wait <<'BASH'
run_task() {
    touch -- "$HOME/task-started"
    sleep 10
}
BASH
    bash -c 'set -Eeuo pipefail; shopt -s inherit_errexit; source -- "$1"; shift; nlz_main --application "$@"' bash \
        "$root/lib/nlz/bootstrap.sh" "$app/application.json" run demo.wait --json \
        >"$HOME/result" 2>"$HOME/diagnostics" 3>&- &
    local launcher=$! code=0 i
    for ((i = 0; i < 200; i++)); do
        [[ ! -e $HOME/task-started ]] || break
        sleep 0.02
    done
    kill -TERM "$launcher"
    wait "$launcher" || code=$?
    if [[ ! -e $HOME/task-started || $code != 143 || -s $HOME/diagnostics ]]; then
        printf 'launcher exit: %s\n' "$code"
        command cat -- "$HOME/result" "$HOME/diagnostics"
        return 1
    fi
    jq -e '.status == "cancelled" and .exit_code == 143 and .exit_origin == "framework"' "$HOME/result"
}

@test 'timeout after a privileged command request is not reported as confirmed termination' {
    command cat >"$HOME/bin/sudo" <<'BASH'
#!/bin/bash
[[ $* == '-n -v' ]] && exit 0
[[ $* == '-n -- example' ]] || exit 99
exec sleep 10
BASH
    chmod 700 -- "$HOME/bin/sudo"
    plugin elevated modifying yes <<'BASH'
run_task() { task_sudo example; }
BASH
    run --separate-stderr run_app run demo.elevated --json --yes --timeout 1
    [[ $status == 70 && -z $stderr ]]
    jq -e '.status == "failed" and .message == "Task shutdown could not be confirmed; inspect the run logs."' <<<"$output"
}

@test 'supported dry runs invoke only the plan and never preflight sudo' {
    command cat >"$HOME/bin/sudo" <<'BASH'
#!/bin/bash
touch "$HOME/sudo.called"
exit 99
BASH
    chmod 700 -- "$HOME/bin/sudo"
    plugin planner destructive yes yes <<'BASH'
validate_task() { [[ $1 == 'two words' ]]; }
plan_task() {
    [[ $NLZ_DRY_RUN == 1 ]]
    task_sudo example && return 99
    task_result_json '{"plan":"show changes only"}'
}
run_task() { touch "$HOME/actual-operation"; }
BASH
    run --separate-stderr run_app run demo.planner --json --dry-run -- 'two words'
    [[ $status == 0 && -z $stderr && ! -e $HOME/sudo.called && ! -e $HOME/actual-operation ]]
    jq -e '.status == "success" and .dry_run == true and .data.plan == "show changes only"' <<<"$output"
    plugin hello <<'BASH'
run_task() { :; }
BASH
    run --separate-stderr run_app run demo.hello --json --dry-run
    [[ $status == 69 && -z $output && $stderr == *'does not support a dry run'* ]]
}
