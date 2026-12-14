# NLZ Admin (reference application)

A worked example of a complete [`nlz`](../../README.md) application: four tasks
that perform real, verified operations on the host instead of printing canned
output. It is the reference for what an application under `examples/` looks
like, and it is safe to read as documentation.

The application lives outside the managed `lib/` and `tasks.d/` trees, so the
framework's own discovery never sees it. Everything here goes through the
public task API (`task_info`, `task_warn`, `task_error`, `task_require`,
`task_progress`, `task_result_json`); nothing touches `_nlz_*` internals.

## Layout

```
examples/sysadmin/
├── application.json      # manifest: id nlz-admin, API 1, tasks.d, theme midnight
├── bin/nlz-admin         # entrypoint: bootstrap.sh + nlz_main --application
├── config/defaults.json  # application configuration defaults (logging.max_runs)
├── tasks.d/              # one file per task
├── tests/application.bats # Bats tests for the application
└── README.md
```

`bin/nlz-admin` resolves the framework root as `<this repo root>` (three levels
above `bin/`) and refuses with exit 70 when `lib/nlz/bootstrap.sh` is missing.

## Tasks

| Task | Risk | Dry run | Arguments | What it does |
| --- | --- | --- | --- | --- |
| `system.info` | read-only | – | – | Reads OS, kernel, architecture, hostname, CPU, memory from `/etc/os-release`, `uname`, `/proc` |
| `system.health` | read-only | – | – | Checks disk usage, memory pressure and failed systemd units |
| `system.updates` | modifying | yes | `--refresh` | Counts available updates; refreshes metadata only when asked |
| `system.backup` | modifying | yes | `--destination DIR`, `--source DIR` (repeatable), `--force` | Archives configuration into a verified `tar.gz` |

Task arguments are passed after a literal `--`, for example
`nlz-admin run system.updates --refresh --yes`. Unknown options and duplicate
single-value options are usage errors (exit 2).

### `system.info`

Reads `/etc/os-release` as data (it is parsed, never `source`d), then
`uname -r`/`uname -m`/`uname -n`, `/proc/cpuinfo` for the CPU model and the
logical processor count (falling back to `nproc` when `/proc` is unavailable),
and `/proc/meminfo` for the memory total.

The compact human summary goes through `task_info` and therefore lands in the
run's event log. The same facts are published as structured data:

```json
{"os": {"name": "...", "version": "...", "id": "..."},
 "kernel": "...", "architecture": "...", "hostname": "...",
 "cpu": {"model": "...", "logical_count": 4},
 "memory": {"total_bytes": 16586956800}}
```

A fact that cannot be read is reported as unavailable (`not available`,
`not readable`, `null` for numbers); it never fails the task.

### `system.health`

Three independent checks, each recorded with one of four statuses:

* `ok` – the check ran and found nothing.
* `problem` – the check ran and found something, e.g. a filesystem at or above
  90 % capacity or less than 10 % `MemAvailable`. A finding is **not** a task
  failure: the task warns through `task_warn`, records it in the result data,
  and exits 0.
* `unavailable` – a required diagnostic is missing (`df`, `systemctl`) or
  systemd is not the running init system. Reported, never fatal.
* `error` – the diagnostic exists but did not work: `df` failed or produced no
  usable rows, `/proc/meminfo` could not be read, `systemctl --failed` exited
  unsuccessfully. Also reported without failing the task.

Checks:

1. **disk** – `df -P` for `/` and `$HOME`; publishes
   `{path, filesystem, mount, capacity_percent, total_kib, used_kib}` per row.
2. **memory** – `MemTotal`/`MemAvailable` from `/proc/meminfo`; publishes
   `{total_kib, available_kib, available_percent}`.
3. **services** – `systemctl --failed --no-legend --no-pager`, guarded on
   `command -v systemctl` and `/run/systemd/system`; publishes
   `{failed_units: [...]}`.

The result data is `{checks: [...], summary: {ok, problem, unavailable, error},
failed_units: [...]}`.

### `system.updates`

Detects the package manager (`zypper`, then `dnf`, then `apt-get`) and refuses
with an unavailable error when none of them is present. **It never installs and
never upgrades anything**; the only command that changes state is the metadata
refresh, and it runs only when the task is given `--refresh`.

| Manager | Refresh (`--refresh` only) | Query (always, read-only) |
| --- | --- | --- |
| zypper | `zypper --non-interactive refresh` | `zypper --non-interactive list-updates` |
| dnf | `dnf --refresh makecache` | `dnf --quiet check-update` |
| apt | `apt-get update` | `apt-get --quiet --just-print upgrade` |

The commands run as the calling user: no `sudo`, so a refresh that needs root
fails with the distinct `privileges` outcome instead of prompting.

Outcomes, with the exit status the task returns:

| Outcome | Exit | Meaning |
| --- | --- | --- |
| `ok` | 0 | Query succeeded; `update_count` and up to 20 parsed entries |
| `locked` | 75 | The package manager is busy or another process holds the lock (zypper 7/8, dnf 1 with a lock message, apt 100 with `/var/lib/dpkg/lock`) |
| `privileges` | 77 | The manager requires root (zypper 5) |
| `error` | 1 | Any other failure |

`update_count` is the number of parsed entries. Entries are reported in a
bounded list (first 20, `truncated` when more exist):
`{name, current_version, available_version, architecture, repository}`.
Because the platforms' text output is parsed, a query whose output cannot be
parsed is an `error`, not a silent zero.

