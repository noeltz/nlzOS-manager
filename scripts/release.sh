#!/usr/bin/env bash
# NLZ release archive builder and verifier.
#
# Usage:
#   ./scripts/release.sh --worktree --output DIR
#   ./scripts/release.sh --output DIR
#   ./scripts/release.sh --check ARCHIVE
#
# The default mode archives the committed tree and refuses a dirty worktree.
# --worktree archives the files present in the worktree so a candidate can be
# tested before it is committed; never publish such an archive.

set -Eeuo pipefail
shopt -s inherit_errexit nullglob

_NLZ_INSTALL_SOURCE=${BASH_SOURCE[0]}
# shellcheck source=scripts/install-lib.sh
source -- "$(dirname -- "${BASH_SOURCE[0]}")/install-lib.sh"
unset _NLZ_INSTALL_SOURCE

_version=
_output=
_mode=build
_check_file=
_use_worktree=0
_work=
_staging=
_NLZ_RELEASE_TOP=

usage() {
    cat <<'USAGE'
Usage: scripts/release.sh [--version VERSION] [--output DIR] [--worktree]
       scripts/release.sh --check ARCHIVE [--output DIR]

Builds nlz-cli-vVERSION.tar.gz and its .sha256 checksum from the repository.

Options:
  --version VERSION  Release version; must match VERSION and application.json
  --output DIR       Directory for the archive (default: dist)
  --worktree         Archive the worktree instead of HEAD (local candidates)
  --check ARCHIVE    Verify an existing archive against its .sha256 file and
                     inspect its layout; the version is read from the archive
  -h, --help         Show this help

--check proves that an archive matches the checksum published beside it. It
cannot prove who built either one; compare the digest with an independent
source before trusting an archive you did not build.
USAGE
}

die() {
    local code=$1
    shift
    printf 'nlz release: error: %s\n' "$*" >&2
    exit "$code"
}

say() {
    printf 'nlz release: %s\n' "$*"
}

cleanup() {
    local status=$?

    if [[ -n $_work && -d $_work ]]; then
        rm -rf -- "$_work" || true
    fi
    if [[ -n $_staging && -e $_staging ]]; then
        rm -f -- "$_staging" || true
    fi
    exit "$status"
}

