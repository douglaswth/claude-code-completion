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

Arguments:
  prompt                         Your prompt

Options:
  --add-dir <directories...>     Additional directories
  -c, --continue                 Continue most recent conversation
  --model <model>                Model for session
  -p, --print                    Print response and exit
  -r, --resume [value]           Resume a conversation by session ID
  --from-pr [value]              Resume a session linked to a PR
  --mcp-debug                    [DEPRECATED. Use --debug instead] MCP debug
  -d, --debug [filter]           Enable debug mode (e.g.
                                 --debug=api,hooks)
  --tmux                         Create a tmux session (use
                                 --from-pr [n] to pick one, or
                                 --tmux=classic)
  -h, --help                     Display help
  -v, --version                  Output the version number

Commands:
  auth                           Manage authentication
  doctor                         Check the health of your Claude Code
                                 auto-updater. The workspace trust dialog is
                                 skipped for health checks.
                                 Only use this command in directories you
                                 trust.
  mcp                            Configure MCP servers
  plugin                         Manage plugins
HELP
        ;;
    "auth --help")
        cat << 'HELP'
Usage: claude auth [options] [command]

Options:
  -h, --help        Display help

Commands:
  login [options]   Sign in
  logout            Log out
  status [options]  Show authentication status
HELP
        ;;
    "mcp --help")
        cat << 'HELP'
Usage: claude mcp [options] [command]

Options:
  -h, --help                                     Display help

Commands:
  add [options] <name> <commandOrUrl> [args...]  Add an MCP server to Claude.

  Examples:
    # Add HTTP server:
    claude mcp add --transport http sentry https://mcp.sentry.dev/mcp
  get <name>                                     Get MCP server details. Some
                                                 servers are health-checked
                                                 only when approved.
  list                                           List MCP servers
  remove [options] <name>                        Remove an MCP server
HELP
        ;;
    "plugin --help")
        cat << 'HELP'
Usage: claude plugin [options] [command]

Options:
  -h, --help                           Display help

Commands:
  configure [options] <plugin>         Save a plugin's options with
                                       --values-stdin
  disable [options] [plugin]           Disable a plugin
  enable [options] <plugin>            Enable a plugin
  install|i [options] <plugin>         Install a plugin
  list [options]                       List installed plugins
  uninstall|remove [options] <plugin>  Uninstall a plugin
HELP
        ;;
esac
BODY
)"

    export PATH="$MOCK_BIN:$PATH"
    source_claude_bash
    _claude_build_cache
    CACHE_DIR="$(_claude_cache_dir)"
}

function tear_down_after_script() {
    rm -rf "$XDG_CACHE_HOME" "$MOCK_BIN"
}

function test_root_flags_file_exists() {
    assert_file_exists "$CACHE_DIR/_root_flags"
}

function test_root_flags_contains_model() {
    assert_file_contains "$CACHE_DIR/_root_flags" "--model"
}

function test_root_flags_contains_short_print() {
    assert_file_contains "$CACHE_DIR/_root_flags" "-p"
}

function test_root_subcommands_file_exists() {
    assert_file_exists "$CACHE_DIR/_root_subcommands"
}

function test_root_subcommands_contains_auth() {
    assert_file_contains "$CACHE_DIR/_root_subcommands" "auth"
}

function test_root_subcommands_contains_mcp() {
    assert_file_contains "$CACHE_DIR/_root_subcommands" "mcp"
}

function test_flags_with_args_file_exists() {
    assert_file_exists "$CACHE_DIR/_root_flags_with_args"
}

function test_flags_with_args_contains_model() {
    assert_file_contains "$CACHE_DIR/_root_flags_with_args" "--model"
}

function test_flags_with_args_excludes_continue() {
    assert_file_not_contains "$CACHE_DIR/_root_flags_with_args" "--continue"
}

function test_flags_with_args_includes_optional_arg_resume() {
    # An optional-arg flag still takes an argument, so it belongs here too.
    assert_file_contains "$CACHE_DIR/_root_flags_with_args" "--resume"
}

function test_flags_with_args_excludes_flag_whose_description_starts_with_bracket() {
    # --mcp-debug takes no argument; its description merely begins with
    # "[DEPRECATED…]". The single-space placeholder rule must not treat that
    # bracket as an argument.
    assert_file_not_contains "$CACHE_DIR/_root_flags_with_args" "--mcp-debug"
}

function test_optional_args_file_exists() {
    assert_file_exists "$CACHE_DIR/_root_flags_with_optional_args"
}

function test_optional_args_contains_resume_long_and_short() {
    assert_file_contains "$CACHE_DIR/_root_flags_with_optional_args" "--resume"
    assert_file_contains "$CACHE_DIR/_root_flags_with_optional_args" "-r"
}

function test_optional_args_contains_long_only_flag() {
    # A long-only optional-arg flag (no short form) exercises the elif branch.
    assert_file_contains "$CACHE_DIR/_root_flags_with_optional_args" "--from-pr"
}

function test_optional_args_excludes_required_arg_model() {
    assert_file_not_contains "$CACHE_DIR/_root_flags_with_optional_args" "--model"
}

function test_optional_args_excludes_bracket_description_flag() {
    assert_file_not_contains "$CACHE_DIR/_root_flags_with_optional_args" "--mcp-debug"
}

