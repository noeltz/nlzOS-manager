# Development

Use the Bash and GNU tool versions in [PLAN.md](PLAN.md) and have `jq` and `setsid` available for the integration tests. Install GNU Make, ShellCheck, shfmt and Bats-core 1.5+ for the local quality gates. On Tumbleweed, the corresponding package names are `make`, `ShellCheck`, `shfmt` and `bats`. Test suites use Bats-core assertions; no helper libraries are currently needed.

```bash
make check            # syntax, ShellCheck, shfmt check, and current tests
make format           # apply shell formatting
make test-unit
make test-integration
make bench            # startup and discovery timings, see docs/performance.md
```

Run from the repository root. Tests use Bats' temporary directories for fixtures and never call `sudo`, install packages, or contact GitHub. There is no build step or runtime dependency on the development tools.