parse_arguments() {
    while (($#)); do
        case $1 in
            --version)
                (($# >= 2)) || die 2 '--version requires a value.'
                shift
                _version=$1
                ;;
            --version=*)
                _version=${1#--version=}
                ;;
            --output)
                (($# >= 2)) || die 2 '--output requires a directory.'
                shift
                _output=$1
                ;;
            --output=*)
                _output=${1#--output=}
                ;;
            --worktree)
                _use_worktree=1
                ;;
            --check)
                (($# >= 2)) || die 2 '--check requires an archive path.'
                shift
                _mode=check
                _check_file=$1
                ;;
            --check=*)
                _mode=check
                _check_file=${1#--check=}
                ;;
            -h | --help)
                usage
                exit 0
                ;;
            *) die 2 "unknown argument: $1" ;;
        esac
        shift
    done

    if [[ $_mode == check ]]; then
        ((_use_worktree == 0)) || die 2 '--check and --worktree cannot be combined.'
        [[ -n $_check_file ]] || die 2 '--check requires an archive path.'
    fi
}

# The build path needs VERSION, application.json and CHANGELOG.md to agree.
resolve_version() {
    local file_version manifest_version check changelog

    file_version=$(nlz_install_source_version 2>/dev/null || true)
    if [[ -z $_version ]]; then
        [[ -n $file_version ]] || die 74 'the repository has no VERSION file.'
        _version=$file_version
    fi
    nlz_install_version_ok "$_version" || die 2 "not a semantic version: $_version"
    if [[ -n $file_version && $_version != "$file_version" ]]; then
        die 65 "VERSION says $file_version but --version says $_version."
    fi

    [[ -f $_NLZ_INSTALL_SOURCE_ROOT/application.json ]] || die 74 'the repository has no application.json.'
    manifest_version=$(jq -r '.version // empty' -- "$_NLZ_INSTALL_SOURCE_ROOT/application.json" 2>/dev/null) \
        || die 65 'application.json is not valid JSON.'
    [[ $manifest_version == "$_version" ]] || die 65 "application.json says $manifest_version, expected $_version."

    changelog=$_NLZ_INSTALL_SOURCE_ROOT/CHANGELOG.md
    [[ -f $changelog ]] || die 74 'CHANGELOG.md is missing.'
    # Compare heading text literally: the version is data, not a pattern, so the
    # dots must not be able to match anything else and no regex escaping is needed.
    check=$(awk -v version="$_version" '
        function heading(text,   n) {
            n = length(text)
            return substr($0, 1, n) == text && (length($0) == n || substr($0, n + 1, 1) == " ")
        }
        heading("## [" version "]") || heading("## " version) ||
            heading("## [v" version "]") || heading("## v" version) { found = 1 }
        END { print found + 0 }
    ' "$changelog") || die 74 'cannot read CHANGELOG.md.'
    ((check == 1)) || die 65 "CHANGELOG.md has no section for $_version."
}

require_git() {
    command -v git >/dev/null 2>&1 || die 69 'git is required to build a release archive.'
    git -C "$_NLZ_INSTALL_SOURCE_ROOT" rev-parse --git-dir >/dev/null 2>&1 \
        || die 74 "$_NLZ_INSTALL_SOURCE_ROOT is not a Git repository."
}

check_tree() {
    local status
    status=$(git -C "$_NLZ_INSTALL_SOURCE_ROOT" status --porcelain --untracked-files=normal) \
        || die 74 'cannot read the Git status.'
    if [[ -n $status ]]; then
        die 1 'the worktree has uncommitted changes; commit them or pass --worktree.'
    fi
}

# --worktree is a local convenience, so say exactly what it adds beyond HEAD.
report_worktree_extras() {
    local -a untracked=() modified=()
    local path

    mapfile -t untracked < <(git -C "$_NLZ_INSTALL_SOURCE_ROOT" ls-files -o --exclude-standard) \
        || die 74 'cannot list untracked files.'
    mapfile -t modified < <(git -C "$_NLZ_INSTALL_SOURCE_ROOT" diff --name-only HEAD) \
        || die 74 'cannot list modified files.'
    ((${#modified[@]} == 0)) || say "archiving ${#modified[@]} modified file(s) not in HEAD"
    if ((${#untracked[@]})); then
        say "archiving ${#untracked[@]} untracked file(s):"
        printf 'nlz release:   %s\n' "${untracked[@]}"
        say 'review this list before publishing; the archive contains these files.'
    fi
}

archive_worktree() {
    local archive=$1 prefix=$2

    local -a files
    mapfile -d '' files < <(git -C "$_NLZ_INSTALL_SOURCE_ROOT" ls-files -z -co --exclude-standard) \
        || die 74 'cannot list the worktree files.'
    ((${#files[@]})) || die 74 'the worktree has no files to archive.'
    (
        cd -- "$_NLZ_INSTALL_SOURCE_ROOT" || exit 74
        printf '%s\0' "${files[@]}" | tar --null --verbatim-files-from --create --gzip \
            --file "$archive" --transform "s,^,$prefix/," -T - || exit 74
    ) || die 74 'cannot build the release archive.'
}

archive_commit() {
    local archive=$1 prefix=$2

    git -C "$_NLZ_INSTALL_SOURCE_ROOT" rev-parse --verify HEAD >/dev/null 2>&1 \
        || die 74 'the repository has no commit to archive.'
    git -C "$_NLZ_INSTALL_SOURCE_ROOT" archive --format=tar.gz --prefix="$prefix/" \
        --output="$archive" HEAD || die 74 'cannot build the release archive.'
}

# Validate one archive member. Every member must be a plain relative path below
# the single top-level directory; no absolute paths, no traversal, no metadata.
archive_member_ok() {
    local top=$1 entry=$2 component
    local -a parts=()

    [[ $entry == /* ]] && return 1
    [[ $entry == "$top/" ]] && return 1
    [[ $entry == "$top/"* ]] || return 1

    IFS=/ read -r -a parts <<<"$entry"
    for component in "${parts[@]}"; do
        case $component in
            '' | '.' | '..' | '.git') return 1 ;;
        esac
    done
    return 0
}

# The top-level directory comes from the archive itself, so any release can be
# verified from any checkout, and the version is cross-checked against VERSION.
verify_archive_layout() {
    local archive=$1 listing first top version

    listing=$(tar -tzf "$archive") || die 74 "cannot read the archive $archive."
    [[ -n $listing ]] || die 65 'the archive is empty.'
    first=${listing%%$'\n'*}
    [[ $first =~ ^(nlz-cli-v[0-9]+\.[0-9]+\.[0-9]+)/ ]] \
        || die 65 "the archive is not rooted at nlz-cli-vVERSION/: $first"
    top=${BASH_REMATCH[1]}
    version=${top#nlz-cli-v}

    while IFS= read -r entry; do
        [[ -z $entry || $entry == "$top/" ]] && continue
        archive_member_ok "$top" "$entry" \
            || die 65 "the archive entry escapes $top/: $entry"
    done <<<"$listing"

    local required
    for required in VERSION application.json CHANGELOG.md lib/nlz/bootstrap.sh scripts/install.sh; do
        grep -qxF -- "$top/$required" <<<"$listing" \
            || die 65 "the archive is missing $required."
    done

    local file_version
    file_version=$(tar -xzOf "$archive" "$top/VERSION" 2>/dev/null | tr -d '[:space:]') \
        || die 74 'cannot read VERSION from the archive.'
    nlz_install_version_ok "$file_version" || die 65 "the archive contains an invalid version: $file_version"
    [[ $file_version == "$version" ]] \
        || die 65 "the archive is named for $version but contains VERSION $file_version"
    return 0
}

write_checksum() {
    local archive=$1 name directory

    name=$(basename -- "$archive")
    directory=$(dirname -- "$archive")
    (
        cd -- "$directory" || exit 74
        sha256sum -- "$name" >"$name.sha256"
    ) || die 74 'cannot write the checksum file.'
    printf '%s\n' "$directory/$name.sha256"
}

check_archive() {
    local archive=$1 checksum name

    [[ -f $archive ]] || die 66 "no such archive: $archive"
    checksum=$archive.sha256
    [[ -f $checksum ]] || die 66 "no checksum file beside $archive"
    name=$(basename -- "$archive")
    (
        cd -- "$(dirname -- "$archive")" || exit 74
        sha256sum --check --strict --status -- "$name.sha256"
    ) || die 74 "the archive does not match its checksum: $archive"
    verify_archive_layout "$archive"
    say "verified $archive against $name.sha256"
}

main() {
    parse_arguments "$@"

    if [[ $_mode == check ]]; then
        check_archive "$_check_file"
        return 0
    fi

    nlz_install_pin_path
    resolve_version
    require_git
    ((_use_worktree == 1)) || check_tree

    _NLZ_RELEASE_TOP=nlz-cli-v$_version
    _output=${_output:-$_NLZ_INSTALL_SOURCE_ROOT/dist}
    [[ $_output == /* ]] || _output=$PWD/$_output
    mkdir -p -- "$_output" || die 73 "cannot create $_output."
    local archive=$_output/$_NLZ_RELEASE_TOP.tar.gz

    ((_use_worktree == 1)) && report_worktree_extras

    # Build beside the final name and rename only after the layout is verified,
    # so a failed run cannot leave a truncated archive under a published name.
    _staging=$_output/.$_NLZ_RELEASE_TOP.tar.gz.staging
    if ((_use_worktree == 1)); then
        archive_worktree "$_staging" "$_NLZ_RELEASE_TOP"
    else
        archive_commit "$_staging" "$_NLZ_RELEASE_TOP"
    fi
    verify_archive_layout "$_staging"
    mv -- "$_staging" "$archive" || die 74 "cannot move the archive into $archive."
    _staging=
    write_checksum "$archive" >/dev/null || die 74 'cannot write the checksum file.'

    say "built $archive"
    say "checksum $archive.sha256"
    say "next: review the archive, then tag with: git tag -a v$_version -m \"NLZ CLI v$_version\""
}

trap cleanup EXIT
main "$@"
