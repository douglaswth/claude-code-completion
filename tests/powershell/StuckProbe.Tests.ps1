# Some Claude Code versions print a help page and then never exit: 2.1.283 and
# 2.1.300 do it for `claude remote-control --help` in any git repository. The
# cache build waits for every probe, so one of those blocked the TAB forever.
#
# A probe that has printed something and then gone quiet is stopped and its page
# used. A probe that has printed nothing is only slow, and is left alone: on a
# small machine that can take over a minute.
#
# `claude` is a real executable here because the rule needs a process to stop;
# a function mock (see TestHelper.ps1) has none. The shim is built as in
# TerminalIsolation.Tests.ps1.

Describe 'Help probes that never exit' {
    BeforeAll {
        . $PSScriptRoot/TestHelper.ps1
        Initialize-ClaudeTests

        # Windows PowerShell 5.1 has no $IsWindows, so fall back to the version.
        $script:OnWindows = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows
        $root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
        $script:Work = Join-Path $TestDrive "stuck-$([guid]::NewGuid())"
        $bin = Join-Path $script:Work 'bin'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $script:PidLog = Join-Path $script:Work 'stuck.pids'
        $env:CLAUDE_TEST_PID_LOG = $script:PidLog

        $impl = @'
switch (($args -join ' ')) {
    '--version' { '1.0.0 (Claude Code)'; break }
    '--help' {
        'Usage: claude [options] [command] [prompt]'
        ''
        'Options:'
        '  -h, --help        Display help'
        ''
        'Commands:'
        '  quick             Prints its page and exits'
        '  stuck             Prints its page and never exits'
        break
    }
    'slow --help' {
        Start-Sleep -Seconds 5
        '  --slow-flag       A flag'
        break
    }
    'silent --help' { break }
    'stuck --help' {
        Add-Content -Path $env:CLAUDE_TEST_PID_LOG -Value $PID
        'Options:'
        '  --stuck-flag      A flag'
        Start-Sleep -Seconds 60
        break
    }
    default {
        'Options:'
        '  --quick-flag      A flag'
        [Console]::Error.WriteLine('a warning')
    }
}
'@
        $implPath = Join-Path $bin 'claude-impl.ps1'
        Set-Content -Path $implPath -Value $impl
        $hostExe = (Get-Process -Id $PID).Path
        if ($script:OnWindows) {
            $script:Mock = Join-Path $bin 'claude.cmd'
            Set-Content -Path $script:Mock -NoNewline -Value (@(
                '@echo off'
                "`"$hostExe`" -NoProfile -ExecutionPolicy Bypass -File `"$implPath`" %*"
            ) -join "`r`n")
        } else {
            $script:Mock = Join-Path $bin 'claude'
            Set-Content -Path $script:Mock -NoNewline -Value (@(
                '#!/bin/sh'
                "exec `"$hostExe`" -NoProfile -File `"$implPath`" `"`$@`""
            ) -join "`n")
            & chmod 755 $script:Mock
        }

        function Get-StuckProcess {
            @(Get-Content $script:PidLog -ErrorAction SilentlyContinue |
                Where-Object { $_ } |
                ForEach-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
        }
    }

    AfterAll {
        Get-StuckProcess | Stop-Process -Force -ErrorAction SilentlyContinue
        $env:CLAUDE_TEST_PID_LOG = $null
    }

    It 'returns the page of a probe that exits, without its stderr' {
        $page = @(_ClaudeReadHelp -Exe $script:Mock -Words @('quick') -QuietSeconds 2)
        $page | Should -Be @('Options:', '  --quick-flag      A flag')
    }

    It 'returns nothing for a probe that prints nothing' {
        @(_ClaudeReadHelp -Exe $script:Mock -Words @('silent') -QuietSeconds 2) | Should -BeNullOrEmpty
    }

    It 'does not stop a probe that has printed nothing yet' {
        # It stays silent for longer than the quiet limit before printing.
        @(_ClaudeReadHelp -Exe $script:Mock -Words @('slow') -QuietSeconds 2) |
            Should -Be @('  --slow-flag       A flag')
    }

    It 'stops a stuck probe and returns the page it printed' {
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $page = @(_ClaudeReadHelp -Exe $script:Mock -Words @('stuck') -QuietSeconds 2)
        $timer.Elapsed.TotalSeconds | Should -BeLessThan 40
        $page | Should -Be @('Options:', '  --stuck-flag      A flag')
        Start-Sleep -Milliseconds 500
        Get-StuckProcess | Should -BeNullOrEmpty
    }

    It 'builds a complete cache around a stuck probe' {
        # In a child process, where no function mock left by another test file
        # shadows the executable.
        $builder = Join-Path $script:Work 'build.ps1'
        Set-Content -Path $builder -Value @(
            ". '$root/claude.ps1'"
            '$script:ClaudeProbeQuietSeconds = 2'
            '_ClaudeBuildCache'
        )
        $oldPath = $env:PATH
        $oldCache = $env:XDG_CACHE_HOME
        try {
            $env:XDG_CACHE_HOME = Join-Path $script:Work 'cache'
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$env:PATH"
            $child = Start-Process -FilePath $hostExe -NoNewWindow -PassThru `
                -ArgumentList @('-NoProfile', '-File', $builder) `
                -RedirectStandardOutput (Join-Path $script:Work 'out.log') `
                -RedirectStandardError (Join-Path $script:Work 'err.log')
            $finished = $child.WaitForExit(50000)
            if (-not $finished) { $child.Kill() }
            $finished | Should -BeTrue
            $cache = Get-ChildItem -Directory (Join-Path $env:XDG_CACHE_HOME 'claude-code-completion/powershell') |
                Select-Object -First 1
            Get-Content (Join-Path $cache.FullName 'stuck_flags') | Should -Contain '--stuck-flag'
            Get-Content (Join-Path $cache.FullName 'quick_flags') | Should -Contain '--quick-flag'
        } finally {
            $env:PATH = $oldPath
            $env:XDG_CACHE_HOME = $oldCache
        }
    }
}
