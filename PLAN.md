# **NLZ CLI Framework**

## **Comprehensive development plan and technical specification**

**Target release:** v1.0.0\
**Implementation language:** Bash\
**Target platform:** Linux\
**Architecture:** Modular, CLI-first, plugin-driven framework\
**Development approach:** Incremental, specification-driven, test-driven\
**Primary objective:** Build beautiful, reliable, reusable Linux CLI applications without compilation or additional programming language runtimes.

# **1. Purpose of this document**

This development plan is intended to serve as the authoritative technical specification for implementing the NLZ CLI Framework.

It should be sufficiently precise that a developer or an AI coding agent can implement the framework incrementally without having to repeatedly make fundamental architectural decisions.

It defines:

- Project objectives and boundaries.
- Mandatory technologies and dependencies.
- Repository and filesystem structures.
- Architectural layers and responsibilities.
- Coding standards and naming conventions.
- Public and internal APIs.
- Plugin architecture and metadata specifications.
- Interactive and non-interactive execution.
- Terminal design system and user experience.
- Task execution, progress reporting and cancellation.
- Security, privilege management and error handling.
- Configuration, logging and persistent state.
- Testing, installation and distribution.
- Implementation milestones, acceptance criteria and release requirements.

The original concept of Bash applications using Gum, fzf, modular task files, metadata previews, background execution, live progress and rolling logs remains the foundation of this specification.

The additional architectural decisions made here are proposed defaults intended to eliminate ambiguity during implementation.

Throughout this document:

| Term        | Meaning                                                   |
| ----------- | --------------------------------------------------------- |
| MUST        | Mandatory requirement                                     |
| MUST NOT    | Prohibited behavior                                       |
| SHOULD      | Expected unless a documented technical reason prevents it |
| MAY         | Optional implementation                                   |
| Framework   | Reusable NLZ CLI infrastructure                           |
| Application | A concrete CLI built using the framework                  |
| Task        | An executable plugin implementing a specific operation    |
| Runner      | Component responsible for executing tasks                 |
| Renderer    | Component responsible for displaying information          |
| Run         | One invocation of a task                                  |

# **2. Project vision and scope**

## **2.1 Vision**

NLZ CLI shall provide a reusable foundation for building Linux terminal applications that combine the simplicity and accessibility of Bash with the usability of modern CLI software.

Application developers should concentrate on implementing functionality rather than repeatedly implementing menus, argument parsing, confirmations, progress indicators, dependency checks, logging or terminal handling.

The framework shall follow the principle:

> Write the application infrastructure once. Implement new functionality as independent Bash tasks.

## **2.2 Mandatory design principles**

| ID    | Principle            | Requirement                                                                    |
| ----- | -------------------- | ------------------------------------------------------------------------------ |
| DP-01 | Bash-first           | All framework and application logic MUST be implemented in Bash.               |
| DP-02 | No compilation       | Installation and execution MUST NOT require compilation.                       |
| DP-03 | CLI-first            | Every task MUST be accessible without navigating an interactive menu.          |
| DP-04 | Modular              | Framework components MUST have clearly defined responsibilities.               |
| DP-05 | Plugin-driven        | New tasks MUST be discoverable without modifying the framework core.           |
| DP-06 | UI independence      | Business logic MUST NOT depend directly on Gum, fzf or terminal rendering.     |
| DP-07 | Automation-ready     | Non-interactive execution MUST be supported.                                   |
| DP-08 | Predictable          | Commands, output formats and exit codes MUST follow documented contracts.      |
| DP-09 | Secure by default    | Privileged and destructive operations MUST require explicit handling.          |
| DP-10 | Graceful degradation | Unsupported terminal features MUST NOT prevent otherwise valid task execution. |
| DP-11 | Lightweight          | External dependencies and unnecessary subprocesses MUST be minimized.          |
| DP-12 | Testable             | Core behavior MUST be testable independently of the interactive interface.     |
| DP-13 | Extensible           | Public plugin APIs MUST be versioned.                                          |
| DP-14 | Consistent           | Every application MUST be able to use the same visual design system.           |

## **2.3 Scope of version 1.0**

Version 1.0 MUST include a complete framework, a reference application, documented plugin APIs, automated tests, installation tooling and developer documentation.

The initial reference application shall be a Linux SysAdmin Control Center.

However, no system administration functionality shall be hardcoded into the framework itself.

## **2.4 Explicitly out of scope for version 1.0**

To prevent unnecessary complexity, the following features will not be implemented in the initial release:

- Remote plugin marketplaces and automatic plugin downloads.
- Graphical interfaces or web interfaces.
- Windows and macOS support.
- Parallel execution of multiple tasks within one application instance.
- Distributed task execution and remote agents.
- Daemons and persistent background services.
- Built-in job scheduling.
- Full-screen mouse-driven terminal interfaces.
- Arbitrary plugin sandboxing.
- Automatic privilege escalation for entire plugins.
- Custom implementations of functionality already adequately provided by Gum or fzf.

These limitations are intentional. The framework should first become a stable, dependable foundation.

# **3. Target architecture**

## **3.1 High-level architecture**

## **NLZ CLI Application**

Application identity · Configuration · Task collection

Bootstrap and command router

Initialization · Arguments · Environment · Mode selection

Interactive interface

Dashboard · Gum · fzf · Prompts

Direct CLI interface

Commands · Arguments · Automation

### **Task execution engine**

Validation · Confirmation · Privileges · Lifecycle · Exit status

Plugin registry

Discovery and metadata

Security

Trust and privileges

Progress engine

Task state and events

Logging engine

Logs and history

Configuration

Application settings

Terminal engine

Capabilities and rendering

Linux operating system

Bash · GNU utilities · Filesystem · Processes

## **3.2 Architectural layers**

The framework shall consist of six logical layers.

| Layer          | Responsibility                                         |
| -------------- | ------------------------------------------------------ |
| Application    | Application identity, default settings and tasks       |
| Interface      | Command routing, menus, user input and output          |
| Orchestration  | Task validation, confirmation and lifecycle management |
| Task API       | Public functions available to plugins                  |
| Infrastructure | Filesystem, logging, configuration, process management |
| Platform       | Bash, Linux and external command-line utilities        |

Dependencies MUST flow towards the lower-level infrastructure.

Infrastructure MUST NOT depend on application-specific tasks or interactive interfaces.

A plugin MUST NOT directly access internal runner state or manipulate the terminal.

## **3.3 Core execution model**

All execution methods MUST converge on the same task runner.

For example, the following operations must execute the same task implementation:

```
# Interactive selection
nlz-admin

# Direct execution
nlz-admin run system.health

# Automation
nlz-admin run system.health --non-interactive --plain

# Machine-readable execution
nlz-admin run system.health --json
```

There MUST NOT be separate business logic implementations for interactive and non-interactive execution.

# **4. Technology stack and compatibility**

## **4.1 Mandatory runtime dependencies**

The framework shall use the following baseline versions. These are proposed compatibility targets, not requirements to install the latest available versions.

| Dependency    | Minimum version | Responsibility                     |
| ------------- | --------------- | ---------------------------------- |
| Bash          | 5.1             | Application and framework logic    |
| GNU coreutils | 8.32            | Filesystem and system utilities    |
| GNU findutils | 4.8             | File discovery                     |
| jq            | 1.6             | Configuration and structured data  |
| util-linux    | 2.37            | Process isolation and file locking |
| GNU sed       | 4.8             | Text processing                    |
| GNU grep      | 3.6             | Text filtering                     |

## **4.2 Interactive dependencies**

| Dependency     | Minimum version | Responsibility                            |
| -------------- | --------------- | ----------------------------------------- |
| Gum            | 0.14.5          | Menus, prompts, confirmations and styling |
| fzf            | 0.48.0          | Searchable task browser and previews      |
| tput / ncurses | 6.2             | Terminal capabilities                     |
| stty           | Coreutils       | Terminal state management                 |

Gum and fzf shall be mandatory for the full interactive experience but MUST NOT be required for plain or JSON execution.

The selected tools provide the necessary building blocks for styled shell interfaces, confirmations, selection menus and dynamic preview windows.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub+2



Minimum supported versions MUST be tested explicitly before the v1.0 release.

## **4.3 Conditional dependencies**

| Dependency | Required when                        |
| ---------- | ------------------------------------ |
| sudo       | A task requires privilege escalation |
| systemctl  | A task interacts with systemd        |
| apt-get    | A task manages Debian-based packages |
| dnf        | A task manages Fedora-based packages |
| tar        | A task creates or extracts archives  |
| sha256sum  | A task verifies file integrity       |

Task-specific dependencies MUST be declared in task metadata.

Missing task-specific dependencies MUST NOT prevent the framework from starting or unrelated tasks from running.

## **4.4 Development dependencies**

| Tool         | Purpose                                |
| ------------ | -------------------------------------- |
| ShellCheck   | Static analysis                        |
| shfmt        | Consistent formatting                  |
| Bats-core    | Automated testing                      |
| Bats-support | Test helpers                           |
| Bats-assert  | Test assertions                        |
| Git          | Version control                        |
| Expect       | Automated terminal interaction testing |
| VHS          | Optional terminal demonstrations       |

Development dependencies MUST NOT be required by end users.

## **4.5 Supported platforms**

Initial support shall target:

| Platform                           | Support level                         |
| ---------------------------------- | ------------------------------------- |
| Debian 12 and newer                | Primary                               |
| Ubuntu 22.04 LTS and newer         | Primary                               |
| Fedora                             | Primary, currently supported releases |
| Rocky Linux 9 and newer            | Secondary                             |
| AlmaLinux 9 and newer              | Secondary                             |
| Arch Linux                         | Secondary                             |
| WSL2 with a supported distribution | Secondary                             |
| Alpine Linux                       | Not supported in v1.0                 |
| macOS                              | Not supported                         |
| Windows native                     | Not supported                         |

Platform support is conditional on the required dependency versions being available.

The framework MUST NOT assume that every Linux system uses systemd or a specific package manager.

# **5. Repository structure**

## **5.1 Mandatory repository layout**

```
nlz-cli/
│
├── VERSION
├── README.md
├── LICENSE
├── CHANGELOG.md
├── CONTRIBUTING.md
├── SECURITY.md
├── DEVELOPMENT.md
├── AGENTS.md
├── Makefile
│
├── bin/
│   └── nlz
│
├── lib/
│   └── nlz/
│       ├── bootstrap.sh
│       ├── core.sh
│       ├── constants.sh
│       ├── errors.sh
│       ├── cli.sh
│       ├── config.sh
│       ├── paths.sh
│       ├── dependencies.sh
│       ├── platform.sh
│       ├── security.sh
│       ├── terminal.sh
│       ├── theme.sh
│       ├── ui.sh
│       ├── dashboard.sh
│       ├── browser.sh
│       ├── prompts.sh
│       ├── registry.sh
│       ├── metadata.sh
│       ├── validation.sh
│       ├── runner.sh
│       ├── worker.sh
│       ├── process.sh
│       ├── progress.sh
│       ├── logging.sh
│       ├── history.sh
│       ├── state.sh
│       ├── output.sh
│       ├── doctor.sh
│       └── task-api.sh
│
├── config/
│   └── defaults.json
│
├── themes/
│   ├── midnight.json
│   ├── daylight.json
│   ├── monochrome.json
│   └── minimal.json
│
├── schemas/
│   ├── application.schema.json
│   ├── config.schema.json
│   ├── theme.schema.json
│   ├── task.schema.json
│   ├── result.schema.json
│   └── history.schema.json
│
├── templates/
│   ├── application/
│   │   ├── bin/
│   │   ├── config/
│   │   ├── tasks.d/
│   │   └── README.md
│   └── task.sh
│
├── examples/
│   ├── hello-world/
│   └── sysadmin/
│       ├── bin/
│       │   └── nlz-admin
│       ├── application.json
│       ├── config/
│       └── tasks.d/
│           ├── system.health.sh
│           ├── system.info.sh
│           ├── system.updates.sh
│           └── system.backup.sh
│
├── tests/
│   ├── unit/
│   ├── integration/
│   ├── terminal/
│   ├── security/
│   ├── fixtures/
│   └── helpers/
│
├── scripts/
│   ├── install.sh
│   ├── uninstall.sh
│   ├── lint.sh
│   ├── format.sh
│   ├── test.sh
│   └── release.sh
│
├── docs/
│   ├── architecture.md
│   ├── getting-started.md
│   ├── application-development.md
│   ├── plugin-development.md
│   ├── task-api.md
│   ├── cli-reference.md
│   ├── configuration.md
│   ├── theming.md
│   ├── security.md
│   ├── troubleshooting.md
│   └── development-plan.md
│
└── .github/
    ├── workflows/
    │   ├── lint.yml
    │   ├── tests.yml
    │   └── release.yml
    └── ISSUE_TEMPLATE/
```

The `Makefile` is only a development convenience for invoking scripts. It MUST NOT compile anything or be required to install and execute the framework.

## **5.2 Module responsibilities**

Each module MUST have a single primary responsibility.

