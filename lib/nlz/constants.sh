#!/usr/bin/env bash

# Framework exit statuses (PLAN.md §17). Owned by bootstrap.
[[ ${_NLZ_CONSTANTS_LOADED:-0} == 1 ]] && return 0
readonly _NLZ_CONSTANTS_LOADED=1

readonly _NLZ_EXIT_USAGE=2
readonly _NLZ_EXIT_MANIFEST=64
readonly _NLZ_EXIT_CONFIG=65
readonly _NLZ_EXIT_NOT_FOUND=66
readonly _NLZ_EXIT_UNAVAILABLE=69
readonly _NLZ_EXIT_INTERNAL=70
readonly _NLZ_EXIT_IO=74
readonly _NLZ_EXIT_PERMISSION=77
readonly _NLZ_EXIT_UNSUPPORTED=78