`plan_task` (used by `--dry-run`) publishes the exact commands that would run
for the detected manager and asserts `installs: false`, `upgrades: false`,
`changes_metadata: <does --refresh appear>`.

### `system.backup`

Creates a real `tar.gz` of configuration, written to a temporary file inside the
destination directory and then renamed into place, so a partial archive is never
visible under the final name. The file is created with the task's `umask`
(0600 after `umask 077` in the entrypoint).

* **Sources** default to `${XDG_CONFIG_HOME:-$HOME/.config}`, resolved once, and
  are replaced by one or more `--source DIR`. Every source must exist, be a
  directory, be readable, and live inside `$HOME` or inside an absolute
  `XDG_*` base directory. Each source is archived under its own basename, so the
  archive contains entries like `app/sentinel.txt`, and sources must have
  distinct basenames.
* **Destination** defaults to
  `${XDG_STATE_HOME:-$HOME/.local/state}/nlz-admin/backups` and can be set with
  `--destination DIR`. It must already exist, be a directory, be writable, lie
  inside `$HOME`, not be (or contain) a source, and must not be reached through
  a symlink that escapes the home directory.
* **Archive name** is `nlz-config-YYYYmmddTHHMMSSZ.tar.gz` (UTC).
* **Overwrite** is refused (exit 73, `outcome: refused`) unless `--force` is
  given.
* **Exclusions** – `*.key`, `*.pem`, `id_rsa*`, `secrets`, `*/secrets/*`,
  `keyrings`, `*/keyrings/*` and `*[Ll]ogin [Dd]ata*` are excluded. The list is
  published in the result and mentioned in the task output. Archives are *not* a
  secret store: treat them as sensitive files.
* **Verification** – after writing, `tar --list --gzip --file` must succeed and
  every path must be listable; the result says
  `verification: {method, readable: true, restore_tested: false}`. That proves
  the archive is readable, **not** that it restores.
* **Cleanup** – on any failure the temporary archive is removed and no partial
  file is left behind.

Result data:
`{destination, archive, archive_name, size_bytes, entry_count, sources,
excluded_patterns, force, overwrote, verification}`.

## Safety model

* Nothing is ever installed, upgraded or removed, and no system file is edited.
* No task runs `sudo`. `system.updates` refreshes metadata as the calling user,
  so refreshes that need root fail loudly instead of prompting for a password.
* The tasks that change something (`system.updates`, `system.backup`) are
  declared `RISK: modifying` with `CONFIRM: yes` and `DRY_RUN: yes`, so the
  framework requires `--yes` (or an interactive confirmation) and offers a dry
  run. `--dry-run` never runs a package manager.
* `system.backup` refuses to write outside `$HOME`, refuses to overwrite without
  `--force`, and its verification is readability only.
* Read-only tasks (`system.info`, `system.health`) are declared `RISK:
  read-only` and cannot change the host.

## Environment variables

| Variable | Effect |
| --- | --- |
| `HOME` | Backup/source boundary and the default source root (`$HOME/.config`) |
| `XDG_CONFIG_HOME` | Default backup source. A relative value is ignored and `$HOME/.config` is used instead |
| `XDG_STATE_HOME` | Default backup destination root and framework run state |
| `PATH` | Package manager detection, plus `df`, `systemctl`, `tar`, `jq` |
| `NLZ_CONFIG_FILE` | Extra framework configuration file (framework feature, unused by these tasks) |
| `NLZ_THEME`, `NLZ_COLOR`, `NLZ_LOG_LEVEL` | Presentation and log-level overrides (framework feature) |

The application has no configuration keys of its own; `config/defaults.json`
only lowers `logging.max_runs` to 200 for this app.

## Usage

```bash
# Everything below uses the example entrypoint.
examples/sysadmin/bin/nlz-admin tasks
examples/sysadmin/bin/nlz-admin run system.info --plain
examples/sysadmin/bin/nlz-admin run system.info --json | jq .data
examples/sysadmin/bin/nlz-admin run system.health --json | jq .data.summary

# Updates: plan first, then query (read-only), then optionally refresh.
examples/sysadmin/bin/nlz-admin run system.updates --dry-run --plain
examples/sysadmin/bin/nlz-admin run system.updates --yes --json
examples/sysadmin/bin/nlz-admin run system.updates --refresh --yes --json

# Backup: plan, then write into an existing directory under $HOME.
examples/sysadmin/bin/nlz-admin run system.backup --dry-run --plain
examples/sysadmin/bin/nlz-admin run system.backup --yes --json -- \
    --destination "$HOME/backups" --source "$HOME/.config" --force
```

To exercise the application without touching real state:

```bash
TMP=$(mktemp -d)
export HOME=$TMP XDG_CONFIG_HOME=$TMP/config XDG_STATE_HOME=$TMP/state
examples/sysadmin/bin/nlz-admin run system.info --json
```

## Testing

```bash
bats examples/sysadmin/tests/application.bats
```

The suite runs the tasks in an isolated `HOME`/`XDG_*` under
`$BATS_TEST_TMPDIR`, asserts the published JSON contracts, and exercises the
backup overwrite/`--force` and usage-error paths. It never runs
`system.updates` without `--dry-run`, so no package manager is invoked.

## Exit codes

`0` success · `2` usage error · `73` refused to overwrite · `70` unreadable
task file or failed framework call · `75` package manager locked · `77`
privileges required · `1` other task failure.
