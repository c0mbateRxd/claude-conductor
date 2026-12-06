# Implementation Readiness Goldfish — Round 2 (Mode: BRAINSTORM)

Critiquing the Conductor v2 resolutions in `concepts_brief.md` for migration, backward compatibility, rollout safety, and execution readiness against `review/skill/` and Round 2 inputs.

---

### 1. Unattended runner lacks process ownership, lockfile, and resume re-attachment
- **Severity:** Blocker
- **Dimension:** Migration & Backward Compatibility (`A10`, `A8`, `A12`, `Round 2 inputs #1/#3`, `SKILL.md:27-38`, `spawn.ps1:109,141`)
- **Problem:** Workers report via `hc send` to `$env:HC_TERMINAL_ID` (`spawn.ps1:109`), which in v1 is Opus's pane. A10 introduces a PowerShell runner between workers and Opus without specifying whether the runner is a separate `hc run` pane (with its own `hc` address) or a polling child process, how it survives an Opus restart (`SKILL.md:38`), or how `/conductor resume` avoids launching a second runner. Also, A12 times out unanswered `[Q1 ...]` questions to `blocked`, with no non-Opus command for a remote phone user (`Round 2 #3`) to unblock them hours later.
- **Failure Scenario:** During a long unattended run monitored from a phone, Opus crashes or the user runs `/conductor resume` in a new pane (`t9`); the old runner keeps trying to wake dead `t1` (or two runners race on `.conductor/state/<task>.json` and `merge.ps1`), stalling the run or corrupting the integration branch.
- **Alternative:** Run the runner inside a dedicated `hc run` pane, write `.conductor/state/runner.json` (PID, runner `hc` address, current Opus `hc` address, single-writer lock), route worker `hc send` reports to the runner's `hc` address, and make `resume` update the Opus address in `runner.json` (or kill a stale runner before spawning one). Add `runner.ps1 -Answer Q1 "..."` so phone users can unblock queued questions without waking Opus prematurely.

### 2. Mid-job v1->v2 upgrade breaks active worktrees, Herdr mods, and `.conductor/private`
- **Severity:** Blocker
- **Dimension:** Migration & Backward Compatibility (`A11`, `A8`, `A5`, `setup.ps1:155-181`, `spawn.ps1:72,86,141`, `SKILL.md:25`, `herdr/conductor-status/main.js:63`)
- **Problem:** Three compatibility breaks in A11: (1) A11 offers to "finish v1 tasks as they are", yet `setup.ps1` overwrites v1 scripts in place (`spawn.ps1 -Tier` disappears) and defines no converter from v1 `plan.md` (`| task | tier | status | note |`) to `.conductor/state/<task>.json` (A8). (2) `conductor-status/main.js:63` and `conductor-pane` (`setup.ps1:166`) filter on `conductor.tier`; switching to roles drops pane labels and counts unless aliased or Herdr is restarted. (3) Adding `!.conductor/private` to `.conductor/.gitignore` (`A11`) fails because `spawn.ps1:86` writes `.conductor/` into `.git/info/exclude`, so git never descends into `.conductor/` to read `.conductor/.gitignore` (and `spawn.ps1:72` overwrites `.gitignore` with `*`).
- **Failure Scenario:** A user upgrades mid-job and picks "finish v1 tasks", then v2 `spawn.ps1` rejects `-Tier` and Herdr shows blank worker counts; on a fresh clone, `.conductor/private` is missing because `.git/info/exclude` kept it untracked, leaking private code to free models.
- **Alternative:** Keep `conductor.tier` populated with the resolved role/model label during v2 (and print a "restart Herdr" notice when mod versions change). Exclude only `.conductor/wt/`, `.conductor/state/`, `.conductor/tasks/`, and `.conductor/results/` in `.git/info/exclude` (never `.conductor/`), allowing `.conductor/private`, `.conductor/project.md`, and `.conductor/version` to commit cleanly. Refuse v2 start on un-versioned `.conductor/wt/*` until `migrate-v1.ps1` converts `plan.md` rows or `v1-drain.ps1` merges/drops them.

### 3. Fail-closed privacy leaves Zen+OpenRouter-only users with zero coding models
- **Severity:** Blocker
- **Dimension:** Migration & Backward Compatibility (`A2`, `Round 2 inputs #2/#3`, `findings.md:43`, `routing.md:8-14`)
- **Problem:** A2 restricts models without confirmed `training: false` to public-data chores, and marks Zen unconfirmed until checked. Per `findings.md:43`, all current OpenRouter `oc-*` coding tiers have `training: true`. Together, non-agy users (`Round 2 #2`: "Zen + OpenRouter only") get zero coding models, and even agy users get no free non-agy reviewer (`Round 2 #3`).
- **Failure Scenario:** A user without the Gemini Pro bundle installs Conductor v2 on a public hobby repo and every `code-*` spawn and different-family review fails closed immediately.
- **Alternative:** Resolve Zen's data policy before implementation (`Key Decisions #1`); if Zen is unconfirmed or `training: true`, gate `training: true` free models behind an explicit non-private setup consent flag (never allowed when `.conductor/private` exists) instead of silently bricking the fallback setup.

