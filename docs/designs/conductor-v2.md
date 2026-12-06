# Conductor v2: unattended pipeline, role-based routing, Linux

*   **Author:** c0mbateRxd
*   **Status:** Proposed (design review applied)
*   **Date:** 2026-12-06

Predecessor: [conductor-v2/concepts_brief.md](conductor-v2/concepts_brief.md). The full record is in [conductor-v2/](conductor-v2/README.md). Items like U4 or T3 refer to that brief.

--------------------------------------------------------------------------------

## Overview

Conductor is a Claude Code skill. Opus (the orchestrator) plans a job and splits it into tasks. Free worker agents in visible herdr panes then code, test and research. The workers run on agy (Gemini Hydrogen), OpenCode Zen and OpenRouter free models.

In v1, Opus does every routine step by hand. For each finished task it reads the report, runs the check, reviews the diff, merges and spawns the next task. Every one of those steps costs an Opus turn.

v2 moves the routine steps into scripts, driven by a small clock pane, so that a job keeps moving while the user is away. Opus is woken only for questions, failures and a short summary when the work runs out.

v2 also replaces fixed tiers with roles, and keeps a static roster of free models with their benchmark scores and data policies. It runs on Linux as well as Windows, always inside herdr.

## The Problem

The target user has the Claude $20 plan. Many also have Gemini Pro (agy) for 18 months through Jio, and they watch long jobs from the herdr phone remote. Four things break for them in v1:

1. **Opus's 5-hour window runs out first.** Each finished task costs about three Opus turns: read the report, check and review, merge. A 12-task job spends most of the window on bookkeeping.
2. **Nothing moves while Opus is idle or out of quota.** If a worker finishes at 2 a.m. and Opus is at 0%, the job stops.
3. **Model choice is hard-coded.** spawn.ps1 has a 13-line tier switch, and `routing.md` names models by hand. When free models change, as they do weekly, both go stale. The data policies (which providers train on prompts) aren't tracked at all.
4. **Windows only.** Junctions, `powershell`, `%LOCALAPPDATA%` and registry edits are wired into the scripts.

The solution:
- per-task state files on disk;
- one idempotent script (`advance.ps1`) that moves tasks through a fixed transition table;
- a clock pane that runs that script every 20 seconds;
- a static roster that routing reads;
- a small platform layer.

## Goals

*   A job with independent and dependent tasks runs from plan to merged without Opus turns, except at four points: questions the scripts can't answer, a task that failed twice, a merge blocked by the user's own edits, and one summary when no task is active.
*   For a job where every task passes on its first try, Opus spends about 1 turn per task or fewer, not about 3.
*   Every merged change passed a check command. Standard and large tasks also passed one independent reviewer. Nothing reaches the user's branch unchecked.
*   No project code goes to a model whose provider is documented to train on it, or whose policy is unknown, unless the user agreed for that provider. `.conductor/private` keeps project code on the user's paid plans only (agy, Claude).
*   A crash, a closed pane, a laptop sleep or a closed Opus session loses no work. `/conductor resume` continues from the state files.
*   The same scripts run on Windows PowerShell 5.1, PowerShell 7 on Windows, and `pwsh` on Linux, inside herdr.
*   A user without agy gets a working (weaker) setup on Zen's no-training models.

## Non-Goals

*   **No paid models:** no Opus subagents or forks, and no paid OpenRouter or Zen models.
*   **No live model discovery in v2.0:** no live OpenRouter fetching, website scraping, benchmark matching or automatic re-ranking from past results. The roster is a static file updated by hand (v2.1).
*   **No reviewer-written tests, no second reviewer, and no per-wave quota reservation** (v2.1).
*   **No user-editable engine definitions** (v2.1). Adding an engine means editing `reference/roster.json` and the engine switch in spawn.ps1.
*   **Not supported:** running outside herdr, and Node/npm as a requirement.
*   **No task logic in the clock pane.** It calls `advance.ps1 -All`, measures the gap since the last tick, and stops on exit code 3.

## Open Questions

*   **Is herdr's built-in pane placement good enough** to delete the custom tiling (spawn.ps1 lines 143–185, which reads `docs.json`)? Default until checked in slice 1: keep it on Windows and skip it on Linux.
*   **Does `hc` behave the same on Linux?** U2 was verified on Windows on 2026-12-06: `--parent t1 --outlive-parent --no-notify` children outlive their spawner, can `hc send` to Opus, and type no exit note. Linux is "supported" only after one Linux user runs `selftest.ps1` and a dummy job.
*   **Deadline defaults:** coder 30/60/120 minutes by size, check 20, review 45, merge 20, question 15. These are guesses, to be tuned after the first real jobs.
*   **When Zen's free models expire** ("free for a limited time"): the roster marks them, and routing falls back to agy. Users without agy are then left with chore-only models and get the U7 refusal. Accepted for v2.0.

### Where this draft differs from the brief (egm Step 6.1)

1. **Approval.**
   - Brief U6: "Approval = the `git patch-id` ... recomputed in merging".
   - Draft: approval is the branch tip SHA.
   - Reason: tested on 2026-12-06, a nearby merge changes the patch-id (Alternative E).
2. **Who holds the merge lock.**
   - Brief T3/T8: "`merge.ps1` refuses unless called by `advance.ps1` holding the merge lock".
   - Draft: `merge.ps1` runs in its own pane and takes the lock itself.
   - Reason: a tick process is short-lived and can't hold a lock across ticks.
3. **Done reports.**
   - Brief T8: done reports to Opus become informational.
   - Draft: workers send no done report at all.
   - Reason: each `hc send` still costs an Opus turn.
4. **Reviewer verdict path.**
   - Brief U5: `.conductor/state/<task>/review-<role>.md`.
   - Draft: `.conductor/results/rev-<task>.md` in the worktree.
   - Reason: the same place every worker already writes, and inside its working folder.
