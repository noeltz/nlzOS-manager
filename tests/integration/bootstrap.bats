#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    export HOME="$BATS_TEST_TMPDIR/Home With Spaces"
    unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_RUNTIME_DIR
    bare_bin="$BATS_TEST_TMPDIR/Bare Bin"
    mkdir -- "$bare_bin"
    ln -s -- "$(command -v bash)" "$bare_bin/bash"
    ln -s -- "$(command -v readlink)" "$bare_bin/readlink"
}

@test 'help and version work without jq or either interactive tool' {
    run env "PATH=$bare_bin" "$root/bin/nlz" --help
    [[ $status == 0 && $output == *'Usage: nlz'* ]]
    run env "PATH=$bare_bin" "$root/bin/nlz" --version
    [[ $status == 0 && $output == "$(<"$root/VERSION")" ]]
}

@test 'no arguments list tasks and usage without prompting when no terminal is available' {
    run "$root/bin/nlz" </dev/null
    [[ $status == 0 && $output == *'nlz run ID'* ]]
}

@test 'invalid commands and extra arguments fail with usage on stderr' {
    run --separate-stderr "$root/bin/nlz" unknown
    [[ $status == 2 && -z $output && $stderr == *'unknown command or option'* ]]
    run --separate-stderr "$root/bin/nlz" doctor --typo
    [[ $status == 2 && -z $output && $stderr == *'unknown option'* ]]
}

@test 'a PATH symlink can reach a checkout with spaces from a different directory' {
    local checkout="$BATS_TEST_TMPDIR/Framework Checkout"
    mkdir -- "$checkout"
    cp -R -- "$root/bin" "$root/lib" "$root/VERSION" "$checkout/"
    ln -s -- "$checkout/bin/nlz" "$bare_bin/nlz"
    cd -- "$BATS_TEST_TMPDIR"
    run env "PATH=$bare_bin" nlz --version
    [[ $status == 0 && $output == "$(<"$root/VERSION")" ]]
}

@test 'doctor reports required and optional missing tools without creating state' {
    run --separate-stderr env "PATH=$bare_bin" "$root/bin/nlz" doctor
    [[ $status == 69 && $stderr == *'resolve the required dependency'* ]]
    [[ $output == *'jq: missing'* && $output == *'Gum: missing'* && $output == *'fzf: missing'* ]]
    [[ ! -e $HOME ]]
}

@test 'doctor succeeds without optional interactive tools' {
    local executable
    for executable in find jq setsid sed grep realpath; do
        ln -s -- "$(command -v "$executable")" "$bare_bin/$executable"
    done
    run --separate-stderr env "PATH=$bare_bin" "$root/bin/nlz" doctor
    [[ $status == 0 && -z $stderr ]]
    [[ $output == *'jq: OK'* && $output == *'Gum: missing'* && $output == *'fzf: missing'* ]]
    [[ ! -e $HOME ]]
}
