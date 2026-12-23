# Nested Subcommand Completion — Arbitrary Depth

## Problem

Both completion scripts model the `claude` CLI as exactly two levels deep.

`_claude_build_cache` (`claude.bash`) iterated `_root_subcommands` and ran
`claude <subcmd> --help` for each. It never recursed, so
`claude plugin marketplace --help` was never parsed and no cache file listed
its commands. The resolver in `_claude` then matched at most two path
components into `subcmd` and `sub_subcmd`; with both filled
(`plugin` + `marketplace`) it routed to `_claude_complete_subcmd_arg`, whose
`case` had no `plugin/marketplace` arm, leaving `COMPREPLY` empty.

`claude.ps1` had the identical two-level structure
(`_ClaudeCompleteSubcmdArg`, and the `$subcmd`/`$subSubcmd` pair in
`_ClaudeComplete`), so this was a parity bug rather than a bash-only one.

Observed against CLI 2.1.275:

```
claude plugin <TAB>              -> details disable enable eval … marketplace …
claude plugin mark<TAB>          -> marketplace
claude plugin marketplace <TAB>  -> (empty)
```

A scan of the whole CLI found exactly two third-level command groups today:

| Path                 | Commands that could not be completed |
| -------------------- | ------------------------------------ |
| `plugin marketplace` | `add`, `help`, `list`, `remove`, `update` |
| `plugin eval`        | `init`                               |

## Decision

Walk the command tree to **arbitrary depth** rather than adding a third
hardcoded tier. The depth of the CLI is then a property of its `--help`
output, not of this code, so future nesting needs no change here.

### Cache build

A worklist processed one depth at a time:

1. Fan out `claude <path> --help` for every node at the current depth,
   **in parallel**, capturing raw help text only.
2. Wait for the level to finish.
3. Parse the captured text **serially in the parent**.
4. Collect the next depth from each `Commands:` section; repeat until a
   level contributes no nodes.

Parsing stays serial deliberately. PowerShell's `ForEach-Object -Parallel`
runs each iteration in a fresh runspace that does *not* inherit the script's
functions, so `_ClaudeParseSubcommands` does not exist inside the parallel
block. Restricting the parallel section to process invocation sidesteps that
entirely, and costs nothing: the `claude … --help` call is ~0.26s while the
parsing is pure string work.

Cache keys are the command path joined by `_` — `plugin_marketplace_flags`,
`plugin_marketplace_subcommands`. This is filename-safe because `claude`
command names use `-` as their word separator and never `_` (`auto-mode`,
`add-from-claude-desktop`, `reset-project-choices`). The atomic
build-into-staging-then-rename publish is unchanged.

### Pruning

Probing every node costs one process launch each, but a node's `--help` is the
only source for the flags *it* accepts, so almost every node has to be probed
whether or not it can be a command group. Only one class can be skipped:

- **`help`** - Commander's built-in help command is always a leaf, and its
  only flag is `--help` itself.

An earlier revision of this design also pruned any node whose term column
showed a required `<arg>`, on the reasoning that such a node cannot be a
command group. That was true and beside the point: it cannot have
*subcommands*, but it still has *flags*. Skipping the probe meant
`plugin_install_flags` was never written, so `claude plugin install -<TAB>`
offered nothing at all - a regression against the previous two-level
implementation, which at least fell back to the parent's flags. The flags it
should have been offering are real:

```
$ claude plugin install --help
  --accept-command <sha256>   Accept the marketplace-declared command
  --config <key=value>        Set a userConfig option
  --json                      Print one machine-readable result line
  --registry <url>            For a <package>@npm install
```

The guard test written to police that heuristic asserted only that pruning
never discarded a node with a `Commands:` section. It checked command groups,
which is what the rule was *about*, and never checked flags, which is what the
rule *cost* - a proxy standing in for the property that actually mattered.

Dropping the rule removes the heuristic, its guard test, and the term-column
parser that existed to feed it.

One rule stops the walk without skipping a probe: a node whose help page is
**identical to its parent's** keeps the page's flags, but gets no subcommands
and no deeper probes. The page is the parent's, so its `Commands:` section
says nothing about the node. This happens in two ways:

- `claude self-hosted-agent-proxy` prints one page for itself and for each of
  its subcommands, so `run` appeared to contain `run`, `download`, `status`,
  and `doctor` again.
- A CLI that predates a bundled hidden subcommand answers `--help` for that
  name with the root page, at any depth. Claude Code 2.1.300 does this for
  `self-hosted-agent-proxy`, and following it would probe every root command
  under every root command, down to the depth limit.

The whole page is compared, not just the list of names. A real group that
happens to list the same names as its parent still has a page of its own, so
it is kept.

