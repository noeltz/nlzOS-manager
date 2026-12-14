#!/usr/bin/env bash

# Bootstrap console diagnostics; persistent per-run logging belongs to the runner.
_nlz_log() {
    local level=$1 message=$2
    printf 'nlz: %s: %s\n' "$level" "$message" >&2
}
