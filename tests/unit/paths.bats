#!/usr/bin/env bats

setup() {
    source -- "$BATS_TEST_DIRNAME/../../lib/nlz/constants.sh"
    source -- "$BATS_TEST_DIRNAME/../../lib/nlz/paths.sh"
    export HOME="$BATS_TEST_TMPDIR/Home With Spaces"
    unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_RUNTIME_DIR
}

@test 'unset, empty and relative XDG paths use HOME defaults without creating directories' {
    export XDG_CONFIG_HOME=relative XDG_DATA_HOME=
    [[ $(_nlz_path nlz config) == "$HOME/.config/nlz" ]]
    [[ $(_nlz_path nlz data) == "$HOME/.local/share/nlz/tasks.d" ]]
    [[ $(_nlz_path nlz state) == "$HOME/.local/state/nlz" ]]
    [[ $(_nlz_path nlz cache) == "$HOME/.cache/nlz" ]]
    [[ ! -e $HOME ]]
}

@test 'absolute XDG paths preserve spaces and runtime requires an absolute base' {
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/Custom Config/"
    export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/My Runtime"
    [[ $(_nlz_path my-app config) == "$BATS_TEST_TMPDIR/Custom Config/my-app" ]]
    [[ $(_nlz_path my-app runtime) == "$XDG_RUNTIME_DIR/my-app" ]]
    [[ $(_nlz_path my-app system-config) == /etc/my-app/config.json ]]
    export XDG_RUNTIME_DIR=relative
    run _nlz_path my-app runtime
    [[ $status == 69 && -z $output ]]
}

@test 'invalid app IDs and relative HOME cannot produce a path' {
    run _nlz_path ../nlz config
    [[ $status == 2 && -z $output ]]
    export HOME=relative
    run _nlz_path nlz state
    [[ $status == 69 && -z $output ]]
}
