# Naive Reader Brainstormer (Comprehension Goldfish), round 4

Mode: BRAINSTORM. I read `concepts_brief.md` end to end (T1–T9 over R/A), plus the persona, `decisions.md`, `findings.md` and current `review/skill/` code. Dimension for every finding below: UX & Developer Ergonomics — a user watching from a phone cannot see hidden state, so anything undefined becomes a silent stall. I do not repeat the egm/ranking/engines deferrals, question defaults or PS 5.1 JSON fixes: those are resolved. The clock pane is new in round 3 and none of its failures are resolved there.

## 1. End-to-end walk (standard and large)

1. **Severity: Blocker | Cites: T1, T2, Key Decisions 2.7**
   Friction: nothing says who writes the first `.conductor/state/<task>.json`, sets `wave_id`, or spawns the first coder. `advance.ps1 -All` reads state and `hc ls`; with no state file no tick does anything, and a pre-clock manual spawn reports to Opus, not the pipeline address.
   Requirement: one line naming the job-start step that creates state from `plan.md` and spawns the first wave from the clock pane.

2. **Severity: Major | Cites: T2, Goals vs Non-Goals (State)**
   Friction: T2 lists `done`, `reviewing`, `queued` and chore `closed`; the Goals section lists only `spawned -> checked -> reviewed -> merged | rework | dropped`. A reader cannot tell which enum to code.
   Requirement: make one enum authoritative in the design doc and delete the other.

3. **Severity: Major | Cites: T4, T5**
   Friction: T5 adds reviewer tests as a separate commit on the task branch after review; T4 pins approval to base SHA + `git patch-id` and asserts the reviewed tree is the merged tree. That commit changes the patch-id, so the approved tree never passes the guard.
   Requirement: state whether reviewer tests sit outside approval or are added before the approval snapshot.

4. **Severity: Major | Cites: T5, R7, R8**
   Friction: a reviewer opens the worktree read-only (R7) but its tests go to `.conductor/state/<task>/tests/` (T5), while state lives in the main repo (R8) and R7 still names `.conductor/tests/`. The reviewer's working folder, and how `check.ps1` reaches those tests, are undefined.
   Requirement: name one physical path and show `check.ps1` running it against the read-only worktree.

5. **Severity: Major | Cites: T2, T1, T8**
   Friction: T2 defines passes and a dead-reviewer retry but no transition or owner for a blocking finding; T1/T8 say Opus is woken for it. Does the task wait in `reviewing`, move to `rework`, or both — and who writes it — is unstated.
   Requirement: add the finding-to-state transition and the inbox wake to the transition table.

6. **Severity: Major | Cites: T5, T6, Round 2 inputs #2**
   Friction: a large task needs a fresh agy security reviewer (T5), Claude is never a silent substitute, and agy at 0% only "queues until refill." A user with no agy at all has no refill: the large task queues forever, breaking the "whatever agents they have" promise.
   Requirement: define a permanent-no-agy outcome for large work (decline at brainstorm, or name an allowed alternative) and say it in onboarding.

7. **Severity: Nit | Cites: T2, R2, R3, R9**
   Friction: "wave" and `wave_id` drive summaries, quota reserves and finding batches but are never defined — no start, no end, no owner.
   Requirement: one sentence defining a wave and who closes it.

## 2. T1's clock pane

8. **Severity: Blocker | Cites: T1, SKILL.md:38**
   Friction: the clock is "started by Opus at job start" with no statement that it is detached from Opus's pane. `SKILL.md:38` says closing a parent pane kills its children. On the phone workflow, closing Opus kills the clock and every worker, yet no rule says who owns an orphan clock.
   Requirement: state the clock's parent explicitly and how it survives Opus closing.

9. **Severity: Blocker | Cites: T1, T3**
   Friction: resume restarts the clock when its heartbeat is older than ~2 min. Laptop sleep suspends rather than kills the loop; on wake the heartbeat is stale, so resume starts a second clock beside a live one. Idempotence plus intent records do not say how a tick tells a live in-progress spawn from a crashed one — the second clock can undo or duplicate it.
   Requirement: a single-writer rule (lease or live-pane check) and a defined recovery for in-progress intents.