| Module            | Responsibility                                  |
| ----------------- | ----------------------------------------------- |
| `bootstrap.sh`    | Initialize the framework                        |
| `core.sh`         | Common internal utilities                       |
| `constants.sh`    | Internal constants and version information      |
| `errors.sh`       | Error definitions and reporting                 |
| `cli.sh`          | Parse arguments and route commands              |
| `config.sh`       | Load, merge and validate configuration          |
| `paths.sh`        | Resolve filesystem locations                    |
| `dependencies.sh` | Validate required commands                      |
| `platform.sh`     | Detect operating system capabilities            |
| `security.sh`     | Validate trusted paths and privileges           |
| `terminal.sh`     | Detect and manage terminal state                |
| `theme.sh`        | Resolve semantic visual styles                  |
| `ui.sh`           | Reusable UI components                          |
| `dashboard.sh`    | Main interactive dashboard                      |
| `browser.sh`      | Searchable task selection                       |
| `prompts.sh`      | User input and confirmations                    |
| `registry.sh`     | Discover and index plugins                      |
| `metadata.sh`     | Parse plugin metadata                           |
| `validation.sh`   | Validate metadata and task arguments            |
| `runner.sh`       | Orchestrate task execution                      |
| `worker.sh`       | Execute a selected plugin in a separate process |
| `process.sh`      | Process groups and cancellation                 |
| `progress.sh`     | Progress reporting and rendering                |
| `logging.sh`      | Persistent logs                                 |
| `history.sh`      | Query and maintain run history                  |
| `state.sh`        | Runtime and persistent state                    |
| `output.sh`       | Plain, styled and JSON output                   |
| `doctor.sh`       | Environment diagnostics                         |
| `task-api.sh`     | Public plugin functions                         |

## **5.3 Module loading rules**

Modules MUST:

- Be safe to source more than once.
- Define functions and constants without executing application workflows.
- Use explicit initialization functions.
- Avoid circular dependencies.
- Avoid changing shell options, traps or the working directory when sourced.
- Never unexpectedly terminate the parent process.

Example module structure:

```
#!/usr/bin/env bash

[[ ${_NLZ_LOGGING_LOADED:-0} == 1 ]] && return 0
readonly _NLZ_LOGGING_LOADED=1

_nlz_logging_init() {
    # Initialization logic.
    return 0
}

_nlz_logging_write() {
    # Internal implementation.
    return 0
}
```

# **6. Bash engineering standards**

## **6.1 Executable initialization**

Every executable framework entrypoint and worker MUST use:

```
#!/usr/bin/env bash

set -Eeuo pipefail
shopt -s inherit_errexit

umask 077
```

Library modules MUST NOT independently enable or disable strict mode.

Critical operations MUST explicitly check their return values. Strict mode is supplementary protection, not a replacement for error handling.

## **6.2 Naming conventions**

| Element                    | Convention           | Example              |
| -------------------------- | -------------------- | -------------------- |
| Public framework functions | `nlz_` prefix        | `nlz_main`           |
| Public task functions      | `task_` prefix       | `task_progress`      |
| Internal functions         | `_nlz_` prefix       | `_nlz_registry_load` |
| Global configuration       | `NLZ_` prefix        | `NLZ_APP_ID`         |
| Internal global state      | `_NLZ_` prefix       | `_NLZ_WORKER_PID`    |
| Local variables            | snake_case           | `task_id`            |
| Constants                  | Uppercase            | `NLZ_API_VERSION`    |
| File names                 | Lowercase            | `task-api.sh`        |
| Task IDs                   | Dot-separated        | `system.health`      |
| Application IDs            | Lowercase kebab-case | `nlz-admin`          |

## **6.3 Mandatory coding rules**

1. Quote variable expansions unless an explicitly documented exception is necessary.
2. Use arrays to construct commands and argument lists.
3. Never use `eval`.
4. Never execute configuration or metadata as Bash code.
5. Declare function-local variables using `local`.
6. Use `printf` rather than `echo` for framework output.
7. Use `read -r` when reading text.
8. Use `[[ ... ]]` for Bash conditional expressions.
9. Use `--` before positional file arguments where the invoked utility supports it.
10. Use NUL-delimited file discovery where arbitrary filenames are permitted.
11. Do not parse the output of `ls`.
12. Do not use global `IFS` modifications.
13. Never discard an unexpected error using an undocumented `|| true`.
14. Check numeric input before using it in arithmetic expressions.
15. Do not invoke arbitrary commands through `bash -c` using interpolated user input.
16. Use temporary files only inside framework-managed private directories.
17. Do not introduce global variables without documenting their ownership.
18. Do not place application-specific logic in framework modules.
19. Do not use command substitution for functions that must modify parent-shell state.
20. Never use an untrusted string as a `printf` format.

## **6.4 Formatting**

Use the following configuration:

```
# .editorconfig

root = true

[*]
charset = utf-8
end_of_line = lf
insert_final_newline = true
trim_trailing_whitespace = true

[*.sh]
indent_style = space
indent_size = 4
```

Formatter:

```
shfmt -i 4 -ci -bn -w
```

Every committed Bash file MUST pass ShellCheck. Exceptions MUST be narrowly scoped and accompanied by an explanatory comment.

# **7. Application architecture**

The framework MUST distinguish between reusable infrastructure and a concrete application.

## **7.1 Application manifest**

Every application MUST provide an `application.json` file.

Example:

```
{
  "schema_version": 1,
  "id": "nlz-admin",
  "name": "NLZ System Administration",
  "version": "0.1.0",
  "description": "Linux system administration toolbox",
  "framework_api": 1,
  "tasks_directory": "tasks.d",
  "default_theme": "midnight",
  "default_command": "dashboard"
}
```

### **Required properties**

| Property          | Type    | Requirement                     |
| ----------------- | ------- | ------------------------------- |
| `schema_version`  | Integer | Must equal `1`                  |
| `id`              | String  | Unique application identifier   |
| `name`            | String  | Human-readable application name |
| `version`         | String  | Semantic version                |
| `description`     | String  | Application description         |
| `framework_api`   | Integer | Required framework API version  |
| `tasks_directory` | String  | Relative task directory         |
| `default_theme`   | String  | Default theme ID                |
| `default_command` | String  | `dashboard` or `tasks`          |

Unknown manifest fields MUST be rejected in schema version 1.

Relative manifest paths MUST resolve inside the application directory.

## **7.2 Application entrypoint**

A concrete application should require little more than:

```
#!/usr/bin/env bash

set -Eeuo pipefail

APP_ROOT="$(
    cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." &&
    pwd -P
)"

source "${NLZ_FRAMEWORK_ROOT}/lib/nlz/bootstrap.sh"

nlz_main \
    --application "$APP_ROOT/application.json" \
    "$@"
```

The generated production entrypoint MUST contain a deterministic mechanism to locate the installed framework. It MUST NOT rely on an unset environment variable.

## **7.3 Application isolation**

Each application MUST have independent:

- Configuration.
- Task registry.
- Logs.
- Execution history.
- Themes and overrides.
- Runtime state.

Running `nlz-admin` MUST NOT overwrite the history or configuration of another NLZ application.

# **8. Command-line interface specification**

## **8.1 Framework management commands**

The `nlz` executable shall manage the framework itself.

| Command                  | Behavior                          |
| ------------------------ | --------------------------------- |
| `nlz --help`             | Display framework help            |
| `nlz --version`          | Display framework version         |
| `nlz doctor`             | Validate framework installation   |
| `nlz init APP_ID`        | Generate a new application        |
| `nlz validate PATH`      | Validate an application           |
| `nlz task new TASK_ID`   | Generate a task template          |
| `nlz task validate FILE` | Validate task metadata and syntax |

## **8.2 Application commands**

Every generated application MUST automatically provide these commands.

| Command               | Behavior                                   |
| --------------------- | ------------------------------------------ |
| `APP`                 | Open dashboard when interactive            |
| `APP dashboard`       | Explicitly open dashboard                  |
| `APP tasks`           | List available tasks                       |
| `APP tasks --json`    | Return task registry as JSON               |
| `APP task show ID`    | Display task metadata                      |
| `APP run ID`          | Execute a task                             |
| `APP history`         | Display execution history                  |
| `APP history --json`  | Return history as JSON                     |
| `APP logs RUN_ID`     | Display stored task output                 |
| `APP config show`     | Display effective configuration            |
| `APP doctor`          | Validate application environment           |
| `APP completion bash` | Generate Bash completion                   |
| `APP --help`          | Display application help                   |
| `APP --version`       | Display application and framework versions |

## **8.3 Global flags**

| Flag                | Behavior                           |
| ------------------- | ---------------------------------- |
| `-h`, `--help`      | Display relevant help              |
| `--version`         | Display version                    |
| `--plain`           | Use unstyled output                |
| `--json`            | Use structured JSON output         |
| `--non-interactive` | Prohibit interactive prompts       |
| `--no-color`        | Disable ANSI colors                |
| `--color MODE`      | Accept `auto`, `always`, `never`   |
| `--theme NAME`      | Override selected theme            |
| `--config FILE`     | Use an explicit user configuration |
| `--verbose`         | Include additional diagnostics     |
| `--debug`           | Enable framework debugging         |
| `--quiet`           | Suppress optional console messages |

`--quiet` MUST NOT suppress errors, required confirmations or persistent run logs.

## **8.4 Run-specific flags**

| Flag                | Behavior                                       |
| ------------------- | ---------------------------------------------- |
| `--yes`, `-y`       | Explicitly approve ordinary confirmations      |
| `--dry-run`         | Execute a supported task's planning function   |
| `--timeout SECONDS` | Set maximum permitted execution duration       |
| `--no-progress`     | Disable live progress rendering                |
| `-- ARGUMENTS`      | Pass remaining arguments unchanged to the task |

Example:

```
nlz-admin run system.backup \
    --non-interactive \
    --plain \
    --yes \
    --timeout 120 \
    -- \
    --destination "/mnt/backup"
```

## **8.5 Argument parsing rules**

- Unknown options MUST return exit code `2`.
- Missing option values MUST return exit code `2`.
- Missing required command arguments MUST return exit code `2`.
- Boolean flags may appear once or repeatedly without changing meaning.
- Duplicate value-bearing flags MUST be rejected.
- `--plain` and `--json` are mutually exclusive.
- `--quiet` and `--verbose` are mutually exclusive.
- `--quiet` and `--debug` are mutually exclusive.
- `--json` implicitly enables non-interactive execution.
- Framework flags MUST appear before the `--` separator.
- Task arguments MUST be passed unchanged as a Bash array.
- Help MUST be available even when UI dependencies are missing.
- Unknown commands MUST NOT be interpreted as task IDs.
- The parser MUST accept both `--theme midnight` and `--theme=midnight`.

# **9. Execution and presentation modes**

Interactivity and output formatting shall be treated as separate concerns.

## **9.1 Mode selection**

### **Execution mode decision simulator**

Change the environment and command flags to inspect the intended behavior.

Terminal input and output are available

Gum and fzf are available

\--non-interactive

\--plain

\--json

Presentation

**Styled**

Prompts

**Gum**

Live progress

**Enabled**

Dashboard

**Available**

## **9.2 Interactive dashboard mode**

Requirements:

- Requires an appropriate TTY.
- Requires compatible Gum and fzf versions.
- Provides application menus.
- Provides interactive confirmations.
- Supports live progress and rolling logs.
- Restores the terminal on exit.

## **9.3 Styled direct CLI mode**

Requirements:

- Executes a task without opening the dashboard.
- Provides formatted headings and result summaries.
- Allows prompts when explicitly permitted by terminal conditions.
- Uses the same execution engine as the dashboard.

## **9.4 Plain mode**

Requirements:

- No ANSI escape sequences.
- No cursor repositioning.
- No animated output.
- No alternate screen.
- No Unicode-dependent status indicators.
- No continuous terminal redraws.
- Compatible with cron, SSH, CI and redirected output.
- Text-based prompts allowed only when a TTY is available and non-interactive mode is not enabled.

## **9.5 JSON mode**

Requirements:

- Exactly one valid JSON document on stdout.
- No human-readable text on stdout outside that document.
- No ANSI escape sequences.
- No interactive prompts.
- Diagnostics sent to stderr.
- Task stdout and stderr captured separately.
- Exit codes remain meaningful.
- Output conforms to the documented versioned schema.

## **9.6 Fallback behavior**

When Gum or fzf is unavailable:

- Direct task execution MUST remain functional.
- The framework MUST fall back to plain presentation.
- An explicit dashboard request MUST fail with an actionable dependency message.
- The default command without a usable dashboard MUST display the task list and usage guidance.
- No implicit dependency installation may occur.

# **10. Filesystem and installation architecture**

The framework shall follow the XDG Base Directory Specification for user configuration, state, data and runtime files.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://specifications.freedesktop.org\&sz=32)

specifications.freedesktop.org+1



## **10.1 User installation**

```
~/.local/
├── bin/
│   ├── nlz
│   └── nlz-admin
│
├── share/
│   ├── nlz-cli/
│   │   ├── lib/
│   │   ├── themes/
│   │   ├── schemas/
│   │   └── templates/
│   │
│   └── nlz-admin/
│       ├── application.json
│       └── tasks.d/
│
└── state/
    └── nlz-admin/
        ├── runs/
        └── locks/
```

## **10.2 System-wide installation**

