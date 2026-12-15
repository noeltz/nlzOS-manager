#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    export PATH="$root/.git/nlz-dev-tools/usr/bin:$PATH"
    export HOME="$BATS_TEST_TMPDIR/Home"
    export XDG_DATA_HOME="$BATS_TEST_TMPDIR/Data" XDG_STATE_HOME="$BATS_TEST_TMPDIR/State"
    export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/Cache" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/Config"
    unset XDG_RUNTIME_DIR
    mkdir -p -- "$HOME"
    version=$(<"$root/VERSION")
    top="nlz-cli-v$version"
    out="$BATS_TEST_TMPDIR/dist"
    archive="$out/$top.tar.gz"
}

release() {
    bash "$root/scripts/release.sh" "$@"
}

build_worktree_archive() {
    release --worktree --output "$out" >/dev/null
    [[ -f $archive && -f $archive.sha256 ]]
}

@test 'builds a worktree archive with a checksum' {
    run release --worktree --output "$out"
    [[ $status == 0 ]]
    [[ $output == *"built $archive"* ]]
    [[ -f $archive ]]
    [[ -f $archive.sha256 ]]
    [[ $(awk '{ print $2 }' "$archive.sha256") == "$top.tar.gz" ]]

    local listing
    listing=$(tar -tzf "$archive")
    [[ $listing == *"$top/VERSION"* ]]
    [[ $listing == *"$top/application.json"* ]]
    [[ $listing == *"$top/CHANGELOG.md"* ]]
    [[ $listing == *"$top/lib/nlz/bootstrap.sh"* ]]
    [[ $listing == *"$top/scripts/install.sh"* ]]
    run grep -q -- "$top/.git/" <<<"$listing"
    [[ $status == 1 ]]
    [[ $(tar -xzOf "$archive" "$top/VERSION") == "$version" ]]
}

@test 'verifies an archive against its checksum' {
    build_worktree_archive
    run release --check "$archive"
    [[ $status == 0 ]]
    [[ $output == *"verified $archive"* ]]
}

@test 'a tampered archive fails verification' {
    build_worktree_archive
    cp -- "$archive" "$out/$top.copy.tar.gz"
    printf 'tampered\n' >>"$out/$top.copy.tar.gz"
    cp -- "$archive.sha256" "$out/$top.copy.tar.gz.sha256"
    sed -i "s|$top.tar.gz|$top.copy.tar.gz|" -- "$out/$top.copy.tar.gz.sha256"

    run --separate-stderr release --check "$out/$top.copy.tar.gz"
    [[ $status == 74 ]]
    [[ $stderr == *'does not match its checksum'* ]]
}

@test 'a missing checksum file is reported' {
    build_worktree_archive
    rm -f -- "$archive.sha256"
    run --separate-stderr release --check "$archive"
    [[ $status == 66 ]]
    [[ $stderr == *'no checksum file'* ]]
}

@test 'a version that disagrees with VERSION is refused' {
    run --separate-stderr release --version 9.9.9 --worktree --output "$out"
    [[ $status == 65 ]]
    [[ $stderr == *"VERSION says $version"* ]]
    [[ ! -f "$out/nlz-cli-v9.9.9.tar.gz" ]]
}

@test 'a release without a changelog entry is refused' {
    local clone="$BATS_TEST_TMPDIR/clone"
    git clone --quiet --no-hardlinks --depth 1 "file://$root" "$clone"
    cp -- "$root/scripts/release.sh" "$root/scripts/install-lib.sh" "$clone/scripts/"
    cp -- "$root/CHANGELOG.md" "$clone/"
    printf '2.0.0\n' >"$clone/VERSION"
    jq '.version = "2.0.0"' -- "$clone/application.json" >"$clone/application.json.new"
    mv -- "$clone/application.json.new" "$clone/application.json"
    run --separate-stderr bash "$clone/scripts/release.sh" --worktree --output "$out"
    [[ $status == 65 ]]
    [[ $stderr == *'CHANGELOG.md has no section for 2.0.0'* ]]
}

@test 'an uncommitted worktree is refused without --worktree' {
    if [[ -z $(git -C "$root" status --porcelain) ]]; then
        skip 'the repository is clean'
    fi
    run --separate-stderr release --output "$out"
    [[ $status == 1 ]]
    [[ $stderr == *'uncommitted changes'* ]]
}

@test 'the release archive installs and uninstalls on its own' {
    build_worktree_archive
    local unpack="$BATS_TEST_TMPDIR/unpack"
    local prefix="$BATS_TEST_TMPDIR/prefix"
    mkdir -p -- "$unpack"
    tar -xzf "$archive" -C "$unpack"

    run bash "$unpack/$top/scripts/install.sh" --prefix "$prefix"
    [[ $status == 0 ]]
    run --separate-stderr bash -c 'cd / && "$1" --version' bash "$prefix/bin/nlz"
    [[ $status == 0 ]]
    [[ $output == "$version" ]]

    run --separate-stderr bash -c 'cd / && "$1" --help' bash "$prefix/bin/nlz"
    [[ $status == 0 ]]

    run bash "$unpack/$top/scripts/uninstall.sh" --prefix "$prefix"
    [[ $status == 0 ]]
    [[ ! -e $prefix/share/nlz-cli ]]
}

