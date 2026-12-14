# Scaffolding

Three commands write new files. All of them render the templates in `templates/` and refuse to overwrite existing content.

## `nlz init APP_ID`

Creates an application directory named after `APP_ID` in the current working directory:

```
my-toolbox/
├── application.json
├── bin/my-toolbox
├── config/defaults.json
├── tasks.d/demo.hello.sh
├── tests/application.bats
├── README.md
└── .gitignore
```

```bash
nlz init my-toolbox
cd my-toolbox
./bin/my-toolbox tasks
```

Refusals:

- an invalid application ID exits `2` (lowercase letters, digits, `.`, `-` and `_`, starting with a letter or digit);
- an existing nonempty target directory exits `73` and is left untouched (an existing empty directory is populated);
- a target or generated path that is a symbolic link exits `77`;
- a target inside an unwritable parent exits `77`.

The generated entrypoint resolves the framework in this order: `NLZ_FRAMEWORK_ROOT` when set, the checkout recorded at generation time, then a framework checkout enclosing the application. A missing framework exits `70` with an explanation. Generation never creates a remote repository and never touches user configuration.

## `nlz task new TASK_ID`

Writes `TASK_ID.sh` into the `tasks.d/` directory of the application in the current directory:

```bash
cd my-toolbox
nlz task new system.cleanup
```

The generated task is an honest placeholder: `run_task` reports that the implementation is pending and returns `1`, so a half-finished task never looks successful. It declares `RISK: read-only`, `SUDO: no`, `CONFIRM: no`, `INTERACTIVE: no` and `DRY_RUN: no`; change the header when the real behaviour needs more.

Refusals: no `application.json` in the current directory exits `66`, a missing `tasks.d/` exits `66`, an existing target file exits `73`, and a symlinked task file or `tasks.d` exits `77`.

## `nlz validate PATH`

Statically inspects an application directory (or its `application.json`) without executing any task code:

```bash
nlz validate .
nlz validate . --json
```

It checks the manifest against the version 1 schema, every `tasks.d/*.sh` metadata header and Bash syntax, the configuration file when present, and the executable entrypoint. Problems are reported one per line on stderr with short application-relative paths:

```
nlz: error: invalid task metadata or Bash syntax: tasks.d/broken.sh
nlz: error: task file is a symbolic link and is not trusted: tasks.d/foreign.sh
```

`--json` prints one document instead, still with the failure exit code:

```json
{
  "schema_version": 1,
  "valid": false,
  "path": ".",
  "errors": ["invalid task metadata or Bash syntax: tasks.d/broken.sh"],
  "tasks": {"total": 3, "valid": 2}
}
```

Exit codes: `0` valid, `2` wrong usage (for example a task file path), `64` invalid manifest, metadata or syntax, `65` invalid configuration, `66` missing manifest, tasks directory or entrypoint, `77` unsafe permissions or a symbolic link.

Static validation is not a security audit. It never sources task code, so it cannot prove that `run_task` exists, that hooks are safe, or that the task behaves as documented; running the task and reading `nlz task show ID` is required for that. Task files are never executed by `validate`.

`nlz task validate FILE` remains the single-file variant and applies the same metadata and syntax checks.

## Templates

`templates/README.md` documents every `@TOKEN@` placeholder, and the generated application README documents its own layout. Templates are plain files that the framework never executes.
