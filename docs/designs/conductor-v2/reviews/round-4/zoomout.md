# Skeptical Architect (Zoom-Out Goldfish) — Conductor v2, Round 4 (BRAINSTORM)

Judged only from `concepts_brief.md`, `findings.md` and `review/skill/`. T1–T9 win over R1–R14 over A1–A13. The T-items answered "who ticks", not "who is born" or "who owns the spawner"; both walks stop there.

## 1. [Blocker] The walk has no birth step: nothing creates a task, spawns it, or starts a dependent task
**Cites:** T1 (every spawn from the clock), T2 (begins at `spawned`), R6 (plan.md drops Status), `SKILL.md:60-66` (task template).
**Risk:** Standard job: plan.md and the task files exist, and the walk stops. T2 starts at `spawned`; nothing says who writes the first state file, from what, or with which fields. `plan.md` keeps only goal/tasks/deps, the task template has no role or size, and the only component allowed to spawn (the clock) runs `advance.ps1 -All`, which acts only on tasks that already have a state file. Nothing turns a plan into `spawned`.
Dependent case: A merges, B becomes due, no transition spawns B, no exception fires, Opus is not woken — a two-task standard job stalls at "A merged" until a human resumes.
Large case: same stall, plus two reviewer records that nothing creates; T2 says `reviewers[]` gates `reviewed` but not who fills it.
**Alternative:** add the scheduler half to T2: job start reads plan.md and writes a state per ready task; each tick, `advance` spawns any task whose deps are merged. That is logic, so it belongs in `advance`; name `role`, `size`, `allowed_files` as the plan fields it reads. `SKILL.md:25` has Opus hand-edit a Status table; T2 deletes it, so it must replace the only spawn trigger v1 had.

## 2. [Blocker] T1's clock is the spawn parent of every worker, so closing or restarting it kills the wave
**Cites:** T1 (all spawns from the clock; resume restarts a clock whose heartbeat is ~2 min old), `SKILL.md:38` (workers are children of the terminal; closing the pane kills them), `scripts/spawn.ps1:127` (a shell pane closes when its command ends).
**Risk:** The clock is a herdr terminal, so every worker and reviewer it spawns dies with it. T1 then restarts a clock whose heartbeat is 2 minutes old. The heartbeat is written between ticks, while a combined check or integration merge runs inside a tick: a healthy clock doing a 3-minute check looks dead, and a laptop sleep looks the same. Resume then starts a second clock, or closes the first and kills reviewers mid-flight. A user closing the pipeline tab from the phone kills the job. In 5.1 one uncaught throw in `advance` ends the loop, the pane closes, and its children go too.
`sh-pipeline` appears nowhere in `review/skill/`: no tier, command, tab, cwd, or kill/restart rule. The linchpin has one bullet.
**Alternative:** start it as a named `sh-` worker running an interactive shell (`-NoExit`) with the loop as a child command that catches every tick's error, so a loop crash returns to a prompt and keeps the terminal (and children) alive. Resume must check `hc ls` for a live pipeline terminal before starting another. Restart the loop inside the same pane, never the pane; say in the design that closing the pane kills the wave.

## 3. [Major] Deadlines are wall-clock based, so sleep and quota waits break them in both directions
**Cites:** T2 (every state has a deadline; a hang → `rework` / `worker_died`), T7 (15-minute question timeout), T5 (reviews queued until agy refill, never failed), R9 (a coder waits ~30 min), T6 (private + agy 0% paused to reset).
**Risk:** After a 6-hour sleep, every in-flight task, question and hang deadline is instantly overdue; on wake the clock can declare every worker dead and respawn it while its frozen pane is still alive. Conversely, an intended 30-minute refill wait sits in a state whose deadline says it is a hang, so the deadline turns a queued review into rework and burns the quota it waited for. "Queued until refill" has no field and no state; `queued` is defined only for user edits.
**Alternative:** one `waiting: {on: refill|user_edits, until}` field that suspends the task's deadline, and a resume grace pass that re-stamps active deadlines and skips dead-worker detection for one tick. Then T2's rule becomes "every *active* state has a deadline".

