# nlzOS-manager development

- Treat root `PLAN.md` as authoritative (including §36). Work in the current milestone, define acceptance criteria, add tests for changes, and verify before advancing. Record specification clarifications in `docs/architecture.md` rather than silently changing contracts.
- Work only in this repository. Do not edit nlzOS, dotfiles or nlzOS-packages for manager work. The product targets nlzOS on Tumbleweed and Slowroll; keep the reusable framework free of platform-specific management logic.
- Write Bash 5.1-compatible framework and application code. Follow the plan's naming and module conventions. Do not use `eval`, execute configuration or metadata, source plugins during discovery, or route around the shared task runner.
- Never run the whole manager as root for an individual task, automatically execute downloaded code, silently ignore security-sensitive failures, or claim success without checking results. Tests must not change host packages, services or configuration.
- Run `make check` (see `DEVELOPMENT.md`). Report completed milestone work, tests actually run and outstanding acceptance criteria.
