#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.cancel
# TITLE: Cancellation
# DESC: Wait until a cancellation request arrives, then stop with status 130.
# CATEGORY: Demo
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# PROGRESS: none
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 50
# TAGS: demo cancel
# END-METADATA

run_task() {
    task_info 'Demonstration: cancel this task to observe cooperative shutdown.'
    while ! task_cancelled; do
        task_stage 'Waiting for a cancellation request'
        sleep 1
    done
    task_warn 'Cancellation requested; stopping the demonstration.'
    return 130
}
