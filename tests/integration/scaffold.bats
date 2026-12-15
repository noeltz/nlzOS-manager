#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    export PATH="$root/.git/nlz-dev-tools/usr/bin:$PATH"
    export HOME="$BATS_TEST_TMPDIR/Home With Spaces"
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/Config" XDG_DATA_HOME="$BATS_TEST_TMPDIR/Data"
    unset NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR
    umask 077
    mkdir -p -- "$HOME"
    for module in constants logging errors platform paths dependencies arguments \
        output config application security metadata validation registry scaffold; do
        # shellcheck source=/dev/null
        source -- "$root/lib/nlz/$module.sh"
    done
    work="$BATS_TEST_TMPDIR/Work"
    mkdir -p -- "$work"
}

# Load a generated application through the real framework launcher path.
run_app() {
    local manifest=$1
    shift
    bash -c 'set -Eeuo pipefail; shopt -s inherit_errexit; umask 077; source -- "$1"; shift; nlz_main --application "$@"' bash \
        "$root/lib/nlz/bootstrap.sh" "$manifest" "$@"
}

make_app() {
    local dir=$1 id=${2:-acme-tool}
    _nlz_scaffold_application "$id" "$dir" >/dev/null
    printf '%s\n' "$dir"
}

@test 'generation writes exactly the documented tree and the manifest loads' {
    local app="$work/acme-tool" id=acme-tool
    run --separate-stderr _nlz_scaffold_application "$id" "$app"
    [[ $status == 0 && -z $stderr ]]
    [[ $output == "$app" ]]
    [[ -d $app ]]

    run --separate-stderr bash -c '
        cd -- "$1" && find . -mindepth 1 | LC_ALL=C sort
    ' bash "$app"
    [[ $status == 0 ]]
    local expected
    expected=$(printf '%s\n' ./.gitignore ./README.md ./application.json ./bin ./bin/acme-tool \
        ./config ./config/defaults.json ./tasks.d ./tasks.d/demo.hello.sh ./tests ./tests/application.bats | LC_ALL=C sort)
    diff -u <(printf '%s\n' "$expected") <(printf '%s\n' "$output")

    [[ -x $app/bin/$id && ! -L $app/bin/$id ]]
    [[ -x $app/tasks.d/demo.hello.sh ]]
    [[ $(stat -c %a "$app/bin/$id") == 755 ]]
    jq -e '.id == "acme-tool" and .name == "Acme Tool" and .version == "0.1.0"
        and .framework_api == 1 and .schema_version == 1 and .tasks_directory == "tasks.d"
        and .default_theme == "midnight" and .default_command == "dashboard"' "$app/application.json"
    run --separate-stderr run_app "$app/application.json" tasks --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '(.tasks | length == 1) and .tasks[0].id == "demo.hello" and .tasks[0].available' <<<"$output"

    # The entrypoint resolves the framework on its own, from any directory.
    run --separate-stderr bash -c 'cd / && "$1" task validate "$2"' bash "$app/bin/$id" "$app/tasks.d/demo.hello.sh"
    [[ $status == 0 ]]
    [[ $output == *'Valid metadata and Bash syntax'* ]]
}

@test 'generated tree contains no unresolved template tokens' {
    local app
    app=$(make_app "$work/tokenless")
    run --separate-stderr bash -c 'grep -rlE -- "@[A-Z_]+@" "$1" || :' bash "$app"
    [[ $status == 0 && -z $output ]]
}

@test 'generated demo task validates and runs through the real launcher' {
    [[ $EUID -ne 0 ]] || skip 'the task runner requires a non-root caller.'
    local app
    app=$(make_app "$work/runnable" runnable)
    run --separate-stderr run_app "$app/application.json" task validate "$app/tasks.d/demo.hello.sh"
    [[ $status == 0 && -z $stderr ]]
    run --separate-stderr run_app "$app/application.json" run demo.hello
    [[ $status == 0 ]]
    run --separate-stderr run_app "$app/application.json" history --json --limit 1
    [[ $status == 0 ]]
    local run_id
    run_id=$(jq -er '.runs[0].run_id' <<<"$output")
    run --separate-stderr run_app "$app/application.json" logs "$run_id" --stream events
    [[ $status == 0 ]]
    [[ $output == *'Hello from Runnable.'* ]]
    [[ $output == *'Preparing the greeting'* ]]
}