```
/usr/local/bin/nlz
/usr/local/bin/nlz-admin

/usr/local/share/nlz-cli/
/usr/local/share/nlz-admin/

/etc/nlz-admin/
```

A system-wide installation MUST NOT cause user task runs to execute as root.

## **10.3 Application paths**

| Purpose              | Path                                                  |
| -------------------- | ----------------------------------------------------- |
| User configuration   | `${XDG_CONFIG_HOME:-$HOME/.config}/APP_ID`            |
| User task plugins    | `${XDG_DATA_HOME:-$HOME/.local/share}/APP_ID/tasks.d` |
| Persistent state     | `${XDG_STATE_HOME:-$HOME/.local/state}/APP_ID`        |
| Cache                | `${XDG_CACHE_HOME:-$HOME/.cache}/APP_ID`              |
| Runtime              | `$XDG_RUNTIME_DIR/APP_ID`                             |
| Runtime fallback     | Private directory created with `mktemp -d`            |
| System configuration | `/etc/APP_ID/config.json`                             |

Relative XDG environment paths MUST be ignored in favor of valid defaults.

## **10.4 Permissions**

| Resource                      | Required permissions |
| ----------------------------- | -------------------- |
| User configuration directory  | `0700`               |
| State directory               | `0700`               |
| Run directory                 | `0700`               |
| Temporary directory           | `0700`               |
| Log files                     | `0600`               |
| Result files                  | `0600`               |
| User configuration files      | `0600`               |
| Installed executable          | `0755`               |
| Installed framework libraries | `0644`               |

Existing unsafe directories MUST be reported rather than silently trusted.

# **11. Configuration system**

## **11.1 Configuration format**

All persistent configuration MUST use JSON.

The framework MUST NOT use executable Bash configuration files.

Example:

```
{
  "schema_version": 1,
  "ui": {
    "theme": "midnight",
    "color": "auto",
    "unicode": "auto",
    "alternate_screen": true,
    "refresh_interval_ms": 250,
    "log_preview_lines": 8
  },
  "execution": {
    "default_timeout_seconds": 0,
    "cancel_grace_seconds": 5,
    "allow_user_plugins": true
  },
  "logging": {
    "level": "info",
    "retention_days": 30,
    "max_runs": 1000
  },
  "security": {
    "allow_root_execution": false,
    "allow_symlink_plugins": false
  }
}
```

## **11.2 Configuration precedence**

The effective configuration MUST be calculated in the following order.

1

**Framework defaults**

Built-in mandatory baseline

2

**Application defaults**

Application-specific settings

3

**System configuration**

/etc/APP_ID/config.json

4

**User configuration**

XDG configuration directory or --config

5

**Environment overrides**

Documented NLZ\_\* variables

6

**Command-line flags**

Highest ordinary configuration priority

Higher layers override lower layers. Mandatory security restrictions are applied separately and cannot be bypassed through ordinary configuration.

## **11.3 Merge rules**

- Objects are recursively merged.
- Arrays are replaced, not concatenated.
- Scalar values are replaced.
- Unknown properties are rejected.
- Incorrect data types are rejected.
- Invalid enumeration values are rejected.
- Explicit JSON `null` values are rejected unless permitted by the schema.
- Missing optional fields receive their documented defaults.
- Malformed configuration prevents execution, except for help, version and diagnostic commands.

## **11.4 Environment overrides**

Only documented environment variables shall be recognized.

| Variable             | Purpose                         |
| -------------------- | ------------------------------- |
| `NLZ_FRAMEWORK_ROOT` | Framework installation location |
| `NLZ_CONFIG_FILE`    | Alternative user configuration  |
| `NLZ_THEME`          | Theme override                  |
| `NLZ_COLOR`          | Color policy                    |
| `NLZ_LOG_LEVEL`      | Diagnostic verbosity            |
| `NO_COLOR`           | Disable color by default        |

Arbitrary environment variables MUST NOT be imported into configuration automatically.

## **11.5 Validation ranges**

| Setting             | Valid range     |
| ------------------- | --------------- |
| Refresh interval    | 100–2000 ms     |
| Log preview lines   | 1–50            |
| Timeout             | 0–86400 seconds |
| Cancellation grace  | 1–30 seconds    |
| Retention days      | 1–3650          |
| Maximum stored runs | 1–100000        |

A timeout of zero means no timeout.

# **12. Plugin architecture**

This is the most important extension mechanism of the framework.

## **12.1 Task file format**

Every task MUST be a Bash file with a declarative metadata header.

Example:

```
#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: system.health
# TITLE: System Health Snapshot
# DESC: Inspect disk usage, memory and failed services.
# CATEGORY: Diagnostics
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# REQUIRES: df free systemctl
# PROGRESS: determinate
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 100
# TAGS: system health diagnostics
# END-METADATA

run_task() {
    task_stage "Checking filesystem"
    task_exec df -h / || return $?
    task_progress 33 "Filesystem checked"

    task_stage "Checking memory"
    task_exec free -h || return $?
    task_progress 66 "Memory checked"

    task_stage "Checking services"
    task_exec systemctl --failed --no-pager || return $?

    task_progress 100 "Health check complete"
    task_success "System inspection completed"
}
```

## **12.2 Metadata fields**

| Field         | Required | Default         | Allowed value                           |
| ------------- | -------- | --------------- | --------------------------------------- |
| `NLZ-TASK`    | Yes      | —               | `1`                                     |
| `ID`          | Yes      | —               | Valid task ID                           |
| `TITLE`       | Yes      | —               | Nonempty string                         |
| `DESC`        | Yes      | —               | Nonempty string                         |
| `CATEGORY`    | No       | `General`       | String                                  |
| `VERSION`     | Yes      | —               | Semantic version                        |
| `API`         | Yes      | —               | `1`                                     |
| `SUDO`        | Yes      | —               | `yes`, `no`                             |
| `CONFIRM`     | Yes      | —               | `yes`, `no`                             |
| `RISK`        | Yes      | —               | `read-only`, `modifying`, `destructive` |
| `REQUIRES`    | No       | Empty           | Space-separated command names           |
| `PROGRESS`    | No       | `indeterminate` | `determinate`, `indeterminate`, `none`  |
| `INTERACTIVE` | No       | `no`            | `yes`, `no`                             |
| `DRY_RUN`     | No       | `no`            | `yes`, `no`                             |
| `ORDER`       | No       | `100`           | Integer 0–9999                          |
| `TAGS`        | No       | Empty           | Space-separated tags                    |

## **12.3 Metadata validation**

The parser MUST:

- Read only the metadata header.
- Stop at `# END-METADATA`.
- Reject missing mandatory fields.
- Reject duplicate fields.
- Reject unknown fields.
- Reject invalid API versions.
- Reject control characters.
- Reject embedded carriage returns and tabs.
- Reject oversized metadata headers.
- Never source the task during discovery.
- Never execute substitutions contained in metadata.

Maximum header size: 16 KiB.

Maximum title length: 100 characters.

Maximum description length: 500 characters.

Task IDs MUST match:

```
^[a-z][a-z0-9]*(\.[a-z][a-z0-9-]*)+$
```

Maximum task ID length: 64 characters.

Valid examples:

```
system.health
system.backup
docker.container.list
network.dns.lookup
development.git.cleanup
```

Invalid examples:

```
System.Health
system health
../backup
system;backup
system..health
```

## **12.4 Cross-field validation**

| Condition           | Mandatory behavior                      |
| ------------------- | --------------------------------------- |
| `RISK: modifying`   | `CONFIRM` must be `yes`                 |
| `RISK: destructive` | `CONFIRM` must be `yes`                 |
| `DRY_RUN: yes`      | Task must implement `plan_task`         |
| `INTERACTIVE: yes`  | Reject non-interactive actual execution |
| Unsupported API     | Mark task unavailable                   |
| Missing dependency  | Mark task unavailable                   |
| Duplicate task ID   | Disable all conflicting definitions     |
| Invalid metadata    | Exclude task from executable registry   |

Risk metadata is advisory information supplied by trusted plugin authors; it is not proof that a plugin is safe.

## **12.5 Plugin discovery**

Discovery locations:

1. Application-provided `tasks.d/`.
2. System-installed application plugins.
3. User-specific application plugins, if enabled.

Discovery MUST:

- Be non-recursive.
- Consider only regular files ending in `.sh`.
- Reject symlinks by default.
- Validate ownership and write permissions.
- Parse metadata without executing plugin code.
- Produce deterministic results.
- Detect duplicate IDs.
- Check task availability.
- Preserve diagnostics for invalid plugins.

The task registry MUST be sorted by:

1. `ORDER`, ascending.
2. Category, ascending.
3. Task ID, ascending.

File names MUST NOT determine the task identity.

## **12.6 Registry representation**

The canonical registry shall be JSON.

```
{
  "schema_version": 1,
  "tasks": [
    {
      "id": "system.health",
      "title": "System Health Snapshot",
      "category": "Diagnostics",
      "description": "Inspect system resources.",
      "version": "1.0.0",
      "api": 1,
      "available": true,
      "unavailable_reasons": [],
      "sudo": false,
      "confirmation": false,
      "risk": "read-only",
      "requires": [
        "df",
        "free",
        "systemctl"
      ],
      "progress": "determinate",
      "interactive": false,
      "dry_run": false,
      "order": 100
    }
  ]
}
```

The internal registry MAY contain canonical file paths, but public JSON output SHOULD omit them unless explicitly requested for diagnostics.

## **12.7 Task execution interface**

Every plugin MUST define:

```
run_task() {
    # Actual task implementation.
}
```

Optional hooks:

```
validate_task() {
    # Validate task arguments and prerequisites.
}

plan_task() {
    # Report intended operations without modifying state.
}
```

All hooks receive the same task arguments through `"$@"`.

Hook rules:

| Hook            | Behavior                                   |
| --------------- | ------------------------------------------ |
| `validate_task` | Must not modify system state               |
| `plan_task`     | Must not perform the planned modifications |
| `run_task`      | Performs actual task execution             |

Plugins MUST NOT perform operational work at the top level when sourced.

Task functions MUST return meaningful exit statuses and MUST NOT call `exit` during normal execution.

The framework cannot enforce that arbitrary trusted Bash code is side-effect-free; validation and dry-run behavior must be verified by testing.

# **13. Public task API**

Plugin authors MUST use documented public functions rather than internal framework functions.

## **13.1 Logging API**

```
task_info "Message"
task_success "Message"
task_warn "Message"
task_error "Message"
task_debug "Message"
```

These functions MUST:

- Write structured log events.
- Apply consistent severity levels.
- Avoid terminal manipulation.
- Respect configured verbosity for console output.
- Never expose secrets intentionally.
- Return nonzero only if the logging operation itself fails.

`task_error` does not automatically terminate the task.

Example:

```
if [[ ! -d "$destination" ]]; then
    task_error "Destination does not exist"
    return 1
fi
```

## **13.2 Progress API**

```
task_progress PERCENT "Message"
task_stage "Message"
```

Rules:

- Percentage MUST be an integer between 0 and 100.
- Invalid percentages MUST be rejected.
- Progress MUST be monotonically nondecreasing.
- Stage messages MUST be bounded in length.
- Progress updates MUST NOT directly render terminal output.
- Progress updates MUST NOT imply task success.
- Only a successful worker exit may establish final success.

## **13.3 Command execution API**

```
task_exec COMMAND [ARGUMENTS...]
```

Example:

```
task_exec tar -czf "$archive" -- "$source"
```

Requirements:

- Execute the provided argument array without `eval`.
- Preserve the original argument boundaries.
- Capture command output.
- Record the command's exit status.
- Return the command's original exit status.
- Never automatically elevate privileges.
- Never print potentially sensitive argument values by default.

## **13.4 Privileged command API**

```
task_sudo COMMAND [ARGUMENTS...]
```

Requirements:

- Require `SUDO: yes`.
- Require successful privilege preflight.
- Execute with `sudo -n --`.
- Never request passwords from the background worker.
- Preserve the privileged command's exit status.
- Record that privilege elevation was used.
- Return a permission error when elevation is unavailable.

Example:

```
task_sudo apt-get update || return $?
```

This API is a framework contract, not an operating-system security boundary that can prevent trusted Bash code from invoking `sudo` independently.

## **13.5 Dependency API**

```
task_require COMMAND [COMMAND...]
```

Returns zero only when all requested commands are available.

Task-specific dependencies declared in metadata MUST already have been validated by the runner.

## **13.6 Data result API**

```
task_result_json JSON_OBJECT
```

Example:

```
task_result_json '{
  "files_processed": 12,
  "archive_created": true
}'
```

Requirements:

- Validate JSON before storing it.
- Accept one JSON object.
- Reject invalid JSON.
- Replace any previously submitted task result.
- Store the result atomically.
- Enforce a maximum size of 1 MiB.
- Include the object under the final result's `data` property.

The worker MUST NOT directly print the framework's final JSON response.

## **13.7 User interaction API**

```
task_confirm "Message"
task_input "Prompt" "Default"
task_secret "Prompt"
task_choose "Prompt" OPTION [OPTION...]
```

These functions are permitted only for foreground interactive tasks.

For background or non-interactive tasks:

