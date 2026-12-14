#!/usr/bin/env bats

setup() {
    _NLZ_ROOT=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd)
    source -- "$BATS_TEST_DIRNAME/../../lib/nlz/config.sh"
    unset NLZ_CONFIG_FILE NLZ_THEME NLZ_COLOR NLZ_LOG_LEVEL NO_COLOR
    umask 077
}

_nlz_path() {
    case $2 in
        config) printf '%s/xdg/%s\n' "$BATS_TEST_TMPDIR" "$1" ;;
        system-config) printf '%s/etc/%s/config.json\n' "$BATS_TEST_TMPDIR" "$1" ;;
        *) return 2 ;;
    esac
}

write_config() {
    mkdir -p -- "${1%/*}"
    printf '%s\n' "$2" >"$1"
}

@test 'loads exactly one sorted effective object without creating config directories' {
    run _nlz_config_load first-app '' '' '' '' ''
    [[ $status == 0 && ${#lines[@]} == 1 ]]
    [[ $output == "$(jq -cS . "$_NLZ_ROOT/config/defaults.json")" ]]
    [[ ! -e $BATS_TEST_TMPDIR/xdg && ! -e $BATS_TEST_TMPDIR/etc ]]
}

@test 'deep merges every layer with deterministic precedence and application isolation' {
    local app="$BATS_TEST_TMPDIR/app defaults.json" user="$BATS_TEST_TMPDIR/xdg/first-app/config.json"
    write_config "$app" '{"ui":{"theme":"app-theme","alternate_screen":false},"logging":{"level":"warn","max_runs":30}}'
    write_config "$(_nlz_path first-app system-config)" '{"ui":{"theme":"system-theme","refresh_interval_ms":500},"logging":{"max_runs":40}}'
    write_config "$user" '{"ui":{"theme":"user-theme","log_preview_lines":12},"execution":{"cancel_grace_seconds":7}}'
    run _nlz_config_load first-app "$app" '' '' '' ''
    [[ $status == 0 ]]
    jq -e '.ui.theme == "user-theme" and .ui.alternate_screen == false and
        .ui.refresh_interval_ms == 500 and .ui.log_preview_lines == 12 and .ui.unicode == "auto" and
        .logging.max_runs == 40 and .logging.level == "warn" and .execution.cancel_grace_seconds == 7' <<<"$output"
    NLZ_THEME=env-theme NLZ_COLOR=always NLZ_LOG_LEVEL=debug \
        run _nlz_config_load first-app "$app" '' cli-theme never ''
    [[ $status == 0 ]]
    jq -e '.ui.theme == "cli-theme" and .ui.color == "never" and .logging.level == "debug"' <<<"$output"
    run _nlz_config_load second-app '' '' '' '' ''
    [[ $status == 0 ]]
    jq -e '.ui.theme == "midnight" and .logging.max_runs == 1000 and .execution.cancel_grace_seconds == 5' <<<"$output"
}

@test 'CLI file replaces the environment selector which replaces the XDG file' {
    local env_file="$BATS_TEST_TMPDIR/env config.json" cli_file="$BATS_TEST_TMPDIR/-cli.json"
    write_config "$BATS_TEST_TMPDIR/xdg/app/config.json" '{"ui":{"theme":"xdg-theme","color":"never"}}'
    write_config "$env_file" '{"ui":{"theme":"env-file-theme","unicode":"never"}}'
    write_config "$cli_file" '{"ui":{"theme":"cli-file-theme"}}'
    export NLZ_CONFIG_FILE=$env_file
    run _nlz_config_load app '' '' '' '' ''
    [[ $status == 0 ]]
    jq -e '.ui.theme == "env-file-theme" and .ui.color == "auto"' <<<"$output"
    cd -- "$BATS_TEST_TMPDIR"
    run _nlz_config_load app '' -cli.json '' '' ''
    [[ $status == 0 ]]
    jq -e '.ui.theme == "cli-file-theme" and .ui.unicode == "auto"' <<<"$output"
}

@test 'missing explicit configuration and app defaults fail rather than falling back' {
    local missing="$BATS_TEST_TMPDIR/missing/config.json"
    write_config "$BATS_TEST_TMPDIR/xdg/app/config.json" '{}'
    NLZ_CONFIG_FILE=$missing run _nlz_config_load app '' '' '' '' ''
    [[ $status == 66 && $output == *'not found'* ]]
    run _nlz_config_load app '' "$missing" '' '' ''
    [[ $status == 66 ]]
    run _nlz_config_load app "$missing" '' '' '' ''
    [[ $status == 66 ]]
}

@test 'nonempty NO_COLOR only changes the default and does not mask invalid color' {
    NO_COLOR='' run _nlz_config_load app '' '' '' '' ''
    [[ $status == 0 ]]
    jq -e '.ui.color == "auto"' <<<"$output"
    NO_COLOR=0 run _nlz_config_load app '' '' '' '' ''
    [[ $status == 0 ]]
    jq -e '.ui.color == "never"' <<<"$output"
    write_config "$BATS_TEST_TMPDIR/xdg/app/config.json" '{"ui":{"color":"always"}}'
    NO_COLOR=1 run _nlz_config_load app '' '' '' '' ''
    [[ $status == 0 ]]
    jq -e '.ui.color == "always"' <<<"$output"
    NO_COLOR=1 NLZ_COLOR=auto run _nlz_config_load app '' '' '' '' ''
    [[ $status == 0 ]]
    jq -e '.ui.color == "auto"' <<<"$output"
    NO_COLOR=1 NLZ_COLOR=bad run _nlz_config_load app '' '' '' never ''
    [[ $status == 65 && $output == *'environment overrides'* ]]
}

@test 'rejects invalid layers before a higher layer can hide them' {
    local app="$BATS_TEST_TMPDIR/app.json" system user="$BATS_TEST_TMPDIR/xdg/app/config.json"
    system=$(_nlz_path app system-config)
    write_config "$app" '{"ui":{"color":true}}'
    write_config "$system" '{"ui":{"color":"always"}}'
    run _nlz_config_load app "$app" '' '' never ''
    [[ $status == 65 && $output == *'application defaults: $.ui.color'* ]]
    write_config "$system" '{"ui":null}'
    write_config "$user" '{"ui":{"color":"never"}}'
    run _nlz_config_load app '' '' '' '' ''
    [[ $status == 65 && $output == *'system configuration: $.ui'* ]]
    write_config "$system" '{}'
    write_config "$user" '{"execution":{"allow_user_plugins":"true"}}'
    run _nlz_config_load app '' '' '' '' ''
    [[ $status == 65 && $output == *'expected boolean'* ]]
    write_config "$user" '{"security":{"trusted_plugin_paths":["/tmp"]}}'
    run _nlz_config_load app '' '' '' '' ''
    [[ $status == 65 && $output == *'unknown property'* ]]
    write_config "$user" '{}'
    run _nlz_config_load app '' '' 'bad theme' '' ''
    [[ $status == 2 && $output == *'CLI overrides: $.ui.theme'* ]]
}

@test 'rejects malformed, empty, non-object and multiple JSON documents' {
    local file="$BATS_TEST_TMPDIR/invalid.json" invalid
    for invalid in '' '{' '{} {}' $'{}\nnull' '[]' 'null' \
        '{"ui":{"refresh_interval_ms":0250}}' '{"ui":{"refresh_interval_ms":+250}}' \
        '{"ui":{"refresh_interval_ms":250.}}' '{"ui":{"refresh_interval_ms":NaN}}'; do
        write_config "$file" "$invalid"
        run _nlz_config_load app '' "$file" '' '' ''
        [[ $status == 65 ]]
    done
    printf '{}\0{}' >"$file"
    run _nlz_config_load app '' "$file" '' '' ''
    [[ $status == 65 ]]
}

@test 'distinguishes unsupported schema versions from invalid version fields' {
    local file="$BATS_TEST_TMPDIR/version.json"
    write_config "$file" '{"schema_version":2}'
    run _nlz_config_load app '' "$file" '' '' ''
    [[ $status == 78 && $output == *'unsupported schema_version 2'* ]]
    write_config "$file" '{"schema_version":"2"}'
    run _nlz_config_load app '' "$file" '' '' ''
    [[ $status == 65 ]]
}

@test 'accepts inclusive bounds and rejects out-of-range and fractional settings' {
    local file="$BATS_TEST_TMPDIR/bounds.json" layer key min max value
    while read -r layer key min max; do
        for value in "$min" "$max" "$((min - 1))" "$((max + 1))" "$min.5"; do
            write_config "$file" "$(jq -n --arg layer "$layer" --arg key "$key" --argjson value "$value" '{($layer): {($key): $value}}')"
            run _nlz_config_load app '' "$file" '' '' ''
            if [[ $value == "$min" || $value == "$max" ]]; then
                [[ $status == 0 ]] || return 1
            else
                [[ $status == 65 ]] || return 1
            fi
        done
    done <<'BOUNDS'
ui refresh_interval_ms 100 2000
ui log_preview_lines 1 50
execution default_timeout_seconds 0 86400
execution cancel_grace_seconds 1 30
logging retention_days 1 3650
logging max_runs 1 100000
BOUNDS
}

@test 'rejects unsafe user modes and nonregular inputs without repairing them' {
    local dir="$BATS_TEST_TMPDIR/xdg/app" file="$BATS_TEST_TMPDIR/xdg/app/config.json"
    write_config "$file" '{}'
    chmod 755 -- "$dir"
    run _nlz_config_load app '' '' '' '' ''
    [[ $status == 77 && $output == *0700* ]]
    [[ $(stat -c '%a' -- "$dir") == 755 ]]
    chmod 700 -- "$dir"
    chmod 644 -- "$file"
    run _nlz_config_load app '' '' '' '' ''
    [[ $status == 77 && $output == *0600* ]]
    [[ $(stat -c '%a' -- "$file") == 644 ]]
    mkdir -- "$BATS_TEST_TMPDIR/not-json"
    run _nlz_config_load app '' "$BATS_TEST_TMPDIR/not-json" '' '' ''
    [[ $status == 74 ]]
}

@test 'errors use the existing error helper and emit no effective JSON on stdout' {
    _nlz_error() {
        printf 'helper: %s\n' "$2" >&2
        return "$1"
    }
    local stdout="$BATS_TEST_TMPDIR/stdout" stderr="$BATS_TEST_TMPDIR/stderr" status=0
    _nlz_config_load app '' '' '' '' bad >"$stdout" 2>"$stderr" || status=$?
    [[ $status == 2 && ! -s $stdout ]]
    [[ $(<"$stderr") == 'helper: CLI overrides: $.logging.level: invalid choice' ]]
}
