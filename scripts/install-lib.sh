#!/usr/bin/env bash
# Shared helpers for scripts/install.sh, scripts/uninstall.sh and
# scripts/release.sh. This file is sourced, never executed directly.
#
# The installer deliberately does not load the framework: it must work from a
# checkout before, or instead of, an installed tree, and it must not inherit
# application, theme or configuration state.

set -Eeuo pipefail
shopt -s inherit_errexit nullglob

_NLZ_LAUNCH_SOURCE=$_NLZ_INSTALL_SOURCE
_NLZ_INSTALL_SOURCE_ROOT=$(cd -- "$(dirname -- "$_NLZ_LAUNCH_SOURCE")/.." && pwd -P)
readonly _NLZ_INSTALL_SOURCE_ROOT

_NLZ_INSTALL_SHARE_SUBDIR=share/nlz-cli
_NLZ_INSTALL_DATA_DIR=nlz-cli
readonly _NLZ_INSTALL_SHARE_SUBDIR _NLZ_INSTALL_DATA_DIR

nlz_install_say() { printf 'nlz install: %s\n' "$*"; }
nlz_install_step() { printf 'nlz install: %s\n' "$*"; }
nlz_install_warn() { printf 'nlz install: warning: %s\n' "$*" >&2; }

nlz_install_fail() {
    local code=$1
    shift
    printf 'nlz install: error: %s\n' "$*" >&2
    return "$code"
}

# Print the prefix implied by a scope. Home-relative XDG variables are ignored
# (relative paths are not valid XDG locations, see PLAN.md 10.3).
nlz_install_prefix_for() {
    local scope=$1 data=${XDG_DATA_HOME:-} home=${HOME:-}

    case $scope in
        user)
            if [[ $data == /* ]]; then
                printf '%s\n' "$(dirname -- "$data")"
            elif [[ $home == /* ]]; then
                printf '%s\n' "${home%/}/.local"
            else
                return 66
            fi
            ;;
        system) printf '%s\n' /usr/local ;;
        *) return 2 ;;
    esac
}

# Canonical prefix; refuses relative paths and paths that cannot be created.
nlz_install_canonical_prefix() {
    local prefix=$1 resolved

    [[ $prefix == /* ]] || return 2
    resolved=$(realpath -m -- "$prefix") || return 74
    [[ $resolved == /* ]] || return 74
    printf '%s\n' "$resolved"
}

nlz_install_source_version() {
    local file=$_NLZ_INSTALL_SOURCE_ROOT/VERSION version

    [[ -f $file ]] || return 66
    version=$(<"$file")
    version=${version//[[:space:]]/}
    nlz_install_version_ok "$version" || return 65
    printf '%s\n' "$version"
}

nlz_install_digest() {
    local file=$1 digest
    digest=$(sha256sum -- "$file") || return 74
    printf '%s\n' "${digest%% *}"
}

nlz_install_sha256_tool() {
    command -v sha256sum >/dev/null 2>&1
}

nlz_install_jq_tool() {
    command -v jq >/dev/null 2>&1
}

# Destination entries of the framework payload, NUL separated as
# "TYPE<TAB>RELATIVE-PATH" where TYPE is f or d. Sorted for a stable manifest.
nlz_install_payload() {
    local part path kind rel found=0

    [[ -f $_NLZ_INSTALL_SOURCE_ROOT/bin/nlz ]] || return 74
    [[ -f $_NLZ_INSTALL_SOURCE_ROOT/VERSION ]] || return 74
    [[ -f $_NLZ_INSTALL_SOURCE_ROOT/application.json ]] || return 74
    [[ -d $_NLZ_INSTALL_SOURCE_ROOT/lib/nlz ]] || return 74

    printf '%s\0' "f"$'\t'"bin/nlz"
    for path in VERSION application.json LICENSE; do
        [[ -e $_NLZ_INSTALL_SOURCE_ROOT/$path ]] || continue
        [[ -f $_NLZ_INSTALL_SOURCE_ROOT/$path ]] || return 74
        printf 'f\t%s\0' "$_NLZ_INSTALL_SHARE_SUBDIR/$path"
    done
    printf 'd\t%s\0' "$_NLZ_INSTALL_SHARE_SUBDIR"
    for part in lib themes schemas templates config; do
        [[ -d $_NLZ_INSTALL_SOURCE_ROOT/$part ]] || continue
        while IFS=$'\t' read -r -d '' kind rel; do
            found=1
            case $kind in
                f | d) printf '%s\t%s\0' "$kind" "$_NLZ_INSTALL_SHARE_SUBDIR/$part/$rel" ;;
                *) return 74 ;;
            esac
        done < <(
            find -P -- "$_NLZ_INSTALL_SOURCE_ROOT/$part" -mindepth 1 \
                -printf '%y\t%P\0' | sort -z
        )
        ((found == 1)) || return 74
    done
    return 0
}

# Map a payload destination onto its source file.
nlz_install_source_for() {
    local dest=$1

    if [[ $dest == bin/nlz ]]; then
        printf '%s\n' "$_NLZ_INSTALL_SOURCE_ROOT/bin/nlz"
        return 0
    fi
    case $dest in
        "$_NLZ_INSTALL_SHARE_SUBDIR"/*) ;;
        *) return 74 ;;
    esac
    printf '%s\n' "$_NLZ_INSTALL_SOURCE_ROOT/${dest#"$_NLZ_INSTALL_SHARE_SUBDIR"/}"
}

# The manifest lives inside the installed tree so it is swapped atomically with
# it. Only paths relative to the prefix are recorded.
nlz_install_manifest_path() {
    printf '%s\n' "${1%/}/$_NLZ_INSTALL_SHARE_SUBDIR/install-manifest.json"
}

# Read one field from an existing manifest. Prints nothing when absent.
nlz_install_manifest_field() {
    local manifest=$1 field=$2

    jq -r --arg field "$field" '.[$field] // empty' -- "$manifest"
}

nlz_install_manifest_read() {
    local manifest=$1

    [[ -f $manifest && ! -L $manifest ]] || return 66
    jq -e '
        type == "object"
        and .schema_version == 1
        and (.scope == "user" or .scope == "system" or .scope == "prefix")
        and (.prefix | type == "string" and startswith("/"))
        and (.framework_version | type == "string")
        and (.framework_api | type == "number")
        and (.files | type == "array" and length > 0)
        and (.directories | type == "array")
        and (.manifest == "share/nlz-cli/install-manifest.json")
        and ([.files[] | (.path | type == "string" and (startswith("/") | not))
            and (.mode | type == "string" and (test("^0[0-7]{3}$")))
            and (.sha256 | type == "string" and (test("^[0-9a-f]{64}$")))] | all)
        and ([.directories[] | type == "string" and (startswith("/") | not)] | all)
    ' -- "$manifest" >/dev/null 2>&1 || return 65
    local path
    while IFS= read -r -d '' path; do
        nlz_install_relative_path_ok "$path" || return 65
    done < <(jq -j '.files[].path + "\u0000"' -- "$manifest")
    while IFS= read -r -d '' path; do
        nlz_install_relative_path_ok "$path" || return 65
    done < <(jq -j '.directories[] + "\u0000"' -- "$manifest")
    return 0
}

# A path is acceptable only when it is a plain relative path without traversal
# or control characters.
nlz_install_relative_path_ok() {
    local path=$1

    [[ -n $path && $path != /* ]] || return 1
    [[ $path != *$'\n'* && $path != *$'\r'* && $path != *$'\t'* ]] || return 1
    [[ $path != *\\* ]] || return 1
    case /$path/ in
        */../*) return 1 ;;
    esac
    [[ $path != . && $path != .. ]] || return 1
    [[ $path != *//* && $path != */./* ]] || return 1
    [[ $path != '.' && $path != './'* ]] || return 1
    [[ $path != */ && $path != */. ]] || return 1
    return 0
}

