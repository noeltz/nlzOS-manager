# Installation

`nlz` installs as a self-contained Bash framework: one executable plus the
libraries, schemas, templates and themes it needs. There is no build step and no
runtime dependency on the development tools.

## Requirements

- Linux with Bash 5.1 or newer
- jq 1.6 or newer
- GNU coreutils, findutils, sed, grep and util-linux (see
  [compatibility](compatibility.md))
- Gum 0.14.5 and fzf 0.48.0 for the interactive menu; without them `nlz` still
  runs plain and JSON commands

The installer checks Bash and the tools it needs and reports missing
interactive tools without refusing to install.

## Scopes

| Scope | Command | Executable | Libraries | State |
| ----- | ------- | ---------- | --------- | ----- |
| User | `./scripts/install.sh --user` | `~/.local/bin/nlz` | `~/.local/share/nlz-cli` | `~/.local/state/nlz` |
| System | `sudo ./scripts/install.sh --system` | `/usr/local/bin/nlz` | `/usr/local/share/nlz-cli` | `~/.local/state/nlz` per user |
| Prefix | `./scripts/install.sh --prefix /absolute/path` | `<prefix>/bin/nlz` | `<prefix>/share/nlz-cli` | `~/.local/state/nlz` per user |

`--user` installs into the parent of `$XDG_DATA_HOME` when that variable is set
to an absolute path, otherwise into `$HOME/.local`. Relative XDG values are
ignored, as XDG requires. `--prefix` takes an absolute path and records the
installation with scope `prefix`.

The system scope never changes how task runs reach your account: `nlz` always
runs tasks as the calling user. Only privileged framework operations use `sudo`,
and each task declares that requirement.

The installer does not edit shell profiles or `PATH`. It prints the directory to
add when `bin/nlz` is not already on your `PATH`.

## Installed layout

```
<prefix>/
├── bin/nlz                      executable entrypoint (0755)
└── share/nlz-cli/
    ├── VERSION
    ├── LICENSE
    ├── application.json
    ├── install-manifest.json
    ├── config/                  default configuration
    ├── lib/nlz/                 framework modules
    ├── schemas/                 JSON schemas
    ├── templates/               scaffolding templates
    └── themes/                  UI themes
```

`bin/nlz` resolves its framework from exactly two layouts and refuses anything
else with exit code 70:

1. a checkout, where `lib/nlz/bootstrap.sh` sits beside `bin/`;
2. an installation, where `share/nlz-cli/lib/nlz/bootstrap.sh` sits beside
   `bin/`.

There is no search path, no environment override and no fallback, so an
installed tree cannot silently load a different checkout.

## Installation manifest

The installer writes `<prefix>/share/nlz-cli/install-manifest.json`:

```json
{
  "schema_version": 1,
  "scope": "user",
  "prefix": "/home/ada/.local",
  "framework_version": "1.0.0",
  "framework_api": 1,
  "installed_at": "2026-01-01T00:00:00Z",
  "source": "/home/ada/src/nlzOS-manager",
  "manifest": "share/nlz-cli/install-manifest.json",
  "files": [
    { "path": "bin/nlz", "mode": "0755", "sha256": "…" }
  ],
  "directories": ["share/nlz-cli/lib", "…"]
}
```

Paths in the manifest are relative to `prefix`; every file records its mode and
digest, and the manifest itself is listed under `manifest` and not in `files`.
The uninstaller removes only these entries, so user configuration, task plugins,
themes, logs and history survive an uninstall.

## Reinstalling and upgrading

Running the installer against an existing installation upgrades it in place:

- the new tree is staged inside the target prefix, so both trees stay on one
  filesystem and the final swap is a rename;
- the previous tree is kept until the installed `bin/nlz --version` reports the
  new version, then removed;
- a failure during the swap restores the previous tree.

User state is never part of the payload, so configuration, plugins, logs and
history are preserved by construction. The framework tree itself is replaced
exactly: a file you added under `share/nlz-cli` is not in the new payload and is
removed with the old tree, while the uninstaller would instead stop and ask you
to move it. Keep local additions outside the installation prefix.

`application.json` keeps `framework_api`; an installation that requires a newer
API than the source being installed is refused with exit code 78 instead of
being replaced.

The installer refuses with exit code 73 when `share/nlz-cli` or `bin/nlz`
already exists without a manifest, or when either of them is a symbolic link.

The prefix is normalised with `realpath -m` before it is checked, so no
combination of `..` can move the installation after the guard:

- exit code 2 for `/`, for a system tree itself (`/usr`, `/etc`, `/var`, `/boot`,
  `/lib`, `/lib64`, `/dev`, `/proc`, `/sys`, `/run`, `/bin`, `/sbin`), and for
  anything below `/bin`, `/sbin`, `/usr/bin` or `/usr/sbin`;
- exit code 77 for a prefix that is not owned by the invoking user or that is
  writable by group or others, because the staged tree is swapped by rename.

The installer creates directories with `umask 022` and runs the installed
executable with a fixed `PATH`, so a modified caller environment cannot change
what is written or which tools verify it.

## Uninstalling

```bash
./scripts/uninstall.sh --user
sudo ./scripts/uninstall.sh --system
./scripts/uninstall.sh --prefix /absolute/path
```

The uninstaller verifies every recorded path before removing anything: a path
that is absolute, contains `..`, or escapes the prefix aborts the uninstall with
exit code 65 and nothing is touched. A recorded path that is reached through a
symbolic link is refused the same way, so a link planted inside the tree cannot
make the uninstaller delete a file outside it. Files that are symlinks or whose
content no longer matches the manifest are kept with a warning and the command
exits 74.

The manifest is removed only when the tree is completely clean. If a file that
the manifest does not record remains under `share/nlz-cli`, the command warns,
keeps the manifest and exits 74, so a partially known tree stays repairable:
remove or move the stray file and run it again. Empty directories are removed
deepest first.

The uninstaller applies the same prefix normalisation and refusal rules as the
installer, and refuses when the recorded scope differs from the requested one.

`--purge` additionally removes framework-owned state (`<state>/nlz`,
`<cache>/nlz` and the private runtime directory) so history and logs disappear.
Configuration, applications and task plugins are preserved. Purging requires a
typed confirmation, or `--yes`.

Only state directories that are absolute, reached without a symbolic link and
owned by the invoking user are purged, and never a path inside a system tree.
For an installation whose manifest scope is not `user`, `--purge` removes only
the invoking user's own state and warns that history and logs of other users
were not touched.

## Exit codes

| Code | Meaning in the installer and uninstaller |
| ---- | --------------------------------------- |
| 0 | success |
| 1 | the worktree is not releasable (release script only) |
| 2 | usage error, unsafe prefix, or scope mismatch |
| 64 | malformed manifest JSON |
| 65 | manifest content, path or version is invalid |
| 66 | no installation manifest found |
| 69 | a required tool is missing or too old |
| 70 | internal error |
| 73 | the target tree exists without a manifest |
| 74 | I/O failure, or files kept during uninstall |
| 77 | `--system` without root |
| 78 | the installed framework API is newer than the source |
| 100 | confirmation declined |
| 101 | a confirmation is required but no terminal is available |

## Verifying an installation

```bash
<prefix>/bin/nlz --version
<prefix>/bin/nlz doctor
<prefix>/bin/nlz tasks --json
```

`doctor` reports dependency versions and resolved paths without creating state.
Both commands work from any working directory.
