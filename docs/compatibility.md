# Compatibility

`nlz` is Linux-only and Bash-only. This page records what is required, what has
actually been exercised, and what is deliberately unsupported.

## Runtime dependencies

| Dependency | Minimum | Used for |
| ---------- | ------- | -------- |
| Bash | 5.1 | every framework and application entrypoint |
| GNU coreutils | 8.32 | `readlink`, `realpath`, `stat`, `mktemp`, `timeout` |
| GNU findutils | 4.8 | plugin discovery |
| jq | 1.6 | configuration, manifests, structured output |
| util-linux | 2.37 | `flock`, `setsid`, `script`, `setpriv` |
| GNU sed | 4.8 | text processing |
| GNU grep | 3.6 | filtering |
| tar | 1.34 | release archives (`--verbatim-files-from`, `--transform`) |
| awk | POSIX | release version cross-checks |
| sha256sum | coreutils | archive checksums and install payload hashes |

The framework validates these at startup where it matters: `bin/nlz` requires
Bash 5.1 and GNU `readlink`, `doctor` reports the rest, and the installer
refuses to run without jq, sha256sum, realpath, find or sort.

The installer and uninstaller pin `PATH` to
`/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin` and export it, so
the tools they use come from the system directories regardless of the caller's
environment. A tool that lives only elsewhere is not found, which is the
intended behaviour for a host-changing script.

## Interactive dependencies

| Dependency | Minimum | Used for |
| ---------- | ------- | -------- |
| Gum | 0.14.5 | menus, prompts, confirmations, styling |
| fzf | 0.48.0 | task browser and previews |
| ncurses (`tput`) | 6.2 | terminal capabilities |
| `stty` | util-linux | terminal state |

Gum and fzf are required for the full interactive experience and are reported
by `doctor` when missing. They are never required for plain, JSON or
non-interactive execution: bare `nlz` falls back to a task list with usage
guidance, and `nlz dashboard` fails with exit code 69 instead of half starting.

## Verified environments

Continuous integration runs the full Bats suite on:

| Environment | Notes |
| ----------- | ----- |
| Ubuntu 22.04 LTS | lowest accepted versions of Bash (5.1), jq (1.6), util-linux (2.37), coreutils (8.32), findutils (4.8), sed (4.8) |
| Ubuntu 24.04 LTS | current LTS |
| Debian 12 (`debian:12` container) | jq 1.6, util-linux 2.38 |
| Fedora (`fedora:latest` container) | current Fedora release |

A separate CI job builds a release archive, verifies its checksum, extracts it,
installs from the extracted tree and runs the installed executable. That job is
the check that a published archive can install itself.

The interactive path — Gum menus, fzf browser, foreground PTY tasks, terminal
restoration — is exercised by the `terminal` suite on a host where Gum 0.16.0,
fzf 0.75.0 and ncurses 6.6 are installed. CI deliberately omits Gum and fzf, so
it covers the degraded path every user hits before installing them.

## Development tools

ShellCheck, shfmt, Bats-core 1.5+ (1.14.0 used locally), GNU Make, Git, and
`expect` for terminal interaction tests. None of them is needed at runtime, and
none of them is installed by the installer.

## Platform support

| Platform | Level | Status |
| -------- | ----- | ------ |
| Ubuntu 22.04 LTS and newer | primary | tested in CI |
| Debian 12 and newer | primary | tested in CI |
| Fedora, current releases | primary | tested in CI |
| openSUSE Tumbleweed / SlowRoll | primary | author's host, tested manually |
| Rocky Linux 9, AlmaLinux 9 and newer | secondary | not tested |
| Arch Linux | secondary | not tested |
| WSL2 with a supported distribution | secondary | not tested |
| Alpine Linux | unsupported | no glibc, no tested musl path |
| macOS, native Windows | unsupported | not a Linux system |

Secondary platforms are expected to work because nothing depends on a package
manager or on systemd, but they are unverified. A report that a secondary
platform fails is a bug report, not a support request: nothing on the secondary
list is guaranteed.

## Deliberate limits

- No package manager, distribution release check or `zypper`/`apt`/`dnf` call in
  the framework itself. Applications may use them in tasks.
- No assumption that the host uses systemd.
- No attempt to support BusyBox applets: the framework requires GNU coreutils,
  findutils, sed and grep.
- No compatibility layer for Bash older than 5.1.
