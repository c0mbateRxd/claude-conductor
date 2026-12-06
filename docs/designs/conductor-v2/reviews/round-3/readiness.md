# Implementation Readiness Goldfish — Round 3 (Mode: BRAINSTORM)

Critiquing R1–R14, `Goals vs. Non-Goals`, and `Key Decisions & Staging` in `concepts_brief.md` for execution readiness, races, compatibility, and rollout safety.

### 1. `advance.ps1` runs in the wrong context, lacks lock semantics, and stalls when Opus is at <10% quota
- **Severity:** Blocker
- **Dimension:** Execution Readiness & Concurrency (`R2`, `R3`, `R4`, `R6`, `spawn.ps1:68,134`, `merge.ps1:8,38-40`, `worker.md:10-12`)
- **Compatibility Hazard:** Four gaps break `advance.ps1` in practice: (1) Workers execute inside `.conductor/wt/<base>` with `$env:HC_TERMINAL_ID` set to the worker's address, not Opus's (`t1`). `spawn.ps1:134` uses `$env:HC_TERMINAL_ID` to avoid Opus's tab, and `.conductor/state/` lives in the main repo, so `advance.ps1` running from a worker breaks `spawn.ps1 -Review` and Windows worktree cleanup (`merge.ps1:38-40`). (2) A plain `.conductor/state/merge.lock` file left by a killed worker or closed laptop deadlocks all merges; without a per-task lock, Opus/resume can also race a finishing worker. (3) R2 relies on herdr exit notifications to Opus when a weak/crashed/429'd worker never runs `advance.ps1`, which fails R3 when Opus is `<10%` or exhausted—nothing writes `inbox.jsonl` and the task hangs in `spawned`. (4) R2/R3 promise "one message per finished wave", and R4 queues tasks touching dirty user files, yet R6 dropped `plan.md`'s Status table and defines neither `wave_id` nor a `queued` state.
- **Migration Requirement:** Resolve main repo root via `git --git-common-dir`, persist current Opus `hc` address in state (updated on `/conductor resume`), use OS-level `[IO.FileStream]` `FileShare.None` locks with retry/backoff for merge and per-task transitions, add `wave_id` + `queued` state to schema 1, and define atomic PS 5.1 append/drain for `inbox.jsonl` and `outcomes.jsonl`.

### 2. Three-level privacy fails open if OpenRouter's undocumented endpoint breaks, and `.conductor/private` is ambiguous
- **Severity:** Blocker
- **Dimension:** Rollout Safety & Policy Compatibility (`R1`, `R9`, `D11`, `findings.md:13-14,43`)
- **Compatibility Hazard:** `training` and `retainsPrompts` exist only on OpenRouter's undocumented website API (`findings.md:14`), not `/api/v1/models` (`findings.md:13`). Under R1, once a user consents at setup to "unknown" providers (for Zen), any upstream change or missing `data_policy` field turns confirmed `training: true` models into "unknown" and silently sends them code. Also, R1 only bars "unknown" in `.conductor/private`, leaving D11's "paid plans only (`Claude`, `agy`)" vs `training: false` + `retainsPrompts: true` OpenRouter models undefined.
- **Migration Requirement:** Treat missing privacy fields on OpenRouter as `training: true` (never "unknown"), define the consent flag file/schema in `~/.config/conductor/`, and state explicitly whether `.conductor/private` blocks all free endpoints regardless of `training`.

### 3. "Capable and independent" review forces `agy` self-review with unbudgeted quota and a contradictory worktree mode
- **Severity:** Blocker
- **Dimension:** Quota Interaction & Execution Readiness (`R1`, `R7`, `R9`, `Goals` line 393, `findings.md:25-28`)
- **Compatibility Hazard:** With `agy` at index 54 and Zen at 32–35 (`findings.md:25-28`), Zen is >10 points behind, so every `agy` coder gets reviewed by `agy` itself—and `agy-xhigh` coders can only be reviewed by weaker effort levels. Worse, R9's pre-wave quota check only counts coders, not the 1–2 `agy` reviewers + rework per task; when `agy` hits 0% mid-wave inside `advance.ps1`, R1 forbids Claude fallback, Zen is ineligible, and R9's 30-minute wait applies only to coders, leaving the review step stranded. Separately, R7 opens the worktree "read-only" while telling reviewers to write adversarial tests under `.conductor/tests/`, conflicting with R4's failure on files outside the task's allowed list and leaving `check.ps1` integration undefined.
- **Migration Requirement:** Include coder + reviewer `agy` budget in R9's pre-wave check, define the 0%-quota reviewer policy (wait/queue to `inbox.jsonl` vs allow Zen on non-security tasks), and specify how `.conductor/tests/` is writable under `spawn.ps1 -Review`, executed by `check.ps1`, and exempted/moved during R4 squash-merge.

