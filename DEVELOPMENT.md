# Development

Use the Bash and GNU tool versions in [PLAN.md](PLAN.md) and have `jq` and `setsid` available for the integration tests. Install GNU Make, ShellCheck, shfmt and Bats-core 1.5+ for the local quality
gates. On Tumbleweed, the corresponding package names are `make`, `ShellCheck`,
`shfmt` and `bats`. Test suites use Bats-core assertions; no helper libraries
are currently needed.

The gates are pinned to the versions CI runs, because the tools disagree across
releases:

| Tool | Version | Why it is pinned |
| ---- | ------- | ---------------- |
| ShellCheck | 0.12.0 | Earlier releases do not understand Bats, report dozens of false positives in the suites, and are refused by `scripts/lint.sh` |
| shfmt | 3.12.0 | Formatting is compared, so a different version fails `make check` on unchanged code |
| Bats | 1.14.0 | `bats_require_minimum_version 1.5.0` and `run --separate-stderr` must behave identically |

`.github/workflows/lint.yml` downloads the pinned ShellCheck and shfmt release
archives and verifies their SHA-256 digests before use, so CI never depends on
whatever a distribution happens to ship.

```bash
make check            # syntax, ShellCheck, shfmt check, and all tests
make format           # apply shell formatting
make test-unit
make test-integration
make test-terminal    # PTY, menu and foreground task tests
make test-security
make test-install     # installer, uninstaller and release archives
make bench            # startup and discovery timings, see docs/performance.md
```

Run from the repository root. Tests use Bats' temporary directories for fixtures and never call `sudo`, install packages, or contact GitHub. There is no build step or runtime dependency on the development tools.

## Diagnosing a foreground session

The guardian that anchors a foreground PTY session normally leaves only the run
directory behind, so a suite that needs its decisions sets
`NLZ_FOREGROUND_TRACE=<absolute path>` and reads the appended lines. The
launcher passes the path through to the guardian; without it nothing is
written. `tests/integration/runner.bats` also creates `foreground.debug` in the
run directory for the same reason and prints both on failure.

A traced session also reports the command that aborted the guardian, and a
failed publish names itself instead of exiting silently.

## Working on the installer and release tooling

`scripts/install.sh`, `scripts/uninstall.sh` and `scripts/release.sh` share
`scripts/install-lib.sh`. They are ordinary framework code: ShellCheck and
shfmt apply, and `scripts/lint.sh` and `scripts/test.sh` include them and the
`tests/install/` suite.

Install into a throwaway prefix while developing:

```bash
./scripts/install.sh --prefix /tmp/nlz-prefix
/tmp/nlz-prefix/bin/nlz --version
./scripts/install.sh --prefix /tmp/nlz-prefix   # upgrade in place
./scripts/uninstall.sh --prefix /tmp/nlz-prefix
```

Never pass a real `$HOME` prefix or run `--system` without a disposable system:
the installer writes into the prefix it is given.

Test the complete release path locally:

```bash
./scripts/release.sh --worktree --output /tmp/dist
./scripts/release.sh --check "/tmp/dist/nlz-cli-v$(<VERSION).tar.gz"
tar -xzf "/tmp/dist/nlz-cli-v$(<VERSION).tar.gz" -C /tmp
/tmp/nlz-cli-v"$(<VERSION)"/scripts/install.sh --prefix /tmp/nlz-archive-prefix
```

`--worktree` archives uncommitted files so a candidate can be exercised before
it is committed. The default mode archives `HEAD` and refuses a dirty worktree;
that is the only mode that should ever be published. See
[release](docs/release.md) for the tag procedure and
[installation](docs/installation.md) for the manifest contract.

Version bumps touch `VERSION`, `application.json` and `CHANGELOG.md` together;
the release script refuses a partial bump.
