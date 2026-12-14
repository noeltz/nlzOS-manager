#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.progress
# TITLE: Determinate Progress
# DESC: Report five simulated steps with percentages and stage messages.
# CATEGORY: Demo
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# PROGRESS: determinate
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 20
# TAGS: demo progress
# END-METADATA

run_task() {
    task_stage 'Step 1 of 5: prepare the demonstration'
    task_progress 0 'Step 1 of 5: prepared'
    task_stage 'Step 2 of 5: inspect the simulated input'
    task_progress 25 'Step 2 of 5: inspected'
    task_stage 'Step 3 of 5: process the simulated input'
    task_progress 50 'Step 3 of 5: processed'
    task_stage 'Step 4 of 5: verify the simulated result'
    task_progress 75 'Step 4 of 5: verified'
    task_stage 'Step 5 of 5: finish the demonstration'
    task_progress 100 'Step 5 of 5: finished'
    task_success 'Determinate progress demonstration completed (nothing was changed).'
}
