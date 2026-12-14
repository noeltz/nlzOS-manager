# Configuration

`nlz config show` prints the effective JSON settings. `nlz doctor` also checks configuration without modifying it. Both work with `--config FILE`; `doctor --json` sends one diagnostic object to stdout and errors to stderr.

From lowest to highest priority:

1. Framework defaults in `config/defaults.json`.
2. The application's manifest `default_theme`, then its optional `config/defaults.json` (the file `nlz init` scaffolds; `config/application.json` is still read when it is the only one present).
3. System settings in `/etc/APP_ID/config.json`.
4. One user configuration file: `--config FILE`, otherwise `NLZ_CONFIG_FILE`, otherwise `${XDG_CONFIG_HOME:-$HOME/.config}/APP_ID/config.json`. A relative XDG base is ignored.
5. The documented environment overrides: `NLZ_THEME`, `NLZ_COLOR`, `NLZ_LOG_LEVEL`, and `NO_COLOR` as a default color preference.
6. CLI theme, color and verbosity flags.

The manager's application ID is `nlz`. A configuration file can contain only the fields it overrides. Each input must be a single JSON object using the v1 keys and ranges in [`schemas/config.schema.json`](../schemas/config.schema.json). Objects merge recursively; arrays and scalars are replaced. An invalid layer is an error even if a later layer would overwrite it. Missing optional system and default user files are normal; a selected file supplied via `--config` or `NLZ_CONFIG_FILE` must exist. User configuration files must be owned by the caller with mode `0600`; the managed XDG application directory, if present, must have mode `0700`. `nlz` reports unsafe permissions rather than changing them.

Configuration does not grant filesystem or plugin trust. Settings for execution, logging, and the interactive UI are validated here; the later runner and UI milestones decide when to apply them.
