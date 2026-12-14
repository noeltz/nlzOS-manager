#!/usr/bin/env bats

setup() {
    bats_require_minimum_version 1.5.0
    source -- "$BATS_TEST_DIRNAME/../../lib/nlz/security.sh"
    fixture=$(realpath -e -- "$BATS_TEST_TMPDIR")
    tasks="$fixture/with spaces/tasks.d"
    task="$tasks/example.sh"
    umask 022
    mkdir -p -- "$tasks"
    printf 'exit 9\n' >"$task"
}

@test 'trusted entries return canonical paths without executing plugin code' {
    run _nlz_plugin_dir_check "$tasks/./" user
    [[ $status == 0 && $output == "$tasks" ]]
    cd -- "$tasks"
    run _nlz_plugin_file_check ./example.sh . app false
    [[ $status == 0 && $output == "$task" ]]
}

@test 'system origin requires root ownership and user origin requires EUID' {
    run _nlz_plugin_dir_check / system false
    [[ $status == 0 && $output == / ]]
    run _nlz_plugin_file_check "$task" "$tasks" system false
    if ((EUID == 0)); then
        [[ $status == 0 && $output == "$task" ]]
    else
        [[ $status == 77 && $output == *'untrusted owner'* ]]
        run _nlz_plugin_dir_check / user false
        [[ $status == 77 && $output == *'untrusted owner'* ]]
    fi
}

@test 'writable task directories and task files are always unsafe' {
    chmod 0664 -- "$task"
    run _nlz_plugin_file_check "$task" "$tasks" user false
    [[ $status == 77 && $output == *'group/world writable'* ]]
    chmod 0644 -- "$task"
    chmod 1777 -- "$tasks"
    run _nlz_plugin_dir_check "$tasks" user false
    [[ $status == 77 && $output == *'group/world writable'* ]]
}

@test 'writable ancestor is unsafe unless sticky and entered through a trusted non-link' {
    chmod 0777 -- "$fixture/with spaces"
    run _nlz_plugin_file_check "$task" "$tasks" app false
    [[ $status == 77 && $output == *'group/world writable'* ]]
    chmod 1777 -- "$fixture/with spaces"
    run _nlz_plugin_file_check "$task" "$tasks" app false
    [[ $status == 0 && $output == "$task" ]]
    ln -s -- tasks.d "$fixture/with spaces/alias"
    run _nlz_plugin_dir_check "$fixture/with spaces/alias" app true
    [[ $status == 77 && $output == *'symlink not allowed here'* ]]
}

@test 'directory and task symlinks are refused by default and resolved on opt-in' {
    ln -s -- 'with spaces/tasks.d' "$fixture/alias"
    ln -s -- example.sh "$tasks/link.sh"
    run _nlz_plugin_dir_check "$fixture/alias/" user
    [[ $status == 77 && $output == *'symlink not allowed here'* ]]
    run _nlz_plugin_file_check "$tasks/link.sh" "$tasks" user
    [[ $status == 77 && $output == *'symlink not allowed here'* ]]
    run _nlz_plugin_dir_check "$fixture/alias/" user true
    [[ $status == 0 && $output == "$tasks" ]]
    run _nlz_plugin_file_check "$fixture/alias/link.sh" "$fixture/alias" user true
    [[ $status == 0 && $output == "$task" ]]
}

@test 'opt-in symlinks require containment and trusted paths on both sides' {
    outside="$fixture/with spaces/tasks.d-other"
    mkdir -- "$outside"
    touch -- "$outside/other.sh"
    ln -s -- ../tasks.d-other/other.sh "$tasks/link.sh"
    run _nlz_plugin_file_check "$tasks/link.sh" "$tasks" user true
    [[ $status == 77 && $output == *'target outside registry directory'* ]]
    run _nlz_plugin_file_check "$outside/other.sh" "$tasks" user true
    [[ $status == 77 && $output == *'not a direct registry entry'* ]]
    ln -s -- "$task" "$outside/back.sh"
    ln -s -- ../tasks.d-other/back.sh "$tasks/through.sh"
    run _nlz_plugin_file_check "$tasks/through.sh" "$tasks" user true
    [[ $status == 0 && $output == "$task" ]]
    chmod 0777 -- "$outside"
    run _nlz_plugin_file_check "$tasks/through.sh" "$tasks" user true
    [[ $status == 77 && $output == *'group/world writable'* ]]
}

@test 'containment remains case-sensitive with nocasematch enabled' {
    outside="${tasks%/*}/TASKS.D"
    mkdir -- "$outside"
    touch -- "$outside/example.sh"
    ln -s -- ../TASKS.D/example.sh "$tasks/link.sh"
    shopt -s nocasematch
    run _nlz_plugin_file_check "$tasks/link.sh" "$tasks" app true
    [[ $status == 77 && $output == *'target outside registry directory'* ]]
    run _nlz_plugin_file_check "$outside/example.sh" "$tasks" app true
    [[ $status == 77 && $output == *'not a direct registry entry'* ]]
}

@test 'a caller-supplied verified directory cannot widen a file check' {
    mkdir -- "$tasks/nested"
    touch -- "$tasks/nested/entry.sh"
    # The parent spelling must match exactly; a deeper entry is still refused.
    run _nlz_plugin_file_check "$tasks/nested/entry.sh" "$tasks" user false "$tasks"
    [[ $status == 77 && $output == *'not a direct registry entry'* ]]
    run _nlz_plugin_file_check "$tasks/nested/entry.sh" "$tasks" user true "$tasks"
    [[ $status == 77 && $output == *'not a direct registry entry'* ]]
    # A knowledge hint for another directory is ignored, not trusted.
    run _nlz_plugin_file_check "$tasks/nested/entry.sh" "$tasks/nested" user false "$tasks"
    [[ $status == 0 && $output == "$tasks/nested/entry.sh" ]]
}

@test 'missing entries, non-regular files and cyclic links fail closed' {
    mkfifo -- "$tasks/pipe.sh"
    ln -s -- cycle.sh "$tasks/cycle.sh"
    run _nlz_plugin_file_check "$tasks/pipe.sh" "$tasks" user false
    [[ $status == 77 && $output == *'not a regular file'* ]]
    run _nlz_plugin_file_check "$tasks/missing.sh" "$tasks" user true
    [[ $status == 77 && $output == *'cannot inspect entry'* ]]
    run _nlz_plugin_file_check "$tasks/cycle.sh" "$tasks" user true
    [[ $status == 77 && $output == *'cannot resolve symlink'* ]]
}

@test 'a canonical newline suffix cannot be lost to command substitution' {
    touch -- "$task"$'\n'
    ln -s -- "$task"$'\n' "$tasks/link.sh"
    run _nlz_plugin_file_check "$tasks/link.sh" "$tasks" user true
    [[ $status == 77 && $output == *'canonical path ends in a newline'* ]]
}

@test 'rejection sends one escaped diagnostic to stderr and nothing to stdout' {
    bad="$tasks/"$'oops\n\033[31m.sh'
    run --separate-stderr _nlz_plugin_file_check "$bad" "$tasks" user false
    [[ $status == 77 && -z $output && ${#stderr_lines[@]} -eq 1 ]]
    [[ $stderr == *'\n'* && $stderr != *$'\033'* ]]
}