function test_flag_files_list_each_flag_once_despite_wrapped_descriptions() {
    # A wrapped description line that begins with a flag ("--debug=api,hooks)",
    # "--from-pr [n] to pick one, or", "--tmux=classic)") sits at the deep
    # description column. It is prose, not a second entry for that flag.
    local file
    for file in _root_flags _root_flags_with_args _root_flags_with_optional_args; do
        assert_empty "$(sort "$CACHE_DIR/$file" | uniq -d)"
    done
    assert_empty "$(cut -f1 "$CACHE_DIR/_root_flag_descriptions" | sort | uniq -d)"
}

function test_wrapped_description_lines_keep_the_real_entries() {
    assert_equals "--debug" "$(grep -x -- '--debug' "$CACHE_DIR/_root_flags")"
    assert_equals "--tmux" "$(grep -x -- '--tmux' "$CACHE_DIR/_root_flags")"
    assert_file_contains "$CACHE_DIR/_root_flags_with_optional_args" "--debug"
}

function test_flag_named_in_wrapped_command_description_is_not_a_flag() {
    # "configure ...  Save a plugin's options with\n  --values-stdin" names
    # configure's flag in prose; `claude plugin` itself has no --values-stdin.
    assert_file_not_contains "$CACHE_DIR/plugin_flags" "--values-stdin"
}

function test_root_subcommands_contains_doctor() {
    # A command with a wrapped, multi-line description is still a real command.
    assert_file_contains "$CACHE_DIR/_root_subcommands" "doctor"
}

function test_root_subcommands_excludes_wrapped_description_word() {
    # The deeply-indented continuation lines of doctor's description must not be
    # mistaken for subcommands (e.g. "Only use this command…").
    assert_file_not_contains "$CACHE_DIR/_root_subcommands" "Only"
}

function test_mcp_subcommands_file_exists() {
    assert_file_exists "$CACHE_DIR/mcp_subcommands"
}

function test_mcp_subcommands_contains_add() {
    assert_file_contains "$CACHE_DIR/mcp_subcommands" "add"
}

function test_mcp_subcommands_excludes_examples_label() {
    # An "Examples:" sub-heading embedded in a command description has no
    # description column and must not be parsed as a subcommand.
    assert_file_not_contains "$CACHE_DIR/mcp_subcommands" "Examples"
}

function test_mcp_subcommands_excludes_example_command_lines() {
    # Sample invocations inside an Examples block ("claude mcp add …") are
    # indented past the term column and must not be parsed as subcommands.
    assert_file_not_contains "$CACHE_DIR/mcp_subcommands" "claude"
}

function test_root_subcommand_descriptions_file_exists() {
    assert_file_exists "$CACHE_DIR/_root_subcommand_descriptions"
}

function test_root_subcommand_descriptions_contains_auth() {
    assert_file_contains "$CACHE_DIR/_root_subcommand_descriptions" $'auth\tManage authentication'
}

function test_subcommand_description_keeps_first_line_of_wrapped_text() {
    # doctor's description wraps over several lines; only the first line is
    # captured (continuation lines live at the deep help column).
    assert_file_contains "$CACHE_DIR/_root_subcommand_descriptions" $'doctor\tCheck the health of your Claude Code'
    assert_file_not_contains "$CACHE_DIR/_root_subcommand_descriptions" "auto-updater"
}

function test_mcp_subcommand_descriptions_skip_arg_placeholders() {
    # "add [options] <name> <commandOrUrl> [args...]  Add an MCP server to
    # Claude." — the description starts after the placeholder block.
    assert_file_contains "$CACHE_DIR/mcp_subcommand_descriptions" $'add\tAdd an MCP server to Claude.'
    assert_file_not_contains "$CACHE_DIR/mcp_subcommand_descriptions" "options"
}

function test_mcp_subcommand_descriptions_exclude_examples_block() {
    assert_file_not_contains "$CACHE_DIR/mcp_subcommand_descriptions" "Examples"
    assert_file_not_contains "$CACHE_DIR/mcp_subcommand_descriptions" "sentry"
}

function test_plugin_subcommand_descriptions_map_first_alias_name() {
    # "install|i [options] <plugin>  Install a plugin" — the description maps
    # to the first alias name, matching what the name parser extracts.
    assert_file_contains "$CACHE_DIR/plugin_subcommand_descriptions" $'install\tInstall a plugin'
}

function test_flag_parsers_keep_short_flags_that_echo_reads_as_options() {
    # `echo -n`, `echo -e` and `echo -E` take the flag as echo's own option and
    # never print it, which dropped -n (short for --name) from the cache.
    local required='  -n, --name <name>    Set a display name'
    local optional='  -e, --env [value]    Set a variable'
    assert_equals $'-n\n--name' "$(_claude_parse_flags <<< "$required")"
    assert_equals $'-n\n--name' "$(_claude_parse_flags_with_args <<< "$required")"
    assert_equals $'-e\n--env' "$(_claude_parse_flags_with_optional_args <<< "$optional")"
}

function test_candidate_without_description_keeps_a_flag_that_echo_reads_as_an_option() {
    local list
    list="$(mktemp)"
    printf '%s\n' -n > "$list"
    assert_equals "-n" "$(_claude_candidates_with_descriptions "$list" "-" /nonexistent)"
    rm -f "$list"
}

function test_flag_description_after_the_minimum_gap() {
    # The longest entry in a help page is only two spaces from its description.
    assert_equals $'-h\tDisplay help\n--help\tDisplay help' \
        "$(_claude_parse_flag_descriptions <<< '  -h, --help  Display help')"
    assert_equals $'--json\tOutput JSON' \
        "$(_claude_parse_flag_descriptions <<< '  --json  Output JSON')"
}
