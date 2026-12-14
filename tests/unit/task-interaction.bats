#!/usr/bin/env bats

setup() {
    export NLZ_TEST_INTERACTION="$BATS_TEST_DIRNAME/../../lib/nlz/task-interaction.sh"
    export NLZ_TEST_FIXTURE="$BATS_TEST_TMPDIR/prompt.sh"
}

@test 'foreground task prompts use the controlling PTY without logging secrets' {
    command -v script >/dev/null || skip 'util-linux script is required'
    cat >"$NLZ_TEST_FIXTURE" <<'EOF'
source "$NLZ_TEST_INTERACTION"
_NLZ_TASK_FOREGROUND=1 NLZ_NON_INTERACTIVE=0
before=$(stty -g)
secret=$(task_secret 'Password:')
[[ $secret == sentinel-secret && $(stty -g) == "$before" ]]
printf 'accepted\n'
EOF
    # Delay input so the PTY is in no-echo mode before the secret arrives.
    # shellcheck disable=SC2016
    run bash -c '(sleep 1; printf "sentinel-secret\n") | script -qec '\''/bin/bash "$NLZ_TEST_FIXTURE"'\'' /dev/null'
    [[ $status == 0 && $output == *accepted* && $output != *sentinel-secret* ]]
}

@test 'background prompts return 101 without consuming standard input' {
    # shellcheck source=/dev/null
    source "$NLZ_TEST_INTERACTION"
    local value rc=0
    {
        task_secret Password || rc=$?
        IFS= read -r value
    } <<<retained
    [[ $rc == 101 && $value == retained ]]
}