5. **States.**
   - Brief U4 listed `done` and `checked` as stored states.
   - Draft: they are steps inside one pass, with `checking` and `merging` waiting on panes.

## Critical User Journeys (CUJs)

### CUJ 1: Unattended build, watched from a phone

*   **Given**:
    - a git repo with a clean working tree;
    - agy installed, with the five-hour quota above 20%;
    - Zen consent recorded;
    - Opus with the conductor skill inside herdr.
*   **When**:
    1. The user describes a feature and leaves.
    2. Opus brainstorms if needed and writes six task files: four independent, two depending on others.
    3. Opus runs `advance.ps1 -Plan`, starts the clock, and ends its turn.
*   **Then**:
    - **The four independent tasks spawn on the first tick.** Each gets its own worktree.
    - **Each finished task goes through check, review if standard or large, and integration merge into the user's branch,** with no Opus turn.
    - **The two dependent tasks spawn as soon as their dependencies are merged.**
    - **When no task is active,** Opus gets one message, for example "6 merged, 0 failed", and replies with a summary.
    - **On the phone,** the user sees panes appear and close, plus the status line.

### CUJ 2: A worker needs an answer while the user is away

*   **Given**: a coder hits an ambiguity, and Opus's five-hour window is below 10%.
*   **When**: the worker runs `ask.ps1` with its question and a proposed default.
*   **Then**:
    - The question is written to the task's state and to `inbox.jsonl`, and the worker waits.
    - No `hc send` goes to Opus, so no Opus turn is spent.
    - After 15 minutes (time asleep not counted), the clock tells the worker to go ahead with its default and record that as an assumption.
    - When Opus resumes, it sees the question and the assumption in the inbox.

### CUJ 3: A task fails its check

*   **Given**: a coder on `agy-medium` reports done, but its check fails.
*   **When**: the clock reads the check result.
*   **Then**:
    - The task moves to `rework`.
    - A `-r2` worker is spawned on the next rung of the ladder, with the failure output added to its task. It works in the same worktree.
    - If that one also fails, the task becomes `failed` and goes into the inbox, and dependent tasks stay `todo`.
    - Opus decides: rewrite the task, drop it, or do it differently.

### CUJ 4: Laptop sleeps overnight

*   **Given**: three workers are running, and the laptop sleeps for 6 hours.
*   **When**: it wakes, and the clock ticks.
*   **Then**:
    - The tick sees a gap of more than 2 minutes and moves every deadline later by the gap. No healthy worker is declared dead.
    - Workers that died during sleep (no pane, no results file) go to `rework` with class `worker_died`.

### CUJ 5: The user edits files during a job

*   **Given**: task B's integration merge is ready, and the user has uncommitted edits in a file B changes.
*   **When**: `merge.ps1` runs `git merge --ff-only` in the main repo, and git refuses.
*   **Then**:
    - B becomes `queued{user-edits, files}`, and every tick retries it.
    - `status.ps1` shows which files block it.
    - Once the user commits or stashes, the next tick merges B.

### CUJ 6: Linux user without agy

*   **Given**: Linux with herdr, `pwsh` and OpenCode; no agy.
*   **When**: the user runs setup, then a job.
*   **Then**:
    - Setup records consent for OpenCode Zen and shows Zen's terms note.
    - Coders run on `zen-deepseek` / `zen-hy`, and reviews run on the other of the two.
    - If both Zen models are unavailable, spawning stops with: *"No free model may receive code: run setup and allow Zen, or install agy."*

## Technical Plan (Architecture)

### Components

```text
                 Opus (t1)                         the user (phone)
   plan.md, tasks/*.md  |  answers via ask.ps1         | sees panes + status mod
                        v                              v
              advance.ps1 -Plan  ──>  .conductor/state/*.json  <── status.ps1
                                             ^   |
   sh-pipeline pane (clock)                  |   v
   loop: advance.ps1 -All ; heartbeat ; wait 20 s
                                             |
          ┌────────────────┬─────────────────┼────────────────┐
          v                v                 v                v
   coder panes       sh-chk-<name>       rev-<name>       sh-mrg-<name>
   (worktree,        check.ps1 -Name     reviewer,        merge.ps1 -Name
    writes results)  writes check.json   writes verdict   (holds merge.lock)
```

All panes are spawned by `advance.ps1` through `spawn.ps1` with `--parent <opus> --outlive-parent --no-notify`. Opus's address is read from `job.json`:
- **Parent is Opus:** workers count as Opus's children.
- **`--outlive-parent`:** a closed Opus pane or clock pane kills nothing.
- **`--no-notify`:** pane exits don't type notes into Opus's pane, so they cost no Opus turns. The clock detects exits itself through `hc ls`.

### Files on disk

