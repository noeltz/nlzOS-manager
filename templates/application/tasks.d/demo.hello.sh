#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.hello
# TITLE: Hello World
# DESC: Print a greeting from the @APP_NAME@ application without changing the host.
# CATEGORY: Demo
# VERSION: 0.1.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# PROGRESS: determinate
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 10
# TAGS: demo hello
# END-METADATA

run_task() {
    task_stage 'Preparing the greeting'
    task_progress 50 'Greeting prepared'
    task_info 'This demonstration only prints a message and changes nothing.'
    task_progress 100 'Demonstration complete'
    task_success 'Hello from @APP_NAME@.'
}
