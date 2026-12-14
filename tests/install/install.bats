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
    version=$(<"$root/VERSION")
}

install_nlz() {
    bash "$root/scripts/install.sh" "$@"
}

nlz_install_read_version() {
    "$1/bin/nlz" --version
}

@test 'installs the payload and a manifest under an explicit prefix' {
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    [[ $output == *"installing version $version"* ]]
    [[ -x $prefix/bin/nlz ]]
    [[ $(stat -c %a -- "$prefix/bin/nlz") == 755 ]]
    [[ -f $prefix/share/nlz-cli/install-manifest.json ]]
    [[ -f $prefix/share/nlz-cli/lib/nlz/bootstrap.sh ]]
    [[ -f $prefix/share/nlz-cli/application.json ]]
    [[ -f $prefix/share/nlz-cli/themes/midnight.json ]]
    [[ $(stat -c %a -- "$prefix/share/nlz-cli/lib/nlz/cli.sh") == 644 ]]
}

@test 'the installed manifest is valid and covers every installed file' {
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    local manifest="$prefix/share/nlz-cli/install-manifest.json"
    [[ $(jq -r '.scope' -- "$manifest") == prefix ]]
    [[ $(jq -r '.prefix' -- "$manifest") == "$(realpath -m -- "$prefix")" ]]
    [[ $(jq -r '.framework_version' -- "$manifest") == "$version" ]]
    [[ $(jq -r '.framework_api' -- "$manifest") == 1 ]]
    [[ $(jq -r '.files | length' -- "$manifest") -gt 40 ]]

    local path digest
    while IFS= read -r path; do
        digest=$(jq -r --arg path "$path" '.files[] | select(.path == $path) | .sha256' -- "$manifest")
        [[ -n $digest ]]
        printf '%s  %s\n' "$digest" "$prefix/$path" | sha256sum --check --status
    done < <(jq -r '.files[].path' -- "$manifest")

    # Every regular file in the installed tree is recorded, apart from the
    # manifest itself.
    local installed recorded
    installed=$(cd -- "$prefix" && find -P . -type f ! -path './share/nlz-cli/install-manifest.json' | sort)
    recorded=$(jq -r '.files[].path' -- "$manifest" | sed 's|^|./|' | sort)
    [[ $installed == "$recorded" ]]
}

@test 'the installed executable runs from any directory and reports the version' {
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    run --separate-stderr bash -c 'cd / && "$1" --version' bash "$prefix/bin/nlz"
    [[ $status == 0 ]]
    [[ $output == "$version" ]]

    run --separate-stderr bash -c 'cd / && "$1" tasks --json' bash "$prefix/bin/nlz"
    [[ $status == 0 ]]
    [[ $(jq -r '.schema_version' <<<"$output") == 1 ]]
    [[ $(jq -r '.tasks | length' <<<"$output") == 0 ]]
}

@test 'the installed tree runs its own doctor command' {
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    run --separate-stderr bash -c 'cd / && "$1" doctor --plain' bash "$prefix/bin/nlz"
    [[ $status == 0 ]]
}

@test 'reinstalling replaces a modified framework file and leaves no staging litter' {
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    printf '\n# drift\n' >>"$prefix/share/nlz-cli/lib/nlz/cli.sh"

    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    [[ $output == *"reinstalling version $version"* ]]
    run grep -q 'drift' -- "$prefix/share/nlz-cli/lib/nlz/cli.sh"
    [[ $status == 1 ]]
    [[ -z $(find "$prefix" -maxdepth 1 -name '.nlz-cli-*' -print -quit) ]]
    [[ $(jq -r '.files | length' -- "$prefix/share/nlz-cli/install-manifest.json") -gt 40 ]]
}