10. **Severity: Major | Cites: T1, R2, T2, T7, SKILL.md:27**
    Friction: R2's "herdr notifies Opus of worker exit" is never promised for the clock. A crashed or closed clock stops deadlines, question timeouts and refill waits (T2/T7/R9) silently; resume is an Opus command or a new session finding `plan.md` (`SKILL.md:27`), so nobody restarts it from a phone.
    Requirement: define an external detector and alert for clock death, or drop the alert claim.

11. **Severity: Blocker | Cites: T1, spawn.ps1:127, A4, R12, Goals (Platform)**
    Friction: the only shell launch path uses `powershell` (`spawn.ps1:127`), and the tiling block above it reads herdr internal files (`spawn.ps1:143,165`) and calls `herdr-app` (`spawn.ps1:132`). Nothing says the clock uses platform.ps1's `pwsh` wrapper, so on Linux the job's heart cannot start.
    Requirement: show the clock spawn command with platform.ps1 resolving the shell, or remove Linux from v2.0.

12. **Severity: Major | Cites: T1, R10, spawn.ps1:152, spawn.ps1:159**
    Friction: every spawn now comes from the clock pane and goes through spawn.ps1, which focuses panes to tile; R10's preferred path is "never focus panes" because focus takes over the phone view. Which path ships is unstated.
    Requirement: say how clock-parent spawns place panes without stealing focus.

13. **Severity: Nit | Cites: T9, Goals (Platform), T3**
    Friction: the self-test checks platform helpers and syntax, not `advance.ps1 -All` under 5.1 with two overlapping ticks and `[IO.FileStream]` locks — the exact loop v2.0 depends on.
    Requirement: one self-test case that runs two concurrent `-All` ticks under both shells.

## 3. Scope against the target users

14. **Severity: Major | Cites: Key Decisions 2.8, Goals (Platform)**
    Friction: Linux adds a second shell, a CI matrix, link/permission branches, an unverified `hc` and a whole build step for an audience the brief itself says is Windows-first.
    Requirement: defer Linux to v2.1; keep platform.ps1 from day one so no Windows-only call spreads.

15. **Severity: Major | Cites: Goals (Model list), Key Decisions 2.5, R9, T6**
    Friction: the roster subsystem (scraper, 48 h cache, three privacy levels, consent file, shared breakers, per-wave quota reserve, role-change lines) is the largest surface outside the pipeline; for the common agy + Zen user a small built-in flag table and quota check gives the same behaviour.
    Requirement: ship a static built-in roster in v2.0 and defer the scraper/consent/breakers; keep privacy fail-closed.

Keep egm, ranking and custom engines deferred (already in v2.1), and keep the unattended clock and security review — those are the core value and a trust boundary, not scope to cut.

## 4. Build order

16. **Severity: Major | Cites: T8, Key Decisions 2.3**
    Friction: step 3 delivers integration merge, but T8 makes merge.ps1 refuse unless `advance.ps1` calls it holding the merge lock — and advance is step 7. Step 3 cannot be used alone.
    Requirement: build advance's lock contract in step 3, or allow a manual merge until step 7.

17. **Severity: Major | Cites: T7, Key Decisions 2.6**
    Friction: step 6 ships `ask.ps1`, but the 15-minute timeout is enforced by the step-7 clock. Alone, a blocked worker waits forever.
    Requirement: move the clock into step 6, or state that questions are unusable until step 7.

18. **Severity: Nit | Cites: Key Decisions 1, 2.1, 2.8**
    Friction: the step-1 self-test needs pwsh 7 on Windows, but the install section is step 8; the "before any code" checks (Zen policy, `hc` on Linux, herdr placement) are unnumbered though they gate steps 5 and 8.
    Requirement: make them step 0 and move the install section with the self-test.

Most important single change: define the clock pane's owner and single-writer restart rule — until that is written, steps 1–8 have no host for the state machine.
