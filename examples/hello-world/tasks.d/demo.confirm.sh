#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.confirm
# TITLE: Confirmation
# DESC: Run only after the framework approves this confirmed read-only task.
# CATEGORY: Demo
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: yes
# RISK: read-only
# PROGRESS: none
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 80
# TAGS: demo confirmation
# END-METADATA

run_task() {
    printf 'Approval was observed before this task ran.\n'
    task_success 'Confirmation demonstration completed (nothing was changed).'
}