- The function MUST return a documented interaction-unavailable error.
- The framework MUST NOT block indefinitely.
- The framework MUST NOT unexpectedly read stdin.

`task_secret` MUST disable terminal echo and MUST NOT persist the entered value.

## **13.8 Cancellation API**

```
task_cancelled
```

Returns:

| Exit code | Meaning                             |
| --------- | ----------------------------------- |
| `0`       | Cancellation has been requested     |
| `1`       | Cancellation has not been requested |

Long-running Bash loops SHOULD periodically check this function.

## **13.9 Public context variables**

| Variable                | Meaning                          |
| ----------------------- | -------------------------------- |
| `NLZ_APP_ID`            | Application ID                   |
| `NLZ_TASK_ID`           | Current task ID                  |
| `NLZ_RUN_ID`            | Unique run identifier            |
| `NLZ_RUN_DIR`           | Current private run directory    |
| `NLZ_TASK_TMP_DIR`      | Private task temporary directory |
| `NLZ_DRY_RUN`           | `0` or `1`                       |
| `NLZ_NON_INTERACTIVE`   | `0` or `1`                       |
| `NLZ_OUTPUT_MODE`       | `styled`, `plain`, `json`        |
| `NLZ_FRAMEWORK_VERSION` | Framework version                |
| `NLZ_TASK_API_VERSION`  | Task API version                 |

These variables are read-only by contract within plugin execution.

Internal variables beginning with `_NLZ_` MUST NOT be accessed by plugins.

# **14. Task execution engine**

## **14.1 Lifecycle**

Every task execution MUST follow a deterministic lifecycle.

1

**Resolve task**

Find task by stable ID

2

**Validate**

Metadata · dependencies · arguments · trust

3

**Prepare run**

Create run ID · logs · private directories

4

**Confirm operation**

Risk policy · explicit user approval

5

**Privilege preflight**

Authenticate if required

6

**Start worker**

Separate Bash process · isolated process group

7

**Monitor**

Progress · logs · timeout · cancellation

8

**Collect result**

Worker exit status · task data

9

**Finalize**

Persist result · restore terminal · clean up

10

**Return**

Render summary · return correct exit code

No worker MUST start until validation, confirmation and privilege preflight have succeeded.

## **14.2 Execution states**

The following states constitute the complete state model for v1.0.

| State         | Meaning                                           |
| ------------- | ------------------------------------------------- |
| `created`     | Run record initialized                            |
| `validating`  | Task and environment validation                   |
| `preparing`   | Confirmation and privilege preflight              |
| `running`     | Worker executing                                  |
| `cancelling`  | Termination requested                             |
| `success`     | Worker completed with exit code zero              |
| `failed`      | Execution or infrastructure failure               |
| `cancelled`   | User or signal cancelled execution                |
| `timed_out`   | Execution exceeded configured timeout             |
| `skipped`     | User declined execution                           |
| `rejected`    | Validation or security policy prevented execution |
| `interrupted` | A previous run ended without finalization         |

The last seven states are terminal states. `interrupted` is assigned during stale-run recovery and is not shown as a normal worker transition in the diagram.

## **14.3 Worker model**

The runner MUST execute tasks in a separate Bash worker process rather than source task implementations into the interactive parent shell.

Conceptual invocation:

```
bash worker.sh \
    --task-file "$task_file" \
    --run-dir "$run_dir" \
    -- \
    "${task_arguments[@]}"
```

The worker shall:

1. Initialize its controlled execution context.
2. Enable strict mode.
3. Load the public task API.
4. Source the selected trusted plugin.
5. Verify the required task functions.
6. Invoke the correct hook.
7. Preserve its exit status.
8. Write worker-level result information.
9. Exit.

The worker MUST NOT render the main dashboard or progress screen.

## **14.4 Process isolation**

Background tasks MUST run in a dedicated Linux process group or session.

The preferred implementation shall use util-linux `setsid` with a tested worker handshake to identify the actual worker PID and process group.

The framework MUST NOT assume that `$!` is always the worker's process-group ID.

Before allowing task work to begin, the runner MUST establish and validate the process-group identity.

The runner MUST never signal its own process group when cancelling a task.

## **14.5 Foreground tasks**

Tasks marked `INTERACTIVE: yes` MUST use a dedicated foreground execution path with proper terminal foreground-process handling.

Such tasks:

- MUST NOT display a continuously redrawing progress screen.
- MAY request user input.
- MUST retain terminal access.
- MUST still produce a run record.
- MUST be rejected in non-interactive mode.

The framework MUST NOT implement foreground interactive tasks merely by giving a detached background worker access to `/dev/tty`; terminal job-control behavior must be implemented and tested explicitly.

# **15. Run state and progress communication**

## **15.1 Run directory**

Each invocation MUST have a unique run directory.

```
runs/
└── 20261214T131700Z-a8c7d91e/
    ├── metadata.json
    ├── state.json
    ├── progress.json
    ├── stdout.log
    ├── stderr.log
    ├── output.log
    ├── events.jsonl
    ├── task-result.json
    ├── result.json
    └── run.lock
```

Temporary working data shall reside in a separate private runtime directory and be removed after finalization.

## **15.2 Run identifier**

Run IDs MUST contain:

- UTC timestamp.
- Random suffix.
- Only safe filename characters.

Example:

```
20261214T131700Z-a8c7d91e
```

Directory creation MUST detect collisions and retry. A timestamp alone is insufficient.

## **15.3 Progress document**

```
{
  "schema_version": 1,
  "sequence": 3,
  "percent": 60,
  "stage": "Archiving configuration files",
  "updated_at": "2026-12-14T13:17:04Z"
}
```

Progress updates MUST be written to a temporary file in the same directory and then renamed atomically.

A progress writer MUST NOT truncate the active progress file in place.

Only one task progress writer is supported in API version 1.

## **15.4 Progress modes**

Determinate progress

Archiving files

64%

32 of 50 files processed

Indeterminate progress

⠋ Refreshing package repositories...

Elapsed: 00:12

No progress indicator

Executing system information task...

Rules:

- `determinate` uses reported percentages.
- `indeterminate` uses a spinner and elapsed time.
- `none` uses static execution status.
- The framework MUST NOT fabricate percentages.
- A task reaching 100% is not sufficient evidence of success.
- Failed tasks MUST retain their last reported progress.
- Successful determinate tasks MAY display 100% in the final summary even if the last reported value was lower.

## **15.5 Renderer refresh policy**

Default refresh interval: 250 milliseconds.

The renderer MUST:

- Avoid redrawing unchanged content.
- Avoid launching Gum during every refresh cycle.
- Read a consistent progress snapshot.
- Limit the displayed log tail.
- Detect terminal size changes.
- Avoid unlimited memory consumption when reading large logs.
- Stop rendering before displaying the final result.

# **16. Cancellation, signals and timeouts**

## **16.1 Signal handling**

The framework MUST distinguish between cleanup and cancellation.

Required signal handling:

| Signal     | Behavior                                       |
| ---------- | ---------------------------------------------- |
| `SIGINT`   | Request cancellation                           |
| `SIGTERM`  | Request termination and cancel active task     |
| `SIGHUP`   | Cancel active task and finalize where possible |
| `SIGWINCH` | Mark terminal dimensions for refresh           |
| `EXIT`     | Perform final resource cleanup                 |

Bash signal handling depends on whether the shell is waiting for foreground commands or asynchronous children. Consequently, the runner must explicitly manage worker processes and wait behavior rather than rely on a single cleanup trap.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://www.gnu.org\&sz=32)

gnu.org+1



## **16.2 Cancellation sequence**

1. Record the cancellation request and original signal.
2. Transition the run to `cancelling`.
3. Stop accepting additional task operations where cooperative cancellation is supported.
4. Send `SIGTERM` to the validated worker process group.
5. Wait for the configured grace period, defaulting to five seconds.
6. Send `SIGKILL` to surviving signalable group members if necessary.
7. Reap the worker and any managed helper processes.
8. Determine whether cancellation was completed or could not be guaranteed.
9. Persist the result and restore the terminal.

## **16.3 Cancellation limitations**

The framework MUST NOT claim that every possible Linux subprocess can be terminated.

The following cases require particular care:

- Privileged descendants owned by root.
- Processes that create independent sessions.
- Daemons.
- Processes blocked in uninterruptible kernel operations.
- Commands that delegate work to external services.

Plugins MUST NOT intentionally detach persistent processes unless their purpose explicitly requires it and their behavior is documented.

Privileged commands MUST have task-specific cancellation behavior where needed. A cancellation failure MUST be reported as a failure, not silently marked successful.

## **16.4 Ctrl+C behavior**

During an interactive dashboard task:

- First Ctrl+C requests cancellation.
- A successful cancellation returns the user to a persistent result screen.
- The application may then return to the dashboard.

During a direct CLI task:

- Ctrl+C cancels the task.
- The application terminates with exit code `130`.

## **16.5 Timeout behavior**

A timeout applies to the actual worker execution, not time spent navigating menus or completing confirmation prompts.

On timeout:

- Transition to `cancelling`.
- Execute the termination sequence.
- Record `timed_out` if termination is confirmed.
- Return exit code `124`.

Timeouts MUST NOT be implemented only as a visual spinner timeout.

## **16.6 Cleanup requirements**

Cleanup MUST be idempotent and MUST:

- Restore cursor visibility.
- Restore saved terminal settings.
- Leave the alternate screen only if entered.
- Close owned file descriptors.
- Remove private temporary directories.
- Release owned locks.
- Avoid deleting persistent logs.
- Preserve the correct application exit status.

The framework cannot trap `SIGKILL`; stale-run recovery must handle resulting incomplete records.

# **17. Exit code specification**

The framework MUST preserve actual task exit statuses whenever execution reaches the task.

Framework-generated failures use the following documented codes.

| Exit code | Meaning                                    |
| --------- | ------------------------------------------ |
| `0`       | Success                                    |
| `1`       | General failure                            |
| `2`       | Invalid arguments or usage                 |
| `64`      | Invalid task metadata or manifest          |
| `65`      | Invalid configuration or structured data   |
| `66`      | Task or requested resource not found       |
| `69`      | Missing dependency or unavailable feature  |
| `70`      | Internal framework failure                 |
| `73`      | Cannot create required output              |
| `74`      | Filesystem or I/O failure                  |
| `75`      | Resource temporarily unavailable or locked |
| `77`      | Permission or privilege failure            |
| `78`      | Unsupported configuration or API           |
| `100`     | Confirmation required or declined          |
| `101`     | Interactive input unavailable              |
| `124`     | Execution timeout                          |
| `130`     | Interrupted by Ctrl+C                      |
| `143`     | Terminated by SIGTERM                      |

A command executed by a plugin can naturally return one of these numbers. Therefore the structured result MUST include both the application exit code and its origin.

Example:

```
{
  "exit_code": 69,
  "exit_origin": "framework",
  "task_exit_code": null,
  "status": "rejected"
}
```

Versus:

```
{
  "exit_code": 69,
  "exit_origin": "task",
  "task_exit_code": 69,
  "status": "failed"
}
```

The renderer MUST NOT replace a task failure with a successful return status.

# **18. Security architecture**

## **18.1 Security model**

The framework uses a **trusted-code plugin model**.

It does not provide a sandbox for arbitrary third-party Bash scripts.

Process isolation prevents accidental variable and function collisions. It does not prevent filesystem access, arbitrary command execution or network access.

## **18.2 Root execution**

The framework MUST run as an ordinary user by default.

When executed as root:

- Reject normal application execution unless explicitly permitted by trusted configuration.
- Never load user-writable plugins into a privileged framework instance.
- Use only trusted root-owned framework and plugin directories.

User configuration MUST NOT be able to override mandatory privileged-mode trust restrictions.

## **18.3 Plugin trust policy**

Before sourcing a plugin, validate:

- Canonical file path.
- File ownership.
- Directory ownership.
- Write permissions.
- File type.
- Symlink policy.
- Membership in an authorized plugin directory.
- Bash syntax.

Group-writable or world-writable plugin files MUST be rejected by default.

Plugin directories MUST also be inspected. Validating only the script file is insufficient if an unauthorized user can replace it through directory permissions.

## **18.4 Privilege preflight**

For a task declaring `SUDO: yes`:

1. Validate that `sudo` exists.
2. Complete user confirmation.
3. Check privilege availability.
4. In interactive mode, permit foreground `sudo -v` authentication.
5. In non-interactive mode, use non-interactive authentication checks.
6. Execute privileged commands through `task_sudo`.
7. Fail clearly if credentials or command authorization are unavailable.

Successful `sudo -v` authentication does not guarantee that a particular command is permitted.

The framework MUST NOT create hidden sudo keepalive processes in v1.0.

## **18.5 Confirmation policy**

| Risk                             | Interactive                | Non-interactive                                          |
| -------------------------------- | -------------------------- | -------------------------------------------------------- |
| Read-only, confirmation disabled | Execute                    | Execute                                                  |
| Read-only, confirmation enabled  | Prompt                     | Require `--yes`                                          |
| Modifying                        | Prompt or explicit `--yes` | Require `--yes`                                          |
| Destructive                      | Typed task-ID confirmation | Require `--yes` and explicit destructive acknowledgement |

For destructive automation, define:

