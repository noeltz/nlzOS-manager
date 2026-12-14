#!/usr/bin/env bash

# Application context is populated only from a validated manifest. Bootstrap
# supplies the manifest location; the user-facing parser cannot override it.
_nlz_application_load() {
    local file=$1 manifest record root tasks canonical_tasks
    local semver='(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(\.(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?'
    _nlz_require_jq || return "$?"
    if ! file=$(realpath -e -- "$file") || [[ ! -f $file ]]; then
        _nlz_error "$_NLZ_EXIT_MANIFEST" 'application manifest is missing or not a regular file.'
        return "$?"
    fi
    root=${file%/*}

    if ! manifest=$(jq -ces --arg semver "$semver" '
        def kebab: type == "string" and test("\\A[a-z][a-z0-9]*(-[a-z0-9]+)*\\z");
        def text: type == "string" and length > 0 and
            (explode | all(. >= 32 and (. < 127 or . > 159)));
        def relative_path: text and (split("/") | all(. != "" and . != "." and . != ".."));
        if length == 1 then .[0] else error("expected one manifest") end
        | select(type == "object")
        | select(keys == ["default_command", "default_theme", "description", "framework_api", "id", "name", "schema_version", "tasks_directory", "version"])
        | select((.schema_version == 1) and (.framework_api == 1)
            and (.id | kebab) and (.name | text) and (.description | text)
            and (.version | text and test("\\A" + $semver + "\\z"))
            and (.tasks_directory | relative_path) and (.default_theme | kebab)
            and (.default_command == "dashboard" or .default_command == "tasks"))
    ' <"$file" 2>/dev/null); then
        _nlz_error "$_NLZ_EXIT_MANIFEST" 'invalid application manifest; expected the version 1 schema and API.'
        return "$?"
    fi

    if ! record=$(jq -r '[.id, .version, .default_theme, .default_command, .tasks_directory] | join("\u001f")' <<<"$manifest"); then
        _nlz_error "$_NLZ_EXIT_INTERNAL" 'cannot initialize application context.'
        return "$?"
    fi
    IFS=$'\x1f' read -r _NLZ_APP_ID _NLZ_APP_VERSION _NLZ_APP_THEME _NLZ_APP_DEFAULT tasks <<<"$record"
    if ! canonical_tasks=$(realpath -m -- "$root/$tasks") || [[ $canonical_tasks != "$root/"* ]]; then
        _nlz_error "$_NLZ_EXIT_MANIFEST" 'application tasks_directory must resolve inside the application directory.'
        return "$?"
    fi
    _NLZ_APP_ROOT=$root
    _NLZ_APP_TASKS=$root/$tasks
    _NLZ_APP_MANIFEST=$manifest
}

_nlz_application_config() {
    local defaults=$_NLZ_APP_ROOT/config/defaults.json color=${_NLZ_FLAGS[color]:-} log_level=
    # PLAN.md §24.1 scaffolds config/defaults.json; config/application.json is
    # accepted as the legacy name for applications generated before it.
    if [[ ! -e $defaults && ! -L $defaults ]]; then
        defaults=$_NLZ_APP_ROOT/config/application.json
        [[ -e $defaults || -L $defaults ]] || defaults=
    fi
    [[ ${_NLZ_FLAGS['no-color']:-} != 1 ]] || color=never
    if [[ ${_NLZ_FLAGS[debug]:-} == 1 ]]; then
        log_level=debug
    elif [[ ${_NLZ_FLAGS[verbose]:-} == 1 ]]; then
        log_level=info
    fi
    _nlz_config_load "$_NLZ_APP_ID" "$defaults" "${_NLZ_FLAGS[config]:-}" \
        "${_NLZ_FLAGS[theme]:-}" "$color" "$log_level" "$_NLZ_APP_THEME"
}
