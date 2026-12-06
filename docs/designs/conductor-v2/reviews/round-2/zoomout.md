# Contrarian YAGNI Brainstormer (Zoom-Out Goldfish) — Round 2 Critique

### 1. [Blocker] Different-family review (Round 2 #3, A1) deadlocks with fail-closed privacy (A2) and no-`agy` setups
- **Problem:** Round 2 #3 requires every `standard` (1) and `large` (1 + security) reviewer to come from a *different* family than the coder, while Round 2 inputs require a working `Zen + OpenRouter` setup for users without `agy`. Yet A2 blocks sending code to any model without confirmed `training: false`, `findings.md` line 43 shows all current OpenRouter `oc-*` models have `training: true` (and score 4–14 at 50 req/day), and A2 marks Zen unconfirmed until checked.
- **Failure scenario:** If a non-`agy` user (or an `agy` user whose 5h quota hits 0%) runs a `standard` task on Zen, the runner cannot pick Zen (same family) or OpenRouter (`training: true` / 50 req/day). It either stalls with no eligible reviewer or falls back to `claude-haiku`/`sonnet`, draining the $20 Claude plan. Even with `agy`, `routing.md` line 31 pins hard code to `agy-xhigh` (index 54), forcing weaker Zen (27–35) to do security review on harder code.
- **Alternative:** Drop the hard cross-family rule when fewer than two privacy-compliant free families exist. Allow fresh-context same-family review (or script checks + Opus `ponytail-review` on `large`/security only), and enforce privacy with a binary `.conductor/private` switch rather than filtering `oc-*` models that can't review code anyway.

