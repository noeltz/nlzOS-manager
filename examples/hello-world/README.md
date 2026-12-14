# Hello World example

A minimal reference application for the NLZ CLI framework. It shows the
application manifest, a checkout-relative entrypoint, application defaults and
the task metadata header, plus the public task API: messages, progress, stages,
structured results, confirmation, failures, cancellation and dry runs.

Every task in `tasks.d/` is a demonstration. The tasks report what they would
do and change nothing on the host. `demo.failure` deliberately returns 42 and
`demo.cancel` waits until it is cancelled, so both are meant to end in a
non-success state; the others succeed.

## Run it

From the application directory:

```bash
./bin/hello-world tasks
./bin/hello-world run demo.hello --plain
./bin/hello-world run demo.progress --plain
./bin/hello-world run demo.json --json
./bin/hello-world run demo.dryrun --plain --dry-run
./bin/hello-world run demo.confirm --plain --yes
./bin/hello-world run demo.arguments --json -- 'two words' '' -x
./bin/hello-world run demo.failure --plain   # exits 42
```

The entrypoint resolves the framework from this checkout
(`examples/hello-world/bin/hello-world` uses the repository root three levels
up), so no installation step is needed. From the repository root:

```bash
bash -c 'set -Eeuo pipefail; source -- lib/nlz/bootstrap.sh; \
    nlz_main --application examples/hello-world/application.json tasks'
```

`./bin/hello-world` with no arguments opens the default dashboard command.

## Test it

The Bats test drives the example through the framework and covers metadata
validation, discovery, success and failure statuses, JSON results, argument
passing, confirmation and dry runs. It needs no network, sudo or host changes.

```bash
bats examples/hello-world/tests/application.bats
```

From the repository root, add the development toolchain to `PATH` if `bats` is
not installed:

```bash
export PATH="$PWD/.git/nlz-dev-tools/usr/bin:$PATH"
bats examples/hello-world/tests/application.bats
```

## Files

```
application.json          manifest (nine-key version 1 schema)
bin/hello-world           entrypoint
config/defaults.json      application configuration defaults
tasks.d/*.sh              nine demonstration tasks
tests/application.bats    framework-level tests
```

All nine tasks declare `RISK: read-only` and `SUDO: no`. They simulate any
work they describe, and no task reads or writes host configuration.
