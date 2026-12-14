#!/usr/bin/env bash
# NLZ framework installer.
#
# Usage:
#   ./scripts/install.sh --user
#   sudo ./scripts/install.sh --system
#   ./scripts/install.sh --prefix /absolute/path
#
# The installer copies the framework payload, records every installed file in a
# manifest, and refuses to touch a tree that this installer did not create.

set -Eeuo pipefail
shopt -s inherit_errexit nullglob

_NLZ_INSTALL_SOURCE=${BASH_SOURCE[0]}
# shellcheck source=scripts/install-lib.sh
source -- "$(dirname -- "${BASH_SOURCE[0]}")/install-lib.sh"
unset _NLZ_INSTALL_SOURCE

_scope=
_prefix_arg=
_prefix=
_stage=
_backup=
_work=
_payload_list=
_committed=0
_file_count=0

usage() {
    cat <<'USAGE'
Usage: scripts/install.sh --user
       sudo scripts/install.sh --system
       scripts/install.sh --prefix /absolute/path

Installs the NLZ framework executable and libraries.

Options:
  --user            Install into the current user's XDG prefix
  --system          Install into /usr/local (requires root)
  --prefix PATH     Install into an explicit absolute prefix
  -h, --help        Show this help

The installer records a manifest next to the installed libraries. Running it
again upgrades or reinstalls that tree, and scripts/uninstall.sh removes only
the files recorded there.
USAGE
}

die() {
    local code=$1
    shift
    printf 'nlz install: error: %s\n' "$*" >&2
    exit "$code"
}

cleanup() {
    local status=$?

    if [[ -n $_stage && -d $_stage ]]; then
        rm -rf -- "$_stage" || true
    fi
    if [[ -n $_work && -d $_work ]]; then
        rm -rf -- "$_work" || true
    fi
    if ((_committed == 0)) && [[ -n $_backup && -d $_backup ]]; then
        restore_backup || true
    fi
    if [[ -n $_backup && -d $_backup ]] && ((_committed == 1)); then
        rm -rf -- "$_backup" || nlz_install_warn "cannot remove $_backup"
    fi
    exit "$status"
}

parse_arguments() {
    local scope='' prefix_arg='' seen_prefix=0

    while (($#)); do
        case $1 in
            --user)
                [[ -z $scope ]] || die 2 'choose only one of --user, --system or --prefix.'
                scope=user
                ;;
            --system)
                [[ -z $scope ]] || die 2 'choose only one of --user, --system or --prefix.'
                scope=system
                ;;
            --prefix)
                (($# >= 2)) || die 2 '--prefix requires a path.'
                shift
                [[ $seen_prefix == 0 ]] || die 2 '--prefix may be given only once.'
                seen_prefix=1
                [[ -z $scope ]] || die 2 'choose only one of --user, --system or --prefix.'
                scope=prefix
                prefix_arg=$1
                ;;
            --prefix=*)
                [[ $seen_prefix == 0 ]] || die 2 '--prefix may be given only once.'
                seen_prefix=1
                [[ -z $scope ]] || die 2 'choose only one of --user, --system or --prefix.'
                scope=prefix
                prefix_arg=${1#--prefix=}
                ;;
            -h | --help)
                usage
                exit 0
                ;;
            *)
                die 2 "unknown argument: $1"
                ;;
        esac
        shift
    done

    [[ -n $scope ]] || die 2 'choose an installation scope: --user, --system or --prefix.'
    _scope=$scope
    _prefix_arg=$prefix_arg
}

