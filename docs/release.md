# Release

Releases are plain archives of the repository. Nothing is compiled, generated or
downloaded, so an archive can be inspected, verified and installed offline.

## Version sources

Three files must agree before an archive is built:

| File | Field |
| ---- | ----- |
| `VERSION` | the bare version, for example `1.0.0` |
| `application.json` | `.version` |
| `CHANGELOG.md` | a `## [1.0.0]` section |

`scripts/release.sh` refuses mismatches with exit code 65 and an explanation
naming the file that disagrees. The framework API version (`framework_api` in
`application.json`) is independent of the release version and only changes when
installed applications would break.

## Release procedure

```bash
# 1. Bump VERSION, application.json and add the CHANGELOG section.
# 2. Run the full gates.
make check

# 3. Build and verify the archive from the committed tree.
./scripts/release.sh --output dist
./scripts/release.sh --check "dist/nlz-cli-v$(<VERSION).tar.gz"

# 4. Review the archive, then tag the exact commit.
tar -tzf "dist/nlz-cli-v$(<VERSION).tar.gz" | head
git tag -a "v$(<VERSION)" -m "NLZ CLI v$(<VERSION)"
git push origin "v$(<VERSION>)"

# 5. Attach the archive and its checksum to the GitHub release.
```

The default mode archives `HEAD` and refuses to run while the worktree has
uncommitted changes: an archive must correspond to a reviewable commit.

`--worktree` archives the current files instead, including untracked files that
Git does not ignore; it prints how many files differ from `HEAD` and names every
untracked file it adds. It exists so a candidate can be tested before it is
committed; never publish an archive built that way.

The archive is written to a staging name beside the final one and renamed only
after its layout is verified, so a failed build leaves nothing under a
publishable name.

## Script options

```
scripts/release.sh [--version VERSION] [--output DIR] [--worktree]
scripts/release.sh --check ARCHIVE
```

`--output` defaults to `dist`, which is ignored by Git. `--check` verifies an
existing archive against the `.sha256` file beside it without rebuilding
anything and without consulting the checkout: the top-level directory and
version come from the archive itself, so an older release verifies correctly
from any clone.

`--check` requires:

- every member to be a plain relative path below the single
  `nlz-cli-vVERSION/` directory, with no absolute path, no `.`/`..` component
  and no `.git` component anywhere in it;
- the required files (`VERSION`, `application.json`, `CHANGELOG.md`,
  `lib/nlz/bootstrap.sh`, `scripts/install.sh`) to be present;
- `VERSION` inside the archive to equal the version in the archive name.

It proves that the archive matches the checksum published beside it. It cannot
prove who built either; compare the digest with an independent source before
trusting an archive you did not build.

## Archive contents

```
nlz-cli-v1.0.0/
├── VERSION, LICENSE, CHANGELOG.md, README.md
├── application.json
├── bin/nlz
├── config/ schemas/ templates/ themes/
├── lib/nlz/
├── docs/
└── scripts/install.sh, scripts/uninstall.sh, …
```

The archive is what ships: extract it, run `scripts/install.sh --user`, and the
installed tree is exactly the reviewed one. The archive is checked for a single
top-level directory, the required entrypoints, no `.git` directory, and a
`VERSION` that matches the release version.

## Checksums

Each archive gets a sibling `nlz-cli-v1.0.0.tar.gz.sha256` in the standard
`sha256sum` format:

```bash
sha256sum --check nlz-cli-v1.0.0.tar.gz.sha256
# or
./scripts/release.sh --check nlz-cli-v1.0.0.tar.gz
```

A mismatch exits 74 and names the archive. A missing checksum file exits 66.

## Continuous integration

The `archives` job in `.github/workflows/tests.yml` builds an archive, verifies
it, extracts it, installs from the extracted tree and runs the installed
`bin/nlz --version`. A release whose archive cannot install itself is not
released.
