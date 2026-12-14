#!/usr/bin/env bash
# NLZ framework uninstaller.
#
# Usage:
#   ./scripts/uninstall.sh --user
#   sudo ./scripts/uninstall.sh --system
#   ./scripts/uninstall.sh --prefix /absolute/path [--purge] [--yes]
#
# Only files recorded in the installation manifest, and still unchanged since
# they were installed, are removed. User applications, task plugins,
# configuration and history are preserved.

set -Eeuo pipefail
shopt -s inherit_errexit nullglob

_NLZ_INSTALL_SOURCE=${BASH_SOURCE[0]}
# shellcheck source=scripts/install-lib.sh
source -- "$(dirname -- "${BASH_SOURCE[0]}")/install-lib.sh"
unset _NLZ_INSTALL_SOURCE

_scope=
_prefix_arg=
_prefix=
_manifest=
_manifest_scope=
_purge=0
_assume_yes=0
_installed=0
_removed=0
_absent=0
_kept=0
_work=
_files_list=
_dirs_list=

cleanup() {
    if [[ -n $_work && -d $_work ]]; then
        rm -rf -- "$_work"
    fi
    return 0
}

usage() {
    cat <<'USAGE'
Usage: scripts/uninstall.sh --user
       sudo scripts/uninstall.sh --system
       scripts/uninstall.sh --prefix /absolute/path [--purge] [--yes]

Removes the NLZ framework files recorded in the installation manifest.

Options:
  --user            Uninstall from the current user's XDG prefix
  --system          Uninstall from /usr/local (requires root)
  --prefix PATH     Uninstall from an explicit absolute prefix
  --purge           Also remove framework-owned state (history, logs, cache);
                    user configuration and applications are preserved
  --yes             Skip the purge confirmation
  -h, --help        Show this help
USAGE
}

die() {
    local code=$1
    shift
    printf 'nlz uninstall: error: %s\n' "$*" >&2
    exit "$code"
}

warn() { printf 'nlz uninstall: warning: %s\n' "$*" >&2; }
say() { printf 'nlz uninstall: %s\n' "$*"; }

