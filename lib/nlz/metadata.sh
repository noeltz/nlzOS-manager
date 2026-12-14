#!/usr/bin/env bash

_nlz_task_id_valid() {
    local LC_ALL=C id=${1-}
    [ "$id" = "${id,,}" ] && [[ ${#id} -le 64 && $id =~ ^[a-z][a-z0-9]*(\.[a-z][a-z0-9-]*)+$ ]]
}

# Assign a JSON string literal to the variable named by the second argument.
# Registry rendering quotes many short, ordinary paths and titles, and a jq
# process per value would cost more than the whole discovery pass; anything a
# shell pattern cannot prove safe still goes through jq so the result stays
# exactly what jq would emit. Callers must treat the value as untrusted text.
_nlz_json_quote() {
    local _quote_value=${1-} _quote_result
    case $_quote_value in
        *[\"\\]* | *[[:cntrl:]]*)
            _quote_result=$(command jq -Rn --arg value "$_quote_value" '$value') || return 70
            ;;
        *) _quote_result=\"$_quote_value\" ;;
    esac
    printf -v "$2" '%s' "$_quote_result"
}

# Metadata is read with LC_ALL=C, so ${#value} counts bytes. Count code points
# instead, but only when the byte count could still fit the limit, so ordinary
# ASCII values never pay for the scan.
_nlz_text_within() {
    local value=$1 limit=$2 i byte chars=0
    ((${#value} > limit)) || return 0
    for ((i = 0; i < ${#value}; i++)); do
        byte=${value:i:1}
        [[ $byte == [$'\x80'-$'\xbf'] ]] || ((chars++))
        ((chars <= limit)) || return 1
    done
    return 0
}

# stdout: one compact, sorted metadata object on success or unsupported API.
# Status 64: malformed; 78: unsupported header schema or API. An unsupported
# header schema emits no object; an unsupported API retains its numeric value.
_nlz_metadata_parse() (
    local LC_ALL=C file=${1-} prefix='' line key value json order
    local limit=16384 incomplete=0 first=1 ended=0 schema_key=NLZ-TASK
    local field='^# ([A-Z_-]+): *(.*)$'
    local positive='^[1-9][0-9]*$' order_pattern='^0*([0-9]{1,4})$'
    local c1=$'\xc2[\x80-\x9f]'
    local semver='(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(\.(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?'
    local -A fields=()

    shopt -u nocasematch
    [[ -f $file && -r $file ]] || return 64
    # Buffer a bounded prefix, then inspect only through the marker. With a NUL
    # delimiter, read stops at (rather than silently dropping) NUL. The extra
    # byte distinguishes an actual EOF from a truncated final line.
    if IFS= read -r -d '' -n "$((limit + 1))" prefix <"$file"; then
        incomplete=1
    fi
    if ((${#prefix} > limit)); then
        prefix=${prefix:0:limit}
    fi
    if ((incomplete)) && [[ $prefix != *$'\n' ]]; then
        [[ $prefix == *$'\n'* ]] || return 64
        prefix=${prefix%$'\n'*}$'\n'
    fi

    while IFS= read -r line; do
        [[ ! $line =~ [[:cntrl:]] && ! $line =~ $c1 ]] || return 64
        if ((first)); then
            first=0
            [[ $line != '#!'* ]] || continue
        fi
        if [[ $line == '# END-METADATA' ]]; then
            ended=1
            break
        fi
        [[ $line =~ $field ]] || return 64
        key=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]}
        if [[ ! ${fields[$schema_key]+set} && $key != NLZ-TASK ]]; then
            return 64
        fi
        case $key in
            NLZ-TASK | ID | TITLE | DESC | CATEGORY | VERSION | API | SUDO | CONFIRM | RISK | REQUIRES | PROGRESS | INTERACTIVE | DRY_RUN | ORDER | TAGS) ;;
            *) return 64 ;;
        esac
        [[ ! ${fields[$key]+set} ]] || return 64
        fields[$key]=$value
    done <<<"$prefix"

    ((ended)) || return 64
    [[ ${fields[$schema_key]-} =~ $positive && ${fields[API]-} =~ $positive ]] || return 64
    _nlz_task_id_valid "${fields[ID]-}" || return 64
    [[ -n ${fields[TITLE]-} && -n ${fields[DESC]-} && ${fields[VERSION]-} =~ ^${semver}$ ]] || return 64
    for value in "${fields[SUDO]-}" "${fields[CONFIRM]-}" "${fields[INTERACTIVE]-no}" "${fields[DRY_RUN]-no}"; do
        [[ $value == yes || $value == no ]] || return 64
    done
    case ${fields[RISK]-} in
        read-only) ;;
        modifying | destructive) [[ ${fields[CONFIRM]} == yes ]] || return 64 ;;
        *) return 64 ;;
    esac
    case ${fields[PROGRESS]-indeterminate} in
        determinate | indeterminate | none) ;;
        *) return 64 ;;
    esac
    [[ ${fields[ORDER]-100} =~ $order_pattern ]] || return 64
    order=$((10#${BASH_REMATCH[1]}))

    local json='' quoted requires_json='' tags_json='' word requires_count=0
    # Assemble the object without a process per task. Validation matches the jq
    # program this replaced: lengths count code points, REQUIRES words must be
    # command names, and every string stays JSON-escaped.
    _nlz_text_within "${fields[TITLE]}" 100 || return 64
    _nlz_text_within "${fields[DESC]}" 500 || return 64
    # Bound the list: every word costs a `command -v` on every registry load, and
    # the preview joins every missing one into a single line.
    requires_count=0
    for word in ${fields[REQUIRES]-}; do
        [[ $word =~ ^[A-Za-z0-9_][A-Za-z0-9_.+-]*$ ]] || return 64
        ((++requires_count <= 16)) || return 64
        _nlz_json_quote "$word" quoted || return 70
        requires_json+=${requires_json:+,}$quoted
    done
    for word in ${fields[TAGS]-}; do
        _nlz_json_quote "$word" quoted || return 70
        tags_json+=${tags_json:+,}$quoted
    done
    _nlz_json_quote "${fields[CATEGORY]-General}" quoted || return 70
    json+="\"category\":$quoted,"
    if [[ ${fields[CONFIRM]-} == yes ]]; then
        json+='"confirmation":true,'
    else
        json+='"confirmation":false,'
    fi
    _nlz_json_quote "${fields[DESC]}" quoted || return 70
    json+="\"description\":$quoted,"
    if [[ ${fields[DRY_RUN]-no} == yes ]]; then
        json+='"dry_run":true,'
    else
        json+='"dry_run":false,'
    fi
    _nlz_json_quote "${fields[ID]}" quoted || return 70
    json+="\"id\":$quoted,"
    if [[ ${fields[INTERACTIVE]-no} == yes ]]; then
        json+='"interactive":true,'
    else
        json+='"interactive":false,'
    fi
    json+="\"order\":$order,"
    _nlz_json_quote "${fields[PROGRESS]-indeterminate}" quoted || return 70
    json+="\"progress\":$quoted,"
    json+="\"requires\":[$requires_json],"
    _nlz_json_quote "${fields[RISK]}" quoted || return 70
    json+="\"risk\":$quoted,"
    if [[ ${fields[SUDO]-} == yes ]]; then
        json+='"sudo":true,'
    else
        json+='"sudo":false,'
    fi
    json+="\"tags\":[$tags_json],"
    _nlz_json_quote "${fields[TITLE]}" quoted || return 70
    json+="\"title\":$quoted,"
    _nlz_json_quote "${fields[VERSION]}" quoted || return 70
    json+="\"version\":$quoted}"
    [[ ${fields[$schema_key]} == 1 ]] || return 78
    # Insert the already validated decimal token without normalizing large APIs.
    printf '{"api":%s,%s\n' "${fields[API]}" "$json" || return 74
    [[ ${fields[API]} == 1 ]] || return 78
)
