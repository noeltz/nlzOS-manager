#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.failure
# TITLE: Failure Propagation
# DESC: Report a demonstration error and return status 42.
# CATEGORY: Demo
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# PROGRESS: none
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 40
# TAGS: demo failure
# END-METADATA

run_task() {
    task_error 'Demonstration failure: this task always returns status 42.'
    return 42
}