parse_arguments() {
    local scope='' prefix_arg='' seen_prefix=0

    while (($#)); do
        case $1 in
            --user | --system)
                [[ -z $scope ]] || die 2 'choose only one of --user, --system or --prefix.'
                scope=${1#--}
                ;;
            --prefix)
                (($# >= 2)) || die 2 '--prefix requires a path.'
                shift
                [[ $seen_prefix == 0 && -z $scope ]] || die 2 'choose only one of --user, --system or --prefix.'
                seen_prefix=1
                scope=prefix
                prefix_arg=$1
                ;;
            --prefix=*)
                [[ $seen_prefix == 0 && -z $scope ]] || die 2 'choose only one of --user, --system or --prefix.'
                seen_prefix=1
                scope=prefix
                prefix_arg=${1#--prefix=}
                ;;
            --purge) _purge=1 ;;
            --yes) _assume_yes=1 ;;
            -h | --help)
                usage
                exit 0
                ;;
            *) die 2 "unknown argument: $1" ;;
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
        die 77 'a system-wide uninstallation requires root.'
    fi
    if [[ $_scope == prefix ]]; then
        [[ -n $_prefix_arg ]] || die 2 '--prefix requires a nonempty path.'
        prefix=$_prefix_arg
    else
        prefix=$(nlz_install_prefix_for "$_scope") || die 2 'cannot determine the installation prefix.'
    fi
    [[ $prefix == /* ]] || die 2 "the prefix must be absolute: $prefix"
    _prefix=$(nlz_install_canonical_prefix "$prefix") || die 74 "cannot resolve the prefix: $prefix"
    [[ $_prefix != / ]] || die 2 'refusing to uninstall from the filesystem root.'

    if nlz_install_prefix_forbidden "$_prefix"; then
        die 2 "refusing to uninstall from $_prefix."
    fi
}

load_manifest() {
    local manifest scope prefix

    manifest=$(nlz_install_manifest_path "$_prefix")
    [[ -e $manifest ]] || die 66 "no framework installation manifest at $_prefix."
    nlz_install_manifest_read "$manifest" || die 65 "the installation manifest is not valid: $manifest"
    prefix=$(nlz_install_manifest_field "$manifest" prefix)
    [[ $prefix == "$_prefix" ]] || die 65 "the manifest belongs to $prefix, not $_prefix."
    scope=$(nlz_install_manifest_field "$manifest" scope)
    if [[ $_scope != prefix && $scope != "$_scope" ]]; then
        die 2 "the installation at $_prefix uses scope $scope, not $_scope."
    fi
    _manifest=$manifest
    _manifest_scope=$scope
    _work=$(mktemp -d) || die 73 'cannot create a working directory.'
    _files_list=$_work/files
    _dirs_list=$_work/dirs
    jq -j '.files[] | [.path, .mode, .sha256] | join("\u0009") + "\u0000"' -- "$manifest" >"$_files_list" \
        || die 65 'cannot read the manifest file list.'
    jq -j '.directories[] + "\u0000"' -- "$manifest" | sort -zr >"$_dirs_list" \
        || die 65 'cannot read the manifest directory list.'
}

confirm_purge() {
    ((_purge == 1)) || return 0
    ((_assume_yes == 1)) && return 0
    if [[ ! -t 0 || ! -t 1 ]]; then
        die 101 'refusing to purge without a terminal; pass --yes to confirm.'
    fi
    local answer=
    printf 'Remove framework history, logs and cache under this prefix? Type "purge" to confirm: ' >&2
    IFS= read -r answer || die 101 'no confirmation received.'
    [[ $answer == purge ]] || die 100 'purge declined; nothing was removed.'
}

validate_paths() {
    local path unsafe=() linked=()

    while IFS=$'\t' read -r -d '' path _; do
        if ! nlz_install_relative_path_ok "$path"; then
            unsafe+=("$path")
        elif nlz_install_target_symlink "$_prefix" "$path"; then
            linked+=("$path")
        fi
    done <"$_files_list"
    while IFS= read -r -d '' path; do
        if ! nlz_install_relative_path_ok "$path"; then
            unsafe+=("$path")
        elif nlz_install_target_symlink "$_prefix" "$path"; then
            linked+=("$path")
        fi
    done <"$_dirs_list"
    if ((${#unsafe[@]})); then
        die 65 "the manifest contains unsafe paths: ${unsafe[*]}"
    fi
    if ((${#linked[@]})); then
        die 65 "refusing to remove files through a symbolic link: ${linked[*]}"
    fi
}

remove_files() {
    local path target mode expected actual

    while IFS=$'\t' read -r -d '' path _mode expected; do
        _installed=$((_installed + 1))
        target=$_prefix/$path
        if [[ -L $target ]]; then
            warn "keeping $target: recorded path is now a symbolic link."
            _kept=$((_kept + 1))
            continue
        fi
        if [[ ! -e $target ]]; then
            _absent=$((_absent + 1))
            continue
        fi
        if [[ ! -f $target ]]; then
            warn "keeping $target: recorded path is not a regular file."
            _kept=$((_kept + 1))
            continue
        fi
        actual=$(nlz_install_digest "$target") || die 74 "cannot hash $target."
        if [[ $actual != "$expected" ]]; then
            warn "keeping $target: modified since it was installed."
            _kept=$((_kept + 1))
            continue
        fi
        rm -f -- "$target" || die 77 "cannot remove $target."
        _removed=$((_removed + 1))
    done <"$_files_list"
}

remove_directories() {
    local path target

    while IFS= read -r -d '' path; do
        target=$_prefix/$path
        [[ -d $target && ! -L $target ]] || continue
        rmdir -- "$target" 2>/dev/null || true
    done <"$_dirs_list"
}

state_directories() {
    local state=${XDG_STATE_HOME:-} cache=${XDG_CACHE_HOME:-} runtime=${XDG_RUNTIME_DIR:-} home=${HOME:-}

    [[ $state == /* ]] || state=$home/.local/state
    [[ $cache == /* ]] || cache=$home/.cache
    if [[ $runtime == /* ]]; then
        nlz_install_state_owned "$runtime/nlz" && printf '%s\0' "$runtime/nlz"
    fi
    nlz_install_state_owned "$state/nlz" && printf '%s\0' "$state/nlz"
    nlz_install_state_owned "$cache/nlz" && printf '%s\0' "$cache/nlz"
}

purge_state() {
    local dir scope=$_manifest_scope

    if [[ $scope != user ]]; then
        warn "this installation has scope $scope; only state inside the invoking user's home is purged."
        say 'history and logs of other users are not touched.'
    fi

    while IFS= read -r -d '' dir; do
        [[ -e $dir || -L $dir ]] || continue
        rm -rf -- "$dir" || die 77 "cannot remove $dir."
        say "purged $dir"
    done < <(state_directories)
}

main() {
    umask 022
    parse_arguments "$@"
    nlz_install_pin_path
    resolve_prefix
    nlz_install_require_tools || die 69 'install the missing tools and try again.'
    load_manifest
    validate_paths

    ((_purge == 1)) && confirm_purge

    remove_files
    remove_directories

    if ((_kept > 0)); then
        warn "$_kept recorded file(s) were kept; the manifest is preserved."
        say "review the warnings, remove the files you accepted, then run this script again."
        exit 74
    fi

    local leftovers
    leftovers=$(find -P -- "$_prefix/$_NLZ_INSTALL_SHARE_SUBDIR" -mindepth 1 -maxdepth 1 \
        ! -name install-manifest.json -print -quit 2>/dev/null) || leftovers=
    if [[ -n $leftovers ]]; then
        warn "files that are not recorded in the manifest remain in $_prefix/$_NLZ_INSTALL_SHARE_SUBDIR."
        say "the manifest is preserved so a later installation can still be removed cleanly."
        say "review the remaining files, remove them, then run this script again."
        exit 74
    fi

    rm -f -- "$_manifest" || die 77 "cannot remove $_manifest."
    remove_directories

    if ((_purge == 1)); then
        purge_state
    fi

    say "removed $_removed of $_installed recorded file(s) from $_prefix"
    ((_absent > 0)) && say "$_absent recorded file(s) were already absent"
    say 'user applications, task plugins and configuration were preserved'
}

trap cleanup EXIT
main "$@"
