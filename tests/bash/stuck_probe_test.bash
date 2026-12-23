#!/usr/bin/env bash

# Some Claude Code versions print a help page and then never exit: 2.1.283 and
# 2.1.300 do it for `claude remote-control --help` in any git repository. The
# cache build waits for every probe, so one of those blocked the TAB forever.
#
# A probe that has printed something and then gone quiet is stopped and its page
# used. A probe that has printed nothing is only slow, and is left alone: on a
# small machine that can take over a minute.

function set_up_before_script() {
    MOCK_BIN="$(mktemp -d)"
    export STUCK_PID_LOG="$MOCK_BIN/stuck.pids"

    write_mock_claude "$MOCK_BIN" "$(cat <<'BODY'
stick() {
    echo "$$" >> "$STUCK_PID_LOG"
    exec sleep 60
}
case "$*" in
    "--version") echo "1.0.0 (Claude Code)" ;;
    "--help")
        cat << 'HELP'
Usage: claude [options] [command] [prompt]

Options:
  -h, --help        Display help

Commands:
  slow              Takes a while to print anything
  stubborn          Prints its page, never exits, and ignores TERM
  stuck             Prints its page and never exits
HELP
        if [[ -n "${MOCK_ROOT_STUCK:-}" ]]; then stick; fi
        ;;
    "slow --help")
        sleep 3
        printf '%s\n' 'Usage: claude slow [options]' '' 'Options:' '  --slow-flag       A flag'
        ;;
    "stubborn --help")
        trap '' TERM
        printf '%s\n' 'Usage: claude stubborn [options]' '' 'Options:' '  --stubborn-flag   A flag'
        stick
        ;;
    "stuck --help")
        printf '%s\n' 'Usage: claude stuck [options]' '' 'Options:' '  --stuck-flag      A flag'
        stick
        ;;
esac
BODY
)"

    export PATH="$MOCK_BIN:$PATH"
    source_claude_bash
    export XDG_CACHE_HOME="$MOCK_BIN/cache"
    _CLAUDE_PROBE_QUIET_SECONDS=1
    BUILD_STARTED=$SECONDS
    BUILD_OUTPUT="$(_claude_build_cache 2>&1)"
    BUILD_SECONDS=$(( SECONDS - BUILD_STARTED ))
    CACHE_DIR="$(_claude_cache_dir)"
}

function tear_down_after_script() {
    local pid
    # Only what is still the mock: a pid that has exited can be reused.
    while read -r pid; do
        if [[ "$(ps -o args= -p "$pid" 2>/dev/null)" == "sleep 60" ]]; then
            kill -KILL "$pid" || true
        fi
    done < "$STUCK_PID_LOG"
    rm -rf "$MOCK_BIN"
}

function test_build_does_not_wait_for_a_stuck_probe() {
    assert_less_than 30 "$BUILD_SECONDS"
}

function test_page_printed_by_a_stuck_probe_is_used() {
    assert_file_contains "$CACHE_DIR/stuck_flags" "--stuck-flag"
}

function test_probe_that_has_printed_nothing_is_not_stopped() {
    # It stays silent for three times the quiet limit before printing.
    assert_file_contains "$CACHE_DIR/slow_flags" "--slow-flag"
}

function test_stuck_probes_are_gone_even_if_they_ignore_term() {
    local pid left=""
    assert_equals "2" "$(wc -l < "$STUCK_PID_LOG" | tr -dc '0-9')"
    while read -r pid; do
        if kill -0 "$pid" 2>/dev/null; then left+="$pid "; fi
    done < "$STUCK_PID_LOG"
    assert_empty "$left"
}

function test_stopping_a_probe_prints_nothing() {
    # bash reports a killed background job on stderr, which would land on the
    # line being edited.
    assert_empty "$BUILD_OUTPUT"
}

function test_stuck_root_page_is_used() {
    local cache
    cache="$(mktemp -d)"
    XDG_CACHE_HOME="$cache" MOCK_ROOT_STUCK=1 _claude_build_cache 2>/dev/null
    assert_file_contains "$(XDG_CACHE_HOME="$cache" _claude_cache_dir)/_root_flags" "--help"
    rm -rf "$cache"
}

function test_probe_whose_output_file_is_gone_is_stopped() {
    # Ctrl+C leaves the watcher running, and the next build clears the staging
    # directory. Nothing will ever read that probe's page.
    sleep 60 &
    local pid=$!
    _claude_wait_for_probes "$pid" "$MOCK_BIN/no-such-file" 2>/dev/null
    assert_empty "$(kill -0 "$pid" 2>/dev/null && echo running)"
}
