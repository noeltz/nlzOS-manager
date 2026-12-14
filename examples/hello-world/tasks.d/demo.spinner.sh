#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.spinner
# TITLE: Indeterminate Progress
# DESC: Report indeterminate work with stage messages while sleeping.
# CATEGORY: Demo
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# PROGRESS: indeterminate
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 30
# TAGS: demo progress spinner
# END-METADATA

run_task() {
    task_stage 'Spinner step 1 of 2: pretending to inspect the system'
    task_exec sleep 1 || return $?
    task_stage 'Spinner step 2 of 2: pretending to finish'
    task_exec sleep 1 || return $?
    task_success 'Indeterminate progress demonstration completed (nothing was changed).'
}
