#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    export PATH="$root/.git/nlz-dev-tools/usr/bin:$PATH"
    export HOME="$BATS_TEST_TMPDIR/Home With Spaces"
    export XDG_DATA_HOME="$BATS_TEST_TMPDIR/Data" XDG_STATE_HOME="$BATS_TEST_TMPDIR/State"
    export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/Cache" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/Config"
    unset XDG_RUNTIME_DIR
    mkdir -p -- "$HOME"
    prefix="$BATS_TEST_TMPDIR/prefix"
    manifest="$prefix/share/nlz-cli/install-manifest.json"
    install_nlz --prefix "$prefix" >/dev/null
    [[ -f $manifest ]]
}

install_nlz() {
    bash "$root/scripts/install.sh" "$@"
}

uninstall_nlz() {
    bash "$root/scripts/uninstall.sh" "$@"
}

@test 'uninstall removes every recorded file and the framework directories' {
    run uninstall_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    [[ $output == *'recorded file(s) from'* ]]
    [[ ! -e $prefix/bin/nlz ]]
    [[ ! -e $prefix/share/nlz-cli ]]
    [[ -d $prefix/bin && -d $prefix/share ]]
}

@test 'uninstall keeps files that changed since they were installed' {
    local edited="$prefix/share/nlz-cli/lib/nlz/cli.sh"
    printf '\n# local edit\n' >>"$edited"
    run --separate-stderr uninstall_nlz --prefix "$prefix"
    [[ $status == 74 ]]
    [[ $stderr == *"keeping $edited: modified since it was installed."* ]]
    [[ -f $edited ]]
    [[ -f $manifest ]]
    [[ ! -e $prefix/bin/nlz ]]
}

@test 'uninstall keeps a recorded path that became a symbolic link' {
    local target="$prefix/share/nlz-cli/lib/nlz/cli.sh"
    rm -f -- "$target"
    ln -s -- /etc/passwd "$target"
    run --separate-stderr uninstall_nlz --prefix "$prefix"
    [[ $status == 74 ]]
    [[ $stderr == *"now a symbolic link"* ]]
    [[ -L $target ]]
}

@test 'a modified manifest path cannot escape the prefix' {
    jq '.files[0].path = "../../../etc/passwd"' -- "$manifest" >"$manifest.new"
    mv -- "$manifest.new" "$manifest"
    run --separate-stderr uninstall_nlz --prefix "$prefix"
    [[ $status == 65 ]]
    [[ $stderr == *'installation manifest is not valid'* ]]
    [[ -f $prefix/bin/nlz ]]
    [[ -f /etc/passwd ]]
}

@test 'a manifest directory that escapes the prefix is rejected as invalid' {
    jq '.directories += ["../../etc"]' -- "$manifest" >"$manifest.new"
    mv -- "$manifest.new" "$manifest"
    run --separate-stderr uninstall_nlz --prefix "$prefix"
    [[ $status == 65 ]]
    [[ $stderr == *'installation manifest is not valid'* ]]
    [[ -f $prefix/bin/nlz ]]
}

@test 'an unrecorded file keeps the manifest so the tree stays repairable' {
    printf 'mine\n' >"$prefix/share/nlz-cli/notes.txt"
    run --separate-stderr uninstall_nlz --prefix "$prefix"
    [[ $status == 74 ]]
    [[ $stderr == *'not recorded in the manifest'* ]]
    [[ -f $prefix/share/nlz-cli/notes.txt ]]
    [[ -f $manifest ]]

    # Removing the stray file lets the uninstaller finish on the next run.
    rm -f -- "$prefix/share/nlz-cli/notes.txt"
    run uninstall_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    [[ ! -e $prefix/share/nlz-cli ]]
}

@test 'a symlinked directory component inside the manifest is refused' {
    local outside="$BATS_TEST_TMPDIR/outside"
    mkdir -p -- "$outside"
    printf 'victim\n' >"$outside/victim.txt"
    mv -- "$prefix/share/nlz-cli/themes" "$outside/themes"
    ln -s "$outside/themes" "$prefix/share/nlz-cli/themes"
    run --separate-stderr uninstall_nlz --prefix "$prefix"
    [[ $status == 65 ]]
    [[ $stderr == *'through a symbolic link'* ]]
    [[ -f $outside/themes/midnight.json ]]
    [[ -f $prefix/bin/nlz ]]
}

@test 'an invalid or foreign manifest is refused' {
    printf '{"schema_version": 1}\n' >"$manifest"
    run --separate-stderr uninstall_nlz --prefix "$prefix"
    [[ $status == 65 ]]
    [[ -f $prefix/bin/nlz ]]

    run --separate-stderr uninstall_nlz --prefix "$BATS_TEST_TMPDIR/empty"
    [[ $status == 66 ]]
}

