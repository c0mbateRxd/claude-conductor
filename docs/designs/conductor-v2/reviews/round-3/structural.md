# Structural Goldfish — Conductor v2, round 3 (BRAINSTORM)

**Scope:** R1–R14, "Goals vs. Non-Goals", "Key Decisions & Staging"; `review/skill/` cited by path:line. **Dimension for all findings:** long-term tech debt and maintainability — coupling, state, crash paths. R1/R2 aim at the right problems; the failures sit where R2's execution model meets R1 and R3–R9, and none of those joins is defined.

## Blocker

### 1. Blocker — advance.ps1 runs in the exiting worker's pane, so it cannot spawn a reviewer or find the state (R2, R6, R7; `scripts/spawn.ps1:98-109,141`)
- **Debt:** R2 step 2 makes the worker's own last act run the transition, including "spawn the reviewer". That shell carries the worker's `HC_TERMINAL_ID` (spawn.ps1:109), so the reviewer's start message names the dying worker as orchestrator and it reports to a dead address. The worker's cwd is `$workDir`, which spawn.ps1:98-99 can set to a subfolder of the worktree, while `.conductor/state/` exists only in the main repo and the worktree's `.conductor/` holds a task/results copy (spawn.ps1:104-108). `advance.ps1 -Task <me>` has no repo/state parameter.
- **Failure:** the reviewer spawns and reports to nobody, or advance writes a second state file inside the worktree and A8's split brain returns.
- **Requirement:** take `-Repo` (or resolve `git rev-parse --git-common-dir`), and record one pipeline orchestrator address at job start; workers issue transitions, but a spawn is made for that address, not for `$HC_TERMINAL_ID`.

### 2. Blocker — `reviewed` is written before a review exists, and a large task can merge after one of its two reviewers (R2, R6, R7; Goals:393)
- **Debt:** R6:289 has `spawned -> checked -> reviewed -> merged` and `attempts[]` only for the coder; there is no reviewer record (address, verdict, pending count) and no `reviewing` state. R2 spawns the reviewer, writes `reviewed`, exits; a reviewer that crashes before running advance leaves a fully "reviewed" task. Goals:393 requires 1 + security for large, but R2 step 2 spawns "the reviewer" singular and R7:306 puts both verdicts in one `.conductor/state/<task>/review.md`.
- **Failure:** the security verdict overwrites the code verdict or never gates; a crashed review merges unreviewed code and the outcome row records a review that did not happen.
- **Requirement:** `reviewers[]` (role, family, effort, address, verdict, status), a guard requiring every required reviewer to pass, one verdict file per reviewer, and a transition from a dead review to `rework`.

### 3. Blocker — one lock does not make four steps idempotent or crash-safe (R2, R6; Goals:392 "a merge lock serializes it")
- **Debt:** the lock is named for merges but the race is the whole read-decide-write: two workers finishing together both read `spawned`, both run the check, both spawn reviewers (double agy), both append outcomes. Goals:392 says the lock serializes "it" (the step); R2:253 serializes merges — two scopes. No stale-lock rule exists for a crash or closed laptop mid-merge. A crash between moving the squashed commit onto the user's branch and writing `merge_sha` makes the re-run duplicate the commit. Two PowerShell 5.1 `Add-Content` calls to `outcomes.jsonl` are not atomic.
- **Failure:** duplicate reviewer quota spend, a permanent lock freezing every later task with no message, duplicate commits.
- **Requirement:** one lock held across read-decide-write (per task at minimum), re-read after acquiring; lock file holds owner + time with stale takeover; each side effect writes an intent record first; outcomes append under the same lock.

### 4. Blocker — R3 and R9 need a timer, and R2 deleted the only process that could be one (R2, R3, R9; `reference/worker.md:13`)
- **Debt:** R3:264 says a question times out and "the worker proceeds on its default"; R9:327 says a coder waits ~30 min for an engine refill. Both need a live process to wake the worker or advance. R2:256 says "nothing runs between steps". A worker that asks a question sends `blocked` and, per worker.md:13, stays open and waits; it never runs advance, so the `pending_question` field is never seen by anything that can time it out.
- **Failure:** Q1 at 02:00, Opus out of quota, the task waits until morning — the exact case R3 was written for.
- **Requirement:** choose one host and say so: the worker's own question step sleeps with a timeout and then proceeds, or a scheduler launches `advance.ps1 -All` (which R2's non-goal currently forbids). Update worker.md and R2 together.

## Major

### 5. Major — the old Opus merge path is left in place, so two writers merge the same task (R2; `SKILL.md:78,85-95`, `scripts/merge.ps1:26`)
- **Debt:** R2 changes worker.md's done step and adds advance.ps1, but never says SKILL.md §5–6 change; they still tell Opus to read every `done` report, run the check and call `merge.ps1`. That call does not take the new lock, so the race the lock exists to stop is live between Opus and advance, and the report arrives before advance runs.
- **Failure:** Opus merges manually while advance merges — double commit, or `merge.ps1` deletes the worktree advance is still checking.
- **Requirement:** delete per-report review/merge from SKILL.md; make the done report advisory and the state file the trigger; make `merge.ps1` refuse unless called with advance's lock token.

### 6. Major — R5's rebase invalidates the approval R5 was written to preserve (R5, R4)
- **Debt:** approval pins the worktree HEAD. When the base moves, R5:284 rebases and promises "no new model review", but a rebase rewrites the worktree HEAD, which by R5:283's own rule makes the approval stale. R5 does not say where the rebase happens: in the worker worktree (approval dies, and the reviewer never saw the rebased tree) or only in integration (the merged tree is not the approved one). "Diff hash" has no base and no context normalization, so a context-only rebase can stale it.
- **Failure:** every task 2–5 pays a re-review after task 1 merges, or unreviewed rebased code merges while the state says approved.
- **Requirement:** approval = base SHA + patch identity (`git patch-id` or normalized diff), not HEAD; state the rebase location and assert the reviewed tree equals the merged tree.