```
APP run task.id \
    --non-interactive \
    --yes \
    --acknowledge-risk task.id
```

The acknowledgement MUST exactly match the task ID.

`--acknowledge-risk` is reserved for destructive tasks and MUST be rejected when it does not match the requested task.

Confirmation prompts MUST default to refusal.

An interrupted or failed confirmation process MUST NOT be interpreted as approval.

## **18.6 Dry-run policy**

A dry run MUST:

- Be explicitly supported by task metadata.
- Invoke `plan_task`, not `run_task`.
- Skip normal operational privilege elevation.
- Never intentionally perform planned modifications.
- Record that the invocation was a dry run.
- Return a failure when the task cannot generate a valid plan.

Dry-run support is implemented and tested by the individual plugin.

## **18.7 Additional security requirements**

- Never execute data received from JSON configuration.
- Never interpolate untrusted strings into executable shell code.
- Never enable Bash execution tracing around secrets.
- Never persist passwords or tokens intentionally.
- Sanitize displayed command output to prevent terminal-control injection.
- Treat logs as sensitive user data.
- Reject path traversal in task IDs and run IDs.
- Use private directories and restrictive permissions.
- Never download and execute plugin code automatically.
- Never install dependencies without explicit user action.

# **19. Logging and persistent history**

## **19.1 Log architecture**

Each execution MUST produce independent output files.

| File           | Purpose                                |
| -------------- | -------------------------------------- |
| `stdout.log`   | Raw task standard output               |
| `stderr.log`   | Raw task standard error                |
| `output.log`   | Combined output for the rolling viewer |
| `events.jsonl` | Structured task and framework events   |
| `result.json`  | Authoritative final run result         |

The runner MUST wait for managed output-capture processes to finish before finalizing logs.

Combined output ordering is best-effort because stdout and stderr are independent streams.

Raw output MUST be preserved. Sanitization applies to rendering, not the original diagnostic files.

## **19.2 Log levels**

| Level     | Purpose                        |
| --------- | ------------------------------ |
| `debug`   | Detailed diagnostics           |
| `info`    | Normal task information        |
| `success` | Successful task milestone      |
| `warn`    | Recoverable issue              |
| `error`   | Failure or significant problem |

## **19.3 Structured events**

Each line in `events.jsonl` shall be a valid JSON object.

```
{
  "timestamp": "2026-12-14T13:17:04Z",
  "level": "info",
  "source": "task",
  "event": "stage",
  "message": "Checking memory usage",
  "run_id": "20261214T131700Z-a8c7d91e"
}
```

Concurrent event writers MUST use locking or a single managed event writer.

## **19.4 Authoritative result**

Every completed or rejected invocation with a prepared run directory MUST produce a final result document.

```
{
  "schema_version": 1,
  "run_id": "20261214T131700Z-a8c7d91e",
  "application_id": "nlz-admin",
  "task_id": "system.health",
  "task_version": "1.0.0",
  "framework_version": "1.0.0",
  "status": "success",
  "exit_code": 0,
  "exit_origin": "task",
  "task_exit_code": 0,
  "started_at": "2026-12-14T13:17:00Z",
  "finished_at": "2026-12-14T13:17:04Z",
  "duration_ms": 4000,
  "dry_run": false,
  "progress": 100,
  "message": "Task completed successfully",
  "data": {},
  "logs": {
    "stdout": "stdout.log",
    "stderr": "stderr.log",
    "combined": "output.log",
    "events": "events.jsonl"
  }
}
```

Duration SHOULD be derived from a monotonic elapsed-time source, while wall-clock timestamps are used for history.

## **19.5 History storage decision**

Instead of maintaining a shared CSV or JSONL history file as the sole authoritative history database, the framework shall use individual run result files.

Advantages:

- No shared append-only database corruption.
- Easier concurrent execution.
- Easier recovery.
- Simpler retention.
- Logs and run metadata remain associated.
- No database runtime dependency.

The history command shall enumerate finalized run records and produce sorted output.

A derived history index MAY be introduced later as a performance optimization.

## **19.6 History commands**

```
APP history
APP history --limit 20
APP history --task system.health
APP history --status failed
APP history --json

APP logs RUN_ID
APP logs RUN_ID --stream stdout
APP logs RUN_ID --stream stderr
APP logs RUN_ID --stream combined
APP logs RUN_ID --stream events
```

Default history limit: 20.

Default order: newest invocation first.

## **19.7 Retention**

Default retention:

- 30 days.
- Maximum 1000 finalized runs per application.

When either limit is exceeded, remove the oldest eligible finalized runs.

Active or locked runs MUST NOT be removed.

Only framework-owned, validated run directories may be deleted by retention logic.

# **20. Terminal design system**

The framework shall provide a centralized design system rather than permit individual plugins to invent their own visual language.

## **20.1 Default theme: Midnight**

Primary

\#A78BFA · Selection and focus

Secondary

\#38BDF8 · Information

Success

\#4ADE80 · Completed operations

Warning

\#FBBF24 · Attention and warnings

Error

\#F87171 · Failures and risk

Muted

\#94A3B8 · Secondary text

Border

\#475569 · Panels and separators

Text

\#E2E8F0 · Primary content

## **20.2 Theme configuration**

```
{
  "schema_version": 1,
  "id": "midnight",
  "name": "Midnight",
  "colors": {
    "primary": "#A78BFA",
    "secondary": "#38BDF8",
    "success": "#4ADE80",
    "warning": "#FBBF24",
    "error": "#F87171",
    "muted": "#94A3B8",
    "border": "#475569",
    "text": "#E2E8F0"
  },
  "symbols": {
    "success": "✓",
    "error": "✗",
    "warning": "!",
    "selection": "❯",
    "progress_full": "█",
    "progress_empty": "░"
  },
  "layout": {
    "border": "rounded",
    "padding_horizontal": 2,
    "padding_vertical": 1
  }
}
```

## **20.3 Theme variants**

MidnightDaylightMonoMinimal

# **NLZ Admin**

System Administration Framework

linux-host · v1.0.0

● Ready

❯ Browse tasks

&#x20; Recent execution history

&#x20; System information

&#x20; Diagnostics

&#x20; Exit

↑ ↓ Navigate   Enter Select   Esc Back

Conceptual theme preview. Actual appearance will depend on the terminal's font and color capabilities.

## **20.4 UI component API**

| Component            | Public framework function |
| -------------------- | ------------------------- |
| Application banner   | `nlz_ui_header`           |
| Section heading      | `nlz_ui_section`          |
| Information message  | `nlz_ui_info`             |
| Success message      | `nlz_ui_success`          |
| Warning message      | `nlz_ui_warn`             |
| Error message        | `nlz_ui_error`            |
| Confirmation         | `nlz_ui_confirm`          |
| Selection menu       | `nlz_ui_choose`           |
| Searchable selection | `nlz_ui_filter`           |
| Text input           | `nlz_ui_input`            |
| Secret input         | `nlz_ui_secret`           |
| Table                | `nlz_ui_table`            |
| Progress indicator   | `nlz_ui_progress`         |
| Result summary       | `nlz_ui_result`           |
| Pause                | `nlz_ui_pause`            |

These functions are available to application interface developers, not intended for direct plugin business logic.

## **20.5 Responsive layouts**

| Terminal width        | Layout                       |
| --------------------- | ---------------------------- |
| Below 40 columns      | Plain compact interface      |
| 40–79 columns         | Single-column compact layout |
| 80–119 columns        | Standard layout              |
| 120 columns and above | Wide layout                  |

Additional rules:

- Below 12 rows, disable the full dashboard.
- Below 80 columns, place fzf previews below the selection list.
- At 80 columns or above, place previews on the right.
- Never render a fixed-width component wider than the terminal.
- Truncate or wrap long metadata safely.
- Preserve important status information before decorative elements.

## **20.6 Accessibility and terminal compatibility**

The UI MUST:

- Never communicate status through color alone.
- Provide text labels alongside symbols.
- Support ASCII-only rendering.
- Avoid requiring Nerd Fonts.
- Support `NO_COLOR`.
- Respect `TERM=dumb`.
- Avoid mandatory mouse interactions.
- Provide visible keyboard hints.
- Avoid relying on fixed character-width assumptions for arbitrary Unicode text.
- Restore the previous terminal state.

Color capability policy:

| Terminal capability | Rendering                  |
| ------------------- | -------------------------- |
| True color          | RGB theme                  |
| 256 colors          | Mapped ANSI palette        |
| 16 colors           | Basic ANSI palette         |
| No color            | Text-only semantic styling |

# **21. Interactive user experience**

## **21.1 Dashboard**

The dashboard shall contain:

nlz-admin

# **NLZ ADMIN**

Linux System Administration

Framework v1.0.0

HOST linux-server

● 12 tasks available

❯ Browse and run tasks

Enter

&#x20; Execution history

&#x20; Application information

&#x20; Environment diagnostics

&#x20; Help

&#x20; Exit

↑ ↓ Navigate   Enter Select   Esc Exit

Dashboard entries MUST have stable internal identifiers independent of their displayed labels.

## **21.2 Task browser**

The task browser shall use fzf.

Required capabilities:

- Search by title.
- Search by stable ID.
- Search by category.
- Search by tags.
- Display task availability.
- Display task risk.
- Display a detailed preview.
- Prevent unavailable tasks from executing.
- Support cancellation without terminating the application.

### **Task browser**

5/5 tasks

❯ System healthDiagnostics  System informationDiagnostics  Refresh package indexesMaintenance  Backup configurationsMaintenance  Docker containersContainers · Unavailable

System health

system.health

Inspect disk usage, memory and failed services.

Risk

Read-only

Privileges

User

Confirmation

Not required

Progress

Determinate

Availability

Available

Search and select a task to inspect its metadata.

Interactive design prototype. The task list and availability values are illustrative; no real Linux commands are executed here.

### **Browser implementation requirements**

- Only a validated task ID may be returned by the browser.
- Selected IDs MUST be resolved against the trusted task registry.
- Metadata MUST NOT be interpreted as shell commands.
- fzf preview commands MUST use a fixed trusted helper with safely passed arguments.
- Preview operations MUST never source plugins.
- External fzf configuration that could introduce executable bindings MUST be excluded from framework-controlled invocations.
- Task unavailability MUST be rechecked immediately before execution.

## **21.3 Confirmation screen**

## **Confirm operation**

Refresh package indexes

system.updates

This operation will refresh local package repository metadata.

Risk

Modifying

Privileges

sudo required

Yes, continue

❯ Cancel

Default: Cancel

A confirmation screen MUST clearly communicate the task name, intended operation, risk and privilege requirements.

## **21.4 Result screen**

## **Task completed**

System Health Snapshot

Duration

# **4.2s**

Exit code

# **0**

Progress

# **100%**

FINAL OUTPUT

✓ Filesystem inspected

✓ Memory information collected

✓ Service status collected

Run ID: 20261214T131700Z-a8c7d91e

❯ Return to dashboard

&#x20; View full logs

&#x20; Run another task

The result screen MUST be persistent until acknowledged in dashboard mode. Direct CLI execution MUST NOT require an unnecessary final Enter prompt.

# **22. Dependency management and diagnostics**

## **22.1 Dependency detection**

Framework dependency checks MUST run only when the requested command requires them.

For example, `--help` MUST NOT require Gum, fzf or jq.

Checks MUST distinguish between:

- Missing executable.
- Unsupported version.
- Missing required capability.
- Task-specific dependency.
- Optional enhancement.

## **22.2 Doctor command**

Example output:

## **NLZ Environment Diagnostics**

✓

Bash

5.2.15

✓

GNU coreutils

9.1

✓

jq

1.6

✓

Gum

0.15.2

✓

fzf

0.48.1

✓

Terminal capabilities

256 colors

✓

Configuration

Valid

✓

State directory

Permissions valid

✓

sudo

Available

!

Docker

Not installed · optional

Framework ready

One optional dependency unavailable.

Illustrative diagnostics report, not a scan of your computer.

## **22.3 Doctor requirements**

The doctor command MUST check:

- Bash version.
- Mandatory runtime dependencies.
- Interactive dependencies.
- Terminal capabilities.
- Operating system identification.
- Configuration validity.
- Framework installation integrity.
- Writable state directory.
- Directory permissions.
- Task discovery errors.
- Duplicate task IDs.
- Plugin trust violations.
- Unsupported task API versions.
- Task-specific dependency availability.
- Interrupted or stale run records.

The doctor command MUST NOT modify system configuration or authenticate using sudo.

It MUST support `--json`.

Optional dependency failures MUST NOT cause a failing doctor exit status unless the requested capability requires them.

# **23. Reference applications**

## **23.1 Hello World application**

The first reference application MUST be intentionally simple.

It shall include:

| Task             | Purpose                  |
| ---------------- | ------------------------ |
| `demo.hello`     | Basic task execution     |
| `demo.progress`  | Determinate progress     |
| `demo.spinner`   | Indeterminate progress   |
| `demo.failure`   | Failure propagation      |
| `demo.cancel`    | Cancellation testing     |
| `demo.arguments` | Task argument handling   |
| `demo.json`      | Structured result output |
| `demo.confirm`   | Confirmation behavior    |
| `demo.dryrun`    | Dry-run behavior         |

