#!/usr/bin/env bash

_nlz_config_error() {
    local code=$1
    if declare -F _nlz_error >/dev/null; then
        _nlz_error "$code" "$2" >&2
    else
        printf 'nlz: %s\n' "$2" >&2
    fi
    return "$code"
}

# Status 1 denotes an absent optional path, not an inaccessible one. Apply
# private modes to the managed XDG directory and the selected user file, not
# to /etc, packaged defaults, or the containing directory of an explicit file.
_nlz_config_probe() {
    local path=$1 kind=$2 required=$3 mode=${4:-} parent details quoted
    printf -v quoted '%q' "$path"
    if [[ ! -e $path && ! -L $path ]]; then
        parent=$path
        while [[ $parent == */* && $parent != / ]]; do
            parent=${parent%/*}
            parent=${parent:-/}
            [[ -e $parent || -L $parent ]] || continue
            if [[ ! -d $parent ]]; then
                _nlz_config_error 74 "invalid configuration path: $quoted"
                return "$?"
            elif [[ ! -x $parent ]]; then
                _nlz_config_error 77 "cannot search configuration directory for $quoted"
                return "$?"
            fi
            break
        done
        [[ $required == no ]] && return 1
        _nlz_config_error 66 "configuration file not found: $quoted"
        return "$?"
    fi
    if [[ $kind == file && ! -f $path || $kind == directory && ! -d $path ]]; then
        _nlz_config_error 74 "expected a regular configuration $kind: $quoted"
        return "$?"
    fi
    if [[ ! -r $path || $kind == directory && ! -x $path ]]; then
        _nlz_config_error 77 "cannot read configuration $kind: $quoted"
        return "$?"
    fi
    if [[ -n $mode ]]; then
        # Like ordinary non-privileged reads, these checks follow symlinks.
        # They do not establish trust for root, plugin code, or any ancestor.
        if ! details=$(stat -Lc '%u:%a' -- "$path" 2>/dev/null); then
            _nlz_config_error 74 "cannot inspect configuration $kind: $quoted"
            return "$?"
        fi
        if [[ $details != "$EUID:$mode" ]]; then
            _nlz_config_error 77 "configuration $kind must be owned by the current user with mode 0$mode: $quoted"
            return "$?"
        fi
    fi
}

# Append a --rawfile argument for a selected file, or represent absence as
# jq null (a file containing JSON null is still read and rejected).
_nlz_config_file_arg() {
    local -n file_args=$1
    local name=$2 path=$3 required=$4 mode=${5:-} status
    if [[ -z $path ]]; then
        file_args+=(--argjson "$name" null)
    elif _nlz_config_probe "$path" file "$required" "$mode"; then
        file_args+=(--rawfile "$name" "$path")
    else
        status=$?
        ((status == 1)) || return "$status"
        file_args+=(--argjson "$name" null)
    fi
}

# _nlz_config_load APP_ID APP_DEFAULTS_PATH CLI_CONFIG CLI_THEME CLI_COLOR CLI_LOG_LEVEL [MANIFEST_THEME]
_nlz_config_load() {
    local app_id=$1 app_file=$2 user_file=${3:-${NLZ_CONFIG_FILE:-}}
    local system_file user_dir required=yes result status
    local -a input=()

    if declare -F _nlz_require_jq >/dev/null; then
        _nlz_require_jq || return "$?"
    elif ! command -v jq >/dev/null; then
        _nlz_config_error 69 'install jq 1.6 or newer to load configuration.'
        return "$?"
    fi
    system_file=$(_nlz_path "$app_id" system-config) || {
        _nlz_config_error "$?" 'cannot resolve the system configuration path.'
        return "$?"
    }
    if [[ -z $user_file ]]; then
        user_dir=$(_nlz_path "$app_id" config) || {
            _nlz_config_error "$?" 'cannot resolve the user configuration path.'
            return "$?"
        }
        _nlz_config_probe "$user_dir" directory no 700 || {
            status=$?
            ((status == 1)) || return "$status"
        }
        user_file=$user_dir/config.json
        required=no
    fi
    # Relative selectors are relative to the caller, including a literal '-'.
    [[ $user_file == /* ]] || user_file=./$user_file
    [[ -z $app_file || $app_file == /* ]] || app_file=./$app_file
    _nlz_config_file_arg input framework "$_NLZ_ROOT/config/defaults.json" yes || return "$?"
    _nlz_config_file_arg input app "$app_file" yes || return "$?"
    _nlz_config_file_arg input system "$system_file" no || return "$?"
    _nlz_config_file_arg input user "$user_file" "$required" 600 || return "$?"

    # Theme IDs follow the manifest's kebab-case rule. Unicode uses the color
    # enum; every §19.2 log level is accepted as a threshold. A nonempty
    # NO_COLOR changes the auto default, not an explicit file/env/CLI choice.
    # The security fields are ordinary settings, never authorization to run
    # as root or trust a plugin; mandatory policy is enforced outside config.
    if result=$(command jq -nSc "${input[@]}" \
        --slurpfile schema "$_NLZ_ROOT/schemas/config.schema.json" \
        --arg env_theme "${NLZ_THEME:-}" --arg env_color "${NLZ_COLOR:-}" \
        --arg env_level "${NLZ_LOG_LEVEL:-}" --arg no_color "${NO_COLOR:-}" \
        --arg cli_theme "$4" --arg cli_color "$5" --arg cli_level "$6" \
        --arg app_theme "${7:-}" '
        def fail($code; $source; $detail):
            "\($source): \($detail)\n" | halt_error($code);
        def integer: type == "number" and isfinite and floor == .;
        def matches_type($expected):
            if $expected == "integer" then integer else type == $expected end;

        # Interpret the closed subset of JSON Schema used by config.schema.json.
        # Each layer may be partial; the packaged baseline must supply every key.
        def validate($spec; $source; $path; $complete; $code):
            . as $value
            | def invalid($why): fail($code; $source; "\($path): \($why)");
            if (matches_type($spec.type) | not) then invalid("expected \($spec.type)")
            elif ($spec | has("const")) and $value != $spec.const then invalid("invalid value")
            elif $spec.enum and ($spec.enum | index($value)) == null then invalid("invalid choice")
            elif $spec.pattern and (test($spec.pattern) | not) then invalid("invalid identifier")
            elif ($spec | has("minimum")) and ($value < $spec.minimum or $value > $spec.maximum) then
                invalid("expected \($spec.minimum)–\($spec.maximum)")
            elif $spec.type == "object" then
                reduce (keys_unsorted[]) as $key (. ;
                    if ($spec.properties | has($key) | not) then
                        invalid("unknown property \($key | @json)")
                    else
                        .[$key] |= validate($spec.properties[$key]; $source; "\($path).\($key)"; $complete; $code)
                    end)
                | if $complete and keys != ($spec.properties | keys) then invalid("missing defaults") else . end
            else . end;

        def parse($source):
            # jq accepts extensions such as +1, 01 and NaN. Check lexical
            # tokens first, then let fromjson enforce structure and one value.
            ("\"(?:[^\"\\\\\\x00-\\x1f]|\\\\(?:[\"\\\\/bfnrt]|u[0-9a-fA-F]{4}))*\""
             + "|-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?(?=[,}\\] \\t\\r\\n]|\\z)"
             + "|true|false|null|[\\[\\]{},: \\t\\r\\n]") as $token
            | if gsub($token; "") != "" then fail(65; $source; "malformed JSON")
              else try fromjson catch fail(65; $source; "expected one JSON document") end;
        def layer($spec; $source; $complete):
            if . == null then {} else
                parse($source)
                # A positive integer names a schema version. Other types,
                # zero, and negatives are malformed rather than unsupported.
                | if type == "object" and (.schema_version | integer and . > 0) and
                     .schema_version != $spec.properties.schema_version.const then
                    fail(78; $source; "unsupported schema_version \(.schema_version)")
                  else validate($spec; $source; "$"; $complete; 65) end
            end;
        def overrides($theme; $color; $level):
            (if $theme == "" then {} else {ui: {theme: $theme}} end) *
            (if $color == "" then {} else {ui: {color: $color}} end) *
            (if $level == "" then {} else {logging: {level: $level}} end);

        if ($schema | length) != 1 then fail(70; "framework"; "expected one configuration schema") else . end
        | $schema[0] as $spec
        | [($framework | layer($spec; "framework defaults"; true)),
           (overrides($app_theme; ""; "") | validate($spec; "application theme"; "$"; false; 64)),
           ($app | layer($spec; "application defaults"; false)),
           ($system | layer($spec; "system configuration"; false)),
           ($user | layer($spec; "user configuration"; false))]
        | reduce .[] as $layer ({}; . * $layer)
        | if $no_color != "" and .ui.color == "auto" then .ui.color = "never" else . end
        | . * (overrides($env_theme; $env_color; $env_level) | validate($spec; "environment overrides"; "$"; false; 65))
        | . * (overrides($cli_theme; $cli_color; $cli_level) | validate($spec; "CLI overrides"; "$"; false; 2))
    ' 2>&1); then
        printf '%s\n' "$result"
    else
        status=$?
        case $status in
            64 | 65 | 78) _nlz_config_error "$status" "$result" ;;
            2)
                # jq itself also uses 2 for input-open/usage failures.
                if [[ $result == 'CLI overrides:'* ]]; then
                    _nlz_config_error 2 "$result"
                else
                    _nlz_config_error 74 'cannot read configuration inputs or schema.'
                fi
                ;;
            *) _nlz_config_error 70 'cannot process configuration inputs.' ;;
        esac
    fi
}