| Path | Written by | Contents |
|---|---|---|
| `.conductor/project.md` | Opus | Project facts and `check:` (the whole-project check command). Copied into every worktree. |
| `.conductor/plan.md` | Opus | The plan in prose (no status table: the state files are the only status). |
| `.conductor/tasks/<name>.md` | Opus | One task, with a `# Meta` line (below). |
| `.conductor/state/job.json` | `advance -Plan` / `-Resume` | `{schema:1, opus, branch, tag, started}` (`branch` is the user's branch at `-Plan`) |
| `.conductor/state/<name>.json` | advance only | Task state (schema below). |
| `.conductor/state/<name>/` | check, merge, ask, advance | `check.json`, `check.log`, `merge.json`, `question.json`, `answer.json`, `stray/` |
| `.conductor/state/inbox.jsonl` | advance, ask | One line per exception: `{at, task, kind, text, sent}` |
| `.conductor/state/heartbeat` | clock | Last tick time. |
| `.conductor/state/*.lock` | holders | OS file locks: `clock.lock`, `merge.lock`, `<name>.lock` |
| `.conductor/wt/<name>/` | spawn | The task's worktree, on branch `conductor/<name>`. |
| `.conductor/chore/<name>/` | spawn | Empty folder for a chore (no project files). |
| `.conductor/version` | first v2 spawn | `2` |
| `.conductor/state/quota.json` | roster.ps1 | The last `agy usage` result and its time (5-minute cache). |
| `~/.config/conductor/consent.json` | setup | `{opencode-zen: {allowed, at}}` |
| `~/.config/conductor/circuit-breakers.json` | advance | `{<tier>: until}`. Zen and OpenRouter daily caps last until the next 00:00 UTC; any other limit lasts 1 hour. |

`.conductor/` is listed in `.git/info/exclude`. The old v1 `.conductor/.gitignore` (`*`) is deleted on migration.

### Task file format

```text
# Meta role=coder size=standard depends=code-db,code-api security=no
```

- **`role`:** `coder | chore | researcher | vision`. `kind` is `chore` exactly when the role is `chore`.
- **`size`:** `small | standard | large`.
- **`depends`:** a comma list of task names, or empty.
- **`security`:** `yes` for auth, data, money or deletes.
- **`# Files`:** one repo-relative path per line, using forward slashes. A line may be a glob, matched with PowerShell `-like` against forward-slash paths.
- **`# Check`:** the first non-empty line under the heading is the command.
- **Task names** are `<category>-<suffix>` and at most 22 characters in total, so that `<name>-r2` (25) and `sh-chk-<name>` / `sh-mrg-<name>` (29) fit herdr's 32-character limit. `advance -Plan` refuses longer names.
- **Pane names derived from a task** use the full task name. For example, `code-auth` gets `sh-chk-code-auth`, `rev-code-auth` and `sh-mrg-code-auth`. Two tasks never collide.
- **`.conductor/project.md`** holds project facts, plus one line `check: <command>` that runs the whole-project check. Opus writes it before `-Plan`.

### Task state, schema 1

```text
{ schema: 1, name, kind: task|chore, role, size, security, depends_on: [], files: [],
  state, prev_state, since, deadline, attempt: 1|2, pane_tries: 0|1,
  tier, address, pane, branch, approved_tip, merged_sha,
  review: { name, tier, base_tip, tries: 0|1, verdict },
  waiting: { on: question|quota, question, default, asked_at, until },
  queued:  { reason: user-edits, files: [] },
  intent:  { action, target, at },
  attempts: [ { tier, result, class, at } ] }
```

- **`pane`:** the name of the pane the task is currently waiting on (coder, `sh-chk-*`, `rev-*` or `sh-mrg-*`).
- **`pane_tries`:** counts re-runs of a dead check or merge pane, and is reset on every state change.

The failure classes are:
- `check_failed`
- `review_failed`
- `worker_failed`
- `worker_died`
- `merge_conflict`
- `tip_moved`
- `no_tier`
- `infra`

`rate_limited` is recorded in `attempts[]` but is not a failure (see the table).

**A pane is gone** when its name is absent from `hc ls --json`, or present with `state` other than `live`. That matches spawn.ps1's existing check. advance runs `hc rm` on gone panes after it has handled them.

### Transition table (one `advance.ps1 -All` pass)

`advance.ps1` is the only writer of `<name>.json`. For each task, the pass:
1. takes `<name>.lock` with a non-blocking try, skipping the task if it's busy;
2. re-reads the state;
3. applies the first matching row;
4. writes the state atomically.

"Respawn" means: spawn the same pane again with the same inputs, using `pane_tries`. A second death of a script pane (check or merge) is `failed` (`infra`) plus an inbox item. It is not the coder's fault, so no rework is spent.

| State | Moves when | Next state and side effect |
|---|---|---|
| `todo` | every `depends_on` is `merged`, and `Select-Tier` returns a tier | write intent; spawn coder (or chore); `spawned` |
| `todo` | dependencies merged; no tier eligible only because of quota or breakers | `waiting{quota, until}` (the earliest reset among the blocked tiers) |
| `todo` | dependencies merged; no tier eligible for privacy or consent reasons | `failed` (`no_tier`), with the refusal text in the inbox |
| `todo` | a dependency is `failed` or `dropped` | stays `todo`; listed in the summary as blocked |
| `spawned` | pane gone and results file present | parse its first line (below) |
| `spawned` | pane gone and no results file | `rework` (`worker_died`) |
| `spawned` | deadline passed and pane live | read the last 20 lines; kill the pane; rate-limit text, then the rate-limit row; otherwise `rework` (`worker_died`) |
| (rate limit) | pane shows a daily-cap or usage-limit error | set the breaker; record `rate_limited`; same `attempt`; spawn on the next eligible tier for that attempt, or `waiting{quota}` if none |
| (parse) `STATUS: done` | chore | `closed` |
| (parse) `STATUS: done` | task | revert tracked changes outside `files`; move untracked files outside `files` to `state/<name>/stray/` and list them in the inbox; commit on the task branch; spawn `sh-chk-<name>`; `checking` |
| (parse) `STATUS: failed` or `blocked`, or no valid first line | always | `rework` (`worker_failed`); the results file is added to the rework task |
| `checking` | `check.json` present | exit 0, size small and `security=no`: `approved_tip` = branch tip, then `reviewed`. Exit 0 otherwise: spawn reviewer with `review.base_tip` = tip, then `reviewing`. Exit not 0: `rework` (`check_failed`) |
| `checking` | pane gone without `check.json`, or deadline | respawn |
| `reviewing` | reviewer pane gone | worktree check (below) fails, or no valid verdict file: void (reset the worktree to `base_tip`; one new reviewer if `review.tries` = 0, else `failed` (`infra`) plus inbox). `pass`: `approved_tip` = `base_tip`, then `reviewed`. `fail`: `rework` (`review_failed`), findings added to the rework task |
| `reviewing` | deadline passed | kill the reviewer; treat as void |
| `reviewed` | no other task is in `merging` | spawn `sh-mrg-<name>`; `merging` |
| `merging` | `merge.json` present | see "Merge results" below |
| `merging` | pane gone without `merge.json`, or deadline | respawn |
| `queued{user-edits}` | every tick | back to `reviewed` |
| `rework` | `attempt` = 1 and a tier is eligible for attempt 2 | write `<name>-r2.md` (the task plus the failure); spawn in the same worktree; `attempt` = 2; `spawned` |
| `rework` | `attempt` = 1 and no tier is eligible | `waiting{quota}`, then back to `rework` |
| `rework` | `attempt` = 2 | `failed`; inbox |
| `waiting{question}` | `state/<name>/answer.json` present | back to `prev_state` |
| `waiting{question}` | 15 minutes passed (deadline paused during sleep) | `hc send` the default instruction to the worker; write `answer.json {timeout}`; back to `prev_state` |
| `waiting{quota}` | `until` passed | back to `prev_state` |
| any non-terminal state | `state/<name>/question.json` is newer than the last handled one | `waiting{question}` with `prev_state` set (the worker stays live) |
| `failed` | Opus runs `advance.ps1 -Retry <name>` | `todo` with `attempt` = 1; the clock starts if it isn't running |
| any state | Opus runs `advance.ps1 -Drop <name>` | kill its panes, remove the worktree and branch; `dropped` |
| `merged`, `closed`, `dropped` | never | terminal |

**Merge results** (the `result` field in `merge.json`):
- `merged`: record the SHA, remove the worktree and branch, `hc rm` the panes, then `merged`;
- `user-edits`: `queued{user-edits, files}`;
- `branch_moved` (the user committed during the merge) or `busy`: back to `reviewed`, and retried next tick;
- `conflict`, `tip_moved` or `check_failed`: `rework` with that class.

**Worktree check after review:** `git status --porcelain` is empty and HEAD equals `review.base_tip`. Files under `.conductor/` are excluded from git, so the verdict file doesn't count. A void review is cleaned up with:
1. `git reset --hard <base_tip>`
2. `git clean -fd`

`git clean` without `-x` keeps the excluded `.conductor/` files.

**Deadlines:**

| State | Deadline |
|---|---|
| `spawned` | 30, 60 or 120 minutes by size |
| `checking` | 25 minutes |
| `reviewing` | 45 minutes |
| `merging` | 30 minutes |
| `waiting{question}` | 15 minutes |

- Deadlines are paused in `waiting`.
- After a sleep, every deadline moves later by the gap.

**Intent first:**
- Before every spawn, commit or merge, the intent is written.
- A tick that finds an intent whose target pane is neither live nor finished redoes it.
- herdr refuses a duplicate live name, so a double spawn fails harmlessly.

**Summary and clock exit:** "Idle" means every task is `merged`, `closed`, `dropped` or `failed`, or is a `todo` blocked by a failed or dropped dependency. Any other state (including `reviewed` and `rework`) is still moving. A `todo` whose dependency failed or was dropped counts as blocked.
- When a pass finds the job idle, advance sends Opus one summary: merged, failed, blocked, and the inbox count.
- It exits with code 3, and the clock stops when it sees code 3.
- `-Plan -Add`, `-Retry` and `-Drop` start the clock again if it is needed.

**Result files**, as advance reads them:

| Producer | File |
|---|---|
| Coder `<name>` (or `<name>-r2`) | `.conductor/wt/<task>/.conductor/results/<name>.md` |
| Reviewer | `.conductor/wt/<task>/.conductor/results/rev-<task>.md` |
| Chore | `.conductor/chore/<name>/results/<name>.md` (spawn creates the folder) |
| Check pane | `.conductor/state/<task>/check.json` |
| Merge pane | `.conductor/state/<task>/merge.json` |

Before every spawn, advance deletes the files that pane will produce. A rework attempt therefore never reads the first attempt's check, merge or verdict.

**Spawning inside a pass:** for each spawn, advance:
1. writes the intent under the task lock;
2. releases the lock;
3. runs `spawn.ps1`, which can take up to about 15 seconds for agy or claude trust prompts;
4. takes the lock again to record the address.

`ask.ps1` never takes the task lock, so it is never delayed. Every command line advance builds for a pane (clock, check, merge) uses absolute script paths built from `$PSScriptRoot`.

### The clock (`sh-pipeline`)

`advance.ps1 -Clock` runs in a shell pane named `sh-pipeline`:
- **Startup:** it takes `clock.lock` for its whole life. If the lock is busy, another clock is running and it exits.
- **Loop:**
  1. write the heartbeat;
  2. run `advance.ps1 -All` as a child process (a separate `powershell` or `pwsh`), catching any error into the inbox;
  3. write the heartbeat;
  4. wait 20 seconds.
- **Sleep:** if the time since the last tick is over 2 minutes, it passes `-Gap <seconds>` to the next pass, which moves every deadline later by that much.
- **Ticks stay short:** checks and merges run in their own panes, so a tick never waits on tests.

`advance.ps1 -Resume`:
- updates `job.json.opus` to the current `HC_TERMINAL_ID`;
- starts a clock if `clock.lock` is free and no live `sh-pipeline` exists in `hc ls`;
- prints `status.ps1`.

`advance.ps1 -Plan` also starts the clock at the end. Opus never types the clock command. advance launches it through `spawn.ps1 -Tier shell` with the full path `& '<skill>/scripts/advance.ps1' -Clock -Repo '<repo>'`, which it builds from `$PSScriptRoot`.

`-Plan` refuses if `state/` already has tasks. `-Plan -Add` adds only task files that have no state yet, so Opus can add work mid-job.

### Spawning and routing

**`reference/roster.json`** is a static table, one entry per tier:

```text
{ tiers: [ { tier, engine: agy|claude|opencode, model, roles: [], index, privacy: paid|no-train|unknown|trains, code_ok, source, checked } ],
  routes: [ { role, size, attempt, tiers: [ordered tier names] } ] }
```

`roster.json` is the only machine-read source. `routing.md` explains the same table to Opus in prose.

**v2.0 contents:**

| Tier | Roles | Privacy | Code allowed? |
|---|---|---|---|
| `agy-low` / `agy-medium` / `agy-high` / `agy-xhigh` (index 54) | all roles | paid plan | yes |
| `zen-deepseek` (32) | coder, chore | no-train, per opencode.ai docs 2026-12-04 | yes, with consent |
| `zen-hy` (35) | coder, chore | no-train, per opencode.ai docs 2026-12-04 | yes, with consent |
| `zen-mimo` (27) | chore | unknown | no |
| `oc-ultra` / `oc-fast` / `oc-light` / `oc-vision` | chore, vision | trains | no |
| `claude-sonnet` / `claude-haiku` | coder (only listed in attempt-2 routes for `security=yes`) | paid plan | yes |

**`roster.ps1`** provides `Select-Tier -Role -Size -Security -Attempt`. It filters the table in this order:
1. role;
2. `code_ok` (and `.conductor/private`, which leaves only agy and claude);
3. consent;
4. circuit breakers;
5. agy quota (from `agy usage`, cached 5 minutes in `state/quota.json`).

Then it takes the first remaining tier in that role, size and attempt's `routes` entry. If nothing remains, it returns `$null` with the reason (`quota`, `privacy` or `consent`), plus the earliest reset time for `quota`. For example: standard coder `agy-medium, zen-deepseek`; the attempt-2 rung is one level up on the other engine.

**Quota rules:**
- With agy's five-hour remaining under 20%, work not pinned to agy goes to Zen.
- With agy at 0% and nothing else eligible, the task waits in `waiting{quota}` until agy's reset time. `agy usage` prints one row per limit, ending in an ISO time, for example `Five Hour Limit Remaining 73% 2026-12-06T05:54:55Z`. If parsing fails, the wait is 30 minutes.
- Claude is used only as the attempt-2 rung for `security=yes` tasks, never as a silent fallback.

**`spawn.ps1` changes:**
- It accepts `-Role/-Size/-Security` (and `-Tier` still works as a direct choice).
- It reads the model from roster.json instead of the tier switch. The engine switch shrinks to agy, claude and opencode; `Test-FreeModel` stays.
- It passes the parent flags.
- `rev` is added as a name category (support tab).
- `-Review <task>` skips the task-file check, reuses `.conductor/wt/<task>`, and writes its own `tasks/rev-<task>.md` from a fixed template: the task file, the diff range `base..tip`, the verdict file path, and "do not edit".
- `-Chore` puts the worker in `.conductor/chore/<name>/` with only its task file.
- It copies `project.md` into the worktree.
- It runs shell panes through the platform's PowerShell.

### Review

A reviewer is spawned for standard and large tasks after a passing check:
- **Who reviews:**
  - a large task, or one with `security=yes`: a fresh agy, at the coder's effort or higher;
  - any other task: a no-train tier from a different engine than the coder if one is eligible; otherwise a fresh pane of the same engine.
- **What it gets:** the task file and `git diff <base>..<tip>`. It runs in the task worktree and is told not to edit.
- **What it writes:** `.conductor/results/rev-<task>.md` in the worktree. The first line is `pass` or `fail`, then up to 5 findings, each with file:line.
- **Which reviewer reviews which coder is fixed:** an agy coder always gets an agy reviewer on large or security work. This doubles agy use for those tasks only.

### Merge (`merge.ps1 -Name <task>`, run in `sh-mrg-<name>`)

`-Name` is kept from v1. `job.json` stores `branch`, the user's branch at `-Plan` time.

1. **Take the lock:** take `merge.lock`. If it's busy, write `merge.json {result: busy}`.
2. **Check the approval:** check that `conductor/<name>` tip == `approved_tip`; otherwise the result is `tip_moved`.
3. **Prepare `_integration`:** create `.conductor/wt/_integration` if missing, with `git worktree add --detach`.
4. **Build and check the squashed change, in `_integration`:**
   1. remove the links;
   2. `git checkout -B _int <branch>`;
   3. recreate the links;
   4. `git merge --squash conductor/<name>`: a non-zero exit means `conflict`, after `git merge --abort` / `git reset --hard`;
   5. run `project.md`'s `check:` (or the task's check if missing) with a 20-minute timeout: a non-zero exit means `check_failed`;
   6. `git commit -m "<name>: <Goal line>"`.
