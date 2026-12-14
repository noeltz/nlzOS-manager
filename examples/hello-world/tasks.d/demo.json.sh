#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.json
# TITLE: Structured Result
# DESC: Emit only a structured result document, for use with --json.
# CATEGORY: Demo
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# PROGRESS: none
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 70
# TAGS: demo json
# END-METADATA

run_task() {
    task_result_json '{"example":true,"message":"Hello, structured world."}' || return $?
}
