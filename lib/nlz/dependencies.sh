#!/usr/bin/env bash

# Compare the first version in a trusted command's version banner. Vendor
# suffixes are ignored; patch level is optional in the upstream banners.
_nlz_version_at_least() {
    local banner=$1 min_major=$2 min_minor=$3 min_patch=$4
    local major minor patch pattern='([0-9]{1,6})\.([0-9]{1,6})(\.([0-9]{1,6}))?'
    [[ $banner =~ $pattern ]] || return 1
    major=${BASH_REMATCH[1]}
    minor=${BASH_REMATCH[2]}
    patch=${BASH_REMATCH[4]:-0}
    ((10#$major > min_major || (\
    10#$major == min_major && 10#$minor > min_minor) || (\
    10#$major == min_major && 10#$minor == min_minor && 10#$patch >= min_patch)))
}

_nlz_dependency_report() {
    local label=$1 executable=$2 option=$3 family=$4 major=$5 minor=$6 patch=$7
    local banner
    if ! type -P "$executable" >/dev/null; then
        printf '%s: missing; install %s (need %d.%d.%d+)\n' "$label" "$label" "$major" "$minor" "$patch"
        return "$_NLZ_EXIT_UNAVAILABLE"
    fi
    if ! banner=$(LC_ALL=C command "$executable" "$option" 2>/dev/null); then
        printf '%s: cannot check version; check %s %s\n' "$label" "$executable" "$option"
        return "$_NLZ_EXIT_UNAVAILABLE"
    fi
    banner=${banner%%$'\n'*}
    if [[ $banner != *"$family"* ]] || ! _nlz_version_at_least "$banner" "$major" "$minor" "$patch"; then
        printf '%s: unsupported; need %s %d.%d.%d+ (found %q)\n' \
            "$label" "$label" "$major" "$minor" "$patch" "$banner"
        return "$_NLZ_EXIT_UNAVAILABLE"
    fi
    printf '%s: OK (%q)\n' "$label" "$banner"
}

_nlz_require_jq() {
    local banner
    if ! banner=$(LC_ALL=C command jq --version 2>/dev/null) \
        || [[ $banner != jq-* ]] || ! _nlz_version_at_least "$banner" 1 6 0; then
        _nlz_error "$_NLZ_EXIT_UNAVAILABLE" 'install jq 1.6 or newer for this command.'
        return "$?"
    fi
}
