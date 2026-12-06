# Codebase Details Reviewer — Conductor v2 Design Review

1. **Blocker** — `# Transition table` (lines 240–260): Missing exits leave tasks stuck:
   - `todo` has no exit when *no* tier is eligible (e.g., private repo without agy, or no Zen consent) — only "out of quota" is handled.
   - `checking` and `reviewing` have no exit if the pane dies without writing `check.json` / verdict file, or if their deadlines (20m / 45m) pass.
   - `merging` has no row for `merge.json {result: busy}` (written by `merge.ps1`, line 339), nor for a dead `sh-mrg-<id>` pane or passed deadline.

2. **Blocker** — `# Transition table` (line 253) vs `# Merge` (line 339): `advance.ps1` tries and immediately releases `merge.lock` before spawning `sh-mrg-<id>`. If two tasks are `reviewed` in the same tick, both spawn `sh-mrg-*`, one writes `{result: busy}`, and `merging` has no `busy` transition.

3. **Blocker** — `# Transition table` (line 250) vs `review/skill/reference/worker.md:13`: `(parse) blocked` only fires when the pane is gone, so a `blocked` worker that stays open per `worker.md` is never parsed; if it exited, `waiting{question}`'s timeout later runs `hc send` on a dead pane.

4. **Major** — `# Transition table` (lines 246, 256–257) vs `review/skill/reference/routing.md:55`: `spawned` deadline `rate_limited` moves to `rework`, which consumes `attempt` (1→2) and marks the task `failed` on attempt 2 instead of re-routing without climbing the ladder.

5. **Major** — `# Merge` (line 337) vs `review/skill/scripts/merge.ps1:5`: Design specifies `merge.ps1 -Task`, but v1 uses `-Name`. Slice 3 (lines 562–570, "usable by hand with the v1 flow") omits this rename or a `-Name` alias.

6. **Major** — `# Slice 1` (line 508) vs `review/skill/scripts/spawn.ps1:98,109`: `spawn.ps1` uses Windows backslashes (`TrimEnd('\')`, `TrimStart('\')`, `'reference\worker.md'`), which breaks subdirectory worktrees and worker rule paths on Linux `pwsh`.

7. **Major** — `# Slice 5` (lines 614–618): `spawn.ps1 ... -Command "advance.ps1 -Clock"` runs in the project root where `advance.ps1` is not on PATH (needs the skill script path). Slice 5 `SKILL.md` also omits instructing Opus to create `.conductor/project.md` (used by `spawn.ps1` line 547 and `merge.ps1` line 346).

8. **Major** — `# Platform layer` (lines 375–380) vs `review/skill/scripts/spawn.ps1:84`:
   - `Invoke-Native` is specified to return only the exit code, but `spawn.ps1` and `merge.ps1` need stdout (`rev-parse`, `status --porcelain`, `rev-list`).
   - `Get-RepoRoot` omits `--path-format=absolute` on `git rev-parse --git-common-dir`, which returns relative `.git` in the main repo.

9. **Major** — `# Spawning and routing` (line 311), `# Task state` (line 217), `# Slice 2` (line 536): `roster.ps1` parses `routing.md`, but the exact table format/headers are unspecified. Also `review` in task state has no retry-count field for "if that was the second" (line 252).

10. **Nit** — `# Task state` (lines 224–230) & `# Transition table` (lines 248, 254): `out_of_scope` is listed as a failure class, yet `(parse) done` silently reverts out-of-scope edits instead; `tip_moved` triggers `rework` but is absent from the failure class list.

11. **Nit** — `# Slice 1` (line 519) vs `review/skill/setup.ps1:52,190,193,197`: `setup.ps1` hardcodes `powershell` four times; Slice 1 should note replacing those with `Get-PwshExe`.

Complete the missing transition table exits (`todo` no-eligible-tier, `checking`/`reviewing`/`merging` dead-pane/timeout, and `merging` `busy` or holding `merge.lock` across the spawn).
