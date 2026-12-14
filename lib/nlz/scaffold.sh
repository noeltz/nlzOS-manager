#!/usr/bin/env bash

# Framework-side scaffolding and application validation (PLAN.md §8.1, §24).
# These are plain functions: CLI dispatch lives in cli.sh. Generated files come
# from templates/ and are never executed from the source tree.

# The framework directory owning this module, independent of caller variables.
_nlz_scaffold_framework_root() {
    local file=${BASH_SOURCE[0]} root status=0
    if [[ -n $file && -f $file ]]; then
        file=$(readlink -e -- "$file") || status=$?
    else
        status=$_NLZ_EXIT_INTERNAL
    fi
    if ((status != 0)); then
        _nlz_error "$_NLZ_EXIT_INTERNAL" 'cannot resolve the framework root that owns this module.'
        return "$?"
    fi
    root=${file%/*}
    root=${root%/*}
    root=${root%/*}
    printf '%s\n' "$root"
}

# Mirrors the manifest loader's kebab-case rule in application.sh.
_nlz_scaffold_application_id_valid() {
    local LC_ALL=C id=${1-}
    [[ $id =~ ^[a-z][a-z0-9]*(-[a-z0-9]+)*$ ]]
}

# "my-toolbox" -> "My Toolbox"; task IDs separate words with dots.
_nlz_scaffold_title() {
    local LC_ALL=C text=${1-} word out=
    text=${text//[-.]/ }
    for word in $text; do
        out+=${out:+ }${word^}
    done
    printf '%s\n' "$out"
}

_nlz_scaffold_dir_nonempty() (
    local -a entries=()
    shopt -s nullglob dotglob
    entries=("$1"/*)
    ((${#entries[@]} > 0))
)

# True when the nearest existing ancestor of the path is a writable directory.
_nlz_scaffold_writable_parent() {
    local path=${1-} parent
    if [[ $path == */* ]]; then
        parent=${path%/*}
        parent=${parent:-/}
    else
        parent=.
    fi
    while [[ ! -e $parent && ! -L $parent ]]; do
        [[ $parent != / ]] || break
        parent=${parent%/*}
        parent=${parent:-/}
    done
    [[ -d $parent && -w $parent && -x $parent ]]
}

# Render one template, replacing @TOKEN@ pairs. An unresolved token is an
# internal failure: the payload would otherwise reach the user verbatim.
_nlz_scaffold_render() {
    local template=$1 destination=$2 content='' status=0
    shift 2
    (($# % 2 == 0)) || return "$_NLZ_EXIT_INTERNAL"
    if [[ ! -f $template || -L $template ]]; then
        _nlz_error "$_NLZ_EXIT_INTERNAL" "missing scaffold template: ${template##*/}"
        return "$?"
    fi
    content=$(<"$template") || status=$?
    if ((status != 0)); then
        _nlz_error "$_NLZ_EXIT_IO" "cannot read scaffold template: ${template##*/}"
        return "$?"
    fi
    while (($#)); do
        content=${content//@$1@/$2}
        shift 2
    done
    if [[ $content =~ @[A-Z_]+@ ]]; then
        _nlz_error "$_NLZ_EXIT_INTERNAL" "unresolved scaffold template token in ${template##*/}"
        return "$?"
    fi
    status=0
    printf '%s\n' "$content" >"$destination" || status=$?
    if ((status != 0)); then
        _nlz_error "$_NLZ_EXIT_IO" "cannot write ${destination##*/}"
        return "$?"
    fi
}

_nlz_scaffold_application() {
    local app_id=${1-} target_arg=${2-} target name description root templates status=0
    local -a directories=(bin config tasks.d tests)
    local directory

    (($# == 2)) || [[ -n $target_arg ]] || {
        _nlz_error "$_NLZ_EXIT_USAGE" 'expected an application ID and target directory.'
        return "$?"
    }
    if ! _nlz_scaffold_application_id_valid "$app_id"; then
        _nlz_error "$_NLZ_EXIT_USAGE" 'invalid application ID.'
        return "$?"
    fi
    # A trailing slash would make -L resolve the link instead of reporting it.
    while [[ $target_arg == */ && $target_arg != / ]]; do
        target_arg=${target_arg%/}
    done
    if [[ -L $target_arg ]]; then
        _nlz_error "$_NLZ_EXIT_PERMISSION" 'refusing to generate into a symbolic link.'
        return "$?"
    fi
    if [[ -e $target_arg ]]; then
        if [[ ! -d $target_arg ]]; then
            _nlz_error "$_NLZ_EXIT_IO" 'target path exists and is not a directory.'
            return "$?"
        fi
        if _nlz_scaffold_dir_nonempty "$target_arg"; then
            _nlz_error 73 'refusing to generate into a nonempty directory.'
            return "$?"
        fi
        if [[ ! -w $target_arg || ! -x $target_arg ]]; then
            _nlz_error "$_NLZ_EXIT_PERMISSION" 'target directory is not writable.'
            return "$?"
        fi
    elif ! _nlz_scaffold_writable_parent "$target_arg"; then
        _nlz_error "$_NLZ_EXIT_PERMISSION" 'target directory is not inside a writable parent.'
        return "$?"
    fi

    target=$(realpath -m -- "$target_arg") || status=$?
    if ((status != 0)); then
        _nlz_error "$_NLZ_EXIT_IO" 'cannot resolve the target directory.'
        return "$?"
    fi
    root=$(_nlz_scaffold_framework_root) || return "$?"
    templates=$root/templates/application
    if [[ ! -d $templates ]]; then
        _nlz_error "$_NLZ_EXIT_INTERNAL" 'the application scaffolding templates are missing.'
        return "$?"
    fi

    if ! mkdir -p -- "$target"; then
        _nlz_error "$_NLZ_EXIT_IO" 'cannot create the target directory.'
        return "$?"
    fi
    for directory in "${directories[@]}"; do
        if ! mkdir -p -- "$target/$directory"; then
            _nlz_error "$_NLZ_EXIT_IO" "cannot create $directory in the target directory."
            return "$?"
        fi
    done

    name=$(_nlz_scaffold_title "$app_id") || return "$?"
    description="$name application generated by the NLZ CLI framework."

    _nlz_scaffold_render "$templates/application.json" "$target/application.json" \
        APP_ID "$app_id" APP_NAME "$name" APP_DESCRIPTION "$description" || return "$?"
    _nlz_scaffold_render "$templates/bin/entrypoint" "$target/bin/$app_id" \
        APP_ID "$app_id" FRAMEWORK_ROOT "$root" || return "$?"
    _nlz_scaffold_render "$templates/config/defaults.json" "$target/config/defaults.json" \
        || return "$?"
    _nlz_scaffold_render "$templates/tasks.d/demo.hello.sh" "$target/tasks.d/demo.hello.sh" \
        APP_NAME "$name" || return "$?"
    _nlz_scaffold_render "$templates/tests/application.bats" "$target/tests/application.bats" \
        APP_ID "$app_id" || return "$?"
    _nlz_scaffold_render "$templates/README.md" "$target/README.md" \
        APP_ID "$app_id" APP_NAME "$name" FRAMEWORK_ROOT "$root" || return "$?"
    _nlz_scaffold_render "$templates/gitignore" "$target/.gitignore" || return "$?"

    status=0
    chmod 0755 -- "$target/bin/$app_id" "$target/tasks.d/demo.hello.sh" || status=$?
    if ((status != 0)); then
        _nlz_error "$_NLZ_EXIT_IO" 'cannot set executable permissions on generated files.'
        return "$?"
    fi
    printf '%s\n' "$target"
}

_nlz_scaffold_task() {
    local task_id=${1-} app_root=${2-} title root tasks_dir file status=0

    (($# == 2)) || [[ -n $app_root ]] || {
        _nlz_error "$_NLZ_EXIT_USAGE" 'expected a task ID and application directory.'
        return "$?"
    }
    if ! _nlz_task_id_valid "$task_id"; then
        _nlz_error "$_NLZ_EXIT_USAGE" 'invalid task ID.'
        return "$?"
    fi
    app_root=$(realpath -m -- "$app_root") || status=$?
    if ((status != 0)); then
        _nlz_error "$_NLZ_EXIT_IO" 'cannot resolve the application directory.'
        return "$?"
    fi
    tasks_dir=$app_root/tasks.d
    if [[ -L $tasks_dir ]]; then
        _nlz_error "$_NLZ_EXIT_PERMISSION" 'refusing to use a symbolic link as the tasks directory.'
        return "$?"
    fi
    if [[ ! -e $tasks_dir ]]; then
        _nlz_error "$_NLZ_EXIT_NOT_FOUND" 'application tasks directory not found.'
        return "$?"
    fi
    if [[ ! -d $tasks_dir ]]; then
        _nlz_error "$_NLZ_EXIT_IO" 'application tasks path is not a directory.'
        return "$?"
    fi
    file=$tasks_dir/$task_id.sh
    if [[ -L $file ]]; then
        _nlz_error "$_NLZ_EXIT_PERMISSION" 'refusing to replace a symbolic link.'
        return "$?"
    fi
    if [[ -e $file ]]; then
        _nlz_error 73 "refusing to overwrite existing task: ${file##*/}"
        return "$?"
    fi
    if [[ ! -w $tasks_dir || ! -x $tasks_dir ]]; then
        _nlz_error "$_NLZ_EXIT_PERMISSION" 'application tasks directory is not writable.'
        return "$?"
    fi
    root=$(_nlz_scaffold_framework_root) || return "$?"
    if [[ ! -f $root/templates/task.sh ]]; then
        _nlz_error "$_NLZ_EXIT_INTERNAL" 'the task scaffolding template is missing.'
        return "$?"
    fi
    title=$(_nlz_scaffold_title "$task_id") || return "$?"

    _nlz_scaffold_render "$root/templates/task.sh" "$file" \
        TASK_ID "$task_id" TASK_TITLE "$title" TASK_VERSION '0.1.0' || return "$?"
    status=0
    chmod 0755 -- "$file" || status=$?
    if ((status != 0)); then
        _nlz_error "$_NLZ_EXIT_IO" 'cannot set executable permissions on the generated task.'
        return "$?"
    fi
    printf '%s\n' "$file"
}

# A partial configuration layer must obey schemas/config.schema.json; the
# loader merges it over the packaged defaults, so missing keys are legal.
_nlz_scaffold_config_valid() {
    local file=${1-} root schema status=0
    root=$(_nlz_scaffold_framework_root) || return "$?"
    schema=$root/schemas/config.schema.json
    if [[ ! -f $schema ]]; then
        _nlz_error "$_NLZ_EXIT_INTERNAL" 'the configuration schema is missing.'
        return "$?"
    fi
    if [[ ! -f $file || -L $file ]]; then
        return "$_NLZ_EXIT_IO"
    fi
    command jq -e --slurpfile spec "$schema" '
        def integer: type == "number" and isfinite and floor == .;
        def typed($type): if $type == "integer" then integer else type == $type end;
        def value_ok($spec):
            . as $value
            | ($value | typed($spec.type))
              and (if ($spec | has("const")) then $value == $spec.const else true end)
              and (if ($spec | has("enum")) then ($spec.enum | index($value)) != null else true end)
              and (if ($spec | has("pattern")) then ($value | test($spec.pattern)) else true end)
              and (if ($spec | has("minimum"))
                   then ($value >= $spec.minimum and $value <= $spec.maximum)
                   else true end);
        def messages($spec; $path):
            . as $value
            | if ($value | value_ok($spec) | not) then ["\($path): invalid value"]
              elif $spec.type != "object" then []
              else
                [$value as $object
                 | $object | keys_unsorted[] as $key
                 | if ($spec.properties | has($key) | not) then "\($path).\($key): unknown property"
                   else $object[$key] | messages($spec.properties[$key]; "\($path).\($key)")[]
                   end]
              end;
        ($spec[0]) as $schema
        | if type != "object" then ["$: expected a JSON object"]
          else messages($schema; "$") end
        | if length == 0 then true else error("\(.[0])") end
    ' -- "$file" >/dev/null 2>&1 || status=$?
    if ((status != 0)); then
        return "$_NLZ_EXIT_CONFIG"
    fi
}

# Emit NUL-terminated: status, task total, valid task count, then one message
# per problem. The caller decides whether the messages are human or JSON.
_nlz_scaffold_validate_report() {
    local path=${1-} manifest='' status=0 total=0 valid=0 st=0
    local tasks file name cfg entry
    local -a errors=() files=() links=()

    if [[ -z $path ]]; then
        printf '%s\0' "$_NLZ_EXIT_USAGE" 0 0 'expected an application directory or manifest path.'
        return 0
    fi
    if [[ -d $path ]]; then
        manifest=$path/application.json
    else
        manifest=$path
    fi
    if [[ ! -d $path && ${path##*/} != application.json ]]; then
        printf '%s\0' "$_NLZ_EXIT_USAGE" 0 0 \
            'expected an application directory or an application manifest.'
        return 0
    fi
    if [[ ! -e $manifest && ! -L $manifest ]]; then
        printf '%s\0' "$_NLZ_EXIT_NOT_FOUND" 0 0 'application manifest not found.'
        return 0
    fi
    _nlz_application_load "$manifest" 2>/dev/null || st=$?
    if ((st != 0)); then
        case $st in
            "$_NLZ_EXIT_MANIFEST") errors+=('invalid application manifest; expected the version 1 schema and API.') ;;
            "$_NLZ_EXIT_UNAVAILABLE") errors+=('install jq 1.6 or newer to validate an application.') ;;
            *) errors+=('cannot load the application manifest.') ;;
        esac
        printf '%s\0' "$st" 0 0 "${errors[@]}"
        return 0
    fi

    tasks=$_NLZ_APP_TASKS
    if [[ -L $tasks ]]; then
        errors+=('the tasks directory is a symbolic link.')
        status=$_NLZ_EXIT_PERMISSION
    elif [[ ! -e $tasks ]]; then
        errors+=('the tasks directory is missing.')
        status=$_NLZ_EXIT_NOT_FOUND
    elif [[ ! -d $tasks ]]; then
        errors+=('the tasks directory is not a directory.')
        status=$_NLZ_EXIT_IO
    else
        mapfile -d '' -t files < <(
            find -P -- "$tasks" -mindepth 1 -maxdepth 1 -name '*.sh' -type f -print0 2>/dev/null | sort -z
        )
        mapfile -d '' -t links < <(
            find -P -- "$tasks" -mindepth 1 -maxdepth 1 -name '*.sh' -type l -print0 2>/dev/null | sort -z
        )
        for file in "${links[@]}"; do
            name=${file##*/}
            name=${name//$'\n'/ }
            errors+=("task file is a symbolic link and is not trusted: tasks.d/$name")
            if ((status == 0)); then
                status=$_NLZ_EXIT_PERMISSION
            fi
        done
        for file in "${files[@]}"; do
            total=$((total + 1))
            name=${file##*/}
            name=${name//$'\n'/ }
            st=0
            _nlz_metadata_parse "$file" >/dev/null 2>&1 || st=$?
            if ((st == 0)); then
                _nlz_task_static_validate "$file" >/dev/null 2>&1 || st=$?
            fi
            if ((st == 0)); then
                valid=$((valid + 1))
            else
                case $st in
                    "$_NLZ_EXIT_UNSUPPORTED") errors+=("unsupported task schema or API: tasks.d/$name") ;;
                    "$_NLZ_EXIT_MANIFEST") errors+=("invalid task metadata or Bash syntax: tasks.d/$name") ;;
                    *) errors+=("cannot validate task: tasks.d/$name") ;;
                esac
                if ((status == 0)); then
                    status=$st
                fi
            fi
        done
    fi

    for cfg in "$_NLZ_APP_ROOT/config/defaults.json" "$_NLZ_APP_ROOT/config/application.json"; do
        [[ -e $cfg || -L $cfg ]] || continue
        st=0
        _nlz_scaffold_config_valid "$cfg" 2>/dev/null || st=$?
        if ((st == 0)); then
            :
        elif ((st == _NLZ_EXIT_CONFIG)); then
            errors+=("invalid application configuration: config/${cfg##*/}")
            if ((status == 0)); then
                status=$st
            fi
        elif ((st != _NLZ_EXIT_IO)); then
            errors+=("cannot read application configuration: config/${cfg##*/}")
            if ((status == 0)); then
                status=$st
            fi
        else
            errors+=("application configuration is not a regular file: config/${cfg##*/}")
            if ((status == 0)); then
                status=$st
            fi
        fi
    done

    entry=$_NLZ_APP_ROOT/bin/$_NLZ_APP_ID
    if [[ ! -e $entry && ! -L $entry ]]; then
        errors+=("application entrypoint not found: bin/$_NLZ_APP_ID")
        if ((status == 0)); then
            status=$_NLZ_EXIT_NOT_FOUND
        fi
    elif [[ ! -f $entry ]]; then
        errors+=("application entrypoint is not a regular file: bin/$_NLZ_APP_ID")
        if ((status == 0)); then
            status=$_NLZ_EXIT_IO
        fi
    elif [[ ! -x $entry ]]; then
        errors+=("application entrypoint is not executable: bin/$_NLZ_APP_ID")
        if ((status == 0)); then
            status=$_NLZ_EXIT_PERMISSION
        fi
    fi

    printf '%s\0' "$status" "$total" "$valid" "${errors[@]}"
}

_nlz_scaffold_validate() {
    local path=${1-} status total valid message
    local -a fields=() errors=()

    (($# == 1)) || {
        _nlz_error "$_NLZ_EXIT_USAGE" 'expected an application directory or manifest path.'
        return "$?"
    }
    mapfile -d '' -t fields < <(_nlz_scaffold_validate_report "$path")
    status=${fields[0]:-$_NLZ_EXIT_INTERNAL}
    total=${fields[1]:-0}
    valid=${fields[2]:-0}
    errors=("${fields[@]:3}")
    for message in "${errors[@]}"; do
        _nlz_error "$status" "$message" || :
    done
    return "$status"
}

_nlz_scaffold_validate_json() {
    local path=${1-} status total valid message
    local valid_json=false
    local -a fields=() errors=()

    (($# == 1)) || {
        _nlz_error "$_NLZ_EXIT_USAGE" 'expected an application directory or manifest path.'
        return "$?"
    }
    _nlz_require_jq || return "$?"
    mapfile -d '' -t fields < <(_nlz_scaffold_validate_report "$path")
    status=${fields[0]:-$_NLZ_EXIT_INTERNAL}
    total=${fields[1]:-0}
    valid=${fields[2]:-0}
    errors=("${fields[@]:3}")
    ((status == 0)) && valid_json=true
    command jq -n --arg path "$path" --argjson valid "$valid_json" \
        --argjson total "$total" --argjson valid_tasks "$valid" --args '
        {schema_version: 1, valid: $valid, path: $path,
         errors: $ARGS.positional,
         tasks: {total: $total, valid: $valid_tasks}}
    ' -- "${errors[@]}" || return "$?"
    return "$status"
}

# `nlz init APP_ID` generates a new application in a directory named after the
# application ID inside the current working directory.
_nlz_cli_init() {
    local app_id=${_NLZ_COMMAND_ARGS[0]-} target status=0

    ((${#_NLZ_COMMAND_ARGS[@]} == 1)) || {
        _nlz_error "$_NLZ_EXIT_USAGE" 'expected exactly one application ID; see nlz init --help.'
        return "$?"
    }
    target=$PWD/$app_id
    _nlz_scaffold_application "$app_id" "$target" || return "$?"
    if [[ $(_nlz_output_mode 2) != json ]]; then
        nlz_ui_info "next: cd ${app_id##*/} && ./bin/${app_id##*/}" >&2
    fi
    return "$status"
}

# `nlz validate PATH` statically validates an application directory or a single
# task file without executing any task code.
_nlz_cli_validate() {
    local path=${_NLZ_COMMAND_ARGS[0]-}

    ((${#_NLZ_COMMAND_ARGS[@]} == 1)) || {
        _nlz_error "$_NLZ_EXIT_USAGE" 'expected exactly one path; see nlz validate --help.'
        return "$?"
    }
    if [[ $(_nlz_output_mode 2) == json ]]; then
        _nlz_scaffold_validate_json "$path"
        return "$?"
    fi
    _nlz_scaffold_validate "$path" || return "$?"
    nlz_ui_success 'Validation passed.' >&2
}
