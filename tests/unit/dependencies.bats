#!/usr/bin/env bats

# shellcheck disable=SC1091 # Bats resolves the unit under test at runtime.
source -- "$BATS_TEST_DIRNAME/../../lib/nlz/dependencies.sh"

@test 'dependency versions compare numerically with an optional patch' {
    _nlz_version_at_least 'jq-1.6' 1 6 0
    _nlz_version_at_least 'find (GNU findutils) 4.10.0' 4 8 0
    _nlz_version_at_least 'gum version 0.14.5' 0 14 5
    run _nlz_version_at_least 'gum version 0.14.4' 0 14 5
    [[ $status == 1 ]]
    run _nlz_version_at_least 'jq-1.6' 1 6 1
    [[ $status == 1 ]]
    run _nlz_version_at_least 'not a version' 1 0 0
    [[ $status == 1 ]]
}
