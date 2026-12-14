# Scaffolding templates

`lib/nlz/scaffold.sh` renders these files into a new application or task. They
are plain files, never executed, and use `@TOKEN@` placeholders that the
scaffolder replaces before writing the destination.

| Token                | Meaning                                              |
| -------------------- | ---------------------------------------------------- |
| `@APP_ID@`           | Application ID from the command line                 |
| `@APP_NAME@`         | Title-cased application ID                           |
| `@APP_DESCRIPTION@`  | Generated manifest description                       |
| `@FRAMEWORK_ROOT@`   | Resolved framework directory at generation time      |
| `@TASK_ID@`          | Task ID from the command line                        |
| `@TASK_TITLE@`       | Title-cased task ID                                  |
| `@TASK_VERSION@`     | Initial task version (`0.1.0`)                       |

After substitution the scaffolder refuses any remaining `@[A-Z_]+@` token
(exit 70), so add or rename tokens in `lib/nlz/scaffold.sh` together with these
templates.

`application/` is the generated application tree. `task.sh` is the generated
task file. File names may differ from the destination names: the application
entrypoint is stored as `application/bin/entrypoint` and written to
`bin/APP_ID`, and `application/gitignore` is written to `.gitignore`.
