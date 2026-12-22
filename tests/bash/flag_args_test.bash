#!/usr/bin/env bash

function set_up_before_script() {
    MOCK_BIN="$(mktemp -d)"
    export XDG_CACHE_HOME="$(mktemp -d)"

    write_mock_claude "$MOCK_BIN" "$(cat <<'BODY'
case "$*" in
    "--version") echo "1.0.0 (Claude Code)" ;;
    "--help")
        cat << 'HELP'
Usage: claude [options] [command] [prompt]

Options:
  --add-dir <directories...>     Additional directories
  -c, --continue                 Continue most recent conversation
  --debug-file <file>            Debug output file
  --effort <level>               Effort level (low, medium, high)
  --input-format <format>        Input format (choices: "text", "stream-json")
  --model <model>                Model for session (default: 'claude-test-9-99').
  --output-format <format>       Output format (choices: "text", "json", "stream-json")
  --permission-mode <mode>       Permission mode (choices: "acceptEdits", "auto", "bypassPermissions", "default", "dontAsk", "plan")
  --plugin-dir <directory>       Plugin directory
  -p, --print                    Print response and exit
  -r, --resume [value]           Resume a conversation
  -h, --help                     Display help
  -v, --version                  Output the version number

Commands:
  auth                           Manage authentication
  mcp                            Configure MCP servers
HELP
        ;;
    "auth --help") echo "Usage: claude auth" ;;
    "mcp --help") echo "Usage: claude mcp" ;;
esac
BODY
)"

    # Create a temp directory with known files and subdirs for completion tests
    COMP_DIR="$(mktemp -d)"
    mkdir -p "$COMP_DIR/subdir_one" "$COMP_DIR/subdir_two"
    touch "$COMP_DIR/file_alpha.txt" "$COMP_DIR/file_beta.log"

    export PATH="$MOCK_BIN:$PATH"
    source_claude_bash
}

function tear_down_after_script() {
    rm -rf "$XDG_CACHE_HOME" "$MOCK_BIN" "$COMP_DIR"
}

function test_model_completes_aliases() {
    local result
    result="$(simulate_completion "claude --model ")"
    assert_contains "sonnet" "$result"
    assert_contains "opus" "$result"
    assert_contains "haiku" "$result"
}

function test_permission_mode_completes_choices() {
    local result
    result="$(simulate_completion "claude --permission-mode ")"
    assert_contains "auto" "$result"
    assert_contains "default" "$result"
    assert_contains "manual" "$result"
    assert_contains "plan" "$result"
}

function test_output_format_completes_choices() {
    local result
    result="$(simulate_completion "claude --output-format ")"
    assert_contains "text" "$result"
    assert_contains "json" "$result"
    assert_contains "stream-json" "$result"
}

function test_effort_completes_levels() {
    local result
    result="$(simulate_completion "claude --effort ")"
    assert_contains "low" "$result"
    assert_contains "medium" "$result"
    assert_contains "high" "$result"
    assert_contains "xhigh" "$result"
    assert_contains "max" "$result"
}

function test_input_format_completes_choices() {
    local result
    result="$(simulate_completion "claude --input-format ")"
    assert_contains "text" "$result"
    assert_contains "stream-json" "$result"
}

function test_model_extracts_ids_from_help_without_trailing_punctuation() {
    local result
    result="$(simulate_completion "claude --model ")"
    assert_contains "claude-test-9-99" "$result"
    assert_not_contains "claude-test-9-99')" "$result"
}

function test_model_partial_input_filters() {
    local result
    result="$(simulate_completion "claude --model so")"
    assert_contains "sonnet" "$result"
    assert_not_contains "opus" "$result"
}

function test_model_completes_bare_fable_alias() {
    # Bare `fable` alias (like opus/sonnet/haiku) — the stem "fabl" matches the
    # bare alias but not claude-fable-5 under plain prefix matching.
    local result
    result="$(simulate_completion "claude --model fabl")"
    assert_contains "fable" "$result"
}

function test_model_alias_expands_to_versioned_family() {
    # opus family has both dotted-version ids and the bare-numbered claude-opus-5
    local out
    out="$(_claude_model_candidates "opus")"
    assert_equals "opus" "$(grep -x 'opus' <<< "$out")"
    assert_contains "claude-opus-4-8" "$out"
    assert_contains "claude-opus-5" "$out"
    assert_not_contains "claude-sonnet" "$out"
    assert_not_contains "claude-haiku" "$out"
}

function test_model_candidates_follow_canonical_order() {
    # Documented aliases first (each [1m] next to its base), then capability
    # tier descending (fable, opus, sonnet, haiku), newest version first per
    # tier. Probe a representative subset (fixed strings, so the [1m] brackets
    # stay literal) to stay stable when a help-scraped id is present.
    local expected out probe
    expected="best
fable
fable[1m]
opus
opus[1m]
sonnet
sonnet[1m]
haiku
opusplan
opusplan[1m]
claude-fable-5-2
claude-fable-5-1
claude-fable-5
claude-opus-5-6
claude-opus-5-5
claude-opus-5
claude-opus-4-8
claude-sonnet-5-6
claude-sonnet-5-5
claude-sonnet-5
claude-haiku-5-5
claude-haiku-4-5-20251001"
    out="$(_claude_model_candidates "")"
    probe="$(grep -x -F -f <(printf '%s\n' "$expected") <<< "$out")"
    assert_equals "$expected" "$probe"
}

