BeforeAll {
    . $PSScriptRoot/TestHelper.ps1
    Initialize-ClaudeTests

    New-MockClaude @{
        '--version' = '1.0.0 (Claude Code)'
        '--help' = @'
Usage: claude [options] [command] [prompt]

Options:
  --add-dir <directories...>     Additional directories
  --agents <json-or-file>        Custom agents
  -c, --continue                 Continue most recent conversation
  --debug-file <file>            Debug output file
  --effort <level>               Effort level (low, medium, high)
  --input-format <format>        Input format (choices: "text", "stream-json")
  --model <model>                Model for session (default: 'claude-test-9-99').
  --output-format <format>       Output format (choices: "text", "json", "stream-json")
  --permission-mode <mode>       Permission mode
  --plugin-dir <directory>       Plugin directory
  -p, --print                    Print response and exit
  -r, --resume [value]           Resume a conversation
  -h, --help                     Display help
  -v, --version                  Output the version number

Commands:
  auth                           Manage authentication
  mcp                            Configure MCP servers
'@
        'auth --help' = 'Usage: claude auth'
        'mcp --help' = 'Usage: claude mcp'
    }

    $env:XDG_CACHE_HOME = $TestDrive
}

AfterAll {
    $env:XDG_CACHE_HOME = $null
}

Describe 'Flag argument completion' {
    It 'completes model aliases' {
        $results = Get-CompletionText 'claude --model '
        $results | Should -Contain 'sonnet'
        $results | Should -Contain 'opus'
        $results | Should -Contain 'haiku'
    }

    It 'completes the bare fable alias' {
        $results = @(Get-CompletionText 'claude --model fabl')
        $results | Should -Contain 'fable'
    }

    It 'expands opus alias to its versioned models' {
        $r = @(_ClaudeModelCandidates -WordToComplete 'opus')
        $r | Should -Contain 'opus'
        $r | Should -Contain 'claude-opus-4-8'
        $r | Should -Contain 'claude-opus-5'
        $r | Should -Not -Contain 'claude-sonnet-5'
    }

    It 'returns candidates in canonical catalog order' {
        # Documented aliases first (each [1m] next to its base), then capability
        # tier descending (fable, opus, sonnet, haiku), newest version first per
        # tier. Probe a representative subset so help-scraped ids can't perturb it.
        $probe = @(
            'best', 'fable', 'fable[1m]', 'opus', 'opus[1m]', 'sonnet', 'sonnet[1m]',
            'haiku', 'opusplan', 'opusplan[1m]',
            'claude-fable-5-2', 'claude-fable-5-1', 'claude-fable-5',
            'claude-opus-5-6', 'claude-opus-5-5', 'claude-opus-5', 'claude-opus-4-8',
            'claude-sonnet-5-6', 'claude-sonnet-5-5', 'claude-sonnet-5',
            'claude-haiku-5-5', 'claude-haiku-4-5-20251001'
        )
        $r = @(_ClaudeModelCandidates -WordToComplete '')
        (($r | Where-Object { $probe -contains $_ }) -join ',') |
            Should -Be ($probe -join ',')
    }

    It 'orders a family newest-version-first' {
        $r = @(_ClaudeModelCandidates -WordToComplete 'opus')
        ($r -join ',') | Should -Be (@(
            'opus', 'opus[1m]', 'opusplan', 'opusplan[1m]',
            'claude-opus-5-6', 'claude-opus-5-5', 'claude-opus-5', 'claude-opus-4-8',
            'claude-opus-4-7', 'claude-opus-4-6', 'claude-opus-4-5-20251101'
        ) -join ',')
    }

    It 'matches an extended-context alias without treating [ as a wildcard' {
        # -like would throw WildcardPatternException on the pattern 'opus[1*'.
        $r = @(_ClaudeModelCandidates -WordToComplete 'opus[1')
        ($r -join ',') | Should -Be 'opus[1m]'
    }

    It 'expands a partial stem h to the haiku family' {
        $r = @(_ClaudeModelCandidates -WordToComplete 'h')
        $r | Should -Contain 'haiku'
        $r | Should -Contain 'claude-haiku-4-5-20251001'
    }

    It 'expands sonnet including the bare-numbered claude-sonnet-5' {
        $r = @(_ClaudeModelCandidates -WordToComplete 'sonnet')
        $r | Should -Contain 'sonnet'
        $r | Should -Contain 'claude-sonnet-5'
        $r | Should -Contain 'claude-sonnet-4-5-20250929'
    }

    It 'claude- prefix offers no bare alias' {
        $r = @(_ClaudeModelCandidates -WordToComplete 'claude-op')
        $r | Should -Contain 'claude-opus-4-8'
        $r | Should -Not -Contain 'opus'
    }

    It 'matches a post-claude fragment' {
        $r = @(_ClaudeModelCandidates -WordToComplete 'opus-4-8')
        $r | Should -Contain 'claude-opus-4-8'
    }

    It 'expansion reaches a help-scraped id via its stem' {
        Get-CompletionText 'claude --model ' | Out-Null
        $r = @(_ClaudeModelCandidates -WordToComplete 'test')
        $r | Should -Contain 'claude-test-9-99'
    }

    It 'completes permission mode choices' {
        $results = Get-CompletionText 'claude --permission-mode '
        $results | Should -Contain 'auto'
        $results | Should -Contain 'default'
        $results | Should -Contain 'manual'
        $results | Should -Contain 'plan'
    }

    It 'completes output format choices' {
        $results = Get-CompletionText 'claude --output-format '
        $results | Should -Contain 'text'
        $results | Should -Contain 'json'
        $results | Should -Contain 'stream-json'
    }

    It 'completes effort levels' {
        $results = Get-CompletionText 'claude --effort '
        $results | Should -Contain 'low'
        $results | Should -Contain 'medium'
        $results | Should -Contain 'high'
        $results | Should -Contain 'xhigh'
        $results | Should -Contain 'max'
    }

    It 'completes input format choices' {
        $results = Get-CompletionText 'claude --input-format '
        $results | Should -Contain 'text'
        $results | Should -Contain 'stream-json'
    }

    It 'extracts model IDs from help text without trailing punctuation' {
        $results = Get-CompletionText 'claude --model '
        $results | Should -Contain 'claude-test-9-99'
        $results | Should -Not -Contain "claude-test-9-99')."
    }

    It 'filters model completions by partial input' {
        $results = Get-CompletionText 'claude --model so'
        $results | Should -Contain 'sonnet'
        $results | Should -Not -Contain 'opus'
    }
}