### Parallelism per shell

| Shell                   | Mechanism                     |
| ----------------------- | ----------------------------- |
| bash                    | `&` + `wait`                  |
| PowerShell 7+           | `ForEach-Object -Parallel`    |
| Windows PowerShell 5.1  | serial fallback               |

**Parity intent: all three paths must produce byte-identical cache files.
Only wall time may differ.** Parallelism is an optimization of *when* the
help text is fetched, never of *what* is written.

5.1 is a supported target (`README.md`) and is exercised in CI
(`.github/workflows/test.yml` includes `os: windows-latest, shell: powershell`
alongside the `pwsh` matrix), so the fallback is verified rather than assumed.
It is selected with the `$PSVersionTable.PSVersion.Major -le 5` pattern
already used elsewhere in `claude.ps1`.

PowerShell falls back to serial for a second reason as well: a `-Parallel`
runspace inherits neither this script's functions nor the session's aliases,
so a `claude` that is not a plain external executable would resolve to
something else inside the block, or to nothing. `_ClaudeCanProbeInParallel`
therefore requires `Get-Command claude` to report `Application`. A shell
wrapper function around `claude` probes serially and still gets a correct
cache. This is also why the Pester suite never exercises the parallel path —
its mock is a function — so that path is verified by hand against the real
CLI instead.

`ForEach-Object -Parallel` is safe to *mention* in a file that 5.1 parses:
`-Parallel` is an ordinary `CommandParameterAst`, and PowerShell binds
parameter names at runtime, so an unexecuted branch naming a parameter that
exists in no version still parses with zero errors. What does break 5.1 at
parse time is PowerShell 7-only *syntax* in any branch, live or dead.
**`claude.ps1` therefore admits no `??`, `?:`, or `&&`/`||` pipeline chains.**

Encoding is a second, independent way to break 5.1 at parse time, and it cost
a CI round to find. 5.1 decodes a BOM-less `.ps1` as ANSI, so a UTF-8 em dash
(`E2 80 94`) arrives as cp1252 `â€”` - and `0x94` there is a smart closing
quote, which PowerShell honours as a string delimiter. A dash inside a string
literal ends the string mid-line and the rest of the file parses as nonsense.
`claude.ps1` is unaffected: its non-ASCII sits in comments, where a mangled
character is still a comment, and it has always parsed cleanly on 5.1. **The
rule is therefore about string literals, not the file as a whole** - a
`.ps1` that 5.1 must parse may not carry non-ASCII inside a string unless it
also carries a UTF-8 BOM, which a file with a `#!` shebang cannot. Neither this
nor the PowerShell 7 syntax rule is visible to a PowerShell 7 parse check; only
the 5.1 CI job catches them.

### How many probes run at once

One per core, up to 16. It was two per core until the build was measured on
four-core FreeBSD routers (AMD GX-412TC, 4 GB of memory, Claude Code 2.1.337),
where one probe takes about 40 seconds of CPU time and 360 MB:

| Probes at once | Time per probe | Lowest free memory |
| -------------- | -------------- | ------------------ |
| 1              | 35s            | 2095 MB            |
| 2              | 18.5s          | 1785 MB            |
| 4              | 11.3s          | 1140 MB            |
| 8              | 11.5s          | 84 MB              |

A full build on a two-core machine took the same time with two probes at once
as with four. Available memory is deliberately not checked: every system
reports it differently, and on a busy server the two obvious figures (free, or
free plus reclaimable) allowed two probes and eleven.

### Probes that never exit

Claude Code 2.1.283 and 2.1.300 print the page for `claude remote-control
--help` and then never exit when run in a git repository; both were still
running after 30 minutes. A build that waits for every probe never finishes.

A probe is stopped once it has **printed something and then added nothing for
5 seconds**, and the page it printed is used. There is no limit on a probe that
has printed nothing. A limit on total time cannot work: normal probes took up
to 92 seconds on the routers above, printing nothing until the end, then
exited within half a second of printing. So a probe that hangs without
printing anything still blocks the build. None has been seen.

- **bash** starts a background watcher per batch that checks each output file
  once a second. The build itself waits on the probes, so the checks add no
  delay.
- **PowerShell** starts `claude` as a process it controls and reads its output
  with a timeout. That needs an executable: when `claude` is a function or a
  `.ps1`, the probe runs as an ordinary command and is never stopped.

### Resolution

The resolver walks the words left to right, extending the current path while
each next non-flag word appears in that path's subcommand list, instead of
filling two fixed variables. Flag scope follows the same path, which fixes a
related defect for free: `claude plugin marketplace -<TAB>` previously offered
`plugin`'s flags and now offers `marketplace`'s.

### Positional arguments