### 4. Parallel squash-merges invalidate `approved(head, diff)` and break `-Rollback`
- **Severity:** Major
- **Dimension:** Migration & Backward Compatibility (`A7`, `A8`, `merge.ps1:18-41`)
- **Problem:** A8 invalidates `approved(head, diff)` whenever `HEAD` changes. When parallel tasks A and B are both approved on base `C0`, merging A advances main `HEAD` to `C1` and automatically invalidates B even on disjoint files—triggering needless re-review. Also A7 deletes A's worktree after A's combined check passes; if B then squash-merges (`C2`), `merge.ps1 -Rollback A` hits conflicts against `C2` with no worktree left.
- **Failure Scenario:** An unattended parallel wave passes review, Task 1 merges, and Tasks 2–4 all become stale and burn agy quota re-reviewing untouched files—or rolling back Task 1 later breaks Task 2.
- **Alternative:** Separate `wt_head`+`wt_diff` (triggers model re-review on change) from `base_head` (triggers only a script integration rebase + `check.ps1` unless rebase conflicts). Record each squash commit SHA in `outcomes.jsonl` and define `-Rollback <task>` strictly as `git revert <sha>` on a clean tree.

### 5. PS 5.1/7 parse check, Windows symlinks, and `conductor-status` break "one `platform.ps1`"
- **Severity:** Major
- **Dimension:** Migration & Backward Compatibility (`A4`, `Round 2 inputs #2`, `Nit line 214`, `setup.ps1:14-66,124`, `merge.ps1:14`, `herdr/conductor-status/main.js:49`)
- **Problem:** PowerShell 5.1 fails at parse time on any PS7 syntax anywhere in a file before `platform.ps1` runs, and single-OS machines cannot run `-SelfTest` on both 5.1 and 7 locally (`Round 2 #2`). Changing `conductor-status/main.js:49` from `powershell` to `pwsh` (`Nit line 214`) breaks Windows 5.1 users who never install `pwsh`. Also `setup.ps1` mixes Windows-only installers (`winget`, Registry, `icacls`), and `spawn.ps1:96` relies on `Junction` because `SymbolicLink` requires Admin/Developer Mode on Windows.
- **Failure Scenario:** Updating `conductor-status/main.js:49` to `pwsh` kills the OpenRouter gauge on Windows 5.1; using `New-Item -ItemType SymbolicLink` via `platform.ps1` throws `PrivilegeNotHeldException` for non-admin Windows users.
- **Alternative:** Require PS 5.1-compatible syntax across all `.ps1` files (enforced by a CI matrix plus an AST check in `-SelfTest` rejecting PS7-only operators), have `conductor-status/main.js:49` try `pwsh` and fall back to `powershell` (or check a `herdr` OS helper if provided), and keep `Junction` on Windows vs `SymbolicLink` (with `LinkTarget` cleanup in `merge.ps1:14`) on Linux.

### 6. Engines file omits trust-key sequences, CLI templates, and rate-limit patterns
- **Severity:** Major
- **Dimension:** Migration & Backward Compatibility (`A3`, `A8`, `spawn.ps1:116-129,188-208`)
- **Problem:** A3 keeps trust handling in shared script code while restricting the engines file to command, model/prompt flags, quota command, and tags. Today `spawn.ps1:199` hardcodes `down` + `enter` for `claude-*` vs `enter` for `agy-*`, and `spawn.ps1:117-126` uses incompatible CLI templates (`--mcp-config`, `-i` vs `--prompt`). Without those facts in the engines file, user-added engines still require editing `spawn.ps1`.
- **Failure Scenario:** A user adds a custom CLI to `engines` whose trust prompt defaults to "No"; `engines-test.ps1` sends bare `enter`, exits immediately, and cannot fix it through config.
- **Alternative:** Add optional `trust_keys` (when `skip_trust_flag` is absent), `argv_template`, and `rate_limit_regex` (for A8's crash classifier) as data fields in the engines schema validated by `engines-test.ps1`.

### 7. Build order puts `platform.ps1` at Step 6, and `worker.md:6` contradicts Nit line 212
- **Severity:** Nit
- **Dimension:** Migration & Backward Compatibility (`Key Decisions #2` lines 261-269, `Nit line 212`, `review/skill/reference/worker.md:6`)
- **Problem:** Building `state`, `merge`, `check`, `roster`, and `chores` (Steps 1–5) before `platform.ps1` (Step 6) forces a rewrite of Steps 1–5 for Linux. Also `reference/worker.md:6` unconditionally requires *"For any code, apply the ponytail skill at full level"*, contradicting Nit line 212 ("Load ponytail and unslop only when the task asks for them").
- **Failure Scenario:** Steps 1–5 ship with Windows-only path/`icacls`/`git.exe` assumptions that must be retrofitted in Step 6, while every small worker still wastes base tokens loading `ponytail`.
- **Alternative:** Move `platform.ps1` to Step 1 before `merge.ps1`/`roster.ps1`, and remove the unconditional `ponytail` directive from `reference/worker.md:6`.

Most important single change: define the runner's exact IPC/lockfile/resume contract (A10+A8: dedicated `hc` address, `.conductor/state/runner.json` lock, and Opus-pane re-attachment on `/conductor resume`) before building any automation on top of it.