@test 'task scaffolding writes a validating task and refuses to overwrite it' {
    local app file
    app=$(make_app "$work/taskapp")
    run --separate-stderr _nlz_scaffold_task report.daily "$app"
    [[ $status == 0 && -z $stderr ]]
    file=$app/tasks.d/report.daily.sh
    [[ $output == "$file" ]]
    [[ -f $file && -x $file ]]
    run --separate-stderr run_app "$app/application.json" task validate "$file"
    [[ $status == 0 && -z $stderr ]]
    run --separate-stderr bash -c 'sed -n "/^run_task()/,/^}/p" "$1"' bash "$file"
    [[ $status == 0 ]]
    [[ $output == *'task_info "Task implementation pending"'* ]]
    [[ $output == *'return 1'* ]]
    local before
    before=$(sha256sum "$file")
    run --separate-stderr _nlz_scaffold_task report.daily "$app"
    [[ $status == 73 ]]
    [[ $stderr == *'existing task'* ]]
    [[ $(sha256sum "$file") == "$before" ]]
}

@test 'task scaffolding refuses a symlinked task file and a symlinked tasks directory' {
    local app real
    app=$(make_app "$work/symlinkapp")
    real="$BATS_TEST_TMPDIR/elsewhere"
    mkdir -p -- "$real"
    ln -s "$real/target.sh" "$app/tasks.d/demo.linked.sh"
    run --separate-stderr _nlz_scaffold_task demo.linked "$app"
    [[ $status == 77 && ! -e $real/target.sh ]]

    local legacy="$work/legacydir"
    mkdir -p -- "$legacy"
    ln -s "$real" "$legacy/tasks.d"
    run --separate-stderr _nlz_scaffold_task demo.hello "$legacy"
    [[ $status == 77 && -z $(find "$real" -name '*.sh' -print -quit) ]]
}

@test 'task scaffolding refuses a missing tasks directory' {
    local bare="$work/bare"
    mkdir -p -- "$bare"
    run --separate-stderr _nlz_scaffold_task demo.hello "$bare"
    [[ $status == 66 ]]
    [[ $stderr == *'tasks directory not found'* ]]
}

@test 'invalid IDs are rejected as usage errors' {
    for bad in 'Bad-Tool' 'tool_box' '-tool' 'tool-' '9tool' 'tool--x'; do
        run --separate-stderr _nlz_scaffold_application "$bad" "$work/$bad"
        [[ $status == 2 ]]
        [[ $stderr == *'invalid application ID'* ]]
        [[ ! -e $work/$bad ]]
    done
    local app
    app=$(make_app "$work/idapp")
    for bad in 'Demo.Hello' 'demo' 'demo..x' 'demo.9x' 'demo.Hello'; do
        run --separate-stderr _nlz_scaffold_task "$bad" "$app"
        [[ $status == 2 ]]
        [[ $stderr == *'invalid task ID'* ]]
    done
    [[ $(find "$app/tasks.d" -name '*.sh' | wc -l) -eq 1 ]]
}

@test 'a nonempty target directory is refused and left untouched' {
    local target="$work/occupied"
    mkdir -p -- "$target"
    printf 'precious\n' >"$target/keep.txt"
    run --separate-stderr _nlz_scaffold_application acme-tool "$target"
    [[ $status == 73 ]]
    [[ $stderr == *'nonempty directory'* ]]
    [[ $(cat "$target/keep.txt") == precious ]]
    [[ ! -e $target/application.json && ! -e $target/bin && ! -e $target/tasks.d ]]
}

@test 'an empty existing target directory is populated' {
    local target="$work/empty"
    mkdir -p -- "$target"
    run --separate-stderr _nlz_scaffold_application acme-tool "$target"
    [[ $status == 0 && -z $stderr ]]
    [[ -f $target/application.json ]]
}