@test 'a manifest for another prefix is refused' {
    jq '.prefix = "/somewhere/else"' -- "$manifest" >"$manifest.new"
    mv -- "$manifest.new" "$manifest"
    run --separate-stderr uninstall_nlz --prefix "$prefix"
    [[ $status == 65 ]]
    [[ $stderr == *'belongs to /somewhere/else'* ]]
    [[ -f $prefix/bin/nlz ]]
}

@test 'a scope mismatch between the request and the manifest is refused' {
    run install_nlz --prefix "$BATS_TEST_TMPDIR"
    [[ $status == 0 ]]
    run --separate-stderr uninstall_nlz --user
    [[ $status == 2 ]]
    [[ $stderr == *'uses scope prefix, not user'* ]]
    [[ -f $BATS_TEST_TMPDIR/bin/nlz ]]
    run uninstall_nlz --prefix "$BATS_TEST_TMPDIR"
    [[ $status == 0 ]]
}

@test 'user plugins, configuration and run history survive an uninstall' {
    mkdir -p -- "$XDG_DATA_HOME/nlz/tasks.d" "$XDG_CONFIG_HOME/nlz" \
        "$XDG_STATE_HOME/nlz/runs/20200101T000000Z-deadbeef"
    printf '# my task\n' >"$XDG_DATA_HOME/nlz/tasks.d/mine.sh"
    printf '{"logging": {"retention_days": 7}}\n' >"$XDG_CONFIG_HOME/nlz/config.json"
    printf '%s\n' '{"schema_version":1,"run_id":"20200101T000000Z-deadbeef","status":"success"}' \
        >"$XDG_STATE_HOME/nlz/runs/20200101T000000Z-deadbeef/result.json"

    run uninstall_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    [[ -f $XDG_DATA_HOME/nlz/tasks.d/mine.sh ]]
    [[ -f $XDG_CONFIG_HOME/nlz/config.json ]]
    # Removing the framework must not destroy the record of what it did.
    [[ -f $XDG_STATE_HOME/nlz/runs/20200101T000000Z-deadbeef/result.json ]]
}

@test 'purge without a terminal is refused unless --yes is given' {
    mkdir -p -- "$XDG_STATE_HOME/nlz/runs/example"
    run --separate-stderr uninstall_nlz --prefix "$prefix" --purge </dev/null
    [[ $status == 101 ]]
    [[ $stderr == *'refusing to purge without a terminal'* ]]
    [[ -f $prefix/bin/nlz ]]
    [[ -d $XDG_STATE_HOME/nlz ]]
}

@test 'purge with --yes removes state but keeps configuration and user tasks' {
    mkdir -p -- "$XDG_STATE_HOME/nlz/runs/example" "$XDG_CACHE_HOME/nlz" \
        "$XDG_DATA_HOME/nlz/tasks.d" "$XDG_CONFIG_HOME/nlz"
    touch "$XDG_STATE_HOME/nlz/runs/example/stdout.log"
    printf '# my task\n' >"$XDG_DATA_HOME/nlz/tasks.d/mine.sh"
    printf '{}\n' >"$XDG_CONFIG_HOME/nlz/config.json"

    run uninstall_nlz --prefix "$prefix" --purge --yes
    [[ $status == 0 ]]
    [[ $output == *"purged $XDG_STATE_HOME/nlz"* ]]
    [[ ! -e $XDG_STATE_HOME/nlz ]]
    [[ ! -e $XDG_CACHE_HOME/nlz ]]
    [[ -f $XDG_DATA_HOME/nlz/tasks.d/mine.sh ]]
    [[ -f $XDG_CONFIG_HOME/nlz/config.json ]]
}

@test 'files already absent are reported, not treated as failures' {
    rm -rf -- "$prefix/share/nlz-cli/themes"
    run uninstall_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    [[ $output == *'already absent'* ]]
    [[ ! -e $prefix/share/nlz-cli ]]
}

@test 'usage errors are rejected with documented codes' {
    run --separate-stderr uninstall_nlz
    [[ $status == 2 ]]
    run --separate-stderr uninstall_nlz --user --prefix "$prefix"
    [[ $status == 2 ]]
    run --separate-stderr uninstall_nlz --unknown
    [[ $status == 2 ]]
    [[ -f $prefix/bin/nlz ]]
}

@test 'help is printed without touching the installation' {
    run uninstall_nlz --help
    [[ $status == 0 ]]
    [[ $output == *'Usage: scripts/uninstall.sh'* ]]
    [[ -f $prefix/bin/nlz ]]
}