nlz_install_version_ok() {
    local version=$1
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

nlz_install_bash_ok() {
    ((BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 1)))
}

nlz_install_require_tools() {
    local missing=()

    command -v jq >/dev/null 2>&1 || missing+=(jq)
    command -v sha256sum >/dev/null 2>&1 || missing+=(sha256sum)
    command -v realpath >/dev/null 2>&1 || missing+=(realpath)
    command -v find >/dev/null 2>&1 || missing+=(find)
    command -v sort >/dev/null 2>&1 || missing+=(sort)
    if ((${#missing[@]})); then
        nlz_install_fail 69 "missing required tools: ${missing[*]}"
        return "$?"
    fi
    if ! jq --version >/dev/null 2>&1; then
        nlz_install_fail 69 'jq is not usable.'
        return "$?"
    fi
    local major minor
    IFS=. read -r major minor _ < <(jq --version 2>/dev/null | sed 's/^jq-//')
    if [[ $major =~ ^[0-9]+$ && $minor =~ ^[0-9]+$ ]] && ((major < 1 || (major == 1 && minor < 6))); then
        nlz_install_fail 69 'jq 1.6 or newer is required.'
        return "$?"
    fi
    return 0
}

# Write the manifest into a staged tree that mirrors the prefix, so that the
# manifest is moved into place together with the files it describes.
# STAGE_ROOT, PREFIX, SCOPE, VERSION, INSTALLED_AT.
nlz_install_write_manifest() {
    local stage_root=$1 prefix=$2 scope=$3 version=$4 installed_at=$5
    local files_json directories_json manifest
    local dest digest mode

    files_json=$(
        local first=1
        printf '['
        while IFS= read -r -d '' dest; do
            [[ $dest == "$_NLZ_INSTALL_SHARE_SUBDIR/install-manifest.json" ]] && continue
            digest=$(nlz_install_digest "$stage_root/$dest") || exit 74
            if [[ $dest == bin/nlz ]]; then mode=0755; else mode=0644; fi
            ((first == 1)) || printf ','
            first=0
            jq -cn --arg path "$dest" --arg mode "$mode" --arg sha256 "$digest" \
                '{path: $path, mode: $mode, sha256: $sha256}'
        done < <(find -P -- "$stage_root" -mindepth 1 -type f -printf '%P\0' | sort -z)
        printf ']'
    ) || {
        nlz_install_fail 74 'cannot hash the staged payload.'
        return "$?"
    }

    directories_json=$(
        find -P -- "$stage_root" -mindepth 1 -type d -printf '%P\0' | sort -z \
            | jq -Rs 'split("\u0000") | map(select(length > 0))
                | map(select(. != "bin" and . != "share"))
                | unique | sort'
    ) || {
        nlz_install_fail 74 'cannot describe the staged directories.'
        return "$?"
    }

    manifest=$stage_root/$_NLZ_INSTALL_SHARE_SUBDIR/install-manifest.json
    mkdir -p -- "$(dirname -- "$manifest")" || return 73
    jq -n --arg scope "$scope" --arg prefix "$prefix" --arg version "$version" \
        --arg installed_at "$installed_at" --arg source "$_NLZ_INSTALL_SOURCE_ROOT" \
        --argjson api 1 --argjson files "$files_json" --argjson directories "$directories_json" \
        '{
            schema_version: 1,
            scope: $scope,
            prefix: $prefix,
            framework_version: $version,
            framework_api: $api,
            installed_at: $installed_at,
            source: $source,
            manifest: "share/nlz-cli/install-manifest.json",
            files: $files,
            directories: $directories
        }' >"$manifest" || {
        nlz_install_fail 74 'cannot write the installation manifest.'
        return "$?"
    }
    chmod 0644 -- "$manifest" || return 74
    return 0
}

# The installers may run as root through sudo, which can forward the caller's
# PATH. Resolve every tool from the canonical system directories instead of
# whatever the invoking environment provides.
nlz_install_pin_path() {
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
    export PATH
}

# True when a directory above the leaf of PREFIX/REL is a symlink, so a write
# or removal through it would leave the prefix. The leaf itself is the caller's
# business: removing a symlink removes the link, not its target.
nlz_install_target_symlink() {
    local path=$1 rel=$2 component
    local -a parts=()

    IFS=/ read -r -a parts <<<"$rel"
    local last=$((${#parts[@]} - 1)) index=0
    for component in "${parts[@]}"; do
        ((index < last)) || break
        index=$((index + 1))
        [[ -n $component ]] || continue
        path=$path/$component
        [[ -L $path ]] && return 0
    done
    return 1
}

# An installation directory must belong to the caller and must not be writable
# by another user. A path that does not exist yet is acceptable.
nlz_install_directory_safe() {
    local dir=$1

    [[ -e $dir || -L $dir ]] || return 0
    [[ -d $dir && ! -L $dir ]] || return 1
    [[ -O $dir ]] || return 1
    [[ -z $(find -P -- "$dir" -maxdepth 0 -perm /022 -print -quit) ]] || return 1
    return 0
}

# Framework state may only be purged when it is an absolute path outside the
# system directories, reached without a symlink, and owned by the caller when it
# exists. Anything else is left alone.
nlz_install_state_owned() {
    local dir=$1 component path=/ index=0
    local -a parts=()

    [[ $dir == /* && $dir != '/' ]] || return 1
    case $dir in
        /etc/* | /usr/* | /bin/* | /sbin/* | /boot/* | /var/* | /opt/*)
            [[ -n ${HOME:-} && $dir == "$HOME"/* ]] || return 1
            ;;
    esac

    IFS=/ read -r -a parts <<<"$dir"
    for component in "${parts[@]}"; do
        [[ -n $component ]] || continue
        index=$((index + 1))
        path=$path/$component
        [[ -L $path ]] && return 1
    done
    if [[ -e $dir ]]; then
        [[ -d $dir && -O $dir ]] || return 1
    fi
    return 0
}

# System trees that belong to the distribution, not to an installation prefix.
# A prefix that normalises to one of these is not a supported location.
nlz_install_prefix_forbidden() {
    local prefix=${1%/}

    case $prefix in
        /bin | /sbin | /usr/bin | /usr/sbin | /usr | /etc | /var | /boot | /lib | /lib64 | /dev | /proc | /sys | /run)
            return 0
            ;;
        /bin/* | /sbin/* | /usr/bin/* | /usr/sbin/*) return 0 ;;
    esac
    return 1
}