These are explicit demonstration tasks. They may simulate operations provided they are clearly identified as demos.

No real administrative operation should be required to test the framework.

## **23.2 SysAdmin application**

The second reference application shall implement actual functionality.

| Task             | Operation                               | Risk      |
| ---------------- | --------------------------------------- | --------- |
| `system.info`    | Display OS, kernel, CPU and memory      | Read-only |
| `system.health`  | Collect disk, memory and service status | Read-only |
| `system.updates` | Refresh supported package metadata      | Modifying |
| `system.backup`  | Create and verify configuration archive | Modifying |

## **23.3 System administration task requirements**

### `system.info`

Must collect real information from supported Linux commands and return structured data where practical.

### `system.health`

Must distinguish between:

- A successful check that found a problem.
- An unavailable diagnostic command.
- An actual execution failure.

The presence of failed system services does not necessarily mean that the diagnostic task itself failed.

### `system.updates`

Must:

- Detect a supported package manager.
- Perform actual metadata refresh operations.
- Report actual available updates.
- Avoid installing upgrades automatically.
- Handle package-manager-specific exit codes.
- Handle package-manager locks.
- Use indeterminate progress unless reliable percentages are available.

### `system.backup`

Must:

- Validate source paths and destination.
- Create an actual archive.
- Protect sensitive configuration contents.
- Avoid overwriting existing archives without approval.
- Verify archive readability and integrity.
- Remove incomplete temporary archives on failure.
- Return the actual archive path and verification result.

Archive verification MUST be described accurately. Reading an archive successfully is not equivalent to testing a full system restoration.

# **24. Application scaffolding**

## **24.1 Application generation**

Command:

```
nlz init my-toolbox
```

Required generated structure:

```
my-toolbox/
├── application.json
├── bin/
│   └── my-toolbox
├── config/
│   └── defaults.json
├── tasks.d/
│   └── demo.hello.sh
├── tests/
│   └── application.bats
├── README.md
└── .gitignore
```

Rules:

- Validate the requested application ID.
- Never overwrite an existing nonempty directory.
- Generate a valid manifest.
- Generate a working Bash entrypoint.
- Include a functional demonstration task.
- Include instructions for local execution and installation.
- Do not automatically create a remote Git repository.

Expected usage:

```
nlz init my-toolbox

cd my-toolbox

./bin/my-toolbox
```

## **24.2 Plugin generation**

Command:

```
nlz task new system.cleanup
```

Generated plugin:

```
#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: system.cleanup
# TITLE: System Cleanup
# DESC: Describe this task.
# CATEGORY: General
# VERSION: 0.1.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# PROGRESS: indeterminate
# INTERACTIVE: no
# DRY_RUN: no
# END-METADATA

run_task() {
    task_info "Task implementation pending"
    return 1
}
```

A newly generated incomplete task MUST NOT pretend to successfully perform an operation.

## **24.3 Validation command**

```
nlz task validate tasks.d/system.cleanup.sh
```

Validation MUST inspect metadata and Bash syntax without executing task code.

Validation of runtime function presence and behavior requires loading trusted code or running tests; static validation alone MUST NOT be described as a complete security audit.

# **25. Testing strategy**

## **25.1 Testing layers**

Security, cancellation and terminal-restoration regression tests apply across all testing layers.

## **25.2 Unit tests**

Mandatory unit test coverage:

| Component       | Required cases                                              |
| --------------- | ----------------------------------------------------------- |
| Argument parser | Valid, invalid, missing, duplicate and conflicting options  |
| Configuration   | Merge precedence, invalid JSON, types and bounds            |
| Metadata parser | Required fields, duplicates, malformed values               |
| Registry        | Ordering, discovery, conflicting IDs                        |
| Paths           | Spaces, relative paths, traversal and invalid XDG variables |
| Theme           | Missing fields, invalid colors, fallback symbols            |
| Progress        | 0%, 100%, invalid values and decreasing values              |
| Output          | Plain, JSON, stderr separation and color policies           |
| Error handling  | Framework exit codes and task status preservation           |
| Logging         | JSON escaping and sensitive argument suppression            |
| Security        | Permission checks, unsafe paths and symlink rejection       |

## **25.3 Integration tests**

Mandatory integration scenarios:

- Discover and execute a valid plugin.
- Reject invalid plugin metadata.
- Detect a missing task dependency.
- Preserve a task exit code of `42`.
- Execute without Gum and fzf.
- Execute with redirected stdout.
- Execute with closed or redirected stdin.
- Generate exactly one valid JSON result.
- Record a successful task.
- Record a failed task.
- Decline task confirmation.
- Reject unauthorized destructive execution.
- Perform an actual supported dry run.
- Reject unsupported dry runs.
- Handle simultaneous independent application instances.
- Recover interrupted run records.
- Handle unwritable state directories.
- Preserve logs after cancellation.
- Enforce retention without deleting active runs.

## **25.4 Process and cancellation tests**

The test suite MUST include plugins that:

- Run a long `sleep`.
- Spawn ordinary child processes.
- Spawn several generations of child processes.
- Ignore `SIGTERM`.
- Return immediately.
- Produce large output.
- Exit with a nonzero status.
- Produce a final progress value of 100 and then fail.

Acceptance conditions:

- Ordinary managed descendants terminate during cancellation.
- The runner does not signal its own process group.
- Timeout returns exit code `124`.
- SIGINT returns exit code `130` in direct execution.
- SIGTERM returns exit code `143` when cancellation completes.
- A failed task is never reported as successful.
- No managed output-capture process remains running after normal finalization.

## **25.5 Terminal tests**

Use pseudo-terminal-based tests, such as Expect scripts, for:

- Dashboard startup.
- Menu navigation.
- fzf selection.
- Esc cancellation.
- Ctrl+C handling.
- Terminal resizing.
- Narrow terminal layouts.
- Alternate-screen restoration.
- Cursor visibility restoration.
- Secret input echo restoration.
- Gum failure handling.
- Noninteractive fallback.

Required test dimensions:

| Columns | Rows |
| ------- | ---- |
| 39      | 12   |
| 60      | 20   |
| 80      | 24   |
| 120     | 30   |
| 160     | 50   |

## **25.6 Security regression tests**

Tests MUST specifically attempt:

- Task ID path traversal.
- Run ID path traversal.
- Metadata shell injection.
- fzf preview shell injection.
- Malicious configuration strings.
- World-writable plugins.
- Unsafe directory permissions.
- Symlink replacement.
- Duplicate task identifiers.
- Invalid arithmetic input.
- Terminal escape injection.
- Unexpected privilege escalation requests.
- Destructive execution without confirmation.

The default automated test suite MUST NOT execute real destructive operations or modify the host's package database.

## **25.7 Test commands**

```
make lint
make format
make test
make test-unit
make test-integration
make test-terminal
make test-security
make check
```

`make check` MUST execute all mandatory quality gates and return nonzero when any gate fails.

Equivalent direct scripts MUST be available for developers without Make.

# **26. Performance requirements**

The framework should remain lightweight and responsive, particularly over SSH and on lower-powered Linux systems.

The following are proposed measurable acceptance targets.

| Operation                      | Target                   |
| ------------------------------ | ------------------------ |
| `--help`                       | Under 200 ms             |
| `--version`                    | Under 200 ms             |
| List 100 valid tasks           | Under 1 second           |
| List 1000 valid tasks          | Under 5 seconds          |
| Start dashboard with 100 tasks | Under 1.5 seconds        |
| Standard refresh interval      | 250 ms                   |
| Default live log preview       | 8 lines                  |
| Maximum live log preview       | 50 lines                 |
| Idle monitoring overhead       | Under 5% of one CPU core |
| Ordinary cancellation grace    | 5 seconds                |

## **26.1 Benchmark environment**

Measure against a documented Linux environment with:

- Two available CPU cores.
- At least 2 GB RAM.
- Local SSD-backed filesystem.
- Minimum supported Bash version.
- Documented dependency versions.

Record median and 95th-percentile results across at least 20 invocations for startup and discovery operations.

These figures are engineering targets, not measured performance claims.

## **26.2 Performance constraints**

- No unbounded reading of full log files during rendering.
- No network requests during ordinary application startup.
- No repeated dependency version checks inside render loops.
- No plugin sourcing during discovery.
- No Gum styling subprocesses in every refresh cycle.
- No persistent background service.
- No mandatory registry cache before benchmarking proves it useful.

# **27. Installation and distribution**

## **27.1 Installation commands**

```
./scripts/install.sh --user
```

System-wide installation:

```
sudo ./scripts/install.sh --system
```

Alternative prefix:

```
./scripts/install.sh --prefix "$HOME/custom"
```

## **27.2 Installer responsibilities**

The installer MUST:

- Validate its arguments.
- Determine the installation scope.
- Validate Bash compatibility.
- Check required dependencies.
- Report missing interactive tools.
- Install framework libraries and templates.
- Install executable entrypoints.
- Install required permissions.
- Record installed files in an installation manifest.
- Verify the installed version.
- Support safe reinstallation.
- Avoid modifying unrelated files.
- Avoid editing shell profiles automatically.
- Avoid downloading dependencies automatically.

## **27.3 Uninstallation**

```
./scripts/uninstall.sh --user
```

Uninstallation MUST remove only files recorded in the installation manifest and validated as belonging to the framework.

By default, preserve:

- User-created applications.
- User task plugins.
- Configuration.
- Themes.
- Logs.
- Execution history.

Explicit purge mode MAY remove framework-owned persistent data after confirmation.

## **27.4 Upgrade behavior**

Upgrades MUST:

- Preserve user configuration.
- Preserve user plugins.
- Preserve execution history.
- Validate compatibility with installed application API requirements.
- Avoid mixing partially installed framework versions.
- Restore the previous installation when a recoverable installation failure occurs.

## **27.5 Release artifacts**

Every tagged release MUST produce:

```
nlz-cli-v1.0.0.tar.gz
nlz-cli-v1.0.0.tar.gz.sha256
CHANGELOG.md
```

Release archives MUST contain plain Bash scripts, configuration, schemas, templates and documentation.

There is no compilation or application binary build step.

# **28. Versioning and compatibility**

Use Semantic Versioning.

```
MAJOR.MINOR.PATCH
```

| Change                      | Version increment |
| --------------------------- | ----------------- |
| Bug fix                     | PATCH             |
| Backward-compatible feature | MINOR             |
| Breaking public API change  | MAJOR             |

The framework shall maintain separate versions for:

| Version              | Initial value |
| -------------------- | ------------- |
| Framework release    | `1.0.0`       |
| Task API             | `1`           |
| Application schema   | `1`           |
| Configuration schema | `1`           |
| Theme schema         | `1`           |
| Result schema        | `1`           |

A framework minor or patch update MUST NOT introduce an incompatible task API change.

Internal functions prefixed `_nlz_` are explicitly excluded from compatibility guarantees.

# **29. Continuous integration**

Every pull request MUST execute:

1. Bash syntax validation.
2. ShellCheck.
3. shfmt formatting checks.
4. Unit tests.
5. Integration tests.
6. Process and cancellation tests.
7. Security regression tests.
8. Configuration and schema validation.
9. Installation and uninstallation smoke tests.

Required primary CI environments:

- Debian 12.
- Ubuntu 22.04.
- Ubuntu 24.04.
- One currently supported Fedora release.

Additional tests MUST exercise:

- Minimum dependency versions.
- A newer supported dependency set.
- Missing Gum and fzf.
- Non-interactive execution.

Privileged system administration integration tests MUST execute only in disposable environments explicitly prepared for that purpose.

The CI pipeline MUST NOT require root-level modification of a shared production host.

# **30. Detailed implementation roadmap**

The development sequence is deliberately infrastructure-first. A visually beautiful dashboard must not conceal an unreliable execution engine.

Each milestone depends on the preceding milestones unless otherwise stated.

## **Milestone 0 — Repository and development infrastructure**

Target version: 0.0.1 · Estimated effort: 2–3 development days

| Work package | Deliverable                                |
| ------------ | ------------------------------------------ |
| M0.01        | Initialize Git repository                  |
| M0.02        | Establish directory structure              |
| M0.03        | Add README, LICENSE and VERSION            |
| M0.04        | Configure ShellCheck                       |
| M0.05        | Configure shfmt                            |
| M0.06        | Configure Bats                             |
| M0.07        | Add development commands                   |
| M0.08        | Configure initial CI                       |
| M0.09        | Add architecture documentation             |
| M0.10        | Add coding-agent instructions in AGENTS.md |

**Acceptance criteria:** A new developer can clone the repository, install development dependencies and execute `make check` successfully. No application functionality is required yet.

## **Milestone 1 — Core framework and bootstrap**

Target version: 0.1.0 · Estimated effort: 3–5 development days

| Work package | Deliverable                   |
| ------------ | ----------------------------- |
| M1.01        | Entrypoint                    |
| M1.02        | Framework location resolution |
| M1.03        | Bash version detection        |
| M1.04        | Module loading                |
| M1.05        | Constants and errors          |
| M1.06        | XDG path resolution           |
| M1.07        | Platform detection            |
| M1.08        | Dependency detection          |
| M1.09        | Basic logging                 |
| M1.10        | Basic doctor command          |