### 2. [Blocker] The PowerShell 5.1 runner (A10, Round 2 #1) rebuilds an orchestrator inside an unmonitored script
- **Problem:** Calling A10 "one small PowerShell script" hides real complexity: advancing the green path across parallel worktrees means writing a `hc` event loop, concurrent state transitions (A8), dead-worker screen scraping and rate-limit parsing, risk classification, cross-family reviewer dispatch, 1-round rework spawning, question batching/timeouts (A12), and integration merges (A7)—all in Windows PowerShell 5.1 (Round 2 #2).
- **Failure scenario:** During an overnight unattended run watched from a phone (Round 2 inputs), two workers finish together or `runner.ps1` hits a PS 5.1 single-item-array/JSON bug and exits. A8 only captures dead *workers*, not a dead runner, so nobody wakes Opus and the job sits silently frozen.
- **Alternative:** Keep Opus as the event loop via zero-token `hc send` wakeups (`review/skill/SKILL.md` line 78), and cut Opus turns by putting check + optional single-reviewer wait + squashed integration merge + `outcomes.jsonl` append into one synchronous `accept.ps1 -Name <task>` script called once per finished task.

### 3. [Major] Unattended phone runs (Round 2 inputs, A12) miss Opus 5h exhaustion, `[Q1]` stalls, and batch rollback
- **Problem:** Round 2 centers on long unattended runs on the $20 Claude plan, yet A8/A10/A12 only handle free-worker failures—not Opus hitting its 5h cap, unattended `[Q1]` blocking, or rolling back multiple auto-merged `small` tasks (0 reviewers per Round 2 #3).
- **Failure scenario:** On task 4 of 8, a blocking finding wakes Opus and hits the $20 plan's 5h limit; Opus stops replying while `runner.ps1` keeps sending `hc send` or stalls waiting. Meanwhile `merge.ps1 -Rollback <task>` (A7) conflicts if 3 later tasks already merged on top of it.
- **Alternative:** Tag `HEAD` once at run start (`conductor/start-<run>`) for one-step batch rollback; park unanswered `[Q1]` tasks as `blocked` after a timeout without halting independent lanes; and pause wakeup retries when `claude-status.json` (`review/skill/herdr/conductor-status/main.js` line 32) shows 0% 5h left.

### 4. [Major] A8's `approved(head, diff)` invalidates parallel reviews; A7's interface check is unenforceable
- **Problem:** A8 marks an approval stale whenever `HEAD` or the diff changes. In parallel work, merging Task 1 advances `HEAD`, immediately invalidating Task 2's already-passed review. Meanwhile A7's pre-spawn "check that they don't share an interface" has no script/tool definition, and `git merge --squash --no-commit` mutates the main working tree before checks pass.
- **Failure scenario:** Three parallel workers finish and pass review against `C0`. Task 1 merges (`C1`), making Tasks 2 and 3 stale and wasting `agy` quota re-reviewing untouched diffs.
- **Alternative:** Pin review approval to `(worktree_HEAD, diff_hash)`, run A7's combined project check in a temporary integration worktree/branch before updating the user's branch, and drop the unenforceable "shared interface" pre-check.

### 5. [Major] 4-endpoint scraper and 8–10 sample learning loop (A2, A9) over-engineer a 2-engine pool
- **Problem:** Round 2 establishes that most users have `agy` for 18 months plus `Zen`, while OpenRouter free models score 4–14 (50 req/day, `training: true` per `findings.md` line 43). Building a 4-endpoint OpenRouter scraper, endpoint latency/uptime prober, chore-to-coder trust ladder, and per-`(model, role)` 8–10 sample re-ranker (A2, A9) builds heavy plumbing for ~2 usable code engines—and chore-only OpenRouter models cannot be promoted to code under A2 anyway.
- **Failure scenario:** An undocumented OpenRouter frontend change breaks enrichment, or preview models expire before any `(model, role)` cell reaches 10 clean samples.
- **Alternative:** Query only `/api/v1/models` and `opencode models opencode` to fill a 4-role map (`chore`, `coder`, `strong`, `vision`) with daily 429/hang circuit breakers, and keep `outcomes.jsonl` as a log for human review instead of auto-ranking.

### 6. [Major] Dual `egm`/contrarian plan paths (Round 2 #3) and `docs.json` geometry tiling (A4) add needless code
- **Problem:** Running a 7-worker `egm` swarm whenever `agy` 5h quota >50% spends ~7x `agy` quota right before a `large` build whose complex work is pinned to `agy-xhigh` (`routing.md` line 31), and forces two plan-review flows. For pane placement (A4), `review/skill/scripts/spawn.ps1` lines 179–185 already have a working untiled fallback (`hc label` + `tab.rename`), making the `docs.json` geometry tiler (lines 16–36, 143–178) unnecessary.
- **Failure scenario:** A `large` run starts at 55% `agy`, burns quota on 7 `egm` panes, drops under 25%, and throttles the actual implementation (`routing.md` line 60).
- **Alternative:** Always run 1 contrarian worker (plus 1 YAGNI/security pass if `large`) on plans, and delete `docs.json` / `window.json` tiling in favor of the existing `hc label` fallback.

### 7. [Nit] PS 5.1 compatibility tax across an 8-step rewrite (Round 2 #2, Key Decisions step 2)
- **Problem:** Scaling from ~285 lines of v1 PowerShell to 8 new script modules while supporting both Windows PS 5.1 and Linux `pwsh` 7 forces `platform.ps1` polyfills and dual-runtime selftests (`conductor-status/main.js` line 49 also hardcodes `powershell`).
- **Failure scenario:** Windows-only PS 5.1 quirks (UTF-8 BOMs, `Join-Path` 2-arg limit, single-element array unwrapping) slip past `pwsh` 7 development into unattended runs.
- **Alternative:** Either cut scope as above so PS 5.1 surface stays tiny, or install `pwsh` 7 via `winget` in `setup.ps1` (already used for Git) and target `pwsh` 7 everywhere.

Most important single change: Drop the `runner.ps1` background orchestrator (A10) and hard cross-family reviewer rule (Round 2 #3) in favor of keeping Opus on zero-token `hc send` wakeups with one synchronous `accept.ps1` gate per finished task.