@test 'upgrades an installed older release in place' {
    # Build a genuine previous release: the current tree, reported as 0.9.0.
    local previous="$BATS_TEST_TMPDIR/previous"
    local previous_version=0.9.0
    mkdir -p -- "$previous"
    (cd -- "$root" && tar --exclude=.git --create --file - .) | tar -x -C "$previous"
    printf '%s\n' "$previous_version" >"$previous/VERSION"
    jq '.version = "0.9.0"' -- "$previous/application.json" >"$previous/application.json.new"
    mv -- "$previous/application.json.new" "$previous/application.json"

    run bash "$previous/scripts/install.sh" --prefix "$prefix"
    [[ $status == 0 ]]
    [[ $("$prefix/bin/nlz" --version) == "$previous_version" ]]
    # State and configuration live outside the prefix and must survive.
    mkdir -p -- "$XDG_CONFIG_HOME/nlz" "$XDG_STATE_HOME/nlz/runs"
    printf 'theme = "custom"\n' >"$XDG_CONFIG_HOME/nlz/settings.toml"
    printf 'keep\n' >"$XDG_STATE_HOME/nlz/runs/marker"

    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    [[ $output == *"upgrading $previous_version -> $version"* ]]
    [[ $("$prefix/bin/nlz" --version) == "$version" ]]
    [[ $(<"$XDG_CONFIG_HOME/nlz/settings.toml") == 'theme = "custom"' ]]
    [[ $(<"$XDG_STATE_HOME/nlz/runs/marker") == keep ]]
    [[ $(jq -r '.framework_version' -- "$prefix/share/nlz-cli/install-manifest.json") == "$version" ]]
    [[ -z $(find "$prefix" -maxdepth 1 -name '.nlz-cli-*' -print -quit) ]]
}

@test 'installing and upgrading leave an installed user application untouched' {
    # A user application is data outside the framework prefix, with the same
    # shape as the bundled example, and the installer must not touch it.
    local app="$XDG_DATA_HOME/demo-app"
    mkdir -p -- "$app/tasks.d" "$app/bin"
    printf 'user task body\n' >"$app/tasks.d/demo.sh"
    printf 'user launcher\n' >"$app/bin/demo"
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    [[ $(<"$app/tasks.d/demo.sh") == 'user task body' ]]
    [[ $(<"$app/bin/demo") == 'user launcher' ]]
    [[ $(find "$app" -type f | wc -l) -eq 2 ]]
}

@test 'a changed payload file is repaired from the source tree' {
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    printf 'broken\n' >"$prefix/share/nlz-cli/application.json"
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    run jq -e '.id == "nlz"' -- "$prefix/share/nlz-cli/application.json"
    [[ $status == 0 ]]
}

@test 'a prefix that resolves to the filesystem root is refused' {
    run --separate-stderr install_nlz --prefix /usr/local/../..
    [[ $status == 2 ]]
    [[ $stderr == *'filesystem root'* ]]
}

@test 'a prefix below /bin is refused after path normalisation' {
    run --separate-stderr install_nlz --prefix /usr/bin/..
    [[ $status == 2 ]]
    [[ $stderr == *'refusing to install into /usr'* ]]
}

@test 'a symlinked share directory is refused instead of being replaced' {
    local outside="$BATS_TEST_TMPDIR/outside"
    mkdir -p -- "$outside" "$prefix"
    printf 'sentinel\n' >"$outside/SENTINEL"
    ln -s "$outside" "$prefix/share"
    run --separate-stderr install_nlz --prefix "$prefix"
    [[ $status == 73 ]]
    [[ $stderr == *'is a symbolic link'* ]]
    [[ -f $outside/SENTINEL ]]
    [[ ! -e $outside/nlz-cli ]]
}

@test 'installed directories are private enough to be replaced safely' {
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    [[ $(stat -c %a -- "$prefix") == 755 ]]
    [[ $(stat -c %a -- "$prefix/bin") == 755 ]]
    [[ $(stat -c %a -- "$prefix/share") == 755 ]]
    [[ $(stat -c %a -- "$prefix/share/nlz-cli") == 755 ]]
    [[ $(stat -c %a -- "$prefix/share/nlz-cli/install-manifest.json") == 644 ]]
}

@test 'a group-writable prefix is refused' {
    mkdir -p -- "$prefix"
    chmod 0775 -- "$prefix"
    run --separate-stderr install_nlz --prefix "$prefix"
    [[ $status == 77 ]]
    [[ $stderr == *'writable by others'* ]]
}

@test 'a failed verification restores the previous tree' {
    local previous="$BATS_TEST_TMPDIR/previous"
    mkdir -p -- "$previous"
    (cd -- "$root" && tar --exclude=.git --create --file - .) | tar -x -C "$previous"
    run bash "$previous/scripts/install.sh" --prefix "$prefix"
    [[ $status == 0 ]]
    local before
    before=$(nlz_install_read_version "$prefix")

    # Upgrade from a broken source whose executable reports the wrong version.
    printf '0.0.1\n' >"$previous/VERSION"
    jq '.version = "0.0.1"' -- "$previous/application.json" >"$previous/application.json.new"
    mv -- "$previous/application.json.new" "$previous/application.json"
    printf '#!/usr/bin/env bash\necho 9.9.9\n' >"$previous/bin/nlz"

    run --separate-stderr bash "$previous/scripts/install.sh" --prefix "$prefix"
    [[ $status == 74 ]]
    [[ $stderr == *'reports a different version'* ]]
    [[ $(nlz_install_read_version "$prefix") == "$before" ]]
    [[ -f $prefix/share/nlz-cli/install-manifest.json ]]
    [[ -z $(find "$prefix" -maxdepth 1 -name '.nlz-cli-*' -print -quit) ]]
}

