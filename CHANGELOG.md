# Changelog

All notable changes to the NLZ CLI framework are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Versions before 1.0.0 were development milestones of the plan in `PLAN.md`.

## [1.1.1] - 2026-12-14

Remediation of an independent four-part acceptance review of the 1.1.0 tree.
Every fixed item has a regression test; the accepted limitations are recorded
in `docs/plugin-development.md` and `docs/troubleshooting.md`.

### Fixed

- `nlz logs` and the live log view neutralise terminal escape sequences, C1
  controls, bidi overrides and invalid UTF-8 written by task output. Escapes are
  stripped, not interpreted, so a hostile task cannot repaint the terminal or
  make the displayed log disagree with the stored one.
- `nlz run` reports a missing or unusable `jq` as a dependency failure (69)
  before a run record exists, instead of surfacing it later as a configuration
  error (65).
- An interrupted run is never recorded as successful. A signal that arrives
  while the worker is exiting now records `cancelled` with the signal status and
  a message that says the task had already finished.
- Detached tasks that require sudo refuse a terminal-scoped credential (77)
  with an actionable message, because a `timestamp_type=tty` password is
  invisible to a session without a terminal.
- `nlz tasks` reports how many plugin diagnostics are hidden and points at
  `nlz doctor` instead of silently dropping them.
- The dashboard preview breakpoint uses the same responsive bands as the rest of
  the interface.
- The live progress view ignores stale snapshots, so it cannot move backwards.
- A task header cannot declare more than 16 `REQUIRES` names, which bounds
  discovery-time dependency probes.
- Installing or upgrading the framework leaves user applications untouched;
  uninstalling keeps run history as documented. Both are now tested.

### Documentation

- `docs/plugin-development.md` documents the public task API: output, results,
  commands, progress, interaction, and the status codes each failure uses.
- New `docs/troubleshooting.md` maps the messages the framework emits to their
  cause and remedy.
- CI runs the test suite in an openSUSE Tumbleweed container, the platform the
  framework targets.

## [1.1.0] - 2026-12-14

### Added

- Zsh and Fish completion through `nlz completion zsh` and
  `nlz completion fish`, alongside the existing Bash script. All three are
  generated as static text that calls the public commands only, so completing
  task and run IDs asks the launcher for its own JSON and degrades to command
  names when `jq` is missing.
- `nlz completion` rejects an unknown shell with exit status 69 and names the
  three supported shells.

## [1.0.0] - 2026-12-14

First stable release of the framework.

### Added

- User, system-wide and explicit-prefix installation through
  `scripts/install.sh`, with an atomic swap of the installed tree and a
  manifest of every installed file.
- Uninstallation through `scripts/uninstall.sh` that removes only unchanged
  files recorded in the manifest, keeps user applications, task plugins,
  configuration and history, and supports an explicit, confirmed `--purge` of
  framework state.
- Release archives and checksums through `scripts/release.sh`
  (`nlz-cli-vVERSION.tar.gz` plus `.sha256`), with archive layout validation.
- Installation, uninstallation, upgrade and distribution documentation, and a
  compatibility matrix covering supported platforms, Bash and dependencies.
- Installation smoke tests in the test suite that run against a temporary
  prefix and never touch the user's home directory.

### Changed

- The `nlz` entrypoint resolves two deterministic framework locations: a
  development checkout (`bin/` beside `lib/`) and an installation (`bin/`
  beside `share/nlz-cli/`). Nothing else is searched.
- `VERSION` and `application.json` describe the 1.0.0 stable release.

### Fixed

- The foreground guardian polls its jobs through a private file instead of a
  command substitution. The subshell it used to create was a real session
  member, so a supervisor scanning processes at that moment saw a second live
  member and treated a worker that had already succeeded as an uncertain
  outcome, killing it with status 137.
- The supervisor now waits one grace period for a finished foreground session to
  settle before it reports leftovers, so a helper that is still exiting can no
  longer turn a successful task into a failure.
- The installer and uninstaller normalise the prefix before checking it, refuse
  symlinked target directories, unrecorded leftovers and removal through a
  symlink, and pin their `PATH` instead of trusting the caller's environment.

## [0.9.0] - 2026-12-13

### Added

- Application and task scaffolding: `nlz init`, `nlz task new` and
  `nlz validate`, with templates for applications, tasks and tests.
- Run history: `nlz history` and `nlz logs RUN_ID`, including JSON output and
  `--follow`, retention enforcement and log sanitisation.
- Bash completion generated from the live task registry.
- Reference applications: `examples/hello-world` and `examples/sysadmin`.

## [0.8.0] - 2026-12-13

### Added

- Dashboard browser with a fixed trusted `fzf` helper, isolated environment,
  row validation and a re-check of task content before execution.
- Progress rendering for determined and undetermined progress, spinners and
  result summaries.

## [0.7.0] - 2026-12-13

### Added

- Interactive task API for foreground tasks: confirmation, text input, secret
  input without echo, and selection prompts.
- Foreground task execution through a PTY relay with a session guardian,
  including terminal state restoration on signals and timeouts.

## [0.6.0] - 2026-12-13

### Added

- Risk policy: mandatory confirmation, exact destructive acknowledgement, sudo
  preflight and supported dry runs.
- Authenticated worker supervision with cancellation, timeouts and stale run
  recovery.

## [0.5.0] - 2026-12-12

### Added

- Isolated worker process with a READY/GO handshake and authenticated
  session identity.
- Structured event logs and an authoritative task result that distinguishes
  framework failures from task failures.

## [0.4.0] - 2026-12-12

### Added

- Trusted plugin discovery and static metadata validation.
- `nlz tasks`, `nlz task show`, `nlz task validate` and diagnostic integration
  in `nlz doctor`.

## [0.3.0] - 2026-12-12

### Added

- Application manifest loading and configuration layering with deterministic
  precedence.
- Argument parsing, output modes and the public help, version and doctor
  commands.

## [0.2.0] - 2026-12-12

### Added

- XDG path resolution, platform detection, dependency checks, logging and
  themes.
- Development gates: ShellCheck, shfmt, Bats and `make check`.

## [0.1.0] - 2026-12-12

### Added

- Repository layout, bootstrap, constants, error model and the `nlz`
  entrypoint.
