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

Discovery and `task validate` do not source plugins. Bash syntax and conventional hook declarations are checked statically; this is neither proof of hook behavior nor a security audit. Hook detection is textual, so a task whose `run_task` appears only inside a heredoc or string passes validation and then fails when the worker loads it. The listing is a hint, not a guarantee: the worker rechecks trust and hooks before it runs anything. At execution time the worker rechecks filesystem trust, then loads the plugin and verifies the hooks. Plugins are trusted code, not sandboxed code.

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

## Public task API

The worker loads these functions before it calls the hooks. They are the supported interface; everything prefixed with `_nlz_` is internal and may change without notice. All of them are safe in both `run_task` and `plan_task` unless stated otherwise.

### Output and structured results

| Function                          | Purpose                                                                                          |
| --------------------------------- | ------------------------------------------------------------------------------------------------ |
| `task_debug TEXT`                 | Record a debug event. Hidden unless the run's log level is `debug`.                              |
| `task_info TEXT`                  | Record an informational event.                                                                   |
| `task_success TEXT`               | Record a success event.                                                                          |
| `task_warn TEXT`                  | Record a warning event.                                                                          |
| `task_error TEXT`                 | Record an error event. A return status is still yours to choose.                                  |
| `task_result_json JSON`           | Publish one JSON object, at most 1 MiB, as the run's `data`. Malformed input returns 65.          |

`task_*` messaging writes to the run's event log, not directly to the terminal. A message is a single argument; it is not a `printf` format. Interactive prompts are the exception: they print to the controlling terminal and are never recorded.

```bash
run_task() {
    task_stage 'Collecting package lists'
    task_info 'Reading repository metadata'
    task_result_json '{"updated":3}'
}
```

### Commands and dependencies

| Function                          | Purpose                                                                                          |
| --------------------------------- | ------------------------------------------------------------------------------------------------ |
| `task_exec COMMAND [ARGS...]`     | Run a command, record the exit event, and return its status unchanged.                            |
| `task_require NAME...`            | Return 69 when any command is not on `PATH`. Prefer this to hand-written `command -v` checks.      |
| `task_sudo COMMAND [ARGS...]`     | Run a privileged command after approval and preflight. Returns 77 when elevation is not allowed.   |
| `task_cancelled`                  | True when the run's cancellation has been requested. Use it for cooperative cleanup.              |

`task_exec` and `task_sudo` run the command in a subshell and return its status; they never call `exit`. Without `SUDO: yes` and an approved, non-dry invocation, `task_sudo` refuses.

### Progress and stages

| Function                          | Purpose                                                                                          |
| --------------------------------- | ------------------------------------------------------------------------------------------------ |
| `task_progress PERCENT STAGE`     | Report an integer percentage from 0 to 100 together with a stage label of at most 1024 bytes.      |
| `task_stage STAGE`                | Report a stage label and keep the previously reported percentage.                                  |

The framework enforces monotonic percentages: a report lower than the last accepted one returns 2 instead of moving the display backwards. Snapshots are written atomically and carry an increasing `sequence`, which the live preview uses to ignore stale or duplicated reads. The header's `PROGRESS` field decides how the run is displayed: `determinate` and `percent` draw a bar, `indeterminate` a spinner, and `none` no progress area. Reports are recorded either way.

### Interaction (foreground only)

| Function                          | Purpose                                                                                          |
| --------------------------------- | ------------------------------------------------------------------------------------------------ |
| `task_confirm TEXT`               | Ask a yes/no question. Returns 0 only for an explicit `y` or `yes`.                                |
| `task_input PROMPT [DEFAULT]`     | Read one line and print it. Returns the default when the answer is empty.                          |
| `task_secret PROMPT`              | Read one line with echo disabled and print it. Returns 1 at end of input.                          |
| `task_choose PROMPT OPTION...`    | Print a numbered menu and the chosen option text. An empty or unknown answer returns 1.            |

These require `INTERACTIVE: yes` and the foreground worker; anywhere else they return 101. They read from the controlling terminal rather than stdin, so they work while the task's standard streams are being captured.

### Status codes to expect

| Status | Meaning                                                                       |
| ------ | ----------------------------------------------------------------------------- |
| 2      | The API was called with the wrong number of arguments.                        |
| 65     | A published document is too large or is not valid JSON.                       |
| 69     | A required command is missing.                                                 |
| 74     | The run directory could not be written.                                         |
| 77     | Elevation or foreground interaction is not permitted for this invocation.       |

Return a status instead of calling `exit`: the worker records the status, writes the result document, and only then finalises the run.