5. **Update the user's branch:** in the main repo, `git merge --ff-only _int`. If git says local changes would be overwritten, the result is `user-edits`, with the file list taken from git's message. If it says the merge isn't a fast-forward, the result is `branch_moved`.
6. **Finish:** write `merge.json`, then release the lock.

**Rollback:**
- Before the first merge, the job tag `conductor/start-<job>-<yyyyMMddHHmm>` is set on `branch`.
- `merge.ps1 -Rollback <name>` reverts one merged task.
- `merge.ps1 -Rollback -Job` resets to the tag, after confirming with the user.

Without state files (v1-style manual use), `merge.ps1 -Name` takes the current tip as approved, and uses the current branch.

### Questions (`ask.ps1`)

`ask.ps1` never writes `<name>.json`. It finds the main repo with `Get-RepoRoot`, so it works from inside a worktree.

**Worker:** `ask.ps1 -Name <me> -Question "..." -Default "..."`.
- Writes `state/<name>/question.json` and appends to the inbox.
- Sends `hc send <opus>` only if `claude-status.json` shows more than 10% of the five-hour window left.
- Prints "End your turn now and stay open. The answer, or an instruction to use your default after 15 minutes, arrives as your next message."
- The worker ends its turn. herdr's `hc send` types the reply into its pane as the next input, the same way workers' reports reach Opus today. No sleeping or polling.
- The worker stays live. The next tick moves the task to `waiting{question}`.