### 7. Major — R4's queue is not representable, is never retried, and its landing step violates git (R4, R6)
- **Debt:** R4:273 queues a task when the user's files are dirty and says "that isn't a gate". R6 has no `queued` field or state; nothing runs between steps, so after the user commits, no process retries the merge, and dependents of that task wait forever. R4:273 also says the squashed commit is "moved onto the user's branch"; if that branch is checked out in the main repo, git refuses to check it out in the integration worktree, so the exact command (`merge --ff-only` / `update-ref` from the main worktree) must be named.
- **Failure:** a dirty file at 09:00 leaves three tasks in `reviewed` and the job "done" with nothing merged.
- **Requirement:** `queued: {reason, files}` plus a retry at the start or end of every advance; name the git command sequence; `status.ps1` lists queued tasks.

### 8. Major — schema 1 lacks every field advance.ps1 consumes (R6, Goals:381-386 vs R1:237, R3:264)
- **Debt:** advance must choose the reviewer policy from `size`, find the repo and allowed files, decide a "wave" for its one-per-wave message, and read reviewer records. R6/Goals list only states, coder `attempts[]`, approval, merge SHA. No `size`, `repo`, `allowed_files`, `wave`, `reviewers[]`, `queued`, `base_sha`. R1's required `review_family`/`review_trigger` and R3's `pending_question` are also absent from the schema R6 calls authoritative. Each gap becomes prose parsing or a plan.md read, which R6:299 forbids.
- **Failure:** "one message per finished wave" cannot be implemented — nothing defines or records a wave, so six tasks finishing produce six wake-ups or none.
- **Requirement:** freeze schema 1 with every input advance needs plus the R1/R3 fields; selftest round-trips a plain, a two-reviewer, a queued and a rework example.

### 9. Major — R1's fallback doubles agy per task and weakens the independence it claims (R1, R9; `scripts/spawn.ps1:107`)
- **Debt:** agy (54) vs Zen (35) is 19 points, outside R1's ~10, so an agy coder gets an agy reviewer by default: same engine, same account, same blind spots. A standard task becomes 2–3 agy runs (coder, reviewer, rework), which R9:328's "enough agy quota for every worker in the wave" must reserve for or the wave is refused. R7's reviewer opens the worktree, which contains the coder's `.conductor/results/` report (spawn.ps1:107), so the "fresh, independent" reviewer reads the coder's narrative before the diff.
- **Failure:** a 6-worker wave reserves 12+ agy runs and is refused, or reviews run out mid-wave; `review_family: same` is logged but nothing acts on it.
- **Requirement:** reserve reviewer quota in R9's wave check; require the same-engine reviewer to run at equal or higher effort; give reviewers the task + diff only, excluding `.conductor/results/`.

### 10. Major — R1 leaves two persona cells with no engine and no transition (R1, Round 2 inputs:21-22)
- **Debt:** if Zen is `training: true`, a no-agy user has only OpenRouter (`training: true`, never code), so no coder exists; R1's answer is to withdraw the README promise, but the Round 2 inputs require a working weaker setup for that audience. In a `.conductor/private` project with no agy, unknown Zen is barred, Claude is "never a silent fallback reviewer", and same-engine means agy — so no reviewer exists and advance has no next step. One setup-time consent also cannot cover a provider that becomes unknown months later.
- **Failure:** a private + no-agy standard task sits in `checked` forever; the no-agy user upgrades and finds the documented setup does not exist.
- **Requirement:** decide both cells explicitly before build step 1 ("use X", or "refuse with this exact message"), and make unknown-model consent name the provider and re-ask when the roster adds one.

### 11. Major — "nothing can die silently" covers exit, not hang; Opus's absence has no durable path (R2, R3; `SKILL.md:80,83`, `herdr/conductor-status/main.js:32-38`)
- **Debt:** herdr notifies Opus on blocked/error/exit (SKILL.md:80), and free models also hang without exiting (SKILL.md:83); a hung advance (no check timeout) in a worker pane produces no event. R3:265's inbox trigger is `claude-status.json` below ~10%, but that file is written by Claude's status line and keeps last-known values (main.js:35); stale values can either wake a dead address or suppress wake-ups after the window refills.
- **Failure:** a hung pytest leaves the job frozen with no message; a closed laptop means every wake-up is lost until resume.
- **Requirement:** every advance attempt gets a deadline; exceptions always append to `inbox.jsonl` first (hc send is best-effort); treat a dead orchestrator address as the inbox case, not only low quota.

## Nit

### 12. Nit — R2's new done step fails in a Linux worker's bash (R2; `reference/worker.md:10-12`)
worker.md says `hc kill` "works in any shell" but "run advance.ps1" does not. Give the `pwsh -File` and Windows forms, or one wrapper both shells accept.

### 13. Nit — R7 says the reviewer opens the worktree "read-only" and then writes tests there (R7:306-307, R4:276)
Pick one: a separate writable tests path, or drop the write. As written, the reviewer's test files are outside R4's allowed-files list and can fail the task with no owner.

**The single change I consider most important:** replace R2's four-line description with one transition table — state, writer, guard, side effect — that owns `reviewers[]`, deadlines, the queue and the lock, and take every spawn and merge out of the worker's own pane. Without it R2, R3, R5, R6 and R9 contradict each other at implementation time.
