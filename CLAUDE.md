# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Shell completion for the `claude` CLI (Claude Code). Provides bash and PowerShell tab-completion.

## Architecture

Two single-file completion scripts (`claude.bash` and `claude.ps1`) sharing the same design:
- Dynamic help parsing — extracts flags and subcommands from `claude --help` at completion time
- Arbitrary command nesting — the tree is walked one depth at a time until a level has no `Commands:` section, so nesting depth is a property of the CLI rather than of these scripts
- Version-based caching per CLI version; old versions are cleaned up automatically
- Smart completions for flag arguments (models, permission modes, session IDs with message previews, etc.)
- MCP server and plugin name completion for relevant subcommands

Bash-specific: optional `jq` dependency for session JSONL parsing, with grep/sed fallback. PowerShell-specific: rich tooltips on completions, built-in JSON parsing via `ConvertFrom-Json`.

## Testing

Tests use mock `claude` commands to avoid requiring a real installation.

Verify as much as possible locally before reporting work done: run every suite whose toolchain is available (bash via bashunit, PowerShell via Pester). Whether a toolchain is installed varies by environment — check before concluding it's missing rather than assuming and skipping the suite. Rely on CI as the fallback for suites that genuinely can't run in the current environment, not as a substitute for running the ones that can.

### Bash

Tests use [bashunit](https://bashunit.com/) in `tests/bash/`:

```bash
# Run all tests (installs bashunit into lib/ if needed)
./tests/bash/run-tests.sh

# Run with coverage
./tests/bash/run-tests.sh --coverage
```

The runner uses `lib/bashunit` exclusively and ignores any `bashunit` on `PATH`: a global copy used to take precedence, which is how a checkout ended up running a different version from CI and reporting different coverage for identical code. It checks for a newer release at most once a day, staging the download so a failure leaves the working copy intact.

Shared test infrastructure lives in `tests/bash/bootstrap.bash`.

### PowerShell

Tests use [Pester](https://pester.dev/) v5+ in `tests/powershell/`:

```bash
# Run all tests
./tests/powershell/Invoke-Tests.ps1

# Run with coverage
./tests/powershell/Invoke-Tests.ps1 -Coverage
```

Shared test infrastructure lives in `tests/powershell/TestHelper.ps1`.

`TestHelper.ps1`'s `New-MockClaude` installs `claude` as an in-process *function*, which is fast but is not a `CommandType` of `Application`. Any code gated on that — `_ClaudeCanProbeInParallel`, and so the whole `-Parallel` probe branch — is therefore unreachable from a function-mocked test. Tests that need to reach it build a real on-disk mock instead: a `.cmd` on Windows (a `.ps1` will not do, as PowerShell resolves it as `ExternalScript`) and an extensionless script elsewhere. `VersionCache.Tests.ps1` and `TerminalIsolation.Tests.ps1` both do this; prefer an executable mock whenever what is under test depends on `claude` being a real process.

### Coverage Review

After adding or changing tests in **either** shell, run coverage for **both** shells and walk through each uncovered area one at a time with the user. Before the first area, say how many there are in total across both shells, and number each one as you present it ("Area 3 of 9"). If the total changes, say so and why. For each area, show the uncovered line(s) marked with `✗` in context of the surrounding source code, explain why it's uncovered, and categorize it:

- **False negative** — coverage instrumentation artifact (e.g., `done < file` redirects, string contents passed to other programs, file-scope declarations)
- **Worth testing** — real uncovered logic that should have a test; add to a todo list
- **Skip** — trivial or defensive code not worth the test complexity

Wait for the user's input on each area before moving to the next.

### Prerequisites

- [bashunit](https://bashunit.com/installation) (for bash tests)
- [Pester](https://pester.dev/docs/introduction/installation) v5+ (for PowerShell tests)

## Documentation

When making changes that affect usage, testing, or installation instructions, update both `CLAUDE.md` and `README.md` to keep them in sync.

## Pull Requests

After opening or pushing to a PR, **watch CI to completion** — don't report a PR as done while checks are still running. Poll the run (e.g. `gh pr checks <branch> --watch`, or `gh run watch`) until every check finishes, then report the result. If a check fails, investigate the logs before declaring success. This applies whenever you propose committing/pushing/PR-ing: the offer implicitly includes seeing CI go green.

## Releases

Releases are cut by creating a GitHub release with a SemVer tag (e.g., `gh release create 1.0.1 --generate-notes`); GitHub creates the tag at the target commit if it doesn't exist. The `.github/workflows/release.yml` workflow then auto-attaches `claude.bash` and `claude.ps1` to the release.

Tags use bare SemVer with no `v` prefix (e.g., `1.0.0`, not `v1.0.0`). The first release was cut as `v1.0.0`, but GitHub's tag immutability setting locked the tag before the release workflow could attach assets. Deleting `v1.0.0` did not free the name for reuse, so `1.0.0` was cut as the workaround — and all subsequent tags must match.

## Design Documents

Design documents and implementation plans live in `docs/plans/`. **Start a feature branch before writing them** — the plan, the code it describes, and the corresponding tests all land via the same branch (and PR, if applicable). Plans should not be committed directly to `main`.

Existing design documents:

- `docs/plans/2026-03-02-bash-completion-design.md` — design decisions and rationale
- `docs/plans/2026-07-20-resume-completion-ordering.md` — `--resume` completion: filter by prefix before capping to 10
- `docs/plans/2026-07-27-model-completion-ordering.md` — `--model` completion: canonical catalog order, and the `nosort` that makes bash honor it
- `docs/plans/2026-09-17-nested-subcommand-completion.md` — walking the command tree to arbitrary depth: cache key scheme, the probe-pruning heuristic and its guard test, and measured build cost