@test 'a symlinked target is refused' {
    local real="$work/real-target" link="$work/link-target"
    mkdir -p -- "$real"
    ln -s "$real" "$link"
    run --separate-stderr _nlz_scaffold_application acme-tool "$link"
    [[ $status == 77 ]]
    [[ $stderr == *'symbolic link'* ]]
    [[ -z $(find "$real" -mindepth 1 -print -quit) ]]
    run --separate-stderr _nlz_scaffold_application acme-tool "$link/"
    [[ $status == 77 ]]
    [[ -z $(find "$real" -mindepth 1 -print -quit) ]]
}

@test 'validate accepts a generated application' {
    local app
    app=$(make_app "$work/validapp")
    run --separate-stderr _nlz_scaffold_validate "$app"
    [[ $status == 0 && -z $output && -z $stderr ]]
    run --separate-stderr _nlz_scaffold_validate "$app/application.json"
    [[ $status == 0 && -z $stderr ]]
    run --separate-stderr _nlz_scaffold_validate_json "$app"
    [[ $status == 0 ]]
    jq -e --arg path "$app" '.schema_version == 1 and .valid == true and .path == $path
        and .errors == [] and .tasks == {total: 1, valid: 1}' <<<"$output"
}

@test 'validate reports every broken task in both output modes' {
    local app
    app=$(make_app "$work/brokenapp")
    {
        printf '#!/usr/bin/env bash\n# NLZ-TASK: 1\n# ID: demo.broken\n'
        printf '%s\n' '# RISK: destroying' '# END-METADATA'
        printf '%s\n' 'run_task() { :; }'
    } >"$app/tasks.d/broken.sh"
    printf '#!/usr/bin/env bash\n' >"$app/tasks.d/second.sh"
    chmod +x "$app/tasks.d/broken.sh" "$app/tasks.d/second.sh"

    run --separate-stderr _nlz_scaffold_validate "$app"
    [[ $status == 64 ]]
    [[ $stderr == *'tasks.d/broken.sh'* ]]
    [[ $stderr == *'tasks.d/second.sh'* ]]
    [[ $stderr != *"$app"* ]]

    run --separate-stderr _nlz_scaffold_validate_json "$app"
    [[ $status == 64 && -z $stderr ]]
    jq -e '.valid == false and (.errors | length == 2)
        and .tasks == {total: 3, valid: 1}
        and (.errors | tostring | contains("tasks.d/second.sh"))
        and ((.errors | tostring | contains("/tasks.d/")) | not)' <<<"$output"
}

@test 'validate reports missing pieces with distinct statuses' {
    local bare="$work/nothing-here"
    mkdir -p -- "$bare"
    run --separate-stderr _nlz_scaffold_validate "$bare"
    [[ $status == 66 ]]
    [[ $stderr == *'manifest not found'* ]]

    local app
    app=$(make_app "$work/partial" partial)
    chmod 0644 "$app/bin/partial"
    run --separate-stderr _nlz_scaffold_validate "$app"
    [[ $status == 77 ]]
    [[ $stderr == *'not executable: bin/partial'* ]]

    chmod 0755 "$app/bin/partial"
    rm -f -- "$app/tasks.d/demo.hello.sh"
    run --separate-stderr _nlz_scaffold_validate "$app"
    [[ $status == 0 ]]

    rm -rf -- "$app/tasks.d"
    run --separate-stderr _nlz_scaffold_validate "$app"
    [[ $status == 66 ]]
    [[ $stderr == *'tasks directory is missing'* ]]

    run --separate-stderr _nlz_scaffold_validate_json "$bare"
    [[ $status == 66 ]]
    jq -e '.valid == false and .tasks == {total: 0, valid: 0}
        and (.errors | length == 1)' <<<"$output"
}

