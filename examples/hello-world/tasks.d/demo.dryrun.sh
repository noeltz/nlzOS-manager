#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.dryrun
# TITLE: Dry Run
# DESC: Plan the demonstration steps without executing them, then perform them.
# CATEGORY: Demo
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# PROGRESS: none
# INTERACTIVE: no
# DRY_RUN: yes
# ORDER: 90
# TAGS: demo dry-run
# END-METADATA

plan_task() {
    printf 'Planned step 1: greet the caller.\n'
    printf 'Planned step 2: report the plan.\n'
    printf 'Planned step 3: change nothing.\n'
    task_result_json '{"steps":["greet","report","finish"]}' || return $?
}

run_task() {
    printf 'Performed step 1: greeted the caller.\n'
    printf 'Performed step 2: reported the steps.\n'
    printf 'Performed step 3: changed nothing.\n'
    task_result_json '{"performed":true}' || return $?
    task_success 'Dry-run demonstration completed (nothing was changed).'
}