Required working commands:

```
nlz --help
nlz --version
nlz doctor
```

**Acceptance criteria:** Framework initialization works independently of Gum and fzf. Missing dependencies produce actionable errors. Paths containing spaces are supported.

## **Milestone 2 — Configuration and application model**

Target version: 0.2.0 · Estimated effort: 3–5 development days

| Work package | Deliverable              |
| ------------ | ------------------------ |
| M2.01        | Application manifest     |
| M2.02        | Application validation   |
| M2.03        | Framework defaults       |
| M2.04        | Configuration loading    |
| M2.05        | Deep merge               |
| M2.06        | Environment overrides    |
| M2.07        | Configuration validation |
| M2.08        | Command-line parser      |
| M2.09        | Output-mode resolution   |
| M2.10        | Application context      |

Required working commands:

```
APP --help
APP --version
APP config show
APP doctor
```

**Acceptance criteria:** Configuration precedence is deterministic, invalid input is rejected, and two applications maintain independent configuration and state.

## **Milestone 3 — Plugin registry**

Target version: 0.3.0 · Estimated effort: 4–6 development days

| Work package | Deliverable               |
| ------------ | ------------------------- |
| M3.01        | Metadata parser           |
| M3.02        | Field validation          |
| M3.03        | Task ID validation        |
| M3.04        | File discovery            |
| M3.05        | Trust validation          |
| M3.06        | Duplicate ID handling     |
| M3.07        | Dependency resolution     |
| M3.08        | Canonical JSON registry   |
| M3.09        | Task listing              |
| M3.10        | Task details              |
| M3.11        | Static plugin validation  |
| M3.12        | Registry regression tests |

Required working commands:

```
APP tasks
APP tasks --json
APP task show demo.hello
nlz task validate FILE
```

**Acceptance criteria:** A new valid plugin becomes discoverable without a core modification. Discovery never executes plugin code. Invalid or conflicting plugins cannot run.

## **Milestone 4 — Task execution engine**

Target version: 0.4.0 · Estimated effort: 5–8 development days

| Work package | Deliverable               |
| ------------ | ------------------------- |
| M4.01        | Run ID generation         |
| M4.02        | Private run directories   |
| M4.03        | Run state machine         |
| M4.04        | Worker executable         |
| M4.05        | Public task API           |
| M4.06        | Argument forwarding       |
| M4.07        | Task validation hooks     |
| M4.08        | Command execution helper  |
| M4.09        | stdout and stderr capture |
| M4.10        | Structured task results   |
| M4.11        | Final result generation   |
| M4.12        | Exit-code propagation     |
| M4.13        | Plain execution mode      |
| M4.14        | JSON execution mode       |

Required working commands:

```
APP run demo.hello --plain
APP run demo.failure --plain
APP run demo.json --json
```

**Acceptance criteria:** Tasks run in isolated worker processes. Successful and failing exit statuses are preserved. JSON output contains one valid document. Logs survive failed execution.

## **Milestone 5 — Security and process lifecycle**

Target version: 0.5.0 · Estimated effort: 5–8 development days

| Work package | Deliverable                 |
| ------------ | --------------------------- |
| M5.01        | Process-group management    |
| M5.02        | Worker startup handshake    |
| M5.03        | Signal handling             |
| M5.04        | Graceful cancellation       |
| M5.05        | Forced termination          |
| M5.06        | Timeout management          |
| M5.07        | Idempotent cleanup          |
| M5.08        | Confirmation policy         |
| M5.09        | Destructive acknowledgement |
| M5.10        | Sudo preflight              |
| M5.11        | Privileged command API      |
| M5.12        | Dry-run implementation      |
| M5.13        | Stale-run recovery          |
| M5.14        | Security regression tests   |

**Acceptance criteria:** Ordinary managed child processes are correctly cancelled. Privileged and destructive operations cannot bypass framework confirmation through ordinary CLI options. Cancellation and timeout results accurately report what occurred.

## **Milestone 6 — Terminal engine and design system**

Target version: 0.6.0 · Estimated effort: 4–6 development days

| Work package | Deliverable                         |
| ------------ | ----------------------------------- |
| M6.01        | TTY detection                       |
| M6.02        | Terminal capability detection       |
| M6.03        | Terminal state snapshot             |
| M6.04        | Cursor and screen management        |
| M6.05        | Resize handling                     |
| M6.06        | Theme loader                        |
| M6.07        | Semantic colors                     |
| M6.08        | ASCII fallback                      |
| M6.09        | Gum adapter                         |
| M6.10        | Reusable UI components              |
| M6.11        | Text-based prompt fallback          |
| M6.12        | Foreground interactive task support |
| M6.13        | Terminal regression tests           |

**Acceptance criteria:** UI rendering respects terminal capabilities and restores the terminal after normal exit, failure and supported signals.

## **Milestone 7 — Interactive dashboard and task browser**

Target version: 0.7.0 · Estimated effort: 4–6 development days

| Work package | Deliverable                     |
| ------------ | ------------------------------- |
| M7.01        | Main dashboard                  |
| M7.02        | Menu routing                    |
| M7.03        | fzf adapter                     |
| M7.04        | Searchable task list            |
| M7.05        | Trusted preview helper          |
| M7.06        | Responsive preview layout       |
| M7.07        | Task availability indicators    |
| M7.08        | Interactive confirmations       |
| M7.09        | Task details screen             |
| M7.10        | Dashboard cancellation handling |
| M7.11        | Application help screen         |
| M7.12        | Interactive diagnostics         |

**Acceptance criteria:** A user can discover, inspect, confirm and execute a task entirely through the interactive interface. The dashboard uses the same runner as direct execution.

## **Milestone 8 — Progress and execution feedback**

Target version: 0.8.0 · Estimated effort: 4–6 development days

| Work package | Deliverable              |
| ------------ | ------------------------ |
| M8.01        | Atomic progress updates  |
| M8.02        | Stage reporting          |
| M8.03        | Determinate progress bar |
| M8.04        | Indeterminate spinner    |
| M8.05        | Elapsed-time tracking    |
| M8.06        | Rolling log renderer     |
| M8.07        | Log sanitization         |
| M8.08        | Redraw optimization      |
| M8.09        | Execution result screen  |
| M8.10        | Responsive rendering     |
| M8.11        | Performance benchmarks   |

**Acceptance criteria:** Long-running tasks display accurate progress and bounded live output. The framework never invents success or a percentage. Rendering meets the documented performance targets or has an explicitly approved exception.

## **Milestone 9 — History, scaffolding and reference applications**

Target version: 0.9.0 · Estimated effort: 5–8 development days

| Work package | Deliverable                       |
| ------------ | --------------------------------- |
| M9.01        | History queries                   |
| M9.02        | Interactive history               |
| M9.03        | Log viewer                        |
| M9.04        | Retention                         |
| M9.05        | Application scaffolding           |
| M9.06        | Task scaffolding                  |
| M9.07        | Hello World reference application |
| M9.08        | SysAdmin reference application    |
| M9.09        | Actual health diagnostics         |
| M9.10        | Actual package metadata refresh   |
| M9.11        | Actual backup implementation      |
| M9.12        | Bash completions                  |

**Acceptance criteria:** A developer can generate a new application and add tasks without editing framework code. The reference SysAdmin application performs real, verified operations.

## **Milestone 10 — Production readiness and release**

Target version: 1.0.0 · Estimated effort: 5–8 development days

| Work package | Deliverable                    |
| ------------ | ------------------------------ |
| M10.01       | User installer                 |
| M10.02       | System installer               |
| M10.03       | Installation manifest          |
| M10.04       | Uninstaller                    |
| M10.05       | Upgrade testing                |
| M10.06       | Compatibility matrix           |
| M10.07       | Complete security review       |
| M10.08       | Documentation completion       |
| M10.09       | Full regression testing        |
| M10.10       | Release archives and checksums |
| M10.11       | Terminal demonstrations        |
| M10.12       | Release candidate              |
| M10.13       | Stable release                 |

**Acceptance criteria:** All mandatory quality gates pass, installation and upgrade are verified, public interfaces are documented and the framework can be distributed as a standalone archive of Bash scripts and associated data.

# **31. Project timeline and development effort**

The following estimates assume one experienced developer working full-time, with AI-assisted implementation and ordinary review and testing effort.

They are planning estimates, not measured development times or delivery commitments.

## **Development effort by milestone**

M0 · Infrastructure

3 days

M1 · Core

5 days

M2 · Configuration

5 days

M3 · Plugin registry

6 days

M4 · Execution engine

8 days

M5 · Security and lifecycle

8 days

M6 · Terminal engine

6 days

M7 · Interactive UI

6 days

M8 · Progress

6 days

M9 · Reference applications

8 days

M10 · Release

8 days

Estimated development effort

# **44–69 days**

Full-time equivalent

# **9–14 weeks**

## **31.1 Interactive planning calculator**

**Development days per week**

## **5**

**Additional contingency**

## **20%**

Adjusted effort

# **53–83**

Development days

Estimated calendar duration

# **11–17**

Weeks

# **32. Milestone implementation tracker**

The following checklist defines the required sequence of major implementation deliverables.

## **NLZ CLI v1.0.0**

44 of 44 deliverable groups completed (131 work packages)

# **100%**

Each milestone was closed only after its work packages passed the section 34 gate: `make check` (Bash syntax, ShellCheck, shfmt, Bats unit, integration, security and install suites), documented public interfaces, and reviewed security-sensitive behaviour. Section 35 acceptance criteria were verified against code and tests, not documentation.

| Milestone | Deliverable group | Packages | Status |
| --------- | ----------------- | -------- | ------ |
| M0 | Infrastructure | 10/10 | Complete — repository structure, coding standards and `AGENTS.md`, linting, formatting and Bats, CI pipeline |
| M1 | Core framework | 10/10 | Complete — launcher, bootstrap, argument parsing, configuration, output modes, logging, doctor |
| M2 | Application model | 10/10 | Complete — `application.json`, JSON schemas, defaults, deterministic precedence, user configuration |
| M3 | Plugin registry | 12/12 | Complete — declarative headers, static validation, filesystem trust, duplicate handling |
| M4 | Execution engine | 14/14 | Complete — isolated worker, run state, structured events, separate logs, result record |
| M5 | Security and lifecycle | 14/14 | Complete — risk policy, acknowledgement, sudo preflight, supervision, cancellation, recovery |
| M6 | Terminal engine | 13/13 | Complete — capability detection, themes, capability degradation, foreground PTY tasks |
| M7 | Interactive UI | 12/12 | Complete — dashboard, searchable browser, safe previews, stable-ID execution |
| M8 | Execution feedback | 11/11 | Complete — progress, bounded live logs, result views, benchmarks |
| M9 | Applications | 12/12 | Complete — scaffolding, `validate`, Hello World and SysAdmin references, completions |
| M10 | Release | 13/13 | Complete — user and system install, upgrade, uninstall, compatibility, docs, regression, archive |

Verification is reproducible: `make check` from the repository root, `make bench` for the performance targets, and `scripts/release.sh` followed by `scripts/release.sh --check` for the archive.

### Post-release acceptance review

1.1.0 was audited against sections 17, 18, 19, 20 and 27 by four independent
reviewers. The 1.1.1 release fixes the findings that were defects: terminal
output is sanitised before display, a missing `jq` fails as a dependency, a run
interrupted while its worker exits is never recorded as success, detached
privileged tasks refuse terminal-scoped sudo credentials, hidden plugin
diagnostics are reported, the dashboard preview uses the shared responsive
bands, stale progress snapshots are ignored, `REQUIRES` is bounded at 16 names,
and install, upgrade and uninstall keep user state. Every fix has a regression
test.

Three findings are accepted as documented behaviour rather than changed:

| Finding | Why it stays |
| ------- | ------------ |
| Hook detection is textual, so a `run_task` that exists only inside a heredoc passes static validation and fails when the worker loads the task | Proving the presence of a callable function requires sourcing the plugin, which the trust model forbids outside the worker. The worker refuses the task with a clear error before any hook runs, and `docs/plugin-development.md` states the limit. |
| Run records carry no content digest, so a same-user process could rewrite a finished result | The framework is not a sandbox for the installing user's own processes; a digest they can rewrite proves nothing. Integrity against *other* users is covered by private modes and the trust walk. |
| Task logs are stored verbatim, without secret redaction | The stored log *is* the evidence of what ran; redacting it would make the record disagree with reality while still missing most secrets. `docs/plugin-development.md` tells task authors never to log secrets, and `docs/history.md` states logs are raw. |

# **33. Project risk register**