### 4. Question timeouts have no timer host without a runner
- **Severity:** Major
- **Dimension:** Execution Readiness (`R2`, `R3`)
- **Compatibility Hazard:** R3 assumes a worker proceeds on its proposed default "after a timeout", and "only tasks that depend on that answer wait". With R2 removing any background runner, an LLM worker blocked waiting for Opus's `hc send` has no clock to wake itself—and if Opus is `<10%` quota, nobody ever wakes it.
- **Migration Requirement:** Implement the timeout inside a blocking shell wait tool/wrapper the worker calls (returning the default on expiry), or remove unattended question timeouts in v2.0.

### 5. `_integration` git update and shared junctions are unsafe alongside dirty user trees
- **Severity:** Major
- **Dimension:** Rollout Safety (`R4`, `merge.ps1:14`)
- **Compatibility Hazard:** Git forbids checking out the active branch in `.conductor/wt/_integration`, forcing detached HEAD; if the user has staged or unrelated dirty edits, `git merge --ff-only` or `update-ref` onto the user's branch either fails or corrupts the index. Keeping `node_modules`/`.venv` junctions in `_integration` also lets dependency-changing tasks mutate the main repo's packages.
- **Migration Requirement:** Require a clean git index (queueing otherwise) to fast-forward the squashed commit onto the user's branch, make `conductor/start-<job>` unique per run, and specify junction stripping around `_integration` resets.

### 6. v1→v2 migration, Herdr mods, and the v2.0/v2.1 `engines` split contradict each other
- **Severity:** Major
- **Dimension:** Migration & Backward Compatibility (`R6`, `R8`, `R11`, `R12`, `R14`, `A11`, `setup.ps1:158,166`, `spawn.ps1:72`, `conductor-status/main.js:63`)
- **Compatibility Hazard:** (1) R14 defers the engines file to v2.1, yet R12 (v2.0 Step 8) reads quota commands from the engines file and R11 replaces `spawn.ps1`'s tier table with engines + roster. (2) Dropping `conductor.tier` breaks `conductor-pane` (`setup.ps1:166`) and `conductor-status/main.js:63` until Herdr restarts, while `conductor-status` reads global pane labels rather than per-repo `.conductor/state/*.json` (R6). (3) R8 stops overwriting `.conductor/.gitignore` (`spawn.ps1:72`), leaving legacy `*` files intact so `project.md`, `private`, and `version` remain ignored; A11's "finish v1 tasks" is impossible once `plan.md`'s Status table (R6) and `-Tier` (R11) disappear.
- **Migration Requirement:** Keep hardcoded v2.0 engine definitions in `spawn.ps1`/`conductor-status` until v2.1, keep `conductor.tier` populated with the resolved role/model + prompt a Herdr restart on mod update, and delete legacy `.conductor/.gitignore` (`*`) plus drain v1 worktrees during `setup.ps1`/init.

### 7. PS 5.1 self-test cannot prove 5.1/7 runtime parity on one machine, and `Write-Json` needs array protection
- **Severity:** Nit
- **Dimension:** Platform Compatibility (`R6`, `R12`, `Key Decisions` line 453)
- **Compatibility Hazard:** Single-OS machines lack both PS 5.1 and 7; an AST syntax check misses PS 7-only runtime APIs (`Join-Path` >2 args, `ConvertFrom-Json -AsHashtable`), and PS 5.1 `ConvertTo-Json` unwraps 1-element arrays unless passed via unary comma `(,$arr)`.
- **Migration Requirement:** Enforce `ConvertTo-Json -InputObject (,$val)` in `Write-Json` and run the dual 5.1/7 `-SelfTest` in CI.

Most important single change: define `advance.ps1`'s exact execution contract (main repo root discovery, persisted Opus `hc` address, OS-level per-task and `merge.lock` locking, `wave_id`/`queued` state, and the `<10%`-Opus crash fallback) before implementing Step 5.
