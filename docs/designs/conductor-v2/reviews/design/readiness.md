# Implementation Readiness Reviewer — Conductor v2 Design Review

1. **[Blocker] Incomplete transition table and missing state exits** (`review/design.md` L211–261)
   - `checking` (L251) and `merging` (L254) have no rows for pane-gone-without-result or deadline-passed; a crashed check/merge pane stalls forever.
   - `reviewing` (L252) has no row for missing/malformed verdict or deadline-passed, and tracks "if that was the second" void review without a counter in the state schema (L214–221) or a failure class.
   - `merging` (L254) omits `merge.json {result: busy}` (L339).
   - `rework` (L256–257) has no `waiting{quota}` exit, and consumes `attempt` on `rate_limited` (L246) — failing the task on attempt 2 instead of re-routing without climbing the ladder (`review/skill/reference/routing.md:55`).
   - **Guidance**: Add pane-gone, deadline-passed, `busy`, and `rework`-quota rows; separate rate-limit re-routes from `attempt` count; add `review_attempts` to schema.

2. **[Blocker] `waiting{question}` state loop and `ask.ps1` ownership conflict** (`review/design.md` L184, L250, L258, L356–363)
   - L184 says `advance` alone writes `<name>.json`, but `ask.ps1` (L359, L362) both writes and clears `waiting{question}`.
   - L250 moves an exited worker (`STATUS: blocked`) to `waiting{question}` with `prev_state = spawned`; when answered (L258), returning to `spawned` immediately re-reads the old `STATUS: blocked` file (L244) and loops. Also, `ask.ps1` running in a worktree must resolve the main repo root, not `.conductor/state` in the worktree.
   - **Guidance**: Define one mechanism (either `ask.ps1` signals `advance` or `blocked` workers respawn on answer) and route state writes through one owner.

3. **[Blocker] `spawn.ps1 -Review` and `<id>` naming conflict with v1 `spawn.ps1`** (`review/design.md` L209, L322, L333, L587; `review/skill/scripts/spawn.ps1:67-107`)
   - v1 `spawn.ps1:69-70` requires `.conductor/tasks/$Name.md`, and `spawn.ps1:82-92` creates `.conductor/wt/$base` from `$Name`. Without explicit overrides, `rev-<id>` fails missing `tasks/rev-<id>.md` or creates a fresh empty worktree instead of using `.conductor/wt/<task>`.
   - `<id>` is ambiguous: L166 writes `sh-chk-<id>`, `rev-<id>`, `sh-mrg-<id>`, while L209 says `sh-chk-<suffix>`. Using `<suffix>` collides when `code-auth` and `test-auth` both run.
   - **Guidance**: Specify `<id>` = `<name>` (adjusting suffix cap so `sh-chk-<name>` <= 32 chars) and specify `-Review <task>` skipping the task-file check and reusing `.conductor/wt/<task>`.

4. **[Blocker] Unspecified "worktree changed" check in `reviewing`** (`review/design.md` L252, L333–334)
   - Reviewers write `.conductor/results/rev-<id>.md` inside the worktree (`.conductor/` is excluded via `.git/info/exclude`). Design does not state whether "worktree changed" checks `git status --porcelain`, `HEAD` SHA, or both, nor whether stray reviewer edits are reverted before re-review or rework.
   - **Guidance**: Define the exact check (`git status --porcelain` + `HEAD` != `approved_tip` / pre-review tip) and revert stray changes on voided reviews.

5. **[Major] `Get-RepoRoot` uses `--git-common-dir`** (`review/design.md` L380; `review/skill/scripts/spawn.ps1:79-84`)
   - `git rev-parse --git-common-dir` returns `.git` (relative in main repo, `<root>/.git` in a worktree), not the repo root (`--show-toplevel` in v1 `spawn.ps1:79`).
   - **Guidance**: Define `Get-RepoRoot` as `(Split-Path (Invoke-Git rev-parse --path-format=absolute --git-common-dir) -Parent)` so it returns the main repo root even from inside a worktree.

