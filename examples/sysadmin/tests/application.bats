#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    ((EUID != 0)) || skip 'tasks refuse to run as root'

    root=$(cd -- "$BATS_TEST_DIRNAME/../../.." && pwd -P)
    app=$(cd -- "$BATS_TEST_DIRNAME/.." && pwd -P)

    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    export XDG_DATA_HOME="$HOME/.local/share"
    export XDG_STATE_HOME="$HOME/.local/state"
    unset XDG_CACHE_HOME XDG_RUNTIME_DIR NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR

    umask 077
    mkdir -p -- "$HOME" "$XDG_STATE_HOME"
    runs="$XDG_STATE_HOME/nlz-admin/runs"
}

# Invoke the application the same way its entrypoint does, without the
# preflight checks that an isolated test host cannot satisfy.
run_app() {
    bash -c 'set -Eeuo pipefail; shopt -s inherit_errexit; umask 077; source -- "$1"; shift; nlz_main --application "$@"' \
        bash "$root/lib/nlz/bootstrap.sh" "$app/application.json" "$@"
}

os_release_value() {
    local key=$1 line value

    while IFS= read -r line; do
        [[ $line == "$key="* ]] || continue
        value=${line#*=}
        if ((${#value} >= 2)); then
            case $value in
                \"*\" | \'*\') value=${value:1:${#value}-2} ;;
            esac
        fi
        printf '%s' "$value"
        return 0
    done </etc/os-release
    return 1
}

@test 'the manifest is valid and every task passes static validation' {
    run --separate-stderr run_app config show --json
    [[ $status -eq 0 ]]
    [[ -z $stderr ]]
    jq -se 'length == 1 and .[0].schema_version == 1 and .[0].ui.theme == "midnight"' <<<"$output"
    jq -se '.[0].logging.max_runs == 200' <<<"$output"

    local task
    for task in system.info system.health system.updates system.backup; do
        run --separate-stderr run_app task validate "$app/tasks.d/$task.sh" --plain
        [[ $status -eq 0 ]]
        [[ -z $stderr ]]
    done
}

@test 'the application entrypoint lists the four tasks' {
    run --separate-stderr "$app/bin/nlz-admin" tasks --plain
    [[ $status -eq 0 ]]
    [[ -z $stderr ]]
    [[ $output == *system.info* && $output == *system.health* ]]
    [[ $output == *system.updates* && $output == *system.backup* ]]
}

@test 'system.info reports verified host facts' {
    run --separate-stderr run_app run system.info --json
    [[ $status -eq 0 ]]
    [[ -z $stderr ]]
    jq -se '.[0].status == "success"' <<<"$output"

    local kernel os_id os_name
    kernel=$(uname -r)
    os_id=$(os_release_value ID)
    os_name=$(os_release_value NAME)

    jq -se --arg kernel "$kernel" --arg os_id "$os_id" --arg os_name "$os_name" '
        .[0].data
        | .kernel == $kernel
          and .architecture == "'"$(uname -m)"'"
          and .hostname != ""
          and .os.id == $os_id
          and .os.name == $os_name
          and (.cpu.logical_count | type == "number" and . >= 1)
          and (.memory.total_bytes | type == "number" and . > 0)
    ' <<<"$output"

    # The compact human summary is published through task_info, which the
    # framework records in the run event log.
    local run_id
    run_id=$(jq -sr '.[0].run_id' <<<"$output")
    grep -q '"message":"OS: ' "$runs/$run_id/events.jsonl"
    grep -q '"message":"Kernel: ' "$runs/$run_id/events.jsonl"
    grep -q '"message":"CPU: ' "$runs/$run_id/events.jsonl"
    grep -q '"message":"Memory: ' "$runs/$run_id/events.jsonl"

    run --separate-stderr run_app run system.info --plain
    [[ $status -eq 0 ]]
    [[ $stderr == *success* ]]
}

@test 'system.health reports per-check statuses and exits zero' {
    run --separate-stderr run_app run system.health --json
    [[ $status -eq 0 ]]
    [[ -z $stderr ]]

    jq -se '.[0].status == "success" and .[0].exit_code == 0' <<<"$output"
    jq -se '[.[0].data.checks[].name] | sort == ["disk", "memory", "services"]' <<<"$output"
    jq -se '[.[0].data.checks[].status]
        | all(. == "ok" or . == "problem" or . == "unavailable" or . == "error")' <<<"$output"
    jq -se '.[0].data.summary
        | (.ok + .problem + .unavailable + .error) == 3' <<<"$output"
    jq -se '.[0].data.failed_units | type == "array"' <<<"$output"
    jq -se '.[0].data.checks[] | select(.name == "disk")
        | if .status == "ok" or .status == "problem" then (.usage | length >= 1) else true end' <<<"$output"
}

@test 'system.updates --dry-run describes the plan and changes nothing' {
    # The task reports whatever manager the host actually has, so the test must
    # expect that manager rather than a distribution-specific default.
    local manager query
    if command -v zypper >/dev/null 2>&1; then
        manager=zypper query=list-updates
    elif command -v dnf >/dev/null 2>&1; then
        manager=dnf query=check-update
    elif command -v apt-get >/dev/null 2>&1; then
        manager=apt query=just-print
    else
        skip 'no supported package manager is installed'
    fi

    run --separate-stderr run_app run system.updates --dry-run --json
    [[ $status -eq 0 ]]
    [[ -z $stderr ]]

    jq -se '.[0].dry_run == true and .[0].data.dry_run == true' <<<"$output"
    jq -se --arg manager "$manager" '.[0].data.package_manager == $manager' <<<"$output"
    jq -se '.[0].data.installs == false and .[0].data.upgrades == false' <<<"$output"
    jq -se '.[0].data.changes_metadata == false' <<<"$output"
    jq -se --arg query "$query" \
        '.[0].data.planned_commands.query | join(" ") | contains($query)' <<<"$output"

    # The plan was described to the user, not only published as data.
    local run_id
    run_id=$(jq -sr '.[0].run_id' <<<"$output")
    grep -q -- "$query" "$runs/$run_id/events.jsonl"
}

@test 'system.updates rejects unknown task arguments' {
    run --separate-stderr run_app run system.updates --dry-run --json -- --install
    [[ $status -eq 2 ]]
    jq -se '.[0].status == "failed"' <<<"$output"
}

@test 'system.backup --dry-run plans without writing an archive' {
    mkdir -p -- "$HOME/source" "$HOME/backups"
    printf 'sentinel\n' >"$HOME/source/sentinel.txt"

    run --separate-stderr run_app run system.backup --dry-run --json -- \
        --destination "$HOME/backups" --source "$HOME/source"
    [[ $status -eq 0 ]]
    [[ -z $stderr ]]

    jq -se '.[0].dry_run == true and .[0].data.dry_run == true' <<<"$output"
    jq -se --arg destination "$HOME/backups" '.[0].data.destination == $destination' <<<"$output"
    jq -se '.[0].data.sources | length == 1' <<<"$output"
    [[ -z $(find "$HOME/backups" -mindepth 1 -print -quit) ]]
}

@test 'system.backup writes a readable archive and excludes sensitive files' {
    mkdir -p -- "$HOME/source/secrets" "$HOME/backups"
    printf 'sentinel\n' >"$HOME/source/sentinel.txt"
    printf 'not a real key\n' >"$HOME/source/id_rsa"
    printf 'not a real secret\n' >"$HOME/source/secrets/token"

    run --separate-stderr run_app run system.backup --yes --json -- \
        --destination "$HOME/backups" --source "$HOME/source"
    [[ $status -eq 0 ]]
    [[ -z $stderr ]]

    local archive
    archive=$(jq -sr '.[0].data.archive' <<<"$output")
    [[ -f $archive ]]

    jq -se '.[0].data.verification.readable == true
        and .[0].data.verification.restore_tested == false
        and .[0].data.entry_count >= 1
        and .[0].data.size_bytes > 0
        and (.[0].data.sources | length == 1)' <<<"$output"

    tar -tzf "$archive" >"$BATS_TEST_TMPDIR/listing.txt"
    grep -qx 'source/sentinel.txt' "$BATS_TEST_TMPDIR/listing.txt"
    run --separate-stderr grep -q 'id_rsa' "$BATS_TEST_TMPDIR/listing.txt"
    [[ $status -eq 1 ]]
    run --separate-stderr grep -q 'secrets/' "$BATS_TEST_TMPDIR/listing.txt"
    [[ $status -eq 1 ]]
}

@test 'system.backup refuses to overwrite without --force and replaces with it' {
    mkdir -p -- "$HOME/source" "$HOME/backups" "$BATS_TEST_TMPDIR/clock"
    printf 'sentinel\n' >"$HOME/source/sentinel.txt"

    # Pin the archive timestamp so both runs target the same archive name.
    cat >"$BATS_TEST_TMPDIR/clock/date" <<'SHIM'
#!/usr/bin/env bash
if [[ ${1-} == -u && ${2-} == +%Y%m%dT%H%M%SZ ]]; then
    printf '%s\n' 20260101T000000Z
    exit 0
fi
exec /usr/bin/date "$@"
SHIM
    chmod +x "$BATS_TEST_TMPDIR/clock/date"
    export PATH="$BATS_TEST_TMPDIR/clock:$PATH"

    run --separate-stderr run_app run system.backup --yes --json -- \
        --destination "$HOME/backups" --source "$HOME/source"
    [[ $status -eq 0 ]]
    local archive
    archive=$(jq -sr '.[0].data.archive' <<<"$output")
    [[ -f $archive ]]
    local before
    before=$(stat -c %s "$archive")

    run --separate-stderr run_app run system.backup --yes --json -- \
        --destination "$HOME/backups" --source "$HOME/source"
    [[ $status -eq 73 ]]
    jq -se '.[0].status == "failed" and .[0].data.outcome == "refused"' <<<"$output"
    [[ $(stat -c %s "$archive") == "$before" ]]
    [[ -z $(find "$HOME/backups" -mindepth 1 -name '.nlz-backup.*' -print -quit) ]]

    run --separate-stderr run_app run system.backup --yes --json -- \
        --destination "$HOME/backups" --source "$HOME/source" --force
    [[ $status -eq 0 ]]
    jq -se '.[0].data.overwrote == true and .[0].data.force == true' <<<"$output"
    tar -tzf "$archive" >/dev/null
}

@test 'system.backup rejects invalid arguments with usage status' {
    mkdir -p -- "$HOME/source" "$HOME/backups"
    printf 'sentinel\n' >"$HOME/source/sentinel.txt"

    run --separate-stderr run_app run system.backup --yes --json -- --unknown
    [[ $status -eq 2 ]]

    run --separate-stderr run_app run system.backup --yes --json -- --destination
    [[ $status -eq 2 ]]

    run --separate-stderr run_app run system.backup --yes --json -- \
        --destination "$HOME/backups" --destination "$HOME/backups"
    [[ $status -eq 2 ]]

    run --separate-stderr run_app run system.backup --yes --json -- \
        --destination relative/backups --source "$HOME/source"
    [[ $status -eq 2 ]]

    run --separate-stderr run_app run system.backup --yes --json -- \
        --destination "$BATS_TEST_TMPDIR/missing" --source "$HOME/source"
    [[ $status -eq 2 ]]

    # A destination outside the home is refused by design.
    run --separate-stderr run_app run system.backup --yes --json -- \
        --destination /tmp --source "$HOME/source"
    [[ $status -eq 2 ]]
}
