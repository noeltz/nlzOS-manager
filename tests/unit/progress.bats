#!/usr/bin/env bats

setup() {
    root=$(cd -- "$BATS_TEST_DIRNAME/../.." && pwd -P)
    source "$root/lib/nlz/ui.sh"
    source "$root/lib/nlz/progress.sh"
    _NLZ_RUN_DIR=$BATS_TEST_TMPDIR/run
    mkdir -m 700 -- "$_NLZ_RUN_DIR"
    : >"$_NLZ_RUN_DIR/stdout.log"
    : >"$_NLZ_RUN_DIR/stderr.log"
    _NLZ_LIVE_ACTIVE=1 _NLZ_LIVE_BROKEN=0 _NLZ_LIVE_FAILED=0 _NLZ_LIVE_FD=2
    _NLZ_LIVE_INTERVAL=250 _NLZ_LIVE_LINES=8 _NLZ_LIVE_MODE=determinate
    _NLZ_LIVE_NEXT=0 _NLZ_LIVE_FRAME='' _NLZ_LIVE_HEIGHT=0 _NLZ_LIVE_SNAPSHOT=''
    _NLZ_LIVE_PERCENT='?' _NLZ_LIVE_STAGE='Starting task' _NLZ_LIVE_LOG=''
    _NLZ_LIVE_SEQUENCE=0
    _NLZ_LIVE_STDOUT_SIZE=-1 _NLZ_LIVE_STDERR_SIZE=-1 _NLZ_LIVE_LOG_LIMIT=0 _NLZ_LIVE_STARTED=0
    _NLZ_TERMINAL_RESIZED=0 _NLZ_TERMINAL_WIDTH=80 _NLZ_TERMINAL_HEIGHT=24
    _NLZ_UI_UNICODE=never
}

@test 'progress snapshots reject malformed and oversized data without losing prior state' {
    printf '%s\n' '{"schema_version":1,"sequence":1,"percent":50,"stage":"Halfway"}' >"$_NLZ_RUN_DIR/progress.json"
    _nlz_live_read_progress
    [[ $_NLZ_LIVE_PERCENT == 50 && $_NLZ_LIVE_STAGE == Halfway ]]
    printf '%s\n' '{"schema_version":1,"sequence":2,"percent":101,"stage":"bad"}' >"$_NLZ_RUN_DIR/progress.json"
    _nlz_live_read_progress
    [[ $_NLZ_LIVE_PERCENT == 50 && $_NLZ_LIVE_STAGE == Halfway ]]
    printf '%05000d' 0 >"$_NLZ_RUN_DIR/progress.json"
    _nlz_live_read_progress
    [[ $_NLZ_LIVE_PERCENT == 50 && $_NLZ_LIVE_STAGE == Halfway ]]
}

@test 'progress snapshots never move the display backwards' {
    printf '%s\n' '{"schema_version":1,"sequence":5,"percent":60,"stage":"Sixth"}' >"$_NLZ_RUN_DIR/progress.json"
    _nlz_live_read_progress
    [[ $_NLZ_LIVE_PERCENT == 60 && $_NLZ_LIVE_STAGE == Sixth && $_NLZ_LIVE_SEQUENCE == 5 ]]
    # A restored or duplicated snapshot with an older sequence must be ignored.
    printf '%s\n' '{"schema_version":1,"sequence":4,"percent":20,"stage":"Fourth"}' >"$_NLZ_RUN_DIR/progress.json"
    _nlz_live_read_progress
    [[ $_NLZ_LIVE_PERCENT == 60 && $_NLZ_LIVE_STAGE == Sixth && $_NLZ_LIVE_SEQUENCE == 5 ]]
    printf '%s\n' '{"schema_version":1,"sequence":9,"percent":null,"stage":"Ninth"}' >"$_NLZ_RUN_DIR/progress.json"
    _nlz_live_read_progress
    [[ $_NLZ_LIVE_PERCENT == '?' && $_NLZ_LIVE_STAGE == Ninth && $_NLZ_LIVE_SEQUENCE == 9 ]]
}

@test 'log previews are byte and line bounded and strip controls' {
    printf '%090000d\n' 0 >"$_NLZ_RUN_DIR/stdout.log"
    printf '\033]bad\a first\nsecond\nthird\n' >"$_NLZ_RUN_DIR/stderr.log"
    _nlz_live_read_logs 2
    [[ $_NLZ_LIVE_LOG == *stdout* && $_NLZ_LIVE_LOG == *third* && $_NLZ_LIVE_LOG != *first* ]]
    ((${#_NLZ_LIVE_LOG} < 8500))
    _nlz_live_read_logs 4
    [[ $_NLZ_LIVE_LOG == *second* && $_NLZ_LIVE_LOG == *third* && $_NLZ_LIVE_LOG != *$'\e'* && $_NLZ_LIVE_LOG != *$'\a'* ]]
}

@test 'unchanged static frames do not redraw and elapsed ticks never invent percentages' {
    local output=$BATS_TEST_TMPDIR/frame fd first
    exec {fd}>"$output"
    _NLZ_LIVE_FD=$fd _NLZ_LIVE_MODE=none
    _nlz_live_tick 1000
    first=$(stat -c %s "$output")
    _nlz_live_tick 1100
    _nlz_live_tick 1300
    [[ $(stat -c %s "$output") == "$first" ]]
    [[ $(<"$output") == *Running* && $(<"$output") != *%* ]]
    exec {fd}>&-
}
