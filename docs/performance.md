# Performance

These numbers measure the framework against the targets in `PLAN.md` section 26.
They are engineering targets, not guarantees, and they are only meaningful on
the machine and filesystem that produced them.

## Method

`./scripts/bench.sh` writes a synthetic application to a temporary directory,
then runs the framework through its bootstrap, which is the same entry the
integration tests use. The launcher's own version and `readlink` checks (a few
milliseconds) are outside the measurement.

Each case records every sample, then reports the median and the 95th percentile
in milliseconds. `BENCH_RUNS` (default 20) sets the sample count for startup and
the 100-task fixture; `BENCH_LARGE_RUNS` (default 3) sets it for the 1000-task
fixture, because that case takes about 15 s per invocation.

The script is not part of `make check`. It writes hundreds of files and repeats
invocations, so it is measurement, not a regression gate.

```bash
./scripts/bench.sh
BENCH_RUNS=20 BENCH_LARGE_RUNS=5 ./scripts/bench.sh
```

## Recorded environment

| Item      | Value                              |
| --------- | ---------------------------------- |
| Kernel    | Linux 7.3.8-1-default              |
| CPUs      | 4                                  |
| Bash      | 5.3.20(1)-release                  |
| jq        | jq-1.8.2                           |
| Fixture   | temporary directory on local disk  |

## Recorded result (2026-12-14)

| Case            | Runs | Median  | p95     | Target  | Result      |
| --------------- | ---- | ------- | ------- | ------- | ----------- |
| `--help`        | 20   | 15 ms   | 16 ms   | 200 ms  | ok          |
| `--version`     | 20   | 33 ms   | 33 ms   | 200 ms  | ok          |
| List 100 tasks  | 20   | 1442 ms | 1447 ms | 1000 ms | over target |
| List 1000 tasks | 3    | 14459 ms| 14459 ms| 5000 ms | over target |

Startup is comfortably inside its target. Discovery is not: it costs about
14.5 ms per task, so it grows linearly and misses both list targets.

## Work done to reach this result

Discovery previously took 5.77 s for 100 tasks. Measured with
`strace -f -e trace=execve`, one listing spawned 1105 `stat`, 309 `jq`, 100
`env`, 100 `bash` and 2 `realpath` processes. Changes that removed most of that:

- A file check starts from the registry directory the same pass already
  verified, instead of walking every ancestor again for each entry.
  `stat` calls fell from 1105 to about 205.
- Metadata JSON is assembled by the shell, and each registry record is
  concatenated from that canonical object. `_nlz_json_quote` still calls jq for
  any value containing a quote, a backslash or a control character, so the
  emitted bytes stay what jq would produce. `jq` calls fell from 309 to 9.
- Static validation runs `/bin/bash -n` through a subshell that clears the
  environment, instead of spawning `env -i` first.
- Registry records are collected and sorted by a single `jq` pass.

The result is 5.77 s to 1.44 s for 100 tasks (4.0x) with no loss of the per-task
checks: ownership and mode of every ancestor, `stat`-based entry inspection,
bounded header parsing, a Bash syntax check, and a check of the conventional
`run_task`/`plan_task` declarations.

## Why the list targets are still missed

The remaining cost is process creation, not avoidable work:

| Primitive                              | Cost on this machine |
| -------------------------------------- | -------------------- |
| `stat` of one file                     | 1.4 ms               |
| `/bin/bash --noprofile --norc -n FILE` | 2.3 ms               |
| `jq -n 1`                              | 3.4 ms               |
| A bare fork (shell builtin only)       | 0.7 ms               |

Every task needs one `stat` (entry ownership and mode), one `bash -n` (syntax
check that never executes the plugin), and two subshell forks (bounded header
parse and declaration scan). That floor is roughly 5 ms per task even before any
shell work, so 100 tasks cannot reach 1 s and 1000 tasks cannot reach 5 s while
those checks stay per task and per process.

`PLAN.md` section 26.2 forbids a mandatory registry cache "before benchmarking
proves it useful" and forbids a persistent background service. The measurement
now shows the cost is dominated by repeated per-task process creation, which is
exactly what a cache would remove. A cache is still not implemented: it needs a
trustworthy invalidation rule for every input that affects a record (task bytes,
directory modes and owners, registry membership, configuration, and the
availability of `REQUIRES` commands), and a stale entry would silently hide a
changed or unsafe task.

## Approved exception

`PLAN.md` milestone 8 accepts a documented, explicitly approved exception when
rendering misses the targets. The project author approved this exception on
2026-12-14, on the evidence above:

- Discovery remains linear and performs no caching. Each task keeps its
  ownership and mode check, its bounded header parse, its Bash syntax check, and
  its conventional declaration check.
- The missed targets are `List 100 valid tasks` (1442 ms median against 1000 ms)
  and `List 1000 valid tasks` (about 14.5 s median against 5 s). Both misses are
  the per-task process cost documented above, not a rendering or dashboard
  regression.
- The dashboard and live rendering targets stay in force. Refresh stays at
  250 ms, the log preview stays bounded, and no render loop spawns discovery.

Revisit this decision if the per-task checks are consolidated, if the
framework's minimum Bash or dependency set changes, or if a later milestone
introduces state that makes a cache's invalidation rule provable. A cache is not
part of this milestone.