**Opus:** `ask.ps1 -Answer <name> "..."`.
- Runs `hc send` to the worker with the answer.
- Writes `state/<name>/answer.json`.
- The next tick returns the task to its previous state.

A worker that is stuck and has no question writes `STATUS: failed` with the reason, then closes itself. That task goes to `rework`.

### Inbox and status

- **`status.ps1`:** one line per task (name, state, tier, age, blocking reason), plus the clock's heartbeat age, agy quota and unread inbox items. It is short enough for a phone.
- **`status.ps1 -Inbox`:** prints unread items and marks them read.
- **When advance sends to Opus directly:** a summary, a `failed` task, or a `queued{user-edits}` older than 30 minutes. It sends only when Opus has more than 10% left; otherwise the item waits in the inbox for resume.

### Platform layer (`scripts/platform.ps1`, dot-sourced)

- **`Get-PwshExe`:** `powershell` on Windows PowerShell; `pwsh` otherwise.
- **`New-DirLink` / `Remove-DirLink`:** a junction on Windows, a symlink on Linux. Removal deletes the link only and never follows it.
- **`Invoke-Native -Exe -Args [-Cwd] [-TimeoutSec]`:** returns `{code, out, err}`. Stderr is captured without PowerShell 5.1 turning it into an error. On timeout it kills the process tree and returns code 124.
- **`Write-JsonAtomic -Path -Object`:** `ConvertTo-Json -Depth 10`; one-item and empty arrays stay arrays; UTF-8 without BOM; written to a temp file, then replaced.
- **`Read-Json -Path`:** returns `$null` if the file is missing. Empty arrays come back as `@()`.
- **`Open-FileLock -Path`:** returns an open `[IO.FileStream]` (with `FileShare.None`), or `$null` if busy. Callers dispose it in `finally`. The OS releases it if the process dies.
- **`Set-Tls12`.**
- **`Get-RepoRoot -Path`:** the main repo root, even from inside a worktree. It is `Split-Path -Parent` of `git rev-parse --path-format=absolute --git-common-dir`.
- **`Get-ConfigDir`:** `~/.config/conductor` on both platforms.
- **`Join-Path`** is used for every path. No literal `\` remains in the scripts.

## Alternatives Considered

### Alternative A: Each worker runs `advance.ps1` as its last act (round-2 R2)

*   **Pros**: no extra pane; immediate reaction.
*   **Cons**:
    - Spawns come from a dying pane.
    - The agent's tool time limits cut long checks.
    - On Windows the worktree folder stays locked.
    - Free models skip the step.
    - Timers have no host.
*   **Reason for Rejection**: Rejected by author after review round 3 (T1). The clock pane with a stateless advance keeps the benefits and has none of these failures.

### Alternative B: A long-running background runner process with state in memory (round-1 A10)

*   **Pros**: simple to write as one loop.
*   **Cons**:
    - A crash loses state.
    - It is invisible to the user.
    - PowerShell 5.1 quirks in a long-lived process.
*   **Reason for Rejection**: Rejected by author (R2, T1). v2 keeps a loop, but it holds no state and only calls a script that reads everything from disk.

### Alternative C: Opus stays the event loop, with one `accept.ps1` per finished task (round-2 zoom-out)

*   **Pros**: least new machinery.
*   **Cons**:
    - Still about one Opus turn per task.
    - Nothing moves when Opus is out of quota, which is the main failure for $20-plan users.
*   **Reason for Rejection**: Rejected by author. It doesn't solve problems 1 and 2.

### Alternative D: Cross-family review required for every task (round-1 A1)

*   **Pros**: independence.
*   **Cons**: deadlocks with privacy rules when only one family may receive code. Zen reviewing agy work is a weaker check.
*   **Reason for Rejection**: Rejected by author (R1, T5, U5). The rule is now "capable and independent": a fresh context, and a capable model for large or security work.

### Alternative E: Approval pinned to the worktree HEAD (R5) or to a recomputed `git patch-id` (T4, U6)

*   **Pros**: a patch-id survives the user's branch moving.
*   **Cons**: tested 2026-12-06. After a nearby merge, the squashed diff's context lines change, so the patch-id changes and a correct task is sent to rework.
*   **Reason for Rejection**: Rejected by author. Approval is the task branch tip SHA, which nothing changes after review. Merge safety comes from the squash exit code plus the combined check.

### Alternative F: Live OpenRouter roster with benchmark scraping and auto-ranking in v2.0 (A2, A9, R9)

*   **Pros**: always current; picks up stronger free models automatically.
*   **Cons**:
    - three undocumented endpoints;
    - free OpenRouter models score 4–14 and most train on prompts, so they can't get code anyway;
    - auto-ranking needs about 10 outcomes per model and role before it means anything.
*   **Reason for Rejection**: Rejected by author for v2.0, moved to v2.1. The static roster records the source and date of each entry. `openrouter-check.ps1` stays as a manual tool.

### Alternative G: egm swarm for plan review on every large job (R14)

*   **Pros**: thorough plans.
*   **Cons**: it burns about 7 agy runs before the build that needs agy.
*   **Reason for Rejection**: moved to v2.1 as an option Opus may choose, not a default.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security & Privacy**
    - The roster's `code_ok` and `.conductor/private` are checked inside `spawn.ps1`, not only in routing. A manual `-Tier zen-mimo` on a task (not a chore) is refused.
    - Chores get an empty folder.
    - Downloaded repositories are never a worker's working folder, because tools there auto-load the repo's AGENTS.md.
    - No keys are written into the repo.
    - The repo's git identity stays the GitHub noreply address.
*   **Opus tokens**
    - Workers no longer `hc send` done reports (results file plus `hc kill` only).
    - Pane exits are `--no-notify`.
    - Opus is messaged only by advance (summaries and exceptions) and by `ask.ps1`.
*   **Performance**
    - A tick with no spawns reads N small JSON files plus one `hc ls`, and finishes in under 2 seconds for 30 tasks. Each spawn adds up to about 15 seconds.
    - Checks and merges never run inside a tick.
*   **Rollout & Rollback**
    - **v2 is built on a `v2` branch in a separate worktree,** not in the installed skill folder, so the orchestrator keeps using v1 scripts during the build.
    - **Switching the installed skill to v2** (merging `v2` into `main` and pushing) needs the user's yes, because it changes what other people install.
    - **v1 jobs in progress** are drained by the first v2 spawn (U9).
    - **Rollback:** `git checkout` the v1 tag in the skill folder.

--------------------------------------------------------------------------------

### Additional Resources

*   [conductor-v2/concepts_brief.md](conductor-v2/concepts_brief.md): rounds A, R, T and U.
*   [conductor-v2/research/web-zen-policy.md](conductor-v2/research/web-zen-policy.md): Zen data policy, with quotes.
*   [conductor-v2/research/web-openrouter.md](conductor-v2/research/web-openrouter.md): OpenRouter data sources.
*   Inspiration:
    - ECC (orch-review, verification-loop, gateguard);
    - icm-architect (contracts, status on disk, one check per step);
    - Anthropic (files and folders as context);
    - OpenAI mcpfs (discoverable tools, size caps).

### Future Improvements (v2.1)

*   **Live roster:** OpenRouter's documented API plus the privacy feed, a 48-hour cache, `outcomes.jsonl`, and automatic ranking per role.
*   **User engines:** a user-editable engines file plus `engines-test.ps1`.
*   **Stronger review:** reviewer-written tests, a second (security) reviewer on large tasks, and per-wave quota reservation.
*   **egm plan review** as an option.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

The build runs in vertical slices (U10). Each slice ends usable, with v1 still working for whatever isn't replaced yet. All scripts are ASCII-only and run under PowerShell 5.1 and `pwsh`.

### Slice 1: platform layer and Linux-safe spawning

#### 1. `scripts/platform.ps1` (Create)
*   **Type / Scope**: PowerShell library, dot-sourced.
*   **Proposed Changes**: the functions listed under "Platform layer". No other script defines its own git wrapper, link handling or JSON writer after this slice.

#### 2. `scripts/selftest.ps1` (Create)
*   **Type / Scope**: Test.
*   **Proposed Changes**: Exercises every platform function in a temp folder:
    - creates and removes a link, and confirms the target survives;
    - one-item array JSON round trip;
    - a held `Open-FileLock` makes a second call return `$null`, and a disposed one frees it;
    - `Invoke-Native` on a command that writes stderr and exits 0 returns code 0 with the text in `err`, and a timeout returns 124;
    - `Get-RepoRoot` from inside a worktree returns the main repo.

    It also runs `spawn.ps1 -SelfTest`. It exits non-zero on any failure.

#### 3. `scripts/spawn.ps1` (Modify)
*   **Type / Scope**: Script.
*   **Proposed Changes**:
    - dot-source platform.ps1;
    - replace `Invoke-Git`, the junction code and `powershell` in the shell tier with platform functions;
    - replace the backslash path handling (`TrimEnd('\')`, `TrimStart('\')`, `'reference\worker.md'`) with `Join-Path` and `[IO.Path]` calls;
    - skip the `docs.json` tiling when not on Windows;
    - remove the line that writes `.conductor/.gitignore`.

#### 4. `herdr/conductor-status/main.js` (Modify)
*   **Type / Scope**: herdr mod.
*   **Proposed Changes**: call `pwsh` when `powershell` is missing.

#### 5. `setup.ps1` (Modify)
*   **Type / Scope**: Script.
*   **Proposed Changes**:
    - gate the Windows-only blocks (winget, the `.cmd` installers, `$env:LOCALAPPDATA`, the Registry PATH edits) behind `$IsWindows -or $PSVersionTable.PSEdition -eq 'Desktop'`;
    - add a Linux section that checks for `pwsh`, herdr, git and opencode/agy and prints install hints;
    - copy the mods to `$HOME/.config/herdr-app`, the path setup already uses;
    - replace the four literal `powershell` calls with `Get-PwshExe`.

### Slice 2: static roster, roles, privacy, chores

#### 6. `reference/roster.json` (Create)
*   **Type / Scope**: Data.
*   **Proposed Changes**: the table under "Spawning and routing", with `source` URLs and the `checked` date for each entry.

#### 7. `scripts/roster.ps1` (Create)
*   **Type / Scope**: PowerShell library.
*   **Proposed Changes**: `Select-Tier`, `Test-CodeAllowed -Tier`, `Get-AgyQuota` (parses `agy usage`, with a 5-minute cache) and `Set-Breaker -Tier -Until`. A `-SelfTest` switch covers:
    - private repo: only agy/claude;
    - no consent: no Zen for code;
    - agy under 20%: Zen first;
    - a tripped breaker is skipped.

#### 8. `reference/routing.md` (Modify)
*   **Type / Scope**: Docs read by Opus.
*   **Proposed Changes**: replace the tier prose with a readable copy of `roster.json`'s routes (role × size × attempt to an ordered tier list), plus the quota and privacy rules. Keep the ladder text short. Machines read only `roster.json`.

#### 9. `scripts/spawn.ps1` (Modify)
*   **Type / Scope**: Script.
*   **Proposed Changes**:
    - `-Role/-Size/-Security` parameters, which call `Select-Tier`;
    - the model comes from roster.json, and the tier switch shrinks to the engine switch;
    - `Test-CodeAllowed` is refused for non-chores;
    - `-Chore` (empty folder);
    - `rev` added to the name categories;
    - `project.md` copied into the worktree.

#### 10. `setup.ps1` (Modify)
*   **Type / Scope**: Script.
*   **Proposed Changes**: a consent question for OpenCode Zen, showing the terms note (unpaid content may improve OpenCode's service) and writing `consent.json`.

### Slice 3: check and integration merge (usable by hand with the v1 flow)

#### 11. `scripts/check.ps1` (Create)
*   **Type / Scope**: Script.
*   **Proposed Changes**: `-Name <task> [-Timeout 1500]`.
    - Runs the task's `# Check` command in its worktree with `Invoke-Native`.
    - Writes `state/<name>/check.log` and then `check.json {exit, at}`.
    - Kills the command at the timeout (exit 124).

#### 12. `scripts/merge.ps1` (Modify, near rewrite)
*   **Type / Scope**: Script.
*   **Proposed Changes**:
    - the integration-worktree sequence in "Merge", with `merge.lock` and `merge.json`;
    - the job tag;
    - `-Rollback <name>` and `-Rollback -Job`;
    - `-Drop` kept.
    - Without state files (v1 use), `approved_tip` is taken as the current tip.

### Slice 4: state files, plan intake, status, reviewer spawn, migration

#### 13. `scripts/advance.ps1` (Create; this slice: `-Plan` and `-Resume` only)
*   **Type / Scope**: Script.
*   **Proposed Changes**:
    - `-Plan` parses every `tasks/*.md` `# Meta` and `# Files` line, validates names and dependencies (no unknown names, no cycles), and writes `state/<name>.json` in `todo` plus `job.json`.
    - `-Resume` is as described under "The clock".
    - Contains the schema-1 reader and writer and the self-test round trip of four example states: plain, reviewed, queued and rework.

#### 14. `scripts/status.ps1` (Create)
*   **Type / Scope**: Script.
*   **Proposed Changes**: the status lines and `-Inbox`.

#### 15. `scripts/spawn.ps1` (Modify)
*   **Type / Scope**: Script.
*   **Proposed Changes**:
    - `-Review <task>`: builds the reviewer message (task file plus diff path, verdict file path, do not edit) and picks the reviewer tier by the review rules;
    - always pass `--parent <job.json opus or HC_TERMINAL_ID> --outlive-parent --no-notify` when `job.json` exists;
    - repo migration (U9) on first v2 use: write `.conductor/version`, delete the v1 `.gitignore`, and put one inbox item per open v1 worktree.

### Slice 5: the pipeline

#### 16. `scripts/advance.ps1` (Modify: `-All`, `-Clock`, `-Gap`)
*   **Type / Scope**: Script.
*   **Proposed Changes**:
    - the transition table, task locks, intents, deadlines with gap shift, summaries, and inbox sends gated on `claude-status.json`;
    - `-Clock` is the loop under "The clock";
    - `-Retry <name>` and `-Drop <name>` for Opus, each restarting the clock if needed;
    - `-All` exits with code 3 when the job is idle;
    - the self-test runs `-All` against fake state and a stubbed `hc` (a function override) for each table row.

#### 17. `scripts/ask.ps1` (Create)
*   **Type / Scope**: Script.
*   **Proposed Changes**: worker mode and `-Answer` mode, as described under "Questions".

#### 18. `reference/worker.md` (Modify)
*   **Type / Scope**: Worker rules.
*   **Proposed Changes**:
    - Done means: write `.conductor/results/<name>.md` whose first line is `STATUS: done|blocked|failed`, then `hc kill <name>`. No `hc send` for done.
    - Questions go through `ask.ps1`. After it runs, end your turn and stay open: the answer arrives as your next message.
    - Stuck with no question: write `STATUS: failed` with the reason, then `hc kill <name>`.
    - Reviewers: never edit; write the verdict file.

#### 19. `SKILL.md` (Modify)
*   **Type / Scope**: Orchestrator instructions.
*   **Proposed Changes**:
    - Sections 4–6 become:
      1. write `.conductor/project.md` with its `check:` line;
      2. write tasks with `# Meta`, `# Files` and `# Check`;
      3. run `advance.ps1 -Plan`, which also starts the clock;
      4. end the turn;
      5. handle inbox messages (`status.ps1 -Inbox`, `ask.ps1 -Answer`, `-Plan -Add`, and drop or rewrite failed tasks).
    - Remove per-report review and merge.
    - Resume runs `advance.ps1 -Resume`.
    - Add a prerequisites table (herdr, git, PowerShell, agy or OpenCode, Zen consent).
    - Keep the hard rules.

#### 20. `README.md` (Modify)
*   **Type / Scope**: Docs.
*   **Proposed Changes**: describe the v2 flow, Linux support status, privacy levels and the roster. Link this design.

### Slice 6: tiling decision

#### 21. `scripts/spawn.ps1` (Modify)
*   **Type / Scope**: Script.
*   **Proposed Changes**: if the slice-1 check shows herdr's own placement is acceptable, delete `Get-Placement` and the `docs.json`/`window.json` reads (about 60 lines). Otherwise keep them, Windows only.

### Verification Plan

*   **Build**: none (scripts).
*   **Unit tests**:
    - `selftest.ps1`, `roster.ps1 -SelfTest`, `advance.ps1 -SelfTest` and `spawn.ps1 -SelfTest`, under both `powershell` (5.1) and `pwsh` on Windows. Every slice must pass them before it merges into `v2`.
*   **Static analysis**:
    - an ASCII-only check on all `.ps1` files;
    - `PSScriptAnalyzer` if installed (not required).
*   **E2E**: after slice 5, a dummy job in a throwaway repo with three tasks:
    - one small task with a passing check;
    - one standard task that fails its check once, then passes on the second rung;
    - one task depending on the first.

    Pass criteria:
    - all merge;
    - Opus gets exactly one summary message;
    - killing and restarting the clock mid-run changes nothing;
    - a fake 10-minute gap (`-Gap 600`) doesn't kill workers.
*   **Linux**: the same E2E run once by a Linux user before the README says "Linux supported".

--------------------------------------------------------------------------------

*Drafted with EGM*