| Risk                               | Impact | Mitigation                                       |
| ---------------------------------- | ------ | ------------------------------------------------ |
| Bash strict-mode surprises         | High   | Explicit error checks and regression tests       |
| Orphaned child processes           | High   | Process-group management and cancellation tests  |
| Root-owned child processes         | High   | Task-specific privileged cancellation policies   |
| Arbitrary plugin execution         | High   | Trusted-code model and permission validation     |
| Terminal corruption                | High   | Central terminal state management                |
| Shell injection                    | High   | Arrays, validated IDs, fixed preview helpers     |
| Inaccurate dry runs                | High   | Dedicated planning hooks and tests               |
| Sensitive information in logs      | High   | Restrictive permissions and data minimization    |
| Concurrent run corruption          | Medium | Independent run directories and locking          |
| Dependency incompatibility         | Medium | Version baselines and CI testing                 |
| Excessive subprocess creation      | Medium | Lightweight renderer and benchmarks              |
| Unicode rendering problems         | Medium | ASCII fallback and responsive layout             |
| Excessive architectural complexity | Medium | Milestone gates and narrow module boundaries     |
| Distribution differences           | Medium | Capability detection and platform-specific tasks |
| API breaking changes               | Medium | Versioned public contracts                       |
| Unmaintainable configuration       | Medium | Strict JSON schemas and deterministic merging    |

The highest-risk engineering areas are cancellation, privilege handling, terminal restoration and plugin trust. They should receive more implementation and review attention than decorative UI features.

# **34. Definition of done**

Every work package MUST satisfy the following conditions before it is considered complete.

Work package completion gate

0/13

Implementation meets the documented specification

No undocumented architectural deviations

No unfinished TODO or placeholder operational logic

Bash syntax validation passes

ShellCheck passes

shfmt formatting checks pass

Relevant unit tests pass

Relevant integration tests pass

Error and cancellation behavior is tested

Security-sensitive behavior is reviewed

Public interfaces are documented

Existing behavior remains compatible

Acceptance criteria are demonstrated

Gate status

Complete for every work package. Verified with `make check` (Bash syntax, ShellCheck, shfmt, and the Bats unit, integration, security and install suites), plus manual review of the security-sensitive paths: plugin trust, worker supervision, foreground PTY handling, and the installer and uninstaller. The demonstrations behind the section 35 criteria run in isolated `HOME` and `XDG_*` directories, not in the developer's own configuration.

No milestone shall be marked complete merely because its demonstration works on one developer's terminal.

# **35. Final v1.0 release acceptance criteria**

The stable release MUST satisfy every mandatory requirement below.

| ID     | Acceptance criterion                                       |
| ------ | ---------------------------------------------------------- |
| AC-001 | Framework installs without compilation                     |
| AC-002 | Framework and application logic consist of Bash            |
| AC-003 | New applications can be generated automatically            |
| AC-004 | New plugins are discovered without core changes            |
| AC-005 | Plugins are not executed during discovery                  |
| AC-006 | Invalid plugins cannot execute                             |
| AC-007 | Duplicate task IDs cannot execute ambiguously              |
| AC-008 | Interactive dashboard is functional                        |
| AC-009 | Searchable task browser is functional                      |
| AC-010 | Metadata previews are functional and safe                  |
| AC-011 | All tasks can be invoked directly by stable ID             |
| AC-012 | Plain execution works without interactive dependencies     |
| AC-013 | JSON execution produces valid structured output            |
| AC-014 | Task exit codes are preserved                              |
| AC-015 | Missing dependencies are reported clearly                  |
| AC-016 | Destructive execution requires explicit approval           |
| AC-017 | Sudo authentication does not interfere with rendering      |
| AC-018 | Ordinary managed process groups can be cancelled           |
| AC-019 | Timeouts terminate supported workers                       |
| AC-020 | Terminal state is restored after supported interruptions   |
| AC-021 | Progress reporting is accurate                             |
| AC-022 | Live logs are bounded and sanitized for display            |
| AC-023 | Persistent logs survive task failure                       |
| AC-024 | History can be queried                                     |
| AC-025 | Retention preserves active runs                            |
| AC-026 | User application state is isolated                         |
| AC-027 | Themes can be changed without modifying business logic     |
| AC-028 | Narrow terminals receive usable fallback layouts           |
| AC-029 | ASCII and no-color modes work                              |
| AC-030 | User configuration is validated                            |
| AC-031 | No arbitrary configuration is sourced                      |
| AC-032 | Application upgrades preserve user data                    |
| AC-033 | Uninstallation preserves user data by default              |
| AC-034 | Hello World reference application is complete              |
| AC-035 | SysAdmin reference application performs real operations    |
| AC-036 | Public task API is fully documented                        |
| AC-037 | Installation and troubleshooting documentation is complete |
| AC-038 | All mandatory automated tests pass                         |
| AC-039 | Primary supported platforms pass CI                        |
| AC-040 | Release archives and checksums are generated               |

A failed mandatory acceptance criterion is a release blocker.

# **36. Instructions for AI-assisted development**

Because this framework is particularly suitable for incremental development with a coding agent, the repository SHOULD contain an `AGENTS.md` file defining implementation rules.

The following is a proposed initial version.

# NLZ CLI Framework — Development Agent Instructions

## Project objective

Implement a reusable, modular, CLI-first Linux application framework entirely in Bash. No compilation or additional programming language runtime may be required.

## Authoritative specification

The technical specification in `docs/development-plan.md` is the authoritative source of project requirements.

Do not silently change its architectural decisions, public interfaces, configuration schemas, task metadata, exit codes or security model.

## Implementation process

1. Identify the current milestone and work package.
2. Review the relevant specification and existing implementation.
3. Define the acceptance criteria before implementation.
4. Implement the smallest complete change satisfying those criteria.
5. Add or update relevant automated tests.
6. Run syntax checks, ShellCheck, shfmt and tests.
7. Update documentation when public behavior changes.
8. Report completed work, test results and outstanding limitations.
9. Do not advance to the next milestone while mandatory acceptance criteria remain incomplete.

## Mandatory technical constraints

- Use Bash 5.1-compatible syntax.
- Use Bash for all application and framework logic.
- Do not introduce compiled application components.
- Do not introduce additional mandatory language runtimes.
- Use Gum and fzf only through framework UI adapters.
- Preserve separation between business logic and presentation.
- Never source configuration or metadata.
- Never execute plugins during discovery.
- Never use eval.
- Use command argument arrays.
- Preserve meaningful exit statuses.
- Handle expected nonzero command statuses explicitly.
- Use restrictive file permissions.
- Use private temporary directories.
- Never silently ignore security-sensitive failures.
- Never invent task progress or claim success without verifying the result.

## Compatibility

Public framework functions use the `nlz_` prefix.

Public task functions use the `task_` prefix.

Internal framework functions use the `_nlz_` prefix.

Public interfaces and schemas must remain compatible within the declared API version.

## Testing

Every behavioral change requires appropriate tests.

Automated tests must not modify the host's package database, system configuration, services or unrelated filesystem contents.

Administrative integration tests must use explicitly prepared disposable environments.

Never claim that tests passed unless they were actually executed and passed.

## Security

Treat task plugins as trusted executable Bash code.

Do not describe process isolation as a sandbox.

Do not run the entire application as root merely because one task needs elevated privileges.

Do not automatically download, install or execute third-party code.

## Architecture changes

When implementation exposes a contradiction, ambiguity or missing requirement:

- Document the problem.
- Propose a narrowly scoped specification amendment.
- Explain affected modules and compatibility.
- Do not introduce an undocumented workaround as a permanent architectural decision.

## Completion reporting

For each completed work package, report:

- Work package ID.
- Files created or modified.
- Requirements implemented.
- Tests added.
- Tests executed and actual results.
- Known limitations.
- Remaining acceptance criteria.
- Proposed specification amendments, if any.

A work package is complete only when its mandatory acceptance criteria are satisfied.

# **37. Architectural decisions established by this plan**

The following decisions should be considered frozen once the development plan is approved.

| Decision ID | Decision                                                      |
| ----------- | ------------------------------------------------------------- |
| ADR-001     | Bash is the only application implementation language          |
| ADR-002     | No compilation or build pipeline is required for installation |
| ADR-003     | Gum and fzf provide the interactive UI                        |
| ADR-004     | jq is the canonical structured-data utility                   |
| ADR-005     | CLI argument parsing is implemented directly in Bash          |
| ADR-006     | JSON is used for persistent configuration                     |
| ADR-007     | Plugins use declarative comment metadata                      |
| ADR-008     | Task identity is independent of filenames                     |
| ADR-009     | Plugins are trusted code, not sandboxed code                  |
| ADR-010     | Tasks execute in separate worker processes                    |
| ADR-011     | Interactive and direct interfaces share one runner            |
| ADR-012     | Progress uses atomic file-based snapshots                     |
| ADR-013     | Individual run records are authoritative history storage      |
| ADR-014     | Privilege escalation applies to individual commands           |
| ADR-015     | Destructive tasks require stronger acknowledgement            |
| ADR-016     | Dry runs use a separate planning hook                         |
| ADR-017     | Framework UI is independent of task business logic            |
| ADR-018     | XDG paths are used for user state and configuration           |
| ADR-019     | Public APIs and schemas are versioned                         |
| ADR-020     | ShellCheck, shfmt and Bats are mandatory quality gates        |
| ADR-021     | Application scaffolding is part of the stable release         |
| ADR-022     | No persistent daemon is introduced in v1.0                    |
| ADR-023     | No automatic plugin marketplace is introduced                 |
| ADR-024     | No mandatory database is introduced                           |
| ADR-025     | SysAdmin functionality resides in a reference application     |

Architecture changes MUST be recorded in the project documentation rather than introduced silently.

# **38. Potential future development**

These features are deliberately deferred until after a stable v1.0 foundation exists.

| Version | Potential additions                                     |
| ------- | ------------------------------------------------------- |
| v1.1    | Zsh and Fish completions, additional themes             |
| v1.2    | Declarative task argument schemas and generated forms   |
| v1.3    | Reusable task workflows                                 |
| v1.4    | Dependency-aware task sequences                         |
| v1.5    | Application packaging tools                             |
| v1.6    | Signed plugin distribution                              |
| v1.7    | Optional task scheduling integrations                   |
| v2.0    | Parallel task execution and more advanced orchestration |

A particularly useful future capability would be declarative task input definitions that automatically generate CLI arguments, interactive forms, validation and help documentation.

However, this should not be implemented until the execution and plugin APIs are stable.

# **39. Recommended first development target**

Although the complete plan covers a substantial framework, the first useful vertical slice should remain deliberately small.

It should consist of:

```
nlz-cli/
├── bin/
│   └── nlz
├── lib/
│   └── nlz/
│       ├── bootstrap.sh
│       ├── cli.sh
│       ├── paths.sh
│       ├── metadata.sh
│       ├── registry.sh
│       ├── runner.sh
│       ├── worker.sh
│       └── task-api.sh
├── examples/
│   └── hello-world/
│       ├── application.json
│       └── tasks.d/
│           └── demo.hello.sh
└── tests/
```

The first vertical slice should eventually demonstrate:

```
./bin/nlz --version

./examples/hello-world/bin/hello-world tasks

./examples/hello-world/bin/hello-world \
    run demo.hello --plain

./examples/hello-world/bin/hello-world \
    run demo.hello --json
```

Expected plain output:

```
Running: Hello World

Hello from the NLZ CLI Framework!

Status: Success
Exit code: 0
```

Only after this execution path works reliably should the beautiful interactive interface be implemented.

# **40. Decisions requiring verification before implementation**

This development plan expands substantially on your original concept. To remove implementation ambiguity, I have made several decisions that you did not explicitly specify.

| Decision                             | Proposed default                  |
| ------------------------------------ | --------------------------------- |
| Framework name                       | NLZ CLI                           |
| Minimum Bash version                 | 5.1                               |
| Mandatory structured-data dependency | jq                                |
| Configuration format                 | JSON                              |
| History storage                      | Individual JSON run records       |
| Privilege strategy                   | Per-command sudo                  |
| Default theme                        | Midnight                          |
| Default log retention                | 30 days / 1000 runs               |
| Default cancellation grace           | 5 seconds                         |
| Default refresh interval             | 250 ms                            |
| Default execution concurrency        | One task per application instance |
| Plugin security model                | Trusted code                      |
| Primary development platforms        | Debian, Ubuntu and Fedora         |
| Licensing recommendation             | MIT                               |
| Versioning                           | Semantic Versioning               |

The recommended dependency baselines, performance targets and development estimates have not yet been validated against an actual implementation.

Two areas in particular require implementation-level design and testing before their contracts can be considered proven: process-group cancellation involving privileged descendants and foreground interactive task execution. Bash can support these workflows, but they must not be oversimplified.

The JSON schemas and public APIs defined in this plan are specifications to implement; they are not existing, tested framework components.

# **41. Final project vision**

The intended result is not simply another Bash script with a nice menu.

It is a reusable application development framework where creating a new Linux CLI application eventually becomes as simple as:

```
nlz init my-application

cd my-application

nlz task new system.example
```

Implement the actual operation:

```
run_task() {
    task_info "Starting operation"

    task_progress 25 "Preparing"

    task_exec my-linux-command || return $?

    task_progress 100 "Finished"

    task_success "Operation completed"
}
```

And immediately receive:

Beautiful dashboard

Searchable task browser

Direct CLI execution

Live progress monitoring

Persistent logging

Execution history

Privilege management

Confirmation policies

Structured JSON output

Centralized theming

Configuration management

Installation tooling

All without writing a new UI, argument parser, logging system, progress engine or execution lifecycle for each application.

**The central success criterion for NLZ CLI is that an application developer can focus almost entirely on the Bash commands that perform the actual work, while the framework consistently handles everything surrounding them.**