@test 'no temporary directory is left in TMPDIR' {
    local tmp="$BATS_TEST_TMPDIR/tmpdir"
    mkdir -p -- "$tmp"
    run env TMPDIR="$tmp" bash "$root/scripts/install.sh" --prefix "$prefix"
    [[ $status == 0 ]]
    run env TMPDIR="$tmp" bash "$root/scripts/uninstall.sh" --prefix "$prefix"
    [[ $status == 0 ]]
    [[ -z $(find "$tmp" -mindepth 1 -print -quit) ]]
}

@test 'a foreign tree without a manifest is refused and left untouched' {
    mkdir -p -- "$prefix/share/nlz-cli/lib"
    printf 'user data\n' >"$prefix/share/nlz-cli/lib/keep"
    run --separate-stderr install_nlz --prefix "$prefix"
    [[ $status == 73 ]]
    [[ $stderr == *'no installation manifest'* ]]
    [[ $(<"$prefix/share/nlz-cli/lib/keep") == 'user data' ]]
    [[ ! -e $prefix/bin/nlz ]]
}

@test 'an existing manifest for a newer framework API is refused' {
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    local manifest="$prefix/share/nlz-cli/install-manifest.json"
    jq '.framework_api = 2' -- "$manifest" >"$manifest.new"
    mv -- "$manifest.new" "$manifest"

    run --separate-stderr install_nlz --prefix "$prefix"
    [[ $status == 78 ]]
    [[ $stderr == *'requires API 2'* ]]
    [[ $(jq -r '.framework_api' -- "$manifest") == 2 ]]
}

@test 'the user scope honours an absolute XDG data directory' {
    run install_nlz --user
    [[ $status == 0 ]]
    [[ $output == *"into $BATS_TEST_TMPDIR"* ]]
    [[ -x $BATS_TEST_TMPDIR/bin/nlz ]]
    [[ -f $BATS_TEST_TMPDIR/share/nlz-cli/install-manifest.json ]]
    [[ $(jq -r '.scope' -- "$BATS_TEST_TMPDIR/share/nlz-cli/install-manifest.json") == user ]]
}

@test 'a relative XDG data directory falls back to the home prefix' {
    run env XDG_DATA_HOME=relative/path bash "$root/scripts/install.sh" --user
    [[ $status == 0 ]]
    [[ -x $HOME/.local/bin/nlz ]]
    [[ -f $HOME/.local/share/nlz-cli/install-manifest.json ]]
}

@test 'the installer never writes outside the prefix' {
    run install_nlz --prefix "$prefix"
    [[ $status == 0 ]]
    [[ -z $(find "$HOME" -mindepth 1 -print -quit) ]]
    [[ ! -e relative/path ]]
    [[ ! -e $XDG_STATE_HOME ]]
    [[ ! -e $XDG_CONFIG_HOME ]]
}

@test 'usage and scope errors are rejected with documented codes' {
    run --separate-stderr install_nlz
    [[ $status == 2 ]]
    run --separate-stderr install_nlz --user --system
    [[ $status == 2 ]]
    run --separate-stderr install_nlz --prefix "$prefix" --user
    [[ $status == 2 ]]
    run --separate-stderr install_nlz --unknown
    [[ $status == 2 ]]
    run --separate-stderr install_nlz --prefix relative/dir
    [[ $status == 2 ]]
    run --separate-stderr install_nlz --prefix /
    [[ $status == 2 ]]
    [[ ! -e $prefix ]]
}

@test 'a system installation without root is refused' {
    if ((EUID == 0)); then
        skip 'running as root'
    fi
    run --separate-stderr install_nlz --system
    [[ $status == 77 ]]
    [[ $stderr == *'requires root'* ]]
}

@test 'help is printed without touching the filesystem' {
    run install_nlz --help
    [[ $status == 0 ]]
    [[ $output == *'Usage: scripts/install.sh'* ]]
    run install_nlz -h
    [[ $status == 0 ]]
    [[ ! -e $prefix ]]
}
