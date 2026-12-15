# History, logs and retention

Every finished run leaves a private directory in the application's state area:

```
${XDG_STATE_HOME:-$HOME/.local/state}/APP_ID/runs/RUN_ID/
```

`RUN_ID` is a UTC timestamp plus a random suffix (`YYYYMMDDTHHMMSSZ-xxxxxxxx`), so sorting run IDs is sorting by age. The directory holds the authoritative `result.json` plus the recorded streams (`stdout.log`, `stderr.log`, `output.log`, `events.jsonl`) and the runtime records the supervisor wrote.

There is no shared history index. History is read from the individual result documents on demand, so a corrupt record can never invalidate another run and no cache has to stay in sync with the filesystem.

## `nlz history`

```
nlz history [--limit N] [--task ID] [--status STATUS] [--json]
```

- Newest run first. `--limit` defaults to 20 and must be a positive integer.
- `--task ID` keeps only runs of one task; `--status` keeps `success`, `failed`, `cancelled`, `timed_out`, `skipped` or `rejected`.
- `--json` prints one document and never renders a table:

```json
{
  "schema_version": 1,
  "application_id": "hello-world",
  "limit": 20,
  "runs": [ { "run_id": "...", "task_id": "...", "status": "success", "...": "..." } ]
}
```

Each element is the stored `result.json` document, unchanged. The table shows the run ID, start time in UTC, duration, status and task.

Runs are ordered newest first by `started_at`, then `finished_at`, then run ID. Two runs that share both timestamps have no finer record on disk to separate them, so the run ID is the documented tie-break; the stored documents are never rewritten to add ordering information.

A run appears in history only when all of these hold: the run directory and its `result.json` are owned by the caller, neither has group or other permission bits set, the run ID matches the framework pattern, and the result document declares this application, schema version 1 and a known status. Anything else is ignored rather than reported, and a record written by another application is never shown here.

`nlz history` exits `0` even when nothing was recorded; the human-readable form says so and the JSON form returns an empty `runs` array.

## `nlz logs`

```
nlz logs RUN_ID [--stream stdout|stderr|combined|events] [--lines N|all]
```

- `--stream` defaults to `combined`, the concatenated `stdout.log` and `stderr.log` the run recorded.
- `--lines` defaults to the last 2000 lines; `--lines all` reads the whole stored stream.
- Output is passed through `tr -d '\000-\010\013-\037\177'` before it reaches the terminal or a pipe, so a task cannot emit terminal control sequences that rewrite what the caller sees. The stored files themselves are never modified.
- The run must pass the same trust checks as history; unknown runs exit `66`, untrusted or never-finalized directories exit `77`.
- `--json` is refused with exit `2`: streams are bytes, and `nlz history --json` is the structured view.

Only the four documented streams are readable. The runtime files in the run directory (`events.jsonl` is fine, `worker.go`, `privilege.request`, `run.lock` and the rest are not) are supervisor material and stay out of the CLI surface.

## Retention

Retention uses `logging.retention_days` (default 30) and `logging.max_runs` (default 1000) from the effective configuration. It runs after a run's result is durable, so the evidence for the run that just finished is never a candidate:

- a run is kept when it is both within the newest `max_runs` records and no older than `retention_days`;
- everything else is removed, but only after it is re-verified as a finalized framework run directory directly inside the application's `runs/` directory;
- directories without `result.json` are active runs and are never removed.

Pruning failures are logged as warnings and never change the outcome of the run. Set a larger `max_runs` or `retention_days` in the user configuration when older runs must survive.

## Interactive history

`nlz dashboard` → **Execution history** lists the newest runs, shows the stored result summary, and lets the caller read the combined output, standard error or the structured events of one run. It reads through the same trust checks as the CLI commands.

## Limitations

- History is linear in the number of stored runs: one `stat` call inspects every candidate, and one `jq` pass filters them. This is an accepted, documented trade-off for keeping the store index-free.
- Runs of a task that was deleted afterwards remain visible with their stored metadata; the task no longer has to exist to read its history or logs.
- A run whose directory was repaired outside the framework (permissions widened, record replaced) simply disappears from history.