function test_model_family_versions_are_newest_first() {
    local out
    out="$(_claude_model_candidates "opus")"
    assert_equals "opus
opus[1m]
opusplan
opusplan[1m]
claude-opus-5-6
claude-opus-5-5
claude-opus-5
claude-opus-4-8
claude-opus-4-7
claude-opus-4-6
claude-opus-4-5-20251101" "$out"
}

function test_model_extended_context_alias_matches_escaped_stem() {
    # readline hands back the word as typed, so a partially typed bracket
    # arrives escaped; it must still match the literal alias.
    local out
    out="$(_claude_model_candidates 'opus\[1')"
    assert_equals "opus[1m]" "$out"
}

function test_model_extended_context_alias_is_escaped_for_insertion() {
    # Unescaped, "opus[1m]" would pathname-expand on the command line.
    local result
    result="$(simulate_completion "claude --model opus[1")"
    assert_equals 'opus\[1m\]' "$result"
}

function test_model_alias_partial_stem_expands() {
    local out
    out="$(_claude_model_candidates "h")"
    assert_equals "haiku" "$(grep -x 'haiku' <<< "$out")"
    assert_contains "claude-haiku-4-5-20251001" "$out"
}

function test_model_sonnet_alias_expands_including_bare_numbered() {
    # sonnet family has both claude-sonnet-5 and claude-sonnet-4-5-...
    local out
    out="$(_claude_model_candidates "sonnet")"
    assert_equals "sonnet" "$(grep -x 'sonnet' <<< "$out")"
    assert_contains "claude-sonnet-5" "$out"
    assert_contains "claude-sonnet-4-5-20250929" "$out"
}

function test_model_claude_prefix_offers_no_bare_alias() {
    local out
    out="$(_claude_model_candidates "claude-op")"
    assert_contains "claude-opus-4-8" "$out"
    assert_equals "" "$(grep -x 'opus' <<< "$out")"
}

function test_model_post_claude_fragment_matches() {
    local out
    out="$(_claude_model_candidates "opus-4-8")"
    assert_equals "claude-opus-4-8" "$(grep -x 'claude-opus-4-8' <<< "$out")"
}

function test_model_empty_stem_returns_full_set() {
    local out
    out="$(_claude_model_candidates "")"
    assert_equals "opus" "$(grep -x 'opus' <<< "$out")"
    assert_contains "claude-opus-4-8" "$out"
    assert_equals "sonnet" "$(grep -x 'sonnet' <<< "$out")"
}

function test_model_expansion_reaches_help_scraped_id() {
    # Populate the help cache, then reach the scraped id via its post-claude- stem.
    simulate_completion "claude --model " >/dev/null
    local out
    out="$(_claude_model_candidates "test")"
    assert_contains "claude-test-9-99" "$out"
}

function test_add_dir_completes_directories() {
    local result
    result="$(simulate_completion "claude --add-dir $COMP_DIR/")"
    assert_contains "subdir_one" "$result"
    assert_contains "subdir_two" "$result"
    assert_not_contains "file_alpha" "$result"
}

function test_debug_file_completes_files() {
    local result
    result="$(simulate_completion "claude --debug-file $COMP_DIR/")"
    assert_contains "file_alpha.txt" "$result"
    assert_contains "file_beta.log" "$result"
}

function test_plugin_dir_completes_directories() {
    local result
    result="$(simulate_completion "claude --plugin-dir $COMP_DIR/")"
    assert_contains "subdir_one" "$result"
    assert_contains "subdir_two" "$result"
    assert_not_contains "file_alpha" "$result"
}

# --- Optional-arg flag dispatch (--resume [value]) --------------------------
# "dash → flags, else arg": after an optional-arg flag, a current word starting
# with '-' offers flags/subcommands; empty or non-dash completes the argument.

function test_optional_flag_double_dash_falls_through_to_flags() {
    local result
    result="$(simulate_completion "claude --resume --")"
    assert_contains "--model" "$result"
    assert_contains "--print" "$result"
}

function test_optional_flag_single_dash_falls_through_to_flags() {
    local result
    result="$(simulate_completion "claude --resume -")"
    assert_contains "-p" "$result"
    assert_contains "--print" "$result"
}

function test_optional_flag_empty_word_completes_arg_not_flags() {
    # Empty current word → argument completion (here, the session list, which is
    # empty in this fixture), NOT flag fall-through.
    local result
    result="$(simulate_completion "claude --resume ")"
    assert_not_contains "--model" "$result"
}

function test_optional_flag_nondash_word_completes_arg_not_flags() {
    local result
    result="$(simulate_completion "claude --resume sess")"
    assert_not_contains "--model" "$result"
}

function test_required_flag_does_not_fall_through_on_dash() {
    # A required-arg flag keeps consuming its argument; '--' must NOT offer
    # other flags (model values simply don't match '--', so the result is empty).
    local result
    result="$(simulate_completion "claude --model --")"
    assert_not_contains "--print" "$result"
}
