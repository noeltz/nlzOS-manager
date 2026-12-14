# Troubleshooting

Every message below is produced by the framework itself. Start with `nlz doctor`; it reports missing dependencies, path and permission problems, theme validity, and plugin discovery diagnostics in one place. Add `--json` when you want to keep the report.

## Dependency and environment problems

| Symptom                                                              | Cause and fix                                                                                                        |
| -------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| `install jq 1.6 or newer for this command.` or `install jq 1.6 or newer to load configuration.` | The framework requires jq 1.6 or newer for configuration, registry, and results. Install it and re-run. It is named explicitly instead of failing later as a configuration error. |
| `running tasks requires setsid and flock from util-linux.`              | Install util-linux. Both commands are needed to isolate and lock a worker session.                                    |
| `this task requires sudo.`                                             | The task declares `SUDO: yes` and `sudo` is not installed or not on `PATH`.                                           |
| `foreground tasks require matching terminal descriptors and util-linux script.` | An `INTERACTIVE: yes` task needs stdin, stdout, and stderr on one terminal, plus util-linux `script`. Run it from a real terminal. |
| `nlz: error: unknown command or option; see nlz --help.`                | The command or flag does not exist for this application. Compare against `nlz --help`; unknown input is never guessed.  |
| `--plain and --json are mutually exclusive.`                            | Choose one output mode.                                                                                                |

## Configuration and theme problems

| Symptom                                                        | Cause and fix                                                                                                                |
| -------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| `user configuration: malformed JSON`                            | A configuration file does not parse. `nlz config show` names the layer (system, user, or environment) but not the file, so check `$XDG_CONFIG_HOME/nlz/config.json` first. |
| `user configuration: $.logging: unknown property "bogus"`        | Configuration schemas are closed. The message gives the JSON path and the key. Remove it or fix the spelling; unknown keys are never ignored. |
| `configuration file must be owned by the current user with mode 0600` | A configuration file has the wrong owner or mode. Fix the ownership and `chmod 600`. |
| `unsupported firmware version` / `needs API 1`                  | A task header declares an API this framework does not implement. Update the task or the framework.                             |
| Theme errors from `nlz doctor`                                  | A theme file failed validation. Select a bundled theme with `--theme` and compare the file against `schemas/theme.schema.json`.  |
| `NO_COLOR` set but output still shows colour                         | Only `NO_COLOR`, `TERM=dumb`, `--plain`, or a non-terminal stdout disable styling; check that the flag is not being overridden by `NLZ_COLOR`. |

## Plugin discovery problems

| Symptom                                                              | Cause and fix                                                                                                        |
| -------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| A task does not appear in `nlz tasks`                                  | It was skipped. The text listing prints `N plugin diagnostics hidden; run nlz doctor for details.`; `nlz doctor --json` names each path and reason. |
| `unsafe plugin file` / `unsafe plugin path`                            | The file or one of its directories is group- or world-writable, is a symlink, or is not owned as expected. Fix the mode; the framework will not run it. |
| `duplicate task ID`                                                    | Two discovered files declare the same ID. All definitions of that ID become unavailable until one is removed.          |
| `invalid Bash syntax or task hook`                                     | The file failed `bash -n`, or it declares `run_task`/`plan_task` textually without defining the hook. Check `nlz task validate FILE`. |
| `missing dependency: NAME`                                             | The task's `REQUIRES` names a command that is not installed. Install it or remove the requirement. At most 16 names are accepted. |

Discovery and `task validate` never execute a plugin, so a clean validation is not proof that a task works. Run it.

## Run-time problems

| Symptom                                                       | Cause and fix                                                                                                                     |
| ------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| `sudo cached credentials for this terminal only`               | `sudo` is configured with `timestamp_type=tty`, so a detached task cannot use the password you just entered. Set `timestamp_type=global` in sudoers, or run the task in the foreground. |
| `nlz: privilege elevation is unavailable for this invocation`  | `task_sudo` was called by a dry run, by a task that does not declare `SUDO: yes`, or without an approved preflight.                 |
| `nlz: cannot inspect run history (exit N)`                     | The state directory is missing, unreadable, or has unsafe permissions. Check `nlz doctor`; the framework never repairs it.          |
| `some previous run records could not be recovered`             | A stale run could not be proven dead, so it was left alone. Inspect the run directory named by `nlz history --json`.                 |
| Cancellation reported as uncertain                            | A task had already invoked `task_sudo`. The framework cannot prove that privileged descendants stopped, so it does not claim success. |
| `logs` refuses a run                                          | The run has not finished, belongs to another application, or has an unsafe directory mode. Failed runs keep their logs; unfinished runs refuse readers on purpose. |
| A run's output contains fewer logs than expected                | `nlz logs` shows the last 2000 lines by default and strips control characters, C1 sequences, bidi overrides, and malformed UTF-8. Use `--lines N` or `--lines all`. |

## Permission and installation problems

| Symptom                                                    | Cause and fix                                                                                                    |
| ---------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| `refusing to install into /usr`                             | The prefix resolves to a system directory. Use the default prefix or an explicit, non-system prefix.               |
| `a prefix that resolves to the filesystem root is refused`   | The prefix normalises to `/`. Choose a real directory.                                                            |
| `refusing to install into PREFIX: DIR is a symbolic link.`    | The installer never follows a link out of the prefix. Remove the link and reinstall.                                |
| `scope mismatch` from `uninstall.sh`                         | The request does not match the scope recorded in `install-manifest.json`. Use the same `--prefix` or `--user`.     |
| `refusing to purge without a terminal`                       | `--purge` needs an interactive confirmation, or `--yes` for automation.                                           |
| `nlz: cannot load framework module NAME`                     | The installation is incomplete or was modified. Reinstall over the prefix; the installer repairs payload files each run. |

## Collecting evidence for a bug report

1. `nlz doctor --json` for the environment report.
2. `nlz --version`, `bash --version | head -1`, and `jq --version`.
3. `nlz history --json --limit 5` for recent runs.
4. `nlz logs RUN_ID` and `nlz logs RUN_ID --stream stderr` for the failing run.
5. `nlz logs RUN_ID --stream events` for the framework's own record of the run, including hook, command, and progress events.

Raw logs are private to the user (`0700` run directories, `0600` files). Review them before sharing: a task's own output is stored verbatim apart from the control-character stripping applied when it is displayed.