## 4. [Major] T5's reviewer-test commit changes the tree T4 approved; the "read-only" worktree is not enforced
**Cites:** T5 (tests added as a separate commit on the task branch; allowed-files exempt), T4 (approval = base SHA + `patch-id`; guard asserts reviewed tree = merged tree), R7 (`spawn.ps1 -Review` opens the worktree read-only), `SKILL.md:87-88` (v1's reviewer reads results inside the worktree).
**Risk:** The reviewer passes patch P; `advance` then adds a test commit, so the merged tree is P+T while the approval names P. The guard either fires (rework for a passing task) or is loosened and the identity claim dies. Separately, git cannot make a worktree read-only for an agent, and the coder's results file is inside it (A8), so one accidental write also breaks approval.
**Alternative:** run the reviewer in a separate checkout of the task branch at the approved SHA (or `git archive`), keep its tests in `.conductor/state/<task>/tests/`, and have `check.ps1` run them from there without committing. If a test catches a real defect, it belongs in the rework task, not an after-approval commit. That removes both T4's exception and the read-only fiction.

## 5. [Major] A queued task re-runs the expensive path every 20 seconds
**Cites:** T2 (`queued` retried on every tick), T4 (refuses at step 5, after the combined check in `_integration`), R4.
**Risk:** T4's sequence runs the squash merge and the combined check (steps 1–4) before `git merge --ff-only` can refuse for user edits (step 5). The next tick resets `_int`, discards the verified commit and runs the full suite again — 180 times an hour on an overnight laptop — until the user commits. If they never do, the wave never finishes, the final summary never fires, and `queued` has no deadline or escalation.
**Alternative:** check `git status` for the task's allowed files before step 1; if dirty, queue without touching `_int`; when a verified `_int` commit exists, keep it and retry only the ff. One inbox line per wave, not per tick.

## 6. [Major] "Reserve quota before each wave" has no wave to reserve for
**Cites:** R9, T5 (reserve before each wave), T1 (the clock spawns one task when it is due), T2 (`wave_id` exists, no wave transition).
**Risk:** Nothing aggregates tasks into a wave before spawning; `wave_id` is only used for the one-message-per-finished-wave rule. So the reservation check has no moment to run, and "expected reviewers" is a guess that one rework invalidates. It either never runs or becomes another per-task guess.
**Alternative:** reserve per spawn for this task plus its required reviewers, using live `agy usage` (v1 already has it, `SKILL.md:49`); log actual spend in outcomes. Drop wave-level accounting in v2.0.

## 7. [Major] The target sections still describe R6, not T2/T5/T6
**Cites:** Goals → State (state list), Goals → Merging (no reviewer-test exemption), Key Decisions 4 ("as they stand after round 2", contains T1/T5).
**Risk:** Goals lists `spawned -> checked -> reviewed -> merged | rework | dropped`, with no `done`, `reviewing`, `queued`, `reviewers[]`, deadlines or `wave_id` — the schema T2 replaced. Goals → Merging says files outside the list fail, without T5's test exemption. Key Decisions 4 is mislabelled and omits T2/T6. A design doc written from the target sections reproduces the round-3 bugs.
**Alternative:** regenerate Goals and Key Decisions from T1–T9 before drafting; keep the history under a "superseded" heading instead of mixing it into the target.

## 8. [Major] The roster's privacy machinery guards a capability the data says does not exist
**Cites:** A2, R1, T6, Goals → Model list, `findings.md:13-14,43`.
**Risk:** Three rounds produced three privacy models (two levels, then three, then missing-means-true + consent) to let OpenRouter free models write code. The data says every `oc-*` tier in use is `training: true`, the rest score 4–14 or have no benchmark at 50 requests/day, and the documented API already carries benchmarks (`findings.md:13`); only privacy and retention need the undocumented website feed. So the fail-closed parser, consent file and three-level rule protect a code path that is empty today, while adding the main fail-open risk. For this audience the code engines are decided by what they already pay for (agy, Zen); "selection" mostly picks among chores.
**Alternative:** v2.0 sends every OpenRouter free model to chores and keeps a built-in code allow-list (`agy`, Zen after the policy check). Keep `Test-FreeModel` and `.conductor/private`; drop the website endpoints, per-model privacy parse, consent file and three-level wording from v2.0. Enrich in v2.1 only if a free code-eligible model appears. Also cut the shared circuit-breaker file (live `agy usage` + `openrouter-check.ps1` already answer it; a per-job breaker in state is enough) and the job tag as a rollback feature (a tag reverts nothing; document `git revert start..HEAD`, keep per-task revert).

## 9. [Major] "Each step usable alone" is false for steps 2, 3, 6 and 7
**Cites:** Key Decisions 2, T9 build-order fix, T7 (the `ask.ps1` timeout is enforced by the clock).
**Risk:** Step 2 (state files) does nothing while SKILL.md still reads plan.md's Status. Step 3 (integration merge) is only wired when merge.ps1 changes in step 7. Step 6's question timeout needs the clock from step 7, so until then a question has no 15-minute rule. Step 7 then lands the riskiest piece — advance, locks, deadlines, the clock, and the SKILL/merge cutover — as one switch, with no earlier step exercised by a real job.
**Alternative:** split step 7 into 7a (advance logic + transition table, invoked by hand or on each report; usable immediately) and 7b (the clock that ticks it). Ship `ask.ps1` with 7b since its timeout needs the tick. Move merge.ps1's integration path and advance-only guard to 7a. Then the pipeline is dogfooded before a 20-second daemon owns it.

## 10. [Nit] Undefined details that will surface in the first week
**Cites:** as listed.
- Opus closed: `herdr/conductor-status/main.js` keeps last-known values ("keep the last known values when a fresh session hasn't reported yet"), so `ask.ps1` can believe Opus is awake and send to a dead pane; the question waits out its timeout. [R3, T7]
- Window refill: below 10% the final summary goes to `inbox.jsonl`, and nothing wakes Opus when `resets_at` passes; the phone shows a finished job with no summary. [R3]
- "Worker gone" has no signal: v1 still calls `hc rm` after a pane exits (`scripts/merge.ps1:37` does `hc kill` then `hc rm`), so absence from `hc ls` cannot mean exit; which status strings count is unnamed. [T1]
- Dead workers: "last 30 screen lines" may be gone after `hc kill`/`hc rm`; `worker_died` then has no evidence. [A8, T2]
- Two reviewers share one `.conductor/state/<task>/review.md` and one tests dir in R7/T5; T2's `reviewers[]` does not define per-reviewer paths. [R7, T5]
- Two clocks: locks save state, but both can send the wave message and both own child trees; nothing identifies the real one. [T1, T3]

**Q2 checklist:** pane lifetime → 2; resume → 2; Opus closed → 10; laptop sleep → 3; two clocks → 10 (state) and 2 (children); PowerShell 5.1 → 2.

First change before the design doc: make spawn ownership one mechanism — `advance` births tasks from plan.md and spawns dependents, inside a pipeline pane that is never closed under live workers (restart the loop, not the pane), with resume checking `hc ls` before starting another.