`_claude_complete_subcmd_arg` is keyed on the full path
(`plugin/marketplace/remove`) rather than a two-part key; existing `mcp/get`
and `plugin/enable` arms are unaffected.

`_claude_marketplace_names` is added, mirroring `_claude_plugin_names`
(`claude plugin marketplace list --json`, parsed with `jq` and falling back to
`grep`/`sed`), and wired to `plugin/marketplace/remove` and
`plugin/marketplace/update`.

## Cache version

`_CLAUDE_CACHE_VERSION` 8 → 9. The key naming scheme changes, so caches built
by an older copy of the script must not be read by this one.

## Result

```
claude plugin marketplace <TAB>         -> add  help  list  remove  update
claude plugin marketplace remove <TAB>  -> claude-plugins-official
claude plugin eval <TAB>                -> init
```

### Build cost, measured

These figures are from the original design, which ran two probes per core.

Design-time estimate was that parallelism would drop the cold build from ~5s
to ~1-2s. The first measurement, on a two-core machine, said the opposite -
~0.9s *slower*. Both were wrong to generalise from, because the answer depends
on core count. A temporary `workflow_dispatch` benchmark measured it across CI
runners - `origin/main` against the branch, three interleaved repetitions each,
with the CLI version asserted unchanged either side of the timed section. The
harness was removed once it had answered the question; these are its numbers:

| Runner | Cores | Concurrency | Probe path | `origin/main` | This branch |
| ------ | ----- | ----------- | ---------- | ------------- | ----------- |
| ubuntu-latest, bash      | 4 | 8 | parallel | 2.93s | **2.83s** |
| macos-latest, bash       | 3 | 6 | parallel | 2.35s | **1.95s** |
| windows-latest, pwsh 7.6 | 4 | 8 | parallel | 4.19s | **4.26s** |
| windows-latest, PS 5.1   | 4 | 8 | serial   | 4.69s | **8.11s** |
| dev machine, bash        | 2 | 4 | parallel | ~5.1s | ~6.0s     |

**On every machine with more than two cores the new build is break-even or
faster**, despite probing 38 nodes where the old one probed 19. The two-core
development machine is the outlier: `claude --help` is a CPU-bound Node cold
start, so two cores cap the parallel gain at about 1.5x and the doubled probe
count outruns it.

Those figures predate the pruning change described above. Probing every node
except `help` raises the probe count from 36 to 55 and the two-core build from
~5.2s to ~8.1s, measured with a counting shim on the real CLI. That is the
price of having each node's own flags available; the alternative was a leaf
that offered nothing, or one that offered its parent's flags. The cost on
wider machines was not re-measured, the benchmark harness having been removed
once it had answered its original question.

### The parallel probe path earns its keep

The last two rows above are the same machine with the same four cores running
the same branch code, differing only in whether probes run in parallel:
**4.26s against 8.11s**, a 1.9x gain. On two cores the same comparison gave
only 1.2x, which had made the parallel path look barely worth its complexity.

The two PowerShell engines are not confounding that. On the *baseline* they
differ by 0.5s (4.19s against 4.69s, ~12%); on the branch they differ by 3.85s
(~90%). The engine accounts for a small fraction and the probe path for the
rest.

Windows PowerShell 5.1 therefore pays ~3.4s more than the old build, being the
one configuration with no parallel option. That is the cost of the feature on
5.1, once per CLI version.

### A zero core count is reachable

`NUMBER_OF_PROCESSORS` is an ordinary environment variable, and detection only
checks that a probe's output is digits, so `NUMBER_OF_PROCESSORS=0` yields a
core count of `0`. Unclamped that is not merely a bad number: the build loop's
`(( launched % concurrency == 0 ))` raises `division by 0` on every probe.

The guard therefore clamps the **core count** to at least 1 rather than
clamping the resulting concurrency. One check covers every probe, including
any added later, and covers a non-numeric value too (bash evaluates it as 0).
Clamping cores also makes a separate lower bound on concurrency redundant.

### A caveat on these timings

Claude Code's native installs update themselves, and the trigger is invoking
`claude` — which is exactly what a cache build does, 38 times. During this
work the CLI moved from 2.1.275 to 2.1.276 mid-session, set off by the probes
themselves. The table above is a single-version comparison (2.1.275, old and
new interleaved inside one four-minute window); re-running it on 2.1.276 gave
5.1s old against 6.0s new, the same conclusion.

The documentation records no way to switch the updater off in user scope —
`autoUpdatesChannel: "stable"` only changes channel, and
`requiredMaximumVersion` is managed-settings-only. So any future measurement
has to *settle* it instead: install, invoke `claude` once to let a pending
update land, then assert the version is identical before and after the timed
section.
