BeforeAll {
    . $PSScriptRoot/TestHelper.ps1
    Initialize-ClaudeTests
}

Describe 'Help parsing' {
    BeforeAll {
        $helpText = @'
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
  configure [options] <plugin>   Save a plugin's options with
                                 --values-stdin
  doctor                         Check the health of your Claude Code
                                 auto-updater. The workspace trust dialog is
                                 skipped for health checks.
                                 Only use this command in directories you
                                 trust.
  add [options] <name> <url>     Add an MCP server to Claude.

  Examples:
    # Add HTTP server:
    claude mcp add --transport http sentry https://mcp.sentry.dev/mcp
  mcp                            Configure MCP servers
  plugin                         Manage plugins
  update|upgrade [options]       Update Claude Code
'@
        $helpLines = $helpText -split "`n"
    }

    Context '_ClaudeParseFlags' {
        BeforeAll {
            $flags = @(_ClaudeParseFlags -HelpLines $helpLines)
        }

        It 'extracts long flags' {
            $flags | Should -Contain '--model'
            $flags | Should -Contain '--continue'
            $flags | Should -Contain '--print'
        }

        It 'keeps -n, which bash once dropped' {
            @(_ClaudeParseFlags -HelpLines @('  -n, --name <name>  Set a display name')) |
                Should -Be @('-n', '--name')
        }

        It 'extracts short flags' {
            $flags | Should -Contain '-c'
            $flags | Should -Contain '-p'
            $flags | Should -Contain '-r'
        }
    }

    Context '_ClaudeParseFlagsWithArgs' {
        BeforeAll {
            $flagsWithArgs = @(_ClaudeParseFlagsWithArgs -HelpLines $helpLines)
        }

        It 'includes flags that take values' {
            $flagsWithArgs | Should -Contain '--model'
            $flagsWithArgs | Should -Contain '--add-dir'
        }

        It 'excludes boolean flags' {
            $flagsWithArgs | Should -Not -Contain '--continue'
            $flagsWithArgs | Should -Not -Contain '--print'
        }

        It 'includes optional-arg flags (they still take an argument)' {
            $flagsWithArgs | Should -Contain '--resume'
            $flagsWithArgs | Should -Contain '-r'
        }

        It 'excludes a flag whose description merely starts with a bracket' {
            # --mcp-debug takes no argument; "[DEPRECATED…]" is its description.
            # The single-space placeholder rule must not treat it as an argument.
            $flagsWithArgs | Should -Not -Contain '--mcp-debug'
        }
    }

    Context '_ClaudeParseFlagsWithOptionalArgs' {
        BeforeAll {
            $optionalArgs = @(_ClaudeParseFlagsWithOptionalArgs -HelpLines $helpLines)
        }

        It 'includes [value] flags and their short forms' {
            $optionalArgs | Should -Contain '--resume'
            $optionalArgs | Should -Contain '-r'
        }

        It 'includes a long-only optional-arg flag (no short form)' {
            $optionalArgs | Should -Contain '--from-pr'
        }

        It 'excludes required <value> flags' {
            $optionalArgs | Should -Not -Contain '--model'
            $optionalArgs | Should -Not -Contain '--add-dir'
        }

        It 'excludes a flag whose description merely starts with a bracket' {
            $optionalArgs | Should -Not -Contain '--mcp-debug'
        }
    }

    Context '_ClaudeParseFlagDescriptions' {
        BeforeAll {
            $descriptions = @(_ClaudeParseFlagDescriptions -HelpLines $helpLines)
        }

        It 'extracts description for short+long flag pair' {
            $descriptions | Should -Contain "--continue`tContinue most recent conversation"
            $descriptions | Should -Contain "-c`tContinue most recent conversation"
        }

        It 'extracts description for long-only flag' {
            $descriptions | Should -Contain "--add-dir`tAdditional directories"
        }

        It 'extracts a description that follows the minimum two-space gap' {
            # The longest entry in a help page is only two spaces from its
            # description, as -h, --help is on a page with no other flags.
            @(_ClaudeParseFlagDescriptions -HelpLines @('  -h, --help  Display help')) |
                Should -Be @("-h`tDisplay help", "--help`tDisplay help")
            @(_ClaudeParseFlagDescriptions -HelpLines @('  --json  Output JSON')) |
                Should -Be @("--json`tOutput JSON")
        }

        It 'does not take an argument placeholder for the description' {
            @(_ClaudeParseFlagDescriptions -HelpLines @('  -n, --name <name>  Set a display name')) |
                Should -Be @("-n`tSet a display name", "--name`tSet a display name")
        }

        It 'does not include non-flag lines' {
            ($descriptions | Where-Object { $_ -like 'prompt*' }) | Should -BeNullOrEmpty
        }

        It 'strips trailing CR from descriptions when help has CRLF line endings' {
            # Regression: Git's autocrlf checks .ps1 files out with CRLF on
            # Windows runners. The here-string in BeforeAll then carries CRLF,
            # and `-split "`n"` leaves trailing `\r` that the regex's `(\S.+)`
            # capture greedily picks up. The parser must tolerate this.
            $crlfHelp = "  --crlf-flag                    Description with CRLF`r`n"
            $crlfLines = $crlfHelp -split "`n"
            $crlfDescriptions = @(_ClaudeParseFlagDescriptions -HelpLines $crlfLines)
            $crlfDescriptions | Should -Contain "--crlf-flag`tDescription with CRLF"
        }
    }

    Context 'wrapped description lines that begin with a flag' {
        # "--debug=api,hooks)", "--from-pr [n] to pick one, or" and
        # "--tmux=classic)" sit at the deep description column. They are prose,
        # not further entries for those flags.
        It 'lists each flag once in every flag parser' {
            @(_ClaudeParseFlags -HelpLines $helpLines | Group-Object | Where-Object Count -gt 1) |
                Should -BeNullOrEmpty
            @(_ClaudeParseFlagsWithArgs -HelpLines $helpLines | Group-Object | Where-Object Count -gt 1) |
                Should -BeNullOrEmpty
            @(_ClaudeParseFlagsWithOptionalArgs -HelpLines $helpLines | Group-Object | Where-Object Count -gt 1) |
                Should -BeNullOrEmpty
            @(_ClaudeParseFlagDescriptions -HelpLines $helpLines |
                ForEach-Object { ($_ -split "`t", 2)[0] } | Group-Object | Where-Object Count -gt 1) |
                Should -BeNullOrEmpty
        }

        It 'keeps the real entries' {
            $flags = @(_ClaudeParseFlags -HelpLines $helpLines)
            $flags | Should -Contain '--debug'
            $flags | Should -Contain '--tmux'
            @(_ClaudeParseFlagsWithOptionalArgs -HelpLines $helpLines) | Should -Contain '--debug'
        }

        It 'does not take a flag named in a wrapped command description' {
            # configure's description names its own --values-stdin; the command
            # whose help this is has no such flag.
            @(_ClaudeParseFlags -HelpLines $helpLines) | Should -Not -Contain '--values-stdin'
        }
    }

    Context '_ClaudeParseSubcommands' {
        BeforeAll {
            $subcommands = @(_ClaudeParseSubcommands -HelpLines $helpLines)
        }

        It 'extracts subcommand names' {
            $subcommands | Should -Contain 'auth'
            $subcommands | Should -Contain 'mcp'
            $subcommands | Should -Contain 'plugin'
        }

        It 'extracts a command with a wrapped, multi-line description' {
            $subcommands | Should -Contain 'doctor'
            $subcommands | Should -Contain 'add'
        }

        It 'does not include non-command text' {
            $subcommands | Should -Not -Contain 'prompt'
            $subcommands | Should -Not -Contain 'Options:'
        }

        It 'does not mistake wrapped description lines for subcommands' {
            # Continuation lines are indented to the deep help column, e.g.
            # "Only use this command in directories you trust."
            $subcommands | Should -Not -Contain 'Only'
        }

        It 'does not mistake an Examples sub-heading for a subcommand' {
            # "Examples:" has no description column, so it is not a command.
            $subcommands | Should -Not -Contain 'Examples'
        }

        It 'does not mistake example command lines for subcommands' {
            # Sample invocations ("claude mcp add …") are indented past the
            # term column.
            $subcommands | Should -Not -Contain 'claude'
        }
    }

    Context '_ClaudeParseSubcommandDescriptions' {
        BeforeAll {
            $subDescriptions = @(_ClaudeParseSubcommandDescriptions -HelpLines $helpLines)
        }

        It 'extracts a plain subcommand description' {
            $subDescriptions | Should -Contain "auth`tManage authentication"
        }

        It 'keeps only the first line of a wrapped description' {
            $subDescriptions | Should -Contain "doctor`tCheck the health of your Claude Code"
            ($subDescriptions | Where-Object { $_ -like '*auto-updater*' }) | Should -BeNullOrEmpty
        }

        It 'skips argument placeholders before the description' {
            $subDescriptions | Should -Contain "add`tAdd an MCP server to Claude."
        }

        It 'maps an aliased command description to the first alias name' {
            # "update|upgrade [options]  Update Claude Code" — matches what
            # the name parser extracts.
            $subDescriptions | Should -Contain "update`tUpdate Claude Code"
        }

        It 'does not emit entries for example or sub-heading lines' {
            ($subDescriptions | Where-Object { $_ -like 'Examples*' }) | Should -BeNullOrEmpty
            ($subDescriptions | Where-Object { $_ -like 'claude*' }) | Should -BeNullOrEmpty
        }

        It 'strips trailing CR from descriptions when help has CRLF line endings' {
            $crlfHelp = "Commands:`n  crlf-cmd                    Description with CRLF`r`n"
            $crlfLines = $crlfHelp -split "`n"
            $crlfDescriptions = @(_ClaudeParseSubcommandDescriptions -HelpLines $crlfLines)
            $crlfDescriptions | Should -Contain "crlf-cmd`tDescription with CRLF"
        }
    }
}