Describe 'Flags with no recorded argument type' {
    # The recorded types cover bundled flags only. A flag that comes from
    # --help and has no case of its own is not among them.
    It 'offers files' {
        _ClaudeLookupArgType -Flag '--agents' -Scope '_root' | Should -BeNullOrEmpty

        $dir = Join-Path $TestDrive 'untyped'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Set-Content -Path (Join-Path $dir 'agents.json') -Value '{}'
        Push-Location $dir
        try {
            $results = @(Get-CompletionText 'claude --agents ag')
            $results.Count | Should -Be 1
            Split-Path -Leaf $results[0] | Should -Be 'agents.json'
        } finally {
            Pop-Location
        }
    }
}

Describe 'Optional-arg flag dispatch' {
    # "dash -> flags, else arg": after an optional-arg flag (--resume [value]),
    # a current word starting with '-' offers flags; empty or non-dash completes
    # the argument.

    It 'falls through to flags on a double-dash word' {
        $results = Get-CompletionText 'claude --resume --'
        $results | Should -Contain '--model'
        $results | Should -Contain '--print'
    }

    It 'falls through to flags on a single-dash word' {
        $results = Get-CompletionText 'claude --resume -'
        $results | Should -Contain '-p'
        $results | Should -Contain '--print'
    }

    It 'completes the argument (not flags) on an empty word' {
        $results = Get-CompletionText 'claude --resume '
        $results | Should -Not -Contain '--model'
    }

    It 'completes the argument (not flags) on a non-dash word' {
        $results = Get-CompletionText 'claude --resume sess'
        $results | Should -Not -Contain '--model'
    }

    It 'does not fall through for a required-arg flag on a dash word' {
        $results = Get-CompletionText 'claude --model --'
        $results | Should -Not -Contain '--print'
    }
}

Describe 'Filesystem flag completion' {
    BeforeAll {
        $script:CompDir = (Get-Item $TestDrive).FullName
        New-Item -ItemType Directory -Path (Join-Path $script:CompDir 'subdir_one') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:CompDir 'subdir_two') -Force | Out-Null
        New-Item -ItemType File -Path (Join-Path $script:CompDir 'file_alpha.txt') -Force | Out-Null
        New-Item -ItemType File -Path (Join-Path $script:CompDir 'file_beta.log') -Force | Out-Null
    }

    It 'add-dir completes directories only' {
        $results = Get-CompletionText "claude --add-dir $($script:CompDir)/"
        $results | Should -Contain (Join-Path $script:CompDir 'subdir_one')
        $results | Should -Contain (Join-Path $script:CompDir 'subdir_two')
        $results | Should -Not -Contain (Join-Path $script:CompDir 'file_alpha.txt')
    }

    It 'plugin-dir completes directories only' {
        $results = Get-CompletionText "claude --plugin-dir $($script:CompDir)/"
        $results | Should -Contain (Join-Path $script:CompDir 'subdir_one')
        $results | Should -Contain (Join-Path $script:CompDir 'subdir_two')
        $results | Should -Not -Contain (Join-Path $script:CompDir 'file_alpha.txt')
    }

    It 'debug-file completes files only' {
        $results = Get-CompletionText "claude --debug-file $($script:CompDir)/"
        $results | Should -Contain (Join-Path $script:CompDir 'file_alpha.txt')
        $results | Should -Contain (Join-Path $script:CompDir 'file_beta.log')
        $results | Should -Not -Contain (Join-Path $script:CompDir 'subdir_one')
    }
}
