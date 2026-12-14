#!/usr/bin/env bash

_nlz_error() {
    local code=$1 message=$2
    _nlz_log error "$message"
    return "$code"
}
