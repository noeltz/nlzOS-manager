# @APP_NAME@

A Bash application built on the NLZ CLI framework.

## Layout

- `application.json` - application manifest (framework API 1).
- `bin/@APP_ID@` - executable entrypoint.
- `config/defaults.json` - application configuration defaults.
- `tasks.d/` - task plugins; `demo.hello.sh` is a working demonstration.
- `tests/application.bats` - smoke tests for the generated application.

## Run locally

```bash
./bin/@APP_ID@
./bin/@APP_ID@ tasks
./bin/@APP_ID@ run demo.hello --plain
```

The entrypoint resolves the framework from `NLZ_FRAMEWORK_ROOT`, from the
checkout recorded at generation time (`@FRAMEWORK_ROOT@`), or from a framework
checkout enclosing this directory. Every path is validated before use; the
entrypoint explains the problem when no framework is found.

## Validate

```bash
nlz validate .
nlz task validate tasks.d/demo.hello.sh
```

## Add a task

```bash
nlz task new demo.example
```

The generated task is an explicit placeholder: it reports that the
implementation is pending and fails until you write `run_task`.
