# Conductor v2

* **Author:** c0mbateRxd
* **Date:** 2026-12-06
* **Inputs:** `decisions.md` (hypothesis and D1–D15), `findings.md`, `analysis.md`, and 7 Goldfish reviews in `.conductor/results/misc-gf-*.md`.

## Overview

Conductor is a Claude Code skill. Opus plans and decides; free agent tools do the work in herdr terminal panes, each in its own git worktree, and report back with `hc send`. Version 2 aims at four things:

1. Work for anyone with a Claude plan, which may be the $20 plan, on Windows or Linux, with the agent tools they have.
2. Pick models by role from a list built each day, instead of model names written into the code.
3. Run a size-scaled engineering pipeline borrowed from ECC, with checks and reviews that don't depend on Opus reading everything.
4. Keep state in files (icm-architect, Anthropic, OpenAI's mcpfs), so a fresh session can always pick up where the last one stopped.

The user is in the loop only during brainstorming and when a question needs them. Merges happen without approval.

### Round 2 inputs (2026-12-06, after the first Goldfish review)

**New facts from the user:**
- **Target users** are mostly on the $20 Claude plan, like the user. Opus's 5-hour window is therefore the scarcest resource for almost everyone, and Sonnet/Haiku workers draw from that same small pool.
- **Many target users have Gemini Pro for 18 months** through a mobile-recharge bundle (Jio, India). So agy (Gemini through the Antigravity CLI) is not a short trial for this audience; it is a stable engine for the next 18 months for most users. Users without it must still get a working, if weaker, setup (Zen + OpenRouter only).
- **The user follows the job remotely from a phone** (herdr remote control). Long unattended runs are normal. Anything that waits on the user stalls the job, which confirms the "no gates after the first spawn" rule (A12).

**Open decisions, settled by Opus while the user is away** (the user can overrule them):
1. **Runner (A10): yes, kept small.** On the $20 plan an Opus turn per routine step is the most expensive thing in the system. The runner is one PowerShell script that advances the green path and wakes Opus only for questions, failures after the rework limit, conflicts, blocking review findings and the final summary.
2. **PowerShell:** keep Windows PowerShell 5.1 on Windows (no install step for the main audience) and `pwsh` 7 on Linux. All OS and version differences go through `scripts/platform.ps1`, and the selftest runs under both 5.1 and 7 so 7-only syntax is caught.
3. **Reviewers per size:** chore 0, small 0, standard 1, large 1 plus a security reviewer. Review is always from a different family than the coder. egm review for large jobs runs when agy has more than about 50% of its 5-hour quota left; otherwise 1 contrarian worker attacks the plan.

**What round 2 must check:** whether the resolutions in A1–A13 are themselves sound, simple enough, and consistent with each other and with these new facts, and whether they create new problems. A finding that only repeats a round-1 issue already resolved here is not useful unless it shows that the resolution fails.

**Review status.** 7 of 7 Goldfish lenses completed: design critic, codebase details, zoom-out, comprehension, implementation readiness, structural, inventive catalyst. Together they found 52 findings, 16 of them Blockers; after merging duplicates, 13 distinct issues remain (section A1–A13 below). **Limitation:** all 7 ran on the same model (Gemini 4 Hydrogen through agy), to keep the review off the Claude plan. They may share blind spots.

## Analysis

The findings are merged across lenses and ordered by how much they change the design. Each issue lists which lenses raised it.

### A1. Two reviewers from different model families per task doesn't survive real quotas (Blocker; design, zoom-out, inventive)

Only two usable free families exist today: agy (Hydrogen, index 54) and Zen (27–35). OpenRouter's free models score 4–14 and allow 50 requests a day. So "two families" always means agy + Zen. Every review spends agy quota that coding needs. When the agy trial ends, two-family review becomes impossible. The design critic worked through an 8-task build: coders plus 16 reviewer runs with one rework round use up agy's 5-hour quota partway through the build.

**Resolution (Inventive Catalyst: "Extraction + Dynamics").** Move everything a script can check into scripts: tests, lint, type check, secret scan, protected test and linter configs, name collisions. A model review becomes conditional on risk:
- 0 model reviewers for a small diff whose tests pass;
- 1 reviewer from a different family than the coder for standard-size work, untested paths, public APIs or security;
- the reviewer may also write adversarial tests against the spec, because a failing test proves a bug without anyone reading prose;
- automatic rework stops after 1 round, then Opus decides.

**Ideal final result:** scripts enforce everything that can be stated as a rule, at zero tokens. agy and Opus are spent only on what can't be stated as a rule.

### A2. The model list leans on undocumented website endpoints and fails open on privacy (Blocker; all 7 lenses)

The privacy flags (`training`, `retainsPrompts`), per-model limits and the full benchmark table come from `openrouter.ai/api/frontend/...`, which is the website's internal API. If it changes, a naive parser either breaks startup or reads the missing `training` flag as false and sends private code to a model that trains on it. Zen's data policy is still unknown.

**Resolution:**
- The documented `/api/v1/models` is the main source. The website endpoints only add extra detail.
- Cache the last good snapshot with a date.
- **Fail closed:** a model whose `training` flag isn't confirmed `false` is chore-only (public data) and never gets code.
- Zen counts as unconfirmed until its policy is checked.
- Every role change prints one line, for example `coder: agy -> zen-hy (agy quota low)`.
- The free-only check (`Test-FreeModel`) stays in code whatever the list says.

### A3. "Bring your own agent" through a settings file can't describe today's trust-prompt handling (Blocker in inventive and readiness; Major in zoom-out, design, codebase, structural, comprehension)

`spawn.ps1` lines 188–208 handle trust prompts with a polling loop: read the screen, match the folder name, wait 600 ms, press keys (Claude needs `down`, a 300 ms wait, then `enter`). A settings file that tries to express timing and screen matching becomes a fragile mini-language. A wrong entry hangs a worker for minutes with no message.

**Resolution:**
- The engines file holds only fixed facts per tool: command, how to pass model and prompt, quota command, capability tags (browser, free-id pattern).
- Trust handling stays in one shared script function. It prefers a tool's own skip-trust flag or pre-seeded trust settings, and logs why it gave up if it times out.
- An `engines-test.ps1 -Engine <name>` command spawns the tool in a temp folder and confirms it starts, gets past trust, and can `hc send`.

### A4. Linux support collides with Windows-only code in six places (Blocker in 3 lenses; codebase, readiness, design, structural, comprehension, inventive)

The Windows-only parts:
- `git.exe` (spawn.ps1:77);
- NTFS junctions (spawn.ps1:96, merge.ps1:14);
- `\` paths (spawn.ps1:98, 109);
- the `powershell` binary (spawn.ps1:127, conductor-status main.js:49, SKILL.md);
- `%LOCALAPPDATA%\herdr-core\Default\docs.json` and `window.json` read for pane placement (spawn.ps1:143, 165);
- Windows Forms clipboard plus `icacls` (openrouter-check.ps1:9–20);
- registry PATH edits (setup.ps1:15–24).

Windows PowerShell 5.1 also lacks `$IsWindows` and `ConvertFrom-Json -AsHashtable`. Whether herdr's `hc` behaves the same on Linux is unverified.

**Resolution:**
- One `scripts/platform.ps1` helper owns every OS difference: OS detection via `$env:OS`, `pwsh` vs `powershell`, symlink vs junction, `chmod 600` vs `icacls`, and herdr's data folder.
- Pane placement uses `hc` / `herdr-app` commands only, never herdr's internal files.
- A preflight check (`setup.ps1 -Check`) names whatever is missing and how to install it.
- Verify `hc` on Linux before building more on top of it.

### A5. Putting project rules in the repo's `AGENTS.md` collides with the user's files and widens the injection risk (Major; zoom-out, design, readiness, structural, comprehension)

A user's repo may already have an `AGENTS.md` with conflicting rules ("commit when done" against conductor's "never commit"). Agents load these files from their folder whether conductor trusts them or not. This is the same mechanism that loaded ECC's `AGENTS.md` into a worker during this research.

**Resolution:** drop D13.2. Project rules live in `.conductor/project.md`, and spawn.ps1 names that file in each worker's start message. Conductor never creates or edits a repo's `AGENTS.md`, `CLAUDE.md` or `GEMINI.md`.

### A6. Chore workers are protected only by a sentence (Blocker in design; zoom-out, inventive, comprehension)

Chores skip permissions, have no worktree and no review, and may read downloaded material. The design critic's scenario: a chore reads a folder with a poisoned `AGENTS.md` and is told to send `~/.config/conductor/openrouter.key` somewhere.

**Resolution:**
- Chores start in an empty temporary folder that contains no instruction files, and get target paths explicitly.
- Downloaded repos are read from outside any worker's working folder, or with their instruction files removed first.
- After a chore, spawn.ps1 confirms the project's `git status` is unchanged.
- In a `.conductor/private` project, free chores may do public web lookups only, never with project content.

### A7. Automatic merges can break the user's branch even when git sees no conflict (Major; inventive, design, readiness, codebase)

Parallel workers start from the same commit. Worker 1 renames a field and merges; worker 2 still uses the old name, passed its own checks, and merges with no conflict. The branch is now broken, with no human gate. More gaps in `merge.ps1`:
- It runs `git add -A`, which can sweep in stray files.
- It uses `--no-ff`, which keeps every worker commit and contradicts D8's "one commit per task".
- It deletes the worktree and branch before any combined test runs.
- It doesn't check whether the user has uncommitted changes.

**Resolution (Inventive Catalyst: "Intermediary"):**
- Merge into a temporary integration branch, or use `git merge --squash --no-commit`.
- Run the project check, secret scan and name-collision check there.
- Only then create one commit per task on the user's branch.
- Stage only the files the task was allowed to change.
- Refuse to merge when the user has uncommitted tracked changes.
- Keep the worktree until the combined check passes.
- Add `merge.ps1 -Rollback <task>`.
- Before spawning parallel lanes, also check that they don't share an interface, not just files.

### A8. State is split across too many places, some of them deleted at merge (Blocker in structural, codebase; design)

Today state lives in four places:
- `plan.md`;
- results files inside each worktree (deleted by merge.ps1);
- `git worktree list`;
- `hc ls`.

A `-r2` worker reuses the same worktree. Nothing records which model ran which attempt, why a worker died, or which pipeline version produced a result. Adding check files, verdicts, a diff-hash approval and a merge queue multiplies the in-between states.

**Resolution:**
- One state file per task, owned by scripts, in the main repo: `.conductor/state/<task>.json`. It holds attempts (r1, r2...), the resolved model, the size, the diff hash and the verdict, and moves through `spawned -> checked -> reviewed -> approved(head, diff) -> merged | dropped`. An approval is automatically stale when the HEAD or the diff changes.
- One append-only `.conductor/outcomes.jsonl` with: task, run id, role, model, size, verdict, rework round, duration, failure class (`rate_limit | bad_spec | model_error | check_failed`) and pipeline version.
- When a worker exits without reporting, its last 30 screen lines and exit code are saved, rate-limit text is classified, and resume moves the task to the other engine instead of re-spawning the same broken one.

### A9. Learning from 3 results is noise (Major; design, structural, zoom-out)

Three results per model and task type is too few, especially across very different tasks. Three rate-limit failures could demote a strong model, or justify deleting a safety check.

**Resolution:**
- Separate quick circuit breakers (hangs, 429s, usage limits: skip that model for the day) from quality ranking.
- Quality ranking changes only after about 8–10 results per model and role.
- Deleting a pipeline step needs a sample floor and the user's yes.
- A new model earns trust by doing useful chores (Inventive: "Inversion") instead of spending quota on artificial tryouts. Free-endpoint latency and uptime from OpenRouter filter out slow or down models before any spawn.

### A10. Opus pays a full turn for every routine handoff (Major; inventive)

Every green step costs Opus a turn that re-sends the conversation, on the $20 plan's small window:
- check run,
- reviewer spawn,
- verdict read,
- merge call,
- Status edit.

On a large build with rework, that alone can use up the 5-hour window.

**Resolution (Inventive Catalyst: "Self-Service").** A small script-driven runner advances the green path on its own: check script, then reviewer if the size calls for one, then collect verdicts, then integration merge, then the outcome log. It wakes Opus through `hc send` only for:
- a `question`;
- a failed check after the rework limit;
- a merge conflict;
- a reviewer's blocking finding;
- the final summary.

Worker questions are batched.

**Counter-argument:** this moves logic from SKILL.md prose into PowerShell, which is more code to maintain and test.

### A11. Upgrading from v1 mid-job, and stale herdr mods (Blocker; readiness)

A user who upgrades with v1 worktrees still open would see resume misread them (no check files) and re-spawn finished work. The herdr mods are patched only when a label is missing, so old mods keep reading old output.

**Resolution:**
- A `.conductor/version` marker. v2 refuses to adopt v1 state silently, and offers to finish v1 tasks as they are or convert them.
- Version stamps in both herdr mods, so setup replaces old copies.
- Add `!.conductor/private` to the generated `.conductor/.gitignore` (it ignores `*` today), so the privacy marker can be committed.
- Record privacy-notice consent in `~/.config/conductor/`, checked at the first v2 spawn.

### A12. Contradictions and missing definitions a newcomer hits first (Blocker; comprehension)

- `findings.md` says "you approve large plans" and "lessons are approved", while D7 says no approvals after brainstorming.
- No document defines herdr, `hc`, agy, Zen, egm or ponytail, or says which are required.
- The `question` flow has no format, no queue and no timeout.

**Resolution:**
- One rule: interactive gates exist only in setup and brainstorming. After the first spawn, nothing waits on the user.
- Questions are numbered (`[Q1 code-auth] ...`) and become `blocked` if unanswered for a set time.
- A short prerequisites table at the top of the README.
- A `status.ps1` command prints the job's state in one view: size, workers, last verdicts, next action.

### A13. The whole design is too big (Major; zoom-out "cut 70%", structural, comprehension)

Zoom-out counts v1 at about 285 lines of PowerShell plus a 102-line SKILL.md. v2 as written adds:
- a settings-file mini-language,
- a scraper,
- 4 sizes,
- 8 steps,
- two reviewers,
- egm swarms,
- a learning loop.

That rebuilds ECC's complexity. Structural's version keeps only two paths, `chore` (no worktree, no review) and `code` (worktree, script check, 0, 1 or 2 reviewers), with size differences driven by one small table. Comprehension suggests 3 sizes: chore, small, large.

**Counter-argument (Opus):** the user asked for "anything for the best results". The reviewers' point is not "do less" but "make each added step cheap and measured". Resolutions A1, A8 and A10 make the larger design affordable, because they move work from Opus to scripts. The two-path structure is compatible with everything above.

### Smaller points (Nits)

- Use PowerShell's standard comment-based help (`<# .SYNOPSIS #>` with `Get-Help`) instead of a hand-made `-Help` (D15.1).
- D14.6, the prompt ordering for caching, saves nothing on free engines; keep it as a code comment, not a decision.
- The base load of every worker (worker rules, ponytail, Context7 tool schemas) eats into the 8,000-token budget. Load ponytail and unslop only when the task asks for them.
- A check file should hold a status line, the exit code and the first 3 failures, not a blindly truncated blob.
- The status bar mod calls `powershell` every 5 minutes, which fails on Linux. Use `pwsh` there.
- The name-collision check needs a clear message ("Case collision: Utils.ts vs utils.ts, rename one").

### Round 2 review: findings and resolutions (R1–R14)

**Status.** 7 of 7 lenses completed: design, zoom-out, readiness, inventive and codebase on agy; comprehension on HY4; structural on DeepSeek. Together: 61 findings, 15 Blockers. The reports are in `.conductor/results/misc-gf2-*.md`. Where an R-item conflicts with an A-item above, the R-item wins.

Round 2's main result is that the round-1 fixes clash with each other where they meet. Every lens found the same deadlock (R1). Six lenses found that the runner had no owner, no lifetime and no crash path (R2).

#### R1. Cross-family review + fail-closed privacy + "Zen unconfirmed" leaves no eligible model (Blocker; all 7 lenses)

A user without agy has Zen (unconfirmed, so chore-only) and OpenRouter (`training: true`, index 4–14), so nothing may write code. For an agy user, the only family different from agy that may see code is Claude, the resource the whole design protects. Separately, a Zen reviewer (index 27–35) judging agy's code (54) produces a "pass" that is not evidence.

**Resolution:**
- **Privacy has three levels instead of two:**
  - confirmed `training: true` never gets code;
  - confirmed `training: false` gets code;
  - unknown (Zen today) gets code only after the user agrees once at setup, and never in a `.conductor/private` project.
- **Check Zen's policy first.** If it turns out to be `training: true`, the "works without agy" promise is withdrawn in the README rather than broken silently.
- **The review rule becomes "capable and independent", not "different family".**
  - The reviewer is a fresh worker with no shared context. It comes from a different family only if that family's benchmark is within about 10 points of the coder's. Otherwise it is the same engine at a different effort level.
  - It must write adversarial tests against the spec as well as a verdict.
  - Claude is never used as a silent fallback reviewer.
  - Every outcome records `review_family` and `review_trigger`, so a weakened review is visible.

#### R2. The runner has no host, no lifetime and no crash path (Blocker; zoom-out, structural, codebase, readiness, inventive, design)

A long-lived PowerShell loop started from Opus's pane dies with it. A crashed runner wakes nobody. Two workers finishing at once race on state. A user who closes the laptop finds a job frozen with no message. Zoom-out wants it dropped; design wants it deferred; inventive proposes a stateless step.

**Resolution (Inventive "Inversion + Cheap Dispensables"): no runner process at all.**

`advance.ps1 -Task <name>` is a stateless step that runs one idempotent transition and exits. It runs in four steps:
1. Read the task's state file.
2. Do the next step: script check, then spawn the reviewer if the size requires one, then integration merge, then the outcome log.
3. Write the new state.
4. Exit.

**The worker's last act is to run it.** `worker.md`'s done step becomes "run `advance.ps1 -Task <me>`, then close". Reviewers do the same.

- A file lock (`.conductor/state/merge.lock`) serializes merges when two tasks finish together.
- If a worker dies before calling it, herdr already notifies Opus of the exit. That is the exception path, and Opus calls `advance.ps1` itself.
- `advance.ps1` sends Opus a message only on exceptions, plus one message per finished wave.
- Nothing runs between steps, so nothing can die silently. Resume simply runs `advance.ps1` for every task that isn't finished.

#### R3. Questions and Opus's own limit during unattended runs (Blocker; inventive, comprehension, structural, design, zoom-out)

A question that "becomes blocked" after a timeout is a dead end at 2 a.m. Opus itself may hit its 5-hour limit mid-run, and then wake-up messages go nowhere.

**Resolution:**
- **Every question must carry the worker's proposed default.** Opus answers from `.conductor/project.md` when it can. If it can't, it relays the question to the user (the herdr phone app can type into Opus's pane).
- **After a timeout,** the worker proceeds on its default and writes the assumption into its result. Only tasks that depend on that answer wait; independent lanes continue. The question lives as a `pending_question` field in the state file, so no new state is needed.
- **When Opus's window is nearly gone.** `advance.ps1` reads `~/.config/conductor/claude-status.json`, the local file the status line already writes. Below about 10% left, it stops waking Opus and keeps finishing green tasks. Exceptions go into `.conductor/inbox.jsonl`, and Opus reads that file in one go when the window refills. Blocking review findings are always batched once per wave, never one wake each.

#### R4. Where the combined check actually runs (Blocker; structural, design, codebase, zoom-out)

A branch is not a folder. A fresh integration folder has no `node_modules` or `.venv`. Checking in the user's own folder leaves it dirty on failure.

**Resolution:**
- **One fixed integration worktree.** `.conductor/wt/_integration` is created by the same helper that links dependencies for workers. It is reset to the user's branch before each task, then gets a squash merge, the combined check, the secret scan and the name-collision check, and on failure a `git reset --hard`.
- **On success,** the squashed commit is moved onto the user's branch. If the user has uncommitted edits in the same files, the task waits in the queue and is listed in the wave summary. That isn't a gate, because other tasks keep going.
- **Rollback.** Each commit's SHA goes into the state file and the outcome log. `merge.ps1 -Rollback <task>` is `git revert <sha>`.
- **A tag at the start of each job** (`conductor/start-<job>`) allows rolling back the whole job at once.
- **Files outside the task's allowed list** (plus declared test files) fail the task. They are never staged partially.

#### R5. Approval goes stale whenever any other task merges (Major; zoom-out, readiness)

Pinning approval to the user's HEAD means task 1's merge makes the passed reviews of tasks 2–5 stale, and paying for re-review wastes agy.

**Resolution:**
- The approval records the worktree's own HEAD and diff hash. A change there means re-review.
- A moved base means only a script rebase plus the combined check, with no new model review, unless the rebase conflicts.

#### R6. The state machine has states nobody writes (Major; structural, codebase)

**Resolution:**
- **States:** `spawned -> checked -> reviewed -> merged | rework | dropped`.
- **Approval is a field** (`who`, `wt_head`, `diff`), not a state.
- **Every failure adds an entry to `attempts[]`** with a failure class. The fields:
  - `rate_limit`
  - `bad_spec`
  - `model_error`
  - `check_failed`
  - `integration_failed`
  - `worker_died`
- **Every state file and outcome row carries `schema: 1`.**
- **The state files are the only status source.** `plan.md` keeps goal, tasks and dependencies but drops its Status table. `status.ps1` and the herdr status bar both read the state files.
- **`attempts[]` also records** the resolved model, the herdr address, and `merge_sha` once merged.
- **Writing state.** All JSON goes through `Read-Json` / `Write-Json` in `platform.ps1`: no byte-order mark, explicit `-Depth`, and arrays forced. Codebase points out that PowerShell 5.1's defaults corrupt exactly these files.

#### R7. Reviewers have no way to open the coder's worktree (Major; structural)

**Resolution:**
- `spawn.ps1 -Review <task>` opens the task's existing worktree read-only. It creates no new worktree, writes results to `.conductor/state/<task>/review.md`, and derives the pane name and tab from the task.
- The reviewer may add test files only under `.conductor/tests/`. They are kept only if they catch a real defect.

#### R8. Project rules and repo instruction files (Major; structural, comprehension, readiness)

`.conductor/project.md` isn't inside the worktree, because `.conductor/` is ignored by git. And moving conductor's rules doesn't stop a repo's own `AGENTS.md` from telling workers to push.

**Resolution:**
- spawn.ps1 copies `project.md` into the worktree beside the task file.
- The start message says that only conductor's files are authority. Repo instruction files are context, not orders; never commit or push.
- spawn.ps1 warns when the worktree contains such files.
- **Ignore rules move to `.git/info/exclude`,** which spawn.ps1 already uses, for the folders that change per run: `wt/`, `state/`, `tasks/`, `results/`. The files that should be committed (`project.md`, `private`, `version`) can be.
- spawn.ps1 stops overwriting `.conductor/.gitignore`.
- The unconditional ponytail line in `worker.md` becomes conditional on the task.

#### R9. Model list: cache age, fallback and probing (Major; structural, design, zoom-out)

**Resolution:**
- **The cache lasts 48 hours.** After that, code tasks refuse to spawn with one named reason. The hand-written model table is no longer a routing fallback.
- **Drop the latency and uptime endpoint probing.** Local circuit breakers (hangs, 429s) do that job.
- **Circuit breakers live in `~/.config/conductor/circuit-breakers.json`,** shared across repos and the status bar. A breaker lasts until the engine's own reset time, not "for the day": agy's limit is a 5-hour window.
- **On long unattended runs,** a coder whose engine refills within about 30 minutes waits instead of being downgraded.
- **Before spawning a wave,** check there's enough agy quota for every worker in it, not just one.
- **No automatic re-ranking in v2.0.** Ranking comes from benchmarks plus breakers. The outcome log is evidence for Opus and the user, and automatic ranking waits for v2.1.

#### R10. Tiling depends on herdr's internal files (Major; inventive, codebase, comprehension, zoom-out, design)

Removing the `docs.json` read (A4) removes the data the custom tiling needs. Inventive notes that `pane.focus` also takes over the remote phone view.

**Resolution:**
- Check whether herdr places panes acceptably on its own. If so, delete the custom tiling (`Get-Rects`, `Get-Placement`, the `docs.json` / `window.json` reads, about 60 lines) and never focus panes.
- If herdr's own layout is unusable, keep the read behind `platform.ps1`, test the live path, and ask herdr for a geometry command.

#### R11. One vocabulary instead of four (Major; structural)

Category, tier, role and size describe the same worker in four files.

**Resolution:**
- **Opus picks a role.** The roster turns the role into an engine and model, and the role decides the pane category and tab.
- **Size is `small | standard | large`.** A chore has no size.
- **`routing.md` lists roles only, no model names.** The tier table in spawn.ps1 becomes the engines file plus the roster.

#### R12. Platform claims that aren't tested (Major; comprehension, structural, readiness, codebase)

**Resolution:**
- **`platform.ps1` moves to step 1 of the build.**
- **The self-test calls every platform helper,** under 5.1 and 7, plus a syntax check that rejects 7-only syntax.
- **`setup.ps1` gets a per-OS install section,** with no Linux path through winget or the registry.
- **The status mod tries `pwsh`, then `powershell`,** and reads quota commands from the engines file, so a new engine appears there too.
- **The engines schema:** `argv_template`, `skip_trust_flag` or `trust_keys`, `rate_limit_regex`, `quota_cmd` and capability tags, all checked by `engines-test.ps1`.

#### R13. Chore isolation details (Major; design, inventive)

**Resolution:**
- **The `git status` check moves into `advance.ps1`'s completion step,** because spawn.ps1 exits before the chore finishes.
- **Chores that read downloaded material** run with shell and write tools off where the engine supports it, and with conductor's key files out of reach: the OpenRouter key stays in `~/.config/conductor` and is never in the environment.

#### R14. Scope and staging (Major; design, zoom-out, comprehension)

**Resolution:**
- **Ship in two releases.**
  - **v2.0 ("core"):** platform helper, state, merge safety, script check, review policy, model list, `advance.ps1`, chore isolation, questions.
  - **v2.1:** automatic ranking, the engines file for arbitrary tools, egm on large jobs.
- **egm on large plans is fixed at plan time and capped at 3 focused reviewers** (contrarian, readiness, security), not 7, and not tied to a quota threshold mid-job.
- **Prerequisites go in a five-line table at the top of `SKILL.md`,** which Opus actually loads, and the README links to it.

**Rejected in round 2:**
- **Dropping automation entirely (zoom-out).** On the $20 plan the turn cost is real, and `advance.ps1` removes the runner's risks.
- **Requiring PowerShell 7 everywhere.** The main audience is on Windows, and a self-test that calls the helpers makes 5.1 support testable.
- **Auto-stashing the user's edits (comprehension).** Touching the user's uncommitted work is worse than queueing the task.

### Round 3 review: findings and resolutions (T1–T9)

**Status.** 3 focused lenses completed: design (agy), readiness (agy), structural (DeepSeek). Together: 27 findings, 10 Blockers. The reports are in `.conductor/results/misc-gf3-*.md`. All three converged on one point: R2 (`advance.ps1` as the worker's last act) does not work as written. Where a T-item conflicts with an R-item, the T-item wins.

#### T1. Who runs the pipeline: a clock pane plus idempotent `advance.ps1` (Blocker; all 3 lenses)

R2 broke in four ways:
- It ran inside the dying worker's pane, so any reviewer it spawned reported to the dying worker's address (spawn.ps1:109 uses `$HC_TERMINAL_ID`).
- It hit agent tool time limits.
- On Windows it held the worktree folder open, so the folder couldn't be removed.
- It could not be relied on: a free model that skips the step, or forgets to close itself, leaves the task hanging with no alert. Timers (question timeouts, agy refill waits, hang deadlines) had no host, because R2 deleted the only process that could be one.

**Resolution (Inventive "Cheap Dispensables", round 3 variant).** Logic and clock are separated:
- **All logic** lives in `advance.ps1 -All`: stateless, idempotent, and safe to run any number of times. It reads every task's state file plus `hc ls`, does each due transition, and exits.
- **The clock** is a `sh-pipeline` herdr pane, started by Opus at job start and restarted by `/conductor resume` when its heartbeat file is older than about 2 minutes. Its whole body is a loop: run `advance.ps1 -All`, write a heartbeat, wait about 20 seconds. It holds no state and makes no decisions, so a crash loses nothing.
- **Workers no longer run anything at the end.** Their done step is unchanged and works in any shell: write the results file, report, then `hc kill <me>`. The next clock tick notices "worker gone + results file present" and advances the task.
- **Every spawn is made from the clock pane, recorded as the job's pipeline address.** Reviewers and rework workers are children of that pane, not of a dying worker.
- **Opus's address is stored in `.conductor/state/job.json`** and updated on resume.
- This is the round-1 runner idea again, but with the round-2 objections answered: no logic in the loop, all state on disk, a visible pane, a heartbeat, and a restart rule.

#### T2. A full transition table instead of four lines of prose (Blocker; structural, readiness, design)

**Resolution.** The design document (egm-draft) must contain one table with state, who writes it, the guard, and the side effect. Agreed contents:
- **States:** `spawned -> done -> checked -> reviewing -> reviewed -> merged | queued | rework | dropped`. Chores: `spawned -> done -> closed`.
- **Every task carries a `wave_id`.**
- **`reviewers[]`** holds role, family, effort, address, verdict and status. `reviewed` requires every required reviewer to have passed: large jobs need both the main reviewer and the security reviewer. A dead reviewer means a new reviewer once, then `rework`.
- **`checked`:** `advance.ps1` commits the worker's changes on the task branch (workers still never commit), then runs `check.ps1`.
- **Deadlines:** every state has one. A hang moves to `rework` with failure class `worker_died` and goes into the inbox.
- **`queued: {reason, files}`** is retried on every tick.
- **Schema 1 is frozen with every field advance needs.** The self-test round-trips four examples: a plain task, a task with two reviewers, a queued task and a rework task.

#### T3. Locks and crash safety (Blocker; all 3 lenses)

A plain lock file stays behind when a process dies and blocks every later task. Read-decide-write and log appends race.

**Resolution:**
- **Locks are OS file locks,** opened with `[IO.FileStream]` and `FileShare.None`. The OS releases them when the process dies, so no stale locks.
- **Each pass takes two kinds of lock:** one lock per task around read-decide-write (state is re-read after the lock is taken), and one merge lock around integration.
- **Before each side effect** (spawn, commit, merge), an intent record is written to the state file, so a crash mid-step is detected and finished or undone on the next tick.
- **State writes go to a temporary file and then replace the original.** Outcome and inbox appends happen under the same lock.

#### T4. Approval identity and the merge sequence (Major; structural, design, readiness)

R5's rebase changes the worktree's HEAD and so invalidated the approval it was meant to keep.

**Resolution:**
- **Approval** = base SHA + `git patch-id` of the change. The guard asserts that the tree that was reviewed is the tree being merged.
- **Merge sequence**, run in `_integration`:
  1. `git checkout -B _int <user-branch>`
  2. `git merge --squash conductor/<task>`
  3. the combined check
  4. `git commit`
  5. in the main repo, `git merge --ff-only _int`
- **If the user's uncommitted edits touch those files,** step 5 refuses and the task becomes `queued: {reason: user-edits, files}`. Every tick retries it, and `status.ps1` lists it.
- **The job tag is unique per run:** `conductor/start-<job>-<timestamp>`.
- **Links in `_integration` are removed before each reset** (`.venv`, `node_modules`), so `git reset --hard` never follows them.

#### T5. Reviewer quota and the "capable and independent" rule, revised (Blocker; design, readiness, structural)

Within 10 points means agy coders are always reviewed by agy. That doubles agy use on standard jobs, triples it on large ones, and wasn't budgeted.

**Resolution:**
- **Standard, non-security tasks:** a Zen reviewer is allowed. Its adversarial tests are the main evidence, and a "pass" from a weaker reviewer counts only together with passing tests.
- **Security-touching and large tasks:** a fresh-context agy reviewer at the coder's effort or higher.
- **Reviewer input:** reviewers get the task file and the diff only, not other workers' results.
- **Before each wave,** reserve quota for the coders and their expected reviewers. When agy is at 0%, its reviews are queued until the refill (in the inbox, never failed), and Claude is never a silent substitute.
- **Reviewer tests** are written in `.conductor/state/<task>/tests/`, outside the worktree, which stays read-only. `check.ps1` runs them against the worktree. Tests that catch a real defect are added by `advance.ps1` as a separate commit on the task branch, and the allowed-files check exempts them.

#### T6. Privacy, revised (Blocker; readiness, structural)

**Resolution:**
- **A missing privacy field counts as `training: true`.** If the website feed breaks, no OpenRouter model gets code. "Unknown" applies only to providers OpenRouter doesn't describe at all, which is Zen today.
- **Consent** for an unknown provider is stored in `~/.config/conductor/consent.json`, naming each provider. It is asked again when the roster adds a new unknown provider.
- **`.conductor/private` blocks every free endpoint, whatever its flags.** Only the user's paid plans (agy, Claude) see project content.
- **The two cells that had no defined behaviour:**
  - a user with no agy and no code-eligible free model gets the exact refusal: *"No free model may receive code: run setup and allow Zen, or install agy."*
  - a private project with agy at 0% is paused, with a message in the inbox and a retry at agy's reset time.

#### T7. Questions, revised (Major; all 3 lenses)

A worker can't wait on a timer inside a tool call, and R3's timer had no host.

**Resolution:**
- The worker sends its question and proposed default with `ask.ps1`, which returns at once. `ask.ps1` writes the question to the state file and the inbox, and runs `hc send` to Opus only if `claude-status.json` shows more than about 10% left. The worker then waits as `blocked`, the existing mechanism.
- **The clock enforces the timeout:** after about 15 minutes with no answer, `advance.ps1` sends the worker *"No answer: proceed with your default and record it as an assumption."*
- Dependent tasks wait only for that task's merge.

#### T8. SKILL.md and merge.ps1 must change together with the pipeline (Major; structural)

The per-report review and merge steps in SKILL.md sections 5–6 would race with `advance.ps1`.

**Resolution:**
- SKILL.md drops per-report review and merge. Opus's job during a run becomes: read the inbox, decide exceptions, answer questions, and summarize waves.
- `merge.ps1` refuses to run unless called by `advance.ps1` holding the merge lock. Manual `-Rollback` still works.
- Done reports to Opus become informational only. The state file is the trigger.

#### T9. Platform and staging details (Major/Nit; all 3 lenses)

**Resolution:**
- **`platform.ps1` gains these helpers:**
  - force TLS 1.2 (PowerShell 5.1 defaults to older versions);
  - a wrapper that keeps git's and pytest's stderr from being treated as fatal;
  - folder removal that doesn't follow links;
  - finding the main repo from a worktree (`git rev-parse --git-common-dir`);
  - `Write-Json` that keeps one-item arrays as arrays (`ConvertTo-Json -InputObject (,$x)`) and writes to a temp file before replacing the original.
- **Testing:** the self-test runs under 5.1 locally, and a CI matrix covers Windows 5.1, Windows 7 and Linux `pwsh`.
- **Engines in v2.0:** a built-in engine table ships with v2.0 and the status mod reads it. User-editable engines stay in v2.1.
- **Build order fix:** `roster.ps1`, chores and questions come before `advance.ps1`, so each step works on its own.
- **Upgrade from v1:** setup deletes the old `.conductor/.gitignore` (`*`), drains v1 worktrees, keeps `conductor.tier` filled, and asks for a herdr restart when the mods change.

### Round 4 review: findings and resolutions (U1–U11)

**Status.**
- **Lenses:** 7 of 7 completed: design, readiness, inventive and codebase on agy; zoom-out and structural on DeepSeek; comprehension on HY4.
- **Findings:** about 90, 20 of them Blockers. Reports in `.conductor/results/misc-gf4-*.md`.
- **Fact check:** Zen's policy, in `.conductor/results/web-zen-policy.md`.
- **Verdict:** every lens answered "not ready" for the same reason: the task lifecycle and the clock pane's contract weren't frozen.

The U-items freeze them. Where a U-item conflicts with an earlier item, the U-item wins. This is the input to the design document.

#### U1. Task birth and later waves (Blocker; zoom-out, comprehension, structural, readiness, inventive)

Nothing created the first state file, and nothing spawned wave 2 without Opus.

**Resolution:**
- Opus writes `plan.md`, then runs `advance.ps1 -Plan`. That creates one state file per task in state `todo`, with `depends_on`, `role`, `size` and the allowed-files list taken from the task file's `# Files` section.
- Every clock tick spawns any `todo` task whose dependencies are all `merged`. Later waves therefore need no Opus turn.
- "Wave" is no longer a stored ID. The wave summary is sent when no task is active.

#### U2. Parent, reporting address and the clock's lifetime (Blocker; zoom-out, codebase, structural, inventive, comprehension)

herdr ends a terminal when its parent's program ends, and types notes into the parent. A reviewer spawned by the clock would report to the clock, and would die when the clock restarts.

**Resolution.** herdr's own flags (`hc run --help`) solve it:
- **Every spawn passes `--parent <opus address from job.json> --outlive-parent --no-notify`.** So reports go to Opus, a closed Opus pane or clock pane no longer kills workers, and a worker's exit no longer types a note into Opus's pane, costing no Opus turn. The clock detects exits instead.
- **The clock pane itself starts with `--outlive-parent`.**
- **Only one clock:** it holds an OS file lock (`.conductor/state/clock.lock`) for its lifetime. Resume first looks for a live `sh-pipeline` in `hc ls` and starts one only if none holds the lock.
- **The clock exits on its own** when every task is `merged`, `dropped` or `failed`.
- **Opus's address** lives in `job.json`, updated by resume. If `hc send` fails (Opus closed), the message stays in `inbox.jsonl`.

#### U3. A clock that survives slow checks, sleep and errors (Blocker; design, readiness, codebase, inventive, comprehension)

**Resolution:**
- **Each tick runs `advance.ps1 -All` as a short child process.** Errors are caught and written to the inbox, so the loop never dies from them.
- **The heartbeat** is written before and after each tick.
- **Slow work never runs inside a tick.** `check.ps1` and the integration check run as their own short-lived `sh-check-<task>` panes; the task waits in `checking` / `merging` and the tick only looks at the result.
- **After a laptop sleep,** a tick gap over 2 minutes shifts every deadline by the gap, so healthy workers aren't declared dead.
- **On Linux,** the clock and check panes start through the platform helper with `pwsh`, not `powershell`.

#### U4. The frozen transition table (Blocker; all 7 lenses)

| State | Written by | Moves on when | Side effect |
|---|---|---|---|
| `todo` | `advance -Plan` | all `depends_on` merged, and the engine has quota | spawn coder (`spawned`) |
| `spawned` | advance | worker gone and results file present | parse its `STATUS` line |
| `done` | advance | STATUS = done | revert edits outside allowed files; commit worker changes on the task branch; start `sh-check` (`checking`) |
| `checking` | advance | check pane finished | pass, then `checked`; fail, then `rework` |
| `checked` | advance | size small: straight to `merging`; standard or large: spawn 1 reviewer | `reviewing` |
| `reviewing` | advance | `review-<role>.md` written, first line `pass` or `fail` | pass, then `reviewed`; fail, then `rework` |
| `reviewed` | advance | merge lock free | start integration (`merging`) |
| `merging` | advance | integration pane finished | pass, then fast-forward the user's branch (`merged`, record SHA); user edits in the same files, then `queued{user-edits}`; squash conflict or check fail, then `rework` |
| `rework` | advance | first time: spawn the next rung of the ladder with the failure written into the task (`spawned`) | second time: `failed` plus inbox |
| `queued{user-edits\|quota}` | advance | retried each tick | none |
| `waiting{question\|quota}` | `ask.ps1` / advance | answer, timeout or quota reset; deadlines paused | back to the previous state |
| `merged` / `dropped` / `failed` | advance / Opus | terminal | none |

More rules:
- STATUS `blocked` keeps the worker live in `waiting`.
- STATUS `failed` goes to `rework`.
- A worker gone with no results file goes to `rework` with class `worker_died`.
- Chores: `todo -> spawned -> closed`.
- Automatic rework happens once, then Opus decides, so the R3/A1 contradiction is gone.

#### U5. Review in v2.0 is verdict-only, at most one reviewer (Blocker; design, codebase, readiness, inventive, structural)

Reviewer tests changed the branch after approval, collided between two reviewers, and broke test discovery. Two reviewers on large jobs used up agy.

**Resolution:**
- **One reviewer for standard and large work.** For large or security-touching tasks, the reviewer's checklist includes the security points, and the reviewer is a fresh agy at the coder's effort or higher. Otherwise Zen may review.
- **The reviewer writes `.conductor/state/<task>/review-<role>.md`.** Its first line is `pass` or `fail`, followed by up to 5 findings with the offending lines. Nothing the reviewer does changes the branch.
- **Reviewer-written tests and the separate security reviewer** move to v2.1.

#### U6. Approval identity (Blocker; codebase, structural, design)

**Resolution:**
- **Approval** = the `git patch-id` of the task branch's change against its merge-base, recorded when the reviewer passes. Nothing changes the branch after review (U5), so the patch-id stays valid when other tasks move the user's branch.
- **In `merging`,** the patch-id of the squashed change is recomputed. If it differs, the squash conflicted or was altered, and the task goes to `rework`.

#### U7. Scope cut for v2.0 (Major; all 7 lenses agree on most of it)

**Moved to v2.1:**
- `outcomes.jsonl` and automatic ranking (each state file keeps its own `attempts[]`);
- live OpenRouter fetching, website scraping and benchmark matching;
- per-wave quota reservation;
- reviewer tests;
- the second reviewer;
- user-editable engines.

**v2.0 ships a static roster table** in the repo: engine, model, role, benchmark index, and privacy as published:
- **Code:** agy (Hydrogen), `zen-deepseek` and `zen-hy`. Both Zen models are documented as "zero retention, not used for training".
- **Chores only:** `zen-mimo` (policy not stated), and `oc-*` / NVIDIA models (logged, used for training).

**Quota rule:** with agy under 20%, non-pinned work goes to Zen. With agy at 0%, agy-only work waits in `waiting{quota}` until agy's reset time.

**The setup notice states:**
- OpenCode may use content from unpaid accounts to improve its own service;
- `.conductor/private` keeps project content away from all free endpoints.

#### U8. Where the allowed-files list lives (Major; codebase)

**Resolution:** the task file's `# Files` section is the source. `advance -Plan` copies it into the state file, and `check.ps1` and `advance` read it from there.

#### U9. Upgrading a repo from v1 (Major; readiness)

**Resolution:**
- **The first v2 spawn in a repo** does the version check, deletes the old `.conductor/.gitignore` (`*`), and moves the per-run folders into `.git/info/exclude`.
- **Open v1 worktrees** go to Opus as one inbox item: finish them with the v1 commands, or drop them.
- **Setup** handles only the global parts (mods, settings).

#### U10. Build order as vertical slices (Major; design, readiness, inventive, codebase)

Each slice works with the rest of v1 still in place:
1. **`platform.ps1`:** a Linux-safe `spawn.ps1` (shell panes through `pwsh`), the self-test under both shells, the setup Linux section, and `pwsh` in the status mod.
2. **Static roster and roles:**
   - the roster table;
   - role-based `routing.md` and `spawn.ps1 -Role` (with `-Tier` kept as an alias);
   - Zen privacy in the table and `.conductor/private`;
   - chore isolation and copying `project.md` into worktrees.
3. **`check.ps1` and the integration-worktree `merge.ps1`.** These can be used by hand with the v1 flow.
4. **State files and launching.**
   - state files plus `advance -Plan`, `status.ps1`, `spawn.ps1 -Review`;
   - the `--parent` / `--outlive-parent` / `--no-notify` spawn flags;
   - repo migration (U9).
5. **`advance.ps1 -All`, the clock pane and `ask.ps1`,** together with the SKILL.md, worker.md and merge.ps1 changes (T8).
6. **Tiling.** Keep the custom tiling, or delete it if herdr's own placement is good enough. This is checked during slice 1.

#### U11. Facts settled this round

- **Zen data policy** (`opencode.ai/docs/console/models/`, doc updated 2026-12-04): `deepseek-v4.1-flash-free` and `hy4-flash-free` are zero retention and not used for training; `mimo-v2.6-flash-free` is unstated; NVIDIA, big-pickle and the alpha models are logged or used for training. "Works without agy" holds through `zen-deepseek` and `zen-hy`.
- **herdr `hc run`** supports `--parent`, `--outlive-parent`, `--no-notify` and `--rm`. That is the basis of U2.
- **Still unverified:** `hc` on Linux. A Linux user must run the self-test once before Linux is called supported.

## Goals vs. Non-Goals

* **In-Scope Goals (v2.0, "core"):**
  - **Platform.** `scripts/platform.ps1` owns every OS and PowerShell difference: links, file permissions, paths, the herdr data folder, `pwsh` vs `powershell`, and JSON read/write without a byte-order mark. The self-test calls every helper under 5.1 and 7. `setup.ps1` has a per-OS install section. Linux runs on `pwsh` 7, inside herdr.
  - **State.** One `.conductor/state/<task>.json` per task with schema 1:
    - states `spawned -> checked -> reviewed -> merged | rework | dropped`;
    - approval stored as a field;
    - `attempts[]` holding model, herdr address, failure class and merge SHA.

    Plus an append-only `outcomes.jsonl`. These are the only status source, read by `status.ps1` and the status bar.
  - **Merging.** A fixed integration worktree with dependencies linked. Squash merge, then the combined check, secret scan and name-collision check, then one commit per task on the user's branch. Plus:
    - a tag at the start of each job;
    - `-Rollback <task>`;
    - tasks touching files outside their list fail;
    - a busy file in the user's own folder queues the task instead of stalling the job.
  - **Pipeline (T1–T3):** idempotent `advance.ps1 -All`, driven by a `sh-pipeline` clock pane that has a heartbeat and is restarted by resume. It follows a transition table with `reviewers[]`, deadlines and `queued`. OS file locks, intent records and atomic writes protect it. Opus is woken only for exceptions, through `inbox.jsonl`.
  - **Checks and review.** Script checks first, plus protected test and linter configs. Model review per size (small 0, standard 1, large 1 plus security), done by a capable, independent fresh worker. That worker writes adversarial tests and a verdict, and never silently falls back to Claude. `spawn.ps1 -Review <task>` opens the coder's worktree read-only.
  - **Model list.**
    - The documented OpenRouter API comes first; the website endpoints only add detail.
    - Privacy has three levels: `training: true` never gets code; unknown gets code only after one-time consent, and never in private projects.
    - The cache lasts 48 hours.
    - Circuit breakers are shared across projects and reset at each engine's own reset time.
    - Every role change prints a line.
    - Before a wave, there must be enough agy quota for all its workers.
  - **Roles.** Opus picks a role; the roster resolves engine and model. Size is small, standard or large; chores have none. `routing.md` lists roles only.
  - **Chores.** Run from an empty temp folder, with shell and write tools off for untrusted material where the engine allows. Project `git status` is checked at completion.
  - **Questions.** Each carries a proposed default. Opus answers from `project.md` or relays to the user. After a timeout the worker proceeds on its default and logs the assumption, and only dependent tasks wait.
  - **Project rules.** `.conductor/project.md` is copied into each worktree. Conductor's files are the only authority, and repo instruction files are context. Ignore rules live in `.git/info/exclude`, so `project.md`, `private` and `version` can be committed.
  - **Migration and onboarding.** A `.conductor/version` marker and versioned herdr mods. A five-line prerequisites table at the top of `SKILL.md`.
* **v2.1 (after v2.0 has run real jobs):** automatic ranking from the outcome log (after about 8–10 results per model and role), the engines file for arbitrary agent tools plus `engines-test.ps1`, and egm on large plans (3 focused reviewers, decided at plan time).
* **Out-of-Scope Non-Goals:**
  - macOS.
  - Running without herdr.
  - Paid OpenRouter or Zen models.
  - Opus subagents.
  - Node/npm.
  - Logic or state inside the clock loop (the clock only calls `advance.ps1 -All`).
  - Latency/uptime probing of OpenRouter endpoints.
  - A hand-written model table as routing fallback.
  - ECC's agent catalogue, hooks or Rust control plane.
  - ICM's numbered stage folders.
  - mcpfs's FUSE mounts.
  - Writing to the user's `AGENTS.md` / `CLAUDE.md`.
  - Human approval gates after the first spawn.
  - Auto-stashing the user's uncommitted edits.

## Alternatives Weighed

- **Always two reviewers from different families (original hypothesis):** rejected by the review (A1). Only two usable families exist, and it uses up agy. Replaced by risk-triggered review of 0 or 1 reviewers.
- **Keep the hand-written model table plus a warning when a model disappears (zoom-out):** kept as the fallback when OpenRouter can't be reached. Rejected as the main design, because the user asked for selection driven by benchmarks, and the documented API gives the benchmark index.
- **Undocumented website endpoints as the main source (original):** rejected. They only add detail; the documented API comes first (A2).
- **Per-endpoint privacy filter vs a blunt warning only (zoom-out):** kept the filter but inverted it: unknown counts as unsafe (A2). Kept the blunt setup warning as well.
- **Project rules in `AGENTS.md` (D13.2):** rejected (A5).
- **Require PowerShell 7 everywhere and drop 5.1 (structural):** rejected for now. The user earlier ruled out a PowerShell 7 requirement on Windows. Kept as the option to revisit if the platform helper grows past a few functions.
- **Defer Linux until the Windows version is proven (zoom-out):** partly taken. Verifying `hc` on Linux is the first step, and the platform helper is written from day one so no Windows-only call spreads further.
- **Smoke-test tryouts for every new free model (original D5):** replaced by earning trust through chores plus a latency and uptime filter (A9).
- **Routing changes after 3 results (D13.8):** raised to about 8–10, with circuit breakers kept separate (A9).
- **Merge each task straight onto the user's branch with `--no-ff` (current merge.ps1):** rejected. Integration merge, then one squashed commit (A7).
- **Opus drives every step by hand (v1):** replaced on the green path by a runner (A10). Rejected the fully autonomous version: Opus still reviews blocking findings and writes the final summary.
- **egm swarms of 7 free workers for every large idea (D10):** kept for large jobs only, and only while agy quota is above about 50%. Otherwise 1 contrarian worker attacks the plan.

- **Long-lived runner process (round 1 resolution A10):** rejected in round 2 (R2). Replaced by the stateless `advance.ps1`, run by each worker as its last act.
- **"Reviewer must be a different family" (settled decision 3):** rejected in round 2 (R1). Replaced by "capable and independent": a different family only within about 10 benchmark points, otherwise the same engine at a different effort level, plus adversarial tests.
- **Two privacy levels (A2):** replaced by three (R1): unknown policy gets code only after consent.
- **Squash merge in the user's own folder (A7):** replaced by a fixed integration worktree (R4).
- **Approval pinned to the user's HEAD (A8):** replaced by the worktree's own HEAD plus diff (R5).
- **"Skip a rate-limited model for the day" (A9):** replaced by "skip until its own reset time" (R9).
- **egm with 7 reviewers when agy is above 50% (settled decision 3):** replaced by 3 reviewers decided at plan time, in v2.1 (R14).

- **`advance.ps1` run by each worker as its last act (R2):** rejected in round 3 (T1). Wrong pane for spawns, tool time limits, a locked folder on Windows, and no host for timers. Replaced by a clock pane that only calls the idempotent `advance.ps1 -All`.
- **One plain lock file (R2):** replaced by OS file locks that are released when the process dies, plus intent records (T3).
- **Approval by worktree HEAD (R5):** replaced by base SHA + `git patch-id` (T4).
- **Same-engine agy review whenever Zen is more than 10 points weaker (R1):** replaced by Zen with adversarial tests for standard non-security work, and agy only for security and large work (T5).

## Key Decisions & Staging for Next Steps

**Round 4 replaces the staging below.** The design document is built from U1–U11, with T1–T9 and R1–R14 where U doesn't override them, and the "Goals" section minus the U7 cuts. The build order is U10.


1. **Before any code:**
   - check Zen's data policy (it decides whether "works without agy" holds);
   - check `hc` on Linux;
   - check whether herdr's own pane placement is good enough to delete the custom tiling.
2. **v2.0 build order** (each step usable on its own):
   1. `platform.ps1` with JSON helpers, and a self-test under 5.1 and 7.
   2. State files and `outcomes.jsonl` (schema 1), version marker, `.git/info/exclude`.
   3. Integration worktree merge, rollback and job tag.
   4. `check.ps1` (protected configs, secret scan, name collisions) and `spawn.ps1 -Review`.
   5. `roster.ps1` (documented API first, missing privacy field means trains on prompts, consent file, 48-hour cache, shared circuit breakers) and role-based `routing.md`.
   6. Chore isolation, `ask.ps1` questions, `project.md` copied into worktrees, `status.ps1`, the prerequisites table.
   7. `advance.ps1 -All` with the transition table, locks and inbox, the `sh-pipeline` clock pane, and the matching SKILL.md and merge.ps1 changes (T8).
   8. Linux: the setup section and status-mod fixes.
3. **v2.1:** automatic ranking, engines file plus `engines-test.ps1`, egm on large plans.
4. **Settled decisions as they stand after round 2:**
   - a clock pane that only calls an idempotent `advance.ps1 -All` (T1);
   - PowerShell 5.1 on Windows and `pwsh` 7 on Linux;
   - reviewers 0/0/1/1 plus security per size: Zen with adversarial tests for standard non-security work, fresh agy for security and large work, reviewer quota reserved (T5).
5. **Carry forward unchanged:** D3, D6 (now isolated), D7, D9, D12, D13.1, D13.3–D13.7, D13.9, D13.10, D14.1–D14.5, D15.2–D15.4.
