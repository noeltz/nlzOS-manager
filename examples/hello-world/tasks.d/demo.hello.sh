#!/usr/bin/env bash
# NLZ-TASK: 1
# ID: demo.hello
# TITLE: Hello World
# DESC: Report a greeting from the demonstration application without changing the host.
# CATEGORY: Demo
# VERSION: 1.0.0
# API: 1
# SUDO: no
# CONFIRM: no
# RISK: read-only
# PROGRESS: none
# INTERACTIVE: no
# DRY_RUN: no
# ORDER: 10
# TAGS: demo hello
# END-METADATA

run_task() {
    task_info 'Demonstration: this task reports a greeting and changes nothing.'
    task_success 'Hello from the Hello World example.'
}
