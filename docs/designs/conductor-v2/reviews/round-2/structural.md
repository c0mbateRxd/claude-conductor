# Structural Goldfish — Conductor v2, round 2

**Mode:** BRAINSTORM | **Lens:** coupling, state machines, long-term tech debt | **Scope:** `concepts_brief.md` A1–A13 and "Round 2 inputs"; `review/skill/`.

Round 1's structural complaints are mostly answered (A2 sourcing, A8 state file, A13 two paths). The failures below sit where two resolutions meet, and none of those joins is specified. Severity is about the revised concept, not the old one.

## Blocker

### 1. Blocker — A7's combined check has nowhere to run (A7, A8, `scripts/spawn.ps1:94-97`)
- **Problem:** A7 says "merge into a temporary integration branch … run the project check there", but a branch is not a working tree. If the check needs a new integration worktree, it has no `node_modules`/`.venv`: those are linked only into worker worktrees by `spawn.ps1:94-97`. If instead the squash lands in the user's tree, a failure leaves the branch dirty with no defined reset, and A7's own dirty-tree refusal blocks the next task.
- **Failure:** Python repo, worker passes `pytest` in its worktree, integration worktree runs `python -m pytest`, `.venv` missing, every task "fails" the combined check and the runner reworks forever.
- **Alternative:** one fixed `.conductor/wt/_integration`, created by the same helper that links dependencies, reset to `integration_head` before each task, `git reset --hard` on failure, deleted after the commit. Record `integration_head` in the state file (#4).

### 2. Blocker — the runner has no host and no lifetime (A10, A8, `SKILL.md:38`, Round 2 inputs "phone")
- **Problem:** "One PowerShell script that advances the green path" never says what process runs it or who restarts it. Workers are children of the Opus terminal (`SKILL.md:38`); a script started from that pane dies with it, and `hc send` to Opus goes nowhere if Claude exited. The phone/overnight fact makes this the normal case, not an edge case.
- **Failure:** user queues 6 tasks, closes the laptop; at 08:00 the state files say `reviewed`, no panic message exists, and a fresh Opus session has no rule that restarts the runner.
- **Alternative:** the runner is itself an `hc run --bg` terminal with a PID + heartbeat file; `resume` restarts it when the heartbeat is stale; it halts and holds state when the orchestrator address is dead. Decide this now, because every other state transition depends on it.

### 3. Blocker — the reviewer pool is empty for the majority user (A1, A2, Round 2 inputs)
- **Problem:** A2 makes Zen unconfirmed = chore-only, never code. A1 wants a reviewer from a different family than the coder. `routing.md:31-35` pins hard/standard coding to agy. So for a $20-plan user without a Zen key: the coder is agy, the only different-family reviewer is Claude — the scarcest resource A1 and A10 exist to protect. A1 never defines this cell.
- **Failure:** standard task, agy-high coder, review required; the runner either spawns Sonnet (burns the 5-hour window A10 just saved) or skips review silently; outcomes show `reviewed` either way.
- **Alternative:** define independence as "different model or provider instance", and when no second family exists fall back to agy at a different effort plus a mandatory adversarial test; log `review_family` in every outcome row so degeneration is visible instead of denied.

## Major

### 4. Major — A8's state machine has an `approved` state nobody writes and no failure edge (A8, A10, A7)
- **Problem:** `spawned -> checked -> reviewed -> approved(head,diff) -> merged|dropped` assumes Opus approves each diff. A10 moves the green path to the runner and wakes Opus only on exceptions, so the writer of `approved` and the reader of `approval` are both unspecified. There is also no `check_failed`/`integration_failed` state for A7's new combined check, and A8's own failure classes (`check_failed`) have no transition.
- **Failure:** review passes, integration check fails, attempts is not incremented, state stays `reviewed`; the runner sees nothing to do, resume classifies it as finished, and the task evaporates.
- **Alternative:** `spawned -> checked -> reviewed -> merged | rework | dropped`, with `approval` as a field (`who`, `head`, `diff`) written by the runner or Opus, and any check failure increments `attempts[]` with a failure class. Delete `approved` unless something writes it.

### 5. Major — A1's reviewer cannot reach the diff (A1, `scripts/spawn.ps1:67,82-83`, `SKILL.md:53-56`)
- **Problem:** A reviewer is a worker, but the current spawn contract only accepts names matching `^(code|test|dbg|web|sh|misc)-` and keys worktrees by task name. There is no reviewer category and no flag to open the coder's worktree, so a reviewer spawned by the existing rules gets a clean checkout at HEAD.
- **Failure:** `review-auth` is rejected as a bad name; `code-auth-r2` reuses the right worktree but is treated as a coder, overwrites the task, and can commit. The reviewer either sees no diff or becomes a rework.
- **Alternative:** one explicit mode, `spawn.ps1 -Review <task> -Family <x>`: no worktree creation, `-cwd` the task's worktree, results to `.conductor/results/<task>/review-<family>.md`, category derived rather than typed.

### 6. Major — A5 puts a main-repo path in a worktree worker's prompt (A5, `scripts/spawn.ps1:103-109`)
- **Problem:** A5 says spawn "names `.conductor/project.md` in each worker's start message". Project rules are never copied into the worktree — only the task file is (`spawn.ps1:104-107`) — and `.conductor/` is gitignored, so the worktree has no copy. Naming the main-repo file contradicts the guard comment at `spawn.ps1:103` ("every project path the worker sees must be inside its own folder").
- **Failure:** rules say "tests run with `uv run pytest`"; the worktree worker reads nothing (or edits the main copy), runs bare `pytest`, and the check fails for a reason no one can see.
- **Alternative:** copy `project.md` into `<worktree>/.conductor/` beside the task, and pass only in-folder paths. One copy step, same as the task file.

### 7. Major — A2's "last good snapshot" has no age, and the fallback table contradicts fail-closed (A2, Alternatives "hand-written model table")
- **Problem:** a dated cache with no maximum age is a silent stale-routing path. The fallback from the Alternatives section is a hand-written model table, which cannot carry `training` flags — so either it routes code to an unconfirmed model (breaks A2) or it is chore-only (no coder).
- **Failure:** laptop offline for a month; cache still says the old free window; the roster picks a dead model, spawns fail, circuit breakers mark the family dead for the day, and the user sees only "no coder".
- **Alternative:** the cache is the only fallback, valid for 24–48 h; past that, code tasks refuse to spawn with one named reason. Drop the hand-written table from the routing role (keep it only as setup docs).

### 8. Major — A4 covers runtime scripts, not the installer; the selftest cannot test OS branches (A4, Round 2 inputs #2, `setup.ps1:14-24,49-57,196-197`)
- **Problem:** `setup.ps1` is the most Windows-only file in the skill (winget, `.cmd` installers, `Program Files`, registry PATH, `powershell` self-test) and A4's fix list mentions only its registry edits. No Linux install path exists at all. "Selftest runs under 5.1 and 7" catches parse errors only: code inside `if ($IsWindows)` never executes on 5.1, and running two Windows hosts tests no Linux path.
- **Failure:** Linux user runs setup; `curl.exe`/`.cmd`/registry calls fail one by one, `Get-Browser` returns nothing, and the only tested path is Windows — the platform claim in Goals is untested in CI.
- **Alternative:** `setup.ps1` (shared) + per-OS install table or `setup-windows.ps1`/`setup.sh`; the selftest dot-sources `platform.ps1` and calls each wrapper, and a `-Parse` pass over every script runs under both hosts plus Linux `pwsh` in CI.

### 9. Major — four vocabularies where A13 promised one table (A1, A2, A13, `spawn.ps1:67,116-129`, `SKILL.md:53-56`)
- **Problem:** v2 now classifies the same worker by task-name category, tier, role and size, each owned by a different file. A3 removes model names from scripts but the tier table (`spawn.ps1:116-129`) and `routing.md:5-17` remain duplicate mappings, and A1 adds role on top.
- **Failure:** a new reviewer must be added in the engines file, the roster role table, the task-name regex and the tab rule; one miss means reviewers land in "support" or are rejected at spawn — the class of bug A3 was meant to end.
- **Alternative:** Opus picks one key (`role`); `tier` is a roster output, the category is derived from the role, and size stays the only pipeline input. `routing.md` lists roles only, no model names.

### 10. Major — A12's question timeout invents a state with no owner (A12, A10, `SKILL.md:78-80,93`)
- **Problem:** "questions become `blocked` if unanswered for a set time" overloads the existing `blocked` worker status and adds a task state that resume does not handle (resume covers live / gone-with-changes / gone-empty / todo). It is also redundant: A10 wakes Opus immediately on a question.
- **Failure:** Opus is out of quota for an hour; Q1 times out, the task is written `blocked`, the worker is still live; resume's first rule ("worker is live: wait") wins, so the row is never surfaced and the job stalls behind a silent state.
- **Alternative:** keep the worker live, store `pending_question: [Q1 …]` in the task state file, have the runner ping once and `status.ps1` (A12) show it. No new state, no timeout machinery.

### 11. Major — A11 versions the project, not the data (A11, A8)
- **Problem:** `.conductor/version` guards v1→v2 only. Neither `state/<task>.json` nor `outcomes.jsonl` rows carry a schema version, so the next field change makes `status.ps1`, the runner and the learning query misread old rows.
- **Failure:** v3 adds `reviewers[]`; the runner reads a v2 file, sees an empty list, and treats a reviewed task as unreviewed; the A9 threshold query silently counts rows it cannot interpret.
- **Alternative:** `schema: 1` in every state file and every outcome row; one reader that refuses or migrates on mismatch. Same cost as the project marker, covers every future upgrade.

## Nit

### 12. Nit — `chore` is both a path and a size (A13, Goals bullet 3)
- **Problem:** "Two paths, `chore` and `code`, with size (chore / small / standard / large)" makes `chore` a value of two different fields. Any state/outcome query must special-case it.
- **Alternative:** sizes are `small | standard | large` (D9's `trivial` renamed once); a chore simply has no size.

### 13. Nit — plan.md's Status table is a fourth status surface (A8, A12, `SKILL.md:25`, `herdr/conductor-status/main.js:57-78`)
- **Problem:** state files, `status.ps1`, the status-bar mod and a hand-edited Status table now all describe the same tasks; the hand-edited one is the only one that can lie.
- **Alternative:** `plan.md` holds goal/tasks/deps only; `status.ps1` renders from the state files and the status bar reads the same JSON.

**The single change I consider most important:** make the per-task state file the only status source and define its full transition set (including runner ownership and failure edges) before writing any of A7, A10 or A12 — those three resolutions each add an unowned state that the others cannot see.
