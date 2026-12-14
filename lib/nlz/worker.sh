#!/usr/bin/env bash

# Internal entry point. The runner supplies a clean environment and private
# directories, and verifies the worker's session before opening the gate.
set -Eeuo pipefail
shopt -s inherit_errexit
umask 077

_nlz_worker_fail() {
    printf 'Worker: %s\n' "$2" >&2
    exit "$1"
}

_nlz_worker_publish() {
    local name=$1 data=$2 temporary
    temporary=$(mktemp -- "$NLZ_RUN_DIR/.$name.XXXXXX") || return 1
    if printf '%s\n' "$data" >"$temporary" && mv -fT -- "$temporary" "$NLZ_RUN_DIR/$name"; then
        return 0
    fi
    rm -f -- "$temporary"
    return 1
}

_nlz_worker_finish() {
    local status=$1 result
    if ((status != 0 && _NLZ_WORKER_SOURCING)); then
        status=64
    fi
    printf -v result '{"exit_code":%d,"exit_origin":"%s","stage":"%s"}' \
        "$status" "$_NLZ_WORKER_ORIGIN" "$_NLZ_WORKER_STAGE"
    if ! _nlz_worker_publish worker-result.json "$result"; then
        printf 'Worker: cannot publish result\n' >&2
        if ((status == 0)); then status=70; fi
    fi
    exit "$status"
}

if [[ ${1-} != /* || ! -d ${1-} ]]; then
    _nlz_worker_fail 70 'invalid run directory'
fi
readonly NLZ_RUN_DIR=$1
_NLZ_WORKER_STAGE=loading
_NLZ_WORKER_ORIGIN=framework
_NLZ_WORKER_SOURCING=0
trap '_nlz_worker_finish "$?"' EXIT

if [[ ${16-} != -- || $2 != /* || ! -d $2 || ! ${14} =~ ^[01]$ || ! ${15} =~ ^[01]$ ||
    (${14} == 1 && ${15} == 1) ]]; then
    _nlz_worker_fail 70 'invalid startup arguments'
fi
# shellcheck disable=SC2034 # Public task context and internal API input.
readonly NLZ_RUN_ID=${NLZ_RUN_DIR##*/} NLZ_TASK_TMP_DIR=$2 NLZ_APP_ID=$3 NLZ_TASK_ID=$4 \
    NLZ_FRAMEWORK_VERSION=$5 NLZ_OUTPUT_MODE=$6 NLZ_NON_INTERACTIVE=$7 _NLZ_TASK_LOG_LEVEL=$8 \
    NLZ_DRY_RUN=${14} NLZ_TASK_API_VERSION=1 _NLZ_TASK_SUDO_ALLOWED=${15}
readonly _NLZ_WORKER_TRUST_DIR=$9 _NLZ_WORKER_PLUGIN_ORIGIN=${10} \
    _NLZ_WORKER_ALLOW_SYMLINKS=${11} _NLZ_WORKER_TASK_ENTRY=${12} _NLZ_WORKER_TASK_FILE=${13}
shift 16
_NLZ_TASK_FOREGROUND=0
if [[ ${NLZ_INTERNAL_FOREGROUND:-0} == 1 ]]; then
    _NLZ_WORKER_STAT=$(<"/proc/$BASHPID/stat") || _nlz_worker_fail 70 'cannot inspect terminal process group'
    read -r -a _NLZ_WORKER_FIELDS <<<"${_NLZ_WORKER_STAT##*) }"
    [[ -t 0 && ${_NLZ_WORKER_FIELDS[4]:-0} != 0 && ${_NLZ_WORKER_FIELDS[2]:-} == "${_NLZ_WORKER_FIELDS[5]:-}" && $NLZ_NON_INTERACTIVE == 0 ]] \
        || _nlz_worker_fail 70 'worker does not own its foreground terminal'
    _NLZ_TASK_FOREGROUND=1
else
    exec </dev/null || _nlz_worker_fail 70 'cannot detach standard input'
fi
readonly _NLZ_TASK_FOREGROUND
unset NLZ_INTERNAL_FOREGROUND

_nlz_worker_publish worker.ready "$$" || _nlz_worker_fail 70 'cannot publish readiness'
_NLZ_WORKER_DEADLINE=$((SECONDS + 10))
until [[ -f $NLZ_RUN_DIR/worker.go ]]; do
    if ((SECONDS >= _NLZ_WORKER_DEADLINE)); then
        _nlz_worker_fail 70 'startup gate timed out'
    fi
    sleep 0.02 || _nlz_worker_fail 70 'cannot wait for startup gate'
done

readonly _NLZ_WORKER_LIB=${BASH_SOURCE[0]%/*}
# Keep source in strict mode; the EXIT trap maps loading failures to 64.
_NLZ_WORKER_SOURCING=1
# shellcheck source=./lib/nlz/task-api.sh
source -- "$_NLZ_WORKER_LIB/task-api.sh"
# shellcheck source=./lib/nlz/security.sh
source -- "$_NLZ_WORKER_LIB/security.sh"
_NLZ_WORKER_SOURCING=0

# Keep the check's output intact until removing exactly its delimiter.
if ! _NLZ_WORKER_CANONICAL=$(_nlz_plugin_file_check "$_NLZ_WORKER_TASK_ENTRY" \
    "$_NLZ_WORKER_TRUST_DIR" "$_NLZ_WORKER_PLUGIN_ORIGIN" "$_NLZ_WORKER_ALLOW_SYMLINKS" && printf '.'); then
    exit 77
fi
if [ "${_NLZ_WORKER_CANONICAL%$'\n.'}" != "$_NLZ_WORKER_TASK_FILE" ]; then
    _nlz_worker_fail 77 'task path no longer matches the canonical file'
fi
command env -i /bin/bash --noprofile --norc -n -- "$_NLZ_WORKER_TASK_FILE" \
    || _nlz_worker_fail 64 'task no longer passes the Bash syntax check'

_NLZ_WORKER_SOURCING=1
# shellcheck source=/dev/null
source -- "$_NLZ_WORKER_TASK_FILE"
_NLZ_WORKER_SOURCING=0
if ! declare -F run_task >/dev/null; then
    _nlz_worker_fail 64 'missing run_task hook'
fi
if [[ $NLZ_DRY_RUN == 1 ]] && ! declare -F plan_task >/dev/null; then
    _nlz_worker_fail 64 'missing plan_task hook'
fi
if declare -F validate_task >/dev/null; then
    _NLZ_WORKER_STAGE=validate
    _NLZ_WORKER_ORIGIN=task
    validate_task "$@"
fi
_NLZ_WORKER_ORIGIN=task
if [[ $NLZ_DRY_RUN == 1 ]]; then
    _NLZ_WORKER_STAGE=plan
    plan_task "$@"
else
    _NLZ_WORKER_STAGE=run
    run_task "$@"
fi
