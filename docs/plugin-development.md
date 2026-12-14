# Task discovery, validation, and execution

A task is a Bash file with a versioned comment header and a `run_task` function. See [PLAN.md §12](../PLAN.md#12-plugin-architecture) for the header, defaults, and task-ID rules. The ID in the header is authoritative; filenames are only used to select `.sh` candidates. A task declaring `DRY_RUN: yes` must also declare `plan_task`.

```bash
./bin/nlz tasks
./bin/nlz tasks --json
./bin/nlz task show example.task
./bin/nlz task validate ./path/to/example.sh
./bin/nlz doctor --json
```

Discovery is non-recursive and looks in the application's `tasks_directory`, `/etc/APP_ID/tasks.d`, and `${XDG_DATA_HOME:-$HOME/.local/share}/APP_ID/tasks.d` (if user plugins are enabled). It checks ownership and write permissions before inspecting a file. Symlinks are refused by default. When explicitly enabled for discovery, a task symlink must still resolve inside its registry directory, and ownership and mode checks still apply.

A listing is ordered by metadata order, category, then task ID. Duplicate valid definitions are all unavailable, as are tasks with an unsupported API or missing dependency. Invalid or unsafe entries are excluded; `doctor` reports discovery diagnostics and paths. Public `tasks --json` and `task show --json` omit filesystem paths.

Discovery and `task validate` do not source plugins. Bash syntax and conventional hook declarations are checked statically; this is neither proof of hook behavior nor a security audit. At execution time the worker rechecks filesystem trust, then loads the plugin and verifies the hooks. Plugins are trusted code, not sandboxed code.

## Try a local read-only task

Put this in `${XDG_DATA_HOME:-$HOME/.local/share}/nlz/tasks.d/hello.sh`. The file and its directory must not be group- or world-writable. The script does not need its executable bit.

```bash
#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: example.task
# TITLE: Say hello
# DESC: Greet the supplied name without changing the system.
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# END-METADATA
run_task() {
    printf 'Hello, %s.\n' "${1:-nlzOS}"
    task_result_json '{"greeted":true}'
}
```

Run `./bin/nlz run example.task --plain -- 'First Last'` to display task output, or use `--json` for one structured result. The `--` separates framework flags from arguments forwarded to the optional `validate_task` hook and then `run_task`. Do not do operational work at the top level, and return a status rather than calling `exit`.

## Execution policy

- A modifying task requires confirmation or `--yes`. A destructive task requires typing its exact ID at the terminal; automation must pass both `--yes` and `--acknowledge-risk ID`.
- `DRY_RUN: yes` requires a `plan_task` hook. `--dry-run` passes the same arguments through validation and then planning, never calls `run_task`, and disables framework-provided elevation. Keep both hooks free of operational side effects.
- `SUDO: yes` allows `task_sudo COMMAND [ARGS...]` after approval and preflight. The worker never prompts for sudo credentials. The command's status is preserved; preflight does not authorize every command. This restriction is a framework contract, not a way to sandbox trusted Bash.
- Use `task_cancelled` for cooperative cleanup. Do not daemonize or deliberately leave the managed session. Cancellation after invoking `task_sudo` is reported as unconfirmed because the framework cannot prove privileged descendants stopped.
- `INTERACTIVE: yes` gives `run_task` a foreground PTY with `task_confirm`, `task_input`, `task_secret`, and `task_choose`. The caller's stdin, stdout, and stderr must be the same controlling terminal and util-linux `script` must be available. Interactive tasks refuse JSON and non-interactive execution; supported dry-run plans still run without a terminal. Interaction functions return 101 outside the foreground worker. `task_secret` disables echo and does not persist the entered value; task code must also avoid printing or logging secrets. Prompts are not recorded, but ordinary stdout/stderr are saved in private raw logs.