@test 'an archive of an older version verifies without the checkout version' {
    local older="$BATS_TEST_TMPDIR/older"
    mkdir -p -- "$older/nlz-cli-v0.8.0/lib/nlz"
    printf '0.8.0\n' >"$older/nlz-cli-v0.8.0/VERSION"
    printf '{"version":"0.8.0"}\n' >"$older/nlz-cli-v0.8.0/application.json"
    printf '# Changelog\n' >"$older/nlz-cli-v0.8.0/CHANGELOG.md"
    printf '#!/usr/bin/env bash\n' >"$older/nlz-cli-v0.8.0/lib/nlz/bootstrap.sh"
    mkdir -p -- "$older/nlz-cli-v0.8.0/scripts"
    printf '#!/usr/bin/env bash\n' >"$older/nlz-cli-v0.8.0/scripts/install.sh"
    tar -czf "$older/nlz-cli-v0.8.0.tar.gz" -C "$older" nlz-cli-v0.8.0
    (cd "$older" && sha256sum nlz-cli-v0.8.0.tar.gz >nlz-cli-v0.8.0.tar.gz.sha256)

    run --separate-stderr release --check "$older/nlz-cli-v0.8.0.tar.gz"
    [[ $status == 0 ]]
    [[ $output == *'verified'* ]]
}

@test 'an archive member that escapes the top-level directory is refused' {
    local bad="$BATS_TEST_TMPDIR/bad"
    mkdir -p -- "$bad/nlz-cli-v1.0.0/lib/nlz" "$bad/evil"
    printf '1.0.0\n' >"$bad/nlz-cli-v1.0.0/VERSION"
    printf '{"version":"1.0.0"}\n' >"$bad/nlz-cli-v1.0.0/application.json"
    printf '# Changelog\n' >"$bad/nlz-cli-v1.0.0/CHANGELOG.md"
    printf '#!/usr/bin/env bash\n' >"$bad/nlz-cli-v1.0.0/lib/nlz/bootstrap.sh"
    mkdir -p -- "$bad/nlz-cli-v1.0.0/scripts"
    printf '#!/usr/bin/env bash\n' >"$bad/nlz-cli-v1.0.0/scripts/install.sh"
    printf 'payload\n' >"$bad/evil/payload"
    tar -czf "$bad/nlz-cli-v1.0.0.tar.gz" -C "$bad" nlz-cli-v1.0.0 evil/payload
    (cd "$bad" && sha256sum nlz-cli-v1.0.0.tar.gz >nlz-cli-v1.0.0.tar.gz.sha256)

    run --separate-stderr release --check "$bad/nlz-cli-v1.0.0.tar.gz"
    [[ $status == 65 ]]
    [[ $stderr == *'escapes nlz-cli-v1.0.0/'* ]]
}

@test 'an archive member inside a dot git directory is refused' {
    local bad="$BATS_TEST_TMPDIR/dotgit"
    mkdir -p -- "$bad/nlz-cli-v1.0.0/lib/nlz" "$bad/nlz-cli-v1.0.0/scripts" "$bad/nlz-cli-v1.0.0/sub/.git"
    printf '1.0.0\n' >"$bad/nlz-cli-v1.0.0/VERSION"
    printf '{"version":"1.0.0"}\n' >"$bad/nlz-cli-v1.0.0/application.json"
    printf '# Changelog\n' >"$bad/nlz-cli-v1.0.0/CHANGELOG.md"
    printf '#!/usr/bin/env bash\n' >"$bad/nlz-cli-v1.0.0/lib/nlz/bootstrap.sh"
    printf '#!/usr/bin/env bash\n' >"$bad/nlz-cli-v1.0.0/scripts/install.sh"
    printf 'ref: refs/heads/main\n' >"$bad/nlz-cli-v1.0.0/sub/.git/HEAD"
    tar -czf "$bad/nlz-cli-v1.0.0.tar.gz" -C "$bad" nlz-cli-v1.0.0
    (cd "$bad" && sha256sum nlz-cli-v1.0.0.tar.gz >nlz-cli-v1.0.0.tar.gz.sha256)

    run --separate-stderr release --check "$bad/nlz-cli-v1.0.0.tar.gz"
    [[ $status == 65 ]]
    [[ $stderr == *'.git'* ]]
}

@test 'a failed build leaves no archive under the final name' {
    local output="$BATS_TEST_TMPDIR/failout"
    cp -a -- "$root" "$output-src"
    printf '0.0.1\n' >"$output-src/VERSION"
    run --separate-stderr bash "$output-src/scripts/release.sh" --worktree --output "$output"
    [[ $status == 65 ]]
    [[ -z $(find "$output" -name 'nlz-cli-*' -print -quit 2>/dev/null) ]]
}

@test 'help documents the available modes' {
    run release --help
    [[ $status == 0 ]]
    [[ $output == *'--worktree'* ]]
    [[ $output == *'--check ARCHIVE'* ]]
}

# TEMPORARY: dump the failing state so CI logs are diagnosable.
teardown() {
    if [[ ${BATS_TEST_COMPLETED:-0} == 1 ]]; then
        return 0
    fi
    printf '\n--- DIAG %s\nstatus=%s\noutput=<<%s>>\nrun: %s\n---\n' \
        "$BATS_TEST_NAME" "${status-}" "${output-}" "${BATS_RUN_COMMAND-}" >&3
}