6. **[Major] PowerShell 5.1 JSON and `Use-FileLock` API gaps** (`review/design.md` L214–221, L376–378)
   - PS 5.1 `ConvertTo-Json` defaults to `-Depth 2` (truncating nested state objects) and `ConvertFrom-Json` turns `"[]"` into `$null`; `Write-JsonAtomic` needs explicit `-Depth 10` and empty-array handling.
   - `Use-FileLock -Path -Try` does not specify whether it returns a `[IO.FileStream]` (requiring caller `.Dispose()` between tasks in `-All`) or takes a scriptblock.
   - **Guidance**: Specify `-Depth`, UTF-8 no-BOM encoding, and `Use-FileLock`'s exact signature.

7. **[Major] `merge.ps1` parameter mismatch and missing `_integration` / git error paths** (`review/design.md` L337–349, L562–570; `review/skill/scripts/merge.ps1:5`)
   - v1 `merge.ps1:5` takes `-Name`, whereas L337 specifies `-Task`; Slice 3 (L569) claims v1 compatibility.
   - L341–348 does not specify creating `.conductor/wt/_integration` on first run, where `<user-branch>` is stored (`job.json` L183 omits it), what happens if the user commits on `<user-branch>` during `merge.ps1` (making `--ff-only` fail without `user-edits`), or a timeout for the merge check.
   - **Guidance**: Keep `-Name` (or alias `-Task`), store `branch` in `job.json`, create `_integration` on demand, and map non-ff `--ff-only` failures to `tip_moved` or `rework`.

8. **[Major] `project.md` `check:` and task `# Check` syntax unspecified** (`review/design.md` L180, L208, L346, L558)
   - `check.ps1`, `merge.ps1`, and `advance.ps1 -Plan` must extract commands from `.conductor/project.md` and task `# Check`, but no format (inline `check: ...` vs heading + fenced code block) is defined.
   - **Guidance**: Define the exact markdown syntax for `project.md` `check:` and `# Check`.

9. **[Major] `hc ls` dead-pane detection and stub contract unspecified** (`review/design.md` L174, L244–246, L598; `review/skill/scripts/spawn.ps1:192-194`)
   - `spawn.ps1:193` checks `$g.state -ne 'live'` because exited panes can remain in `hc` until `hc rm`. Design says `advance.ps1` detects exits via `hc ls` (L174) without specifying whether "pane gone" means absent from `hc ls --json` or `state -ne 'live'` (and whether `advance.ps1` runs `hc rm`).
   - **Guidance**: Specify the `hc ls --json` condition for "pane gone" and cleanup responsibility.

10. **[Major] `setup.ps1` Linux paths and Windows-only blocks unspecified** (`review/design.md` L517–520; `review/skill/setup.ps1:13-66,150`)
    - `setup.ps1:150` already uses `$HOME/.config/herdr-app`; L519 mentions "herdr's Linux config path" without naming it, and lines 13–66 hardcode Windows `winget`, `.cmd` installers, `$env:LOCALAPPDATA`, and `Registry`.
    - **Guidance**: Name the Linux herdr config path and state which existing `setup.ps1` blocks are gated to Windows.

11. **[Major] `roster.ps1` / `routing.md` parsing, agy reset time, and breaker TTL unspecified** (`review/design.md` L193, L290–316, L527–538; `review/skill/herdr/conductor-status/main.js:22`)
    - `routing.md` is read by `roster.ps1` (L536) without a specified table/delimiter format; `roster.json` L295–302 omits `index` and `model` values for several tiers and uses `"ladder last rung"` instead of valid `roles`.
    - `main.js:22` only parses `Five Hour Limit Remaining` / `Weekly Limit Remaining`; L315 needs agy's reset time without specifying `agy usage` output format, and L193 omits circuit-breaker duration (`until`).
    - **Guidance**: Define `routing.md` table format (or move machine data to `roster.json`), `agy usage` reset-time fallback, and breaker TTL.

12. **[Nit] `advance.ps1 -Plan` glob matching, `kind`, and re-run behavior** (`review/design.md` L203–214, L248, L576)
    - Unspecified: how `# Files` globs are matched in L248, whether `kind: chore` is derived from `role=chore`, and whether `-Plan` refuses or merges when `state/` already exists.

Complete the transition table's missing exits (especially `checking`, `reviewing`, `merging`, `rate_limited`, and `waiting{question}`/`ask.ps1` ownership) before starting Slice 4/5.