resolve_prefix() {
    local prefix

    if [[ $_scope == system && $EUID -ne 0 ]]; then
        die 77 'a system-wide installation requires root.'
    fi

    if [[ $_scope == prefix ]]; then
        [[ -n $_prefix_arg ]] || die 2 '--prefix requires a nonempty path.'
        prefix=$_prefix_arg
    else
        prefix=$(nlz_install_prefix_for "$_scope") || die 2 'cannot determine the installation prefix.'
    fi

    [[ $prefix == /* ]] || die 2 "the prefix must be absolute: $prefix"
    _prefix=$(nlz_install_canonical_prefix "$prefix") || die 74 "cannot resolve the prefix: $prefix"
    [[ $_prefix != / ]] || die 2 'refusing to install into the filesystem root.'

    if nlz_install_prefix_forbidden "$_prefix"; then
        die 2 "refusing to install into $_prefix."
    fi
}

preflight() {
    nlz_install_bash_ok || die 69 'Bash 5.1 or newer is required.'
    nlz_install_require_tools || die 69 'install the missing tools and try again.'
    [[ -f $_NLZ_INSTALL_SOURCE_ROOT/VERSION ]] || die 74 'the source tree has no VERSION file.'
    [[ -f $_NLZ_INSTALL_SOURCE_ROOT/application.json ]] || die 74 'the source tree has no application.json.'
    command -v jq >/dev/null 2>&1 || die 69 'jq is required.'
}

read_versions() {
    _version=$(<"$_NLZ_INSTALL_SOURCE_ROOT/VERSION")
    _version=${_version//[[:space:]]/}
    nlz_install_version_ok "$_version" || die 74 "VERSION is not a semantic version: $_version"

    local manifest_version
    manifest_version=$(jq -r '.version' -- "$_NLZ_INSTALL_SOURCE_ROOT/application.json") || die 65 'application.json is not valid JSON.'
    [[ $manifest_version == "$_version" ]] || die 65 "application.json version $manifest_version does not match VERSION $_version."
}

check_target() {
    local manifest
    manifest=$(nlz_install_manifest_path "$_prefix")

    local dir
    for dir in "$_prefix" "$_prefix/bin" "$_prefix/share"; do
        if [[ -L $dir ]]; then
            die 73 "refusing to install into $_prefix: $dir is a symbolic link."
        fi
        if ! nlz_install_directory_safe "$dir"; then
            die 77 "refusing to install into $dir: it is not owned by the invoking user or is writable by others."
        fi
    done

    if [[ -f $manifest && ! -L $manifest ]]; then
        nlz_install_manifest_read "$manifest" || die 65 "the installation manifest is not valid: $manifest"
        local scope prefix api version
        scope=$(nlz_install_manifest_field "$manifest" scope)
        prefix=$(nlz_install_manifest_field "$manifest" prefix)
        api=$(nlz_install_manifest_field "$manifest" framework_api)
        version=$(nlz_install_manifest_field "$manifest" framework_version)
        [[ $prefix == "$_prefix" ]] || die 65 "the manifest belongs to $prefix, not $_prefix."
        if [[ $scope != "$_scope" ]]; then
            die 65 "the existing installation uses scope $scope, not $_scope; use the matching option."
        fi
        [[ $api =~ ^[0-9]+$ ]] || die 65 'the manifest has no usable framework_api.'
        if ((api > 1)); then
            die 78 "the installed framework requires API $api; this installer provides API 1."
        fi
        nlz_install_version_ok "$version" || die 65 "the manifest has no usable framework version: $version"
        if [[ $version == "$_version" ]]; then
            nlz_install_say "reinstalling version $_version into $_prefix"
        else
            nlz_install_say "upgrading $version -> $_version in $_prefix"
        fi
        return 0
    fi

    if [[ -e $_prefix/$_NLZ_INSTALL_SHARE_SUBDIR || -e $_prefix/bin/nlz ]]; then
        die 73 "refusing to overwrite $_prefix: the tree exists but has no installation manifest."
    fi
    nlz_install_say "installing version $_version into $_prefix"
}

stage_payload() {
    local kind dest src

    mkdir -p -- "$_prefix" || die 73 "cannot create the prefix $_prefix."
    _stage=$(mktemp -d -- "$_prefix/.nlz-cli-stage.XXXXXX") || die 73 "cannot create a staging directory in $_prefix."
    mkdir -p -- "$_stage/bin" "$_stage/$_NLZ_INSTALL_SHARE_SUBDIR" \
        || die 73 'cannot create the staging layout.'
    _work=$(mktemp -d) || die 73 'cannot create a working directory.'
    _payload_list=$_work/payload
    nlz_install_payload >"$_payload_list" || die 74 'the source tree does not contain the framework payload.'

    while IFS=$'\t' read -r -d '' kind dest; do
        if [[ $kind == d ]]; then
            mkdir -p -- "$_stage/$dest" || die 73 "cannot create $_stage/$dest."
            chmod 0755 -- "$_stage/$dest" || die 73 "cannot set the mode of $_stage/$dest."
            continue
        fi
        [[ $kind == f ]] || die 74 "unsupported payload entry: $kind $dest"
        nlz_install_relative_path_ok "$dest" || die 74 "the payload contains an unsafe path: $dest"
        src=$(nlz_install_source_for "$dest") || die 74 "cannot map the payload path: $dest"
        [[ -f $src && ! -L $src ]] || die 74 "the payload file is missing or not a regular file: $src"
        mkdir -p -- "$(dirname -- "$_stage/$dest")" || die 73 "cannot create $_stage/$dest."
        cp -- "$src" "$_stage/$dest" || die 73 "cannot copy $src."
        chmod 0644 -- "$_stage/$dest" || die 73 "cannot set the mode of $_stage/$dest."
        _file_count=$((_file_count + 1))
    done <"$_payload_list"

    chmod 0755 -- "$_stage/bin/nlz" || die 73 'cannot set the executable mode.'
    ((${#_file_count})) || die 74 'the payload is empty.'

    jq -e --arg version "$_version" '
        .version == $version and .framework_api == 1
    ' -- "$_stage/$_NLZ_INSTALL_SHARE_SUBDIR/application.json" >/dev/null \
        || die 65 'the staged application manifest does not match the payload version.'
}

manifest_installed_at() {
    date -u +%Y-%m-%dT%H:%M:%SZ
}

swap_in() {
    local share=$_prefix/$_NLZ_INSTALL_SHARE_SUBDIR bin=$_prefix/bin/nlz
    local staged_share=$_stage/$_NLZ_INSTALL_SHARE_SUBDIR staged_bin=$_stage/bin/nlz

    mkdir -p -- "$_prefix/bin" "$_prefix/share" || die 73 "cannot create the prefix layout in $_prefix."
    _backup=$(mktemp -d -- "$_prefix/.nlz-cli-backup.XXXXXX") || die 73 'cannot create a backup directory.'
    if [[ -e $share ]]; then
        mv -- "$share" "$_backup/share" || die 74 'cannot move the existing installation aside.'
    fi
    if [[ -e $bin ]]; then
        mkdir -p -- "$_backup/bin" || die 74 'cannot prepare the backup directory.'
        mv -- "$bin" "$_backup/bin/nlz" || die 74 'cannot move the existing executable aside.'
    fi
    if ! mv -- "$staged_share" "$share"; then
        restore_backup || true
        die 74 'cannot move the new libraries into place.'
    fi
    if ! mv -- "$staged_bin" "$bin"; then
        restore_backup || true
        die 74 'cannot move the new executable into place.'
    fi
}

restore_backup() {
    local share=$_prefix/$_NLZ_INSTALL_SHARE_SUBDIR bin=$_prefix/bin/nlz

    [[ -n $_backup && -d $_backup ]] || return 0
    if [[ -e $_backup/share ]]; then
        rm -rf -- "$share" || return 74
        mkdir -p -- "$(dirname -- "$share")" || return 74
        mv -- "$_backup/share" "$share" || return 74
    fi
    if [[ -e $_backup/bin/nlz ]]; then
        rm -f -- "$bin" || return 74
        mkdir -p -- "$(dirname -- "$bin")" || return 74
        mv -- "$_backup/bin/nlz" "$bin" || return 74
    fi
    rm -rf -- "$_backup" || return 74
    _backup=
    return 0
}

verify_install() {
    local output
    output=$(env -i PATH=/usr/local/bin:/usr/bin:/bin "$_prefix/bin/nlz" --version 2>&1) || {
        restore_backup || true
        die 74 "the installed executable does not run: $output"
    }
    [[ $output == *"$_version"* ]] || {
        restore_backup || true
        die 74 "the installed executable reports a different version: $output"
    }
    [[ -x $_prefix/bin/nlz ]] || die 74 'the installed executable is not executable.'
}

finish() {
    rm -rf -- "$_stage" || nlz_install_warn "cannot remove the staging directory."
    _stage=
    rm -rf -- "$_work" || true
    _work=
    _payload_list=
    if [[ -n $_backup && -d $_backup ]]; then
        rm -rf -- "$_backup" || nlz_install_warn "cannot remove $_backup."
        _backup=
    fi
    nlz_install_say "installed $_file_count files at $_prefix (version $_version)"
    case ":$PATH:" in
        *":$_prefix/bin:"*) ;;
        *) nlz_install_say "add $_prefix/bin to PATH to run nlz by name." ;;
    esac
}

main() {
    umask 022
    parse_arguments "$@"
    nlz_install_pin_path
    resolve_prefix
    preflight
    read_versions
    check_target
    stage_payload
    nlz_install_write_manifest "$_stage" "$_prefix" \
        "$_scope" "$_version" "$(manifest_installed_at)" || die 74 'cannot write the installation manifest.'
    _file_count=$((_file_count + 1))
    swap_in
    verify_install
    _committed=1
    finish
}

trap cleanup EXIT
main "$@"
