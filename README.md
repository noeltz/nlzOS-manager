# nlzOS Manager

`nlz` is the command-line manager being built for nlzOS on openSUSE Tumbleweed and Slowroll. The underlying framework is Linux-only and written in Bash. Manager tasks will use the same runner whether selected from the menu or invoked directly.

## Install

```bash
./scripts/install.sh --user          # ~/.local/bin/nlz
sudo ./scripts/install.sh --system   # /usr/local/bin/nlz
./scripts/install.sh --prefix /opt/nlz
```

The installer stages the new tree inside the target prefix, swaps it in, verifies
`bin/nlz --version` and keeps the previous tree until that check passes. It
records an [installation manifest](docs/installation.md) so reinstalling upgrades
in place and `scripts/uninstall.sh` removes only framework files, preserving your
configuration, applications, plugins, logs and history. See
[installation](docs/installation.md) for scopes, layouts and exit codes,
[compatibility](docs/compatibility.md) for the tested platforms, and
[troubleshooting](docs/troubleshooting.md) when something refuses to run.

## Task runner preview

From this checkout (or an installation):

```bash
./bin/nlz --help
./bin/nlz --version
./bin/nlz doctor
./bin/nlz config show
./bin/nlz tasks --json
./bin/nlz task validate ./path/to/example.sh
./bin/nlz run example.task --json -- 'task argument'
./bin/nlz history --limit 10
./bin/nlz logs RUN_ID --stream stderr
./bin/nlz completion bash
./bin/nlz completion zsh
./bin/nlz completion fish
```

Running `nlz` without arguments shows help for now. `doctor` checks dependency versions and reports resolved XDG paths without creating state, using the network, or calling `sudo`. Missing interactive tools don't fail the check. Bash 5.1+ and GNU `readlink` are needed to invoke `nlz`; `doctor` reports the other dependency baselines from [PLAN.md](PLAN.md#41-mandatory-runtime-dependencies). `config show` uses jq and prints the settings resolved from the [configuration layers](docs/configuration.md).

The registry [discovers and validates plugins](docs/plugin-development.md) without executing them. `run` starts a selected task in a separate worker and writes private logs and a result under `${XDG_STATE_HOME:-$HOME/.local/state}/nlz/runs`. Confirmation depends on task risk. Supported tasks can plan changes with `--dry-run`, and `--timeout SECONDS` bounds worker execution. A checkout has no bundled management tasks yet; `example.task` must be installed locally before running the example. Run `nlz` or `nlz dashboard` on a suitable terminal with Gum and fzf to browse, inspect, and run trusted tasks; without them, bare `nlz` lists tasks and shows usage guidance. Foreground tasks require a controlling terminal and util-linux `script`. Finished runs stay inspectable: [history and logs](docs/history.md) read the private run records, and retention prunes old runs after each run. New applications and tasks are generated with `nlz init`, `nlz task new` and checked with `nlz validate` ([scaffolding](docs/scaffolding.md)); `nlz completion bash|zsh|fish` prints shell completion. `nlz update` is not implemented yet. `make bench` measures startup and registry discovery against the targets in [the performance notes](docs/performance.md). See [the architecture notes](docs/architecture.md) for what needs to happen before remote installer execution is supported.

Task authors start with [plugin development](docs/plugin-development.md), which documents the header, the execution policy and the public task API. See [development setup](DEVELOPMENT.md) for `make check`, and [release](docs/release.md) for building and verifying a distributable archive.

## Reference applications

Two worked applications live under `examples/` and are exercised by `make check` through `examples/*/tests/*.bats`:

- `examples/hello-world` — a minimal application with nine demonstration tasks covering success, failure, JSON output, arguments, confirmation, dry run and progress.
- `examples/sysadmin` — four tasks that perform real operations: `system.info` (host facts), `system.health` (disk, memory and failed units), `system.updates` (available updates, metadata refresh on request) and `system.backup` (verified `tar.gz` archive). Both are documented in their own README files.

```bash
./examples/sysadmin/bin/nlz-admin tasks
./examples/sysadmin/bin/nlz-admin run system.health --plain
```

They show the intended shape of an application: a manifest, an entrypoint, configuration defaults, `tasks.d/` plugins that use only the public task API, and Bats tests next to the code.
