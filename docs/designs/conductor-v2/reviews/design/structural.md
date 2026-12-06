# Structural Reviewer (Elephant-Goldfish)

Mode: REVIEW. Source of truth: `review/design.md` (design) and v1 code in `review/skill/` (v1). `repos/` not read.

## Findings

### 1. Blocker - `checking` and `merging` can never leave except by a result file
- **Where:** design transition table lines 251 and 254; deadline rule line 263.
- **Issue:** the only exit from `checking` is `check.json` present, and from `merging` only `merge.json` present. A check or merge pane that crashes, is killed, or is lost to sleep writes nothing, so the task waits forever, its dependents stay `todo`, and the job never ends. Line 263 promises "each state has one [deadline]" but only `spawned` has a deadline row. Every waiting state needs its own "deadline passed -> rework/failed" row with a defined class (v1 already knows these panes can die: `scripts/merge.ps1:39-41`).

### 2. Blocker - a `blocked` report can never be read
- **Where:** design lines 244 (parse only when the pane is gone) and 250 (blocked -> `waiting{question}`), vs `reference/worker.md:13` and the new rule at design line 607.
- **Issue:** worker.md tells a blocked/failed worker to stay open and wait. The transition table only parses the results file after the pane is gone. So the blocked question is invisible until the coder deadline kills the pane, and it is then recorded as `worker_died`. Either blocked workers must write results and exit, or the tick must read results while the pane is alive. Pick one and state it.

### 3. Blocker - the exact results/verdict path advance reads is never written down
- **Where:** design lines 244, 252, 334, 607, 323.
- **Issue:** workers write `.conductor/results/<name>.md`, reviewers `.conductor/results/rev-<id>.md`, both "in the worktree", while `-Chore` folders get "only the task file" (line 323). advance must read `.conductor/wt/<name>/.conductor/results/...` (v1 puts copies there: `scripts/spawn.ps1:105-108`), and chore folders have no results dir. The implementer has to guess three paths; one wrong guess turns every finished task into `worker_died`. State the full paths and say who creates the chore results folder.

### 4. Major - stale result files make r2 skip its check
- **Where:** design `rework` rows 256-257 and schema line 214-221.
- **Issue:** rework reuses the same worktree and `state/<name>/`, so the first attempt's `check.json`, `merge.json` and `rev-*.md` are still there. Nothing deletes them at spawn. r2 enters `checking` and reads the old exit code, so a failing check can be "passed" by the previous attempt's file. Add "delete this task's result files on every spawn" to the table.

### 5. Major - `merging` does not accept `busy`
- **Where:** design line 254 (accepted results) vs line 339 (merge writes `{result: busy}`), schema line 219 (`queued{merge-busy}`).
- **Issue:** the `reviewed` gate tries `merge.lock` and releases it before the merge pane starts (`merge.ps1` takes it itself, design line 71). Two tasks moving `reviewed`->`merging` in one pass, or anything taking the lock in that window, yields `busy`, which the `merging` row does not list. `merge-busy` exists in the schema but no row ever produces it. Define the busy result and its next state.

### 6. Major - review-void and second-reviewer need state the schema does not have
- **Where:** design line 252 vs schema line 217; also line 251 vs review rules lines 329-331.
- **Issue:** "worktree changed means the review is void ... or rework if that was the second" needs (a) the SHA captured when the reviewer was spawned and (b) a reviewer counter. `review: {name, tier, verdict}` has neither, and `approved_tip` is only set after a pass. Separately, a `size=small security=yes` task goes straight from `checking` to `reviewed` (line 251) although line 331 says security work always gets a fresh agy reviewer.

### 7. Major - `dropped` has no producer, and failed dependencies hang the job
- **Where:** design terminal row 260, schema line 214-221, `--Drop` kept at line 568; CUJ 3 line 122.
- **Issue:** `dropped` is a terminal state but no row or command sets it, so a failed task can only be cleared by Opus editing JSON by hand. CUJ 3 says dependents of a failed task "stay `todo`"; with job end requiring every task terminal (line 265), one failure keeps the clock alive forever and nothing named unblocks or drops the dependents.

### 8. Major - the user's branch and `_integration` worktree are never recorded or created
- **Where:** design merge steps lines 341-348, job.json line 183, Files table lines 178-193.
- **Issue:** merge needs "the user-branch" name and an existing `.conductor/wt/_integration` worktree. Neither is in job.json, the state schema, or the Files table, and nothing creates `_integration`. The first merge fails on a missing worktree, and after a resume the script cannot know which branch the job started on.

### 9. Major - spawning inside the tick breaks the 2-second promise and the task lock
- **Where:** design line 242 (`todo` spawns), NFR line 455, v1 `scripts/spawn.ps1:132-208`.
- **Issue:** `spawn.ps1` runs `herdr-app ls` and tiling polls, plus the agy/claude trust loop for up to 15 s (`spawn.ps1:191`). A first tick that spawns four coders takes about a minute while holding `<name>.lock`, and `ask.ps1` cannot take that lock (design line 359). Either spawning moves to its own pane via the intent record, or the 2-second NFR goes.

### 10. Major - the clock command has no script path, and `-All` has no way to end the clock
- **Where:** design line 614 (`-Command "advance.ps1 -Clock"`), line 274 (child `advance.ps1 -All`), line 265.
- **Issue:** v1 always invokes scripts with an absolute path (`SKILL.md:17-18`); `advance.ps1` is not on PATH, and a spawned shell command has no `$PSScriptRoot`. The clock pane exits immediately. Separately, the clock must "exit" when the job ends but the loop never inspects the `-All` child's exit code, so the handshake is undefined. This applies to every `sh-chk`/`sh-mrg` command too.

### 11. Major - quota reset time and repo-root lookup do not match what the tools return
- **Where:** design lines 309, 313-315, 380; v1 `herdr/conductor-status/main.js:22`, `scripts/spawn.ps1:79`.
- **Issue:** `waiting{quota}` needs `until: reset`, but the only `agy usage` parser in v1 reads the two percentages and no reset time. And `Get-RepoRoot` is specified as `git rev-parse --git-common-dir`, which returns `.git`, not the repo root v1 uses (`--show-toplevel`); the Linux/Windows callers need `Split-Path` or a different command. `state/quota.json` (line 309) is also missing from the Files table.

### 12. Nit - naming and table drift an implementer must re-decide
- **Where:** design 337 vs `scripts/merge.ps1:5`; design 290 vs 297, 302; design 54 vs 277.
- **Issue:** the doc calls `merge.ps1 -Task` while v1's mandatory parameter is `-Name` (and `check.ps1 -Task` too), so the rename and its callers need a decision. The roster `privacy` enum is `no-train|unknown|trains`, but the table adds "paid plan" and "user's plan". Non-Goals line 54 says the clock has "no logic", yet the clock loop does gap detection (line 277).

## Verdict

Not ready to build. First change: give every waiting state (`checking`, `reviewing`, `merging`, `queued`, `waiting{quota}`) a deadline exit row, and make `blocked` observable while the pane is alive. Without that, the table has reachable dead states and quiet failures.