@test 'validate rejects a malformed manifest and broken configuration' {
    local app
    app=$(make_app "$work/malformed")
    printf '{"schema_version": 1}\n' >"$app/application.json"
    run --separate-stderr _nlz_scaffold_validate "$app"
    [[ $status == 64 ]]
    [[ $stderr == *'invalid application manifest'* ]]

    app=$(make_app "$work/badconfig")
    printf '{"ui": {"theme": "not a theme"}}\n' >"$app/config/defaults.json"
    run --separate-stderr _nlz_scaffold_validate "$app"
    [[ $status == 65 ]]
    [[ $stderr == *'config/defaults.json'* ]]
}

@test 'validate reports symlinked task files' {
    local app external
    app=$(make_app "$work/linkedtasks")
    external="$BATS_TEST_TMPDIR/external.sh"
    cp -- "$app/tasks.d/demo.hello.sh" "$external"
    ln -s "$external" "$app/tasks.d/foreign.sh"
    run --separate-stderr _nlz_scaffold_validate "$app"
    [[ $status == 77 ]]
    [[ $stderr == *'tasks.d/foreign.sh'* && $stderr == *'symbolic link'* ]]
    run --separate-stderr _nlz_scaffold_validate_json "$app"
    [[ $status == 77 ]]
    jq -e '.valid == false and .tasks == {total: 1, valid: 1}
        and (.errors | any(contains("tasks.d/foreign.sh")))' <<<"$output"
}

@test 'nlz init, nlz task new and nlz validate work through the launcher' {
    local tree launcher="$root/bin/nlz"
    cd -- "$work" || return 1
    run --separate-stderr "$launcher" init my-toolbox
    [[ $status == 0 ]]
    [[ $output == "$work/my-toolbox" ]]
    [[ $stderr == *'cd my-toolbox && ./bin/my-toolbox'* ]]
    tree=$(find my-toolbox -mindepth 1 -maxdepth 2 -printf '%P\n' | LC_ALL=C sort | tr '\n' ' ')
    [[ $tree == '.gitignore README.md application.json bin bin/my-toolbox config config/defaults.json tasks.d tasks.d/demo.hello.sh tests tests/application.bats ' ]]

    run --separate-stderr "$launcher" init my-toolbox
    [[ $status == 73 && $stderr == *'nonempty directory'* ]]

    run --separate-stderr "$launcher" init --json more-toolbox
    [[ $status == 0 ]]
    [[ $output == "$work/more-toolbox" ]]
    [[ -z $stderr ]]

    run --separate-stderr bash -c 'cd -- "$1" && "$2" task new system.cleanup' bash my-toolbox "$launcher"
    [[ $status == 0 ]]
    [[ $output == "$work/my-toolbox/tasks.d/system.cleanup.sh" ]]
    run --separate-stderr bash -c 'cd -- "$1" && "$2" task new system.cleanup' bash my-toolbox "$launcher"
    [[ $status == 73 ]]

    run --separate-stderr "$launcher" validate my-toolbox
    [[ $status == 0 && $stderr == *'Validation passed'* ]]
    run --separate-stderr "$launcher" validate my-toolbox --json
    [[ $status == 0 && -z $stderr ]]
    jq -e '.valid == true and .tasks == {total: 2, valid: 2}' <<<"$output"

    run --separate-stderr "$launcher" validate my-toolbox/tasks.d/demo.hello.sh
    [[ $status == 2 && $stderr == *'application directory'* ]]

    printf '%s\n' 'if' >>my-toolbox/tasks.d/system.cleanup.sh
    run --separate-stderr "$launcher" validate my-toolbox --json
    [[ $status == 64 ]]
    jq -e '.valid == false and (.errors | any(contains("tasks.d/system.cleanup.sh")))' <<<"$output"
}

# TEMPORARY: dump the failing state so CI logs are diagnosable.
teardown() {
    if [[ ${BATS_TEST_COMPLETED:-0} == 1 ]]; then
        return 0
    fi
    printf '\n--- DIAG %s\nstatus=%s\noutput=<<%s>>\nrun: %s\n---\n' \
        "$BATS_TEST_NAME" "${status-}" "${output-}" "${BATS_RUN_COMMAND-}" >&3
}
