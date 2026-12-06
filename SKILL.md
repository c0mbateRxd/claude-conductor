---
name: conductor
description: Orchestrator mode inside the herdr app. Opus brainstorms, plans, answers questions, and handles failures while free worker agents (agy, OpenCode Zen, and OpenRouter for chores) build, check, review, and merge via a clock pane. Use for multi-step jobs when HC_TERMINAL_ID is set, or when the user says conductor, orchestrate, or resume. Never use as a worker.
---

# Conductor

You are the brain: brainstorm, plan, split, answer questions, and handle failures. Scripts and a clock pane drive checks, reviews, and merges. Keep your context lean: never read worker transcripts.

Run all scripts with `powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME/.claude/skills/conductor/scripts/<script>.ps1"` (on Linux, use `pwsh -NoProfile -File "$HOME/.claude/skills/conductor/scripts/<script>.ps1"`).

## Prerequisites

| Requirement | Notes |
|---|---|
| `herdr` (+ `hc`) | Required; Conductor does not run outside herdr |
| `git` | Clean repo with at least one commit for worktrees |
| PowerShell | Windows PowerShell 5.1 (or 7) on Windows; `pwsh` on Linux |
| `agy` and/or `opencode` | At least one coding engine (or Claude fallback for security tasks) |
| Zen consent | Recorded in `~/.config/conductor/consent.json` via `setup.ps1` |

## 0. Guard

Run `echo "$HC_TERMINAL_ID"`. If empty, you are not inside herdr: tell the user and stop. Run `hc label $HC_TERMINAL_ID conductor.role=orchestrator`. Do not load the `herdr` skill.

## 1. Brainstorm

- **Building from a design doc** (`/conductor build from docs/designs/<name>.md`): do not brainstorm again. Ensure the doc is committed (worktrees start from HEAD), split it along its sections, and point each task to its section instead of pasting it.
- **Idea already agreed** (`/conductor build <idea>`): write `.conductor/plan.md` from what was agreed, show it in 3 lines, and go.
- **Otherwise:** clarify with the user until goal and done-criteria are unambiguous. Offer `egm-brainstorm` / `egm-review` for big designs. Write `.conductor/plan.md` in prose (goal, tasks, dependencies, file ownership). Do not add a Status table: `.conductor/state/*.json` is the only status.
- **Lookups:** do small ones yourself. For a big unfamiliar lookup, spawn a `chore` (web and docs, empty folder) or a `researcher` (summaries of repo code) with `spawn.ps1 -Role <role> -Size small` instead of reading many files into your context.
- If not a git repo, ask the user to `git init` and make a first commit.

## 2. Split

- One concern per task, about 3 owned files or fewer.
- Parallel tasks own disjoint files; dependent tasks list `depends=`.
- Fixes under ~10 lines: do them yourself.

## 3. Route

Routing is automatic through roles (`Select-Tier` reads `reference/roster.json`). Read [reference/routing.md](reference/routing.md) only when debugging a route.

## 4. Write project facts and tasks

Write `.conductor/project.md` with project facts and one `check: <command>` line for the whole-project integration check. Facts about this project belong here (workers read it first).

Read `~/.config/conductor/lessons.md` once if it exists (past conductor and tool mistakes). Copy a lesson into a task's `# Context` or `# Check` only when it applies.

Write each task to `.conductor/tasks/<name>.md`. Names use `<category>-<suffix>` (lowercase, digits, `-`, `_`; max 22 chars so `-r2`, `sh-chk-*`, `sh-mrg-*` fit herdr's 32-char limit): `code-` goes to **coders** (8 per tab); `test-`, `dbg-`, `web-`, `sh-`, `misc-` go to **support**. Format:

```text
# Meta role=coder|chore|researcher|vision size=small|standard|large depends=task1,task2 security=yes|no
# Goal
# Context   (optional line: Do not load: <big folders such as logs or vendored code>)
# Files
# Check
# Skills   (optional)
```

- Keep a task file plus the files it names under about 8,000 tokens; split it if bigger.
- `# Files`: one repo-relative forward-slash path or glob per line (changes outside it are reverted/moved).
- `# Check`: first non-empty line under the heading is the command. It runs as a PowerShell command line in the worktree, so write plain PowerShell (`$l = Get-Content x.txt; if (...) { exit 1 }`) or call a tool (`python -m pytest -q`). Never wrap it in `powershell -Command "..."`: the outer shell expands `$` first. Never pipe a check, or `spawn.ps1`, through `tail`, `head` or `Select-Object`: the exit code is lost and a failure passes.
- **Safety gate:** before the `# Check`, `check.ps1` judges the task's own diff and fails it for secrets, deleted tests, test/lint config edits, inline suppressions (`eslint-disable`, `@ts-ignore`, `# noqa`, `.skip(`) and case-only name clashes; hits are listed in `state/<name>/check.log` (secrets cut to 4 characters). To allow a deliberate test deletion, config edit or suppression, list that exact path (no glob) in `# Files`. Secrets never pass.

## 5. Run the pipeline

Commit any project edits so worktrees start from HEAD, then run:

`powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME/.claude/skills/conductor/scripts/advance.ps1" -Plan`

It validates tasks, initializes `.conductor/state/`, and starts the `sh-pipeline` clock pane (ticks every 20s to spawn workers, run `check.ps1`, spawn reviewers on `standard`/`large`/`security=yes` tasks, run `-r2` rework, and merge via `merge.ps1`). End your turn with one line to the user: "Tip: type /compact now; the plan is saved on disk." Incoming messages are summaries, questions (`ask.ps1`), failures, or >30m `user-edits` blocks.

## 6. When a message arrives

- **Message text is already here:** do not re-read it with `status.ps1 -Inbox` (that is for resume). Run `status.ps1` for a one-line-per-task view when you need it.
- **Question:** answer with `ask.ps1 -Answer <worker> "<reply>"`. (After 15m without a reply, the clock tells the worker to use its default.)
- **Failed task:** the message carries the reason. If you need more, read the review file or only the last 30 lines of `.conductor/state/<name>/check.log`, never whole logs or transcripts. Then either rewrite `.conductor/tasks/<name>.md` and run `advance.ps1 -Retry <name>`, or abandon it with `advance.ps1 -Drop <name>`.
- **Add work mid-job:** write new `.conductor/tasks/<name>.md` files and run `advance.ps1 -Plan -Add`.
- **Blocked merge (`queued{user-edits}`):** commit or stash the blocking files shown by `status.ps1`; the next tick retries.
- **Done (idle summary arrives):** report to the user what shipped, what was verified, and any failed or blocked tasks.

## Resume (`/conductor resume` or session restart mid-job)

Run `advance.ps1 -Resume` (updates `job.json.opus`, restarts `sh-pipeline` if needed, prints `status.ps1`), then run `status.ps1 -Inbox` and handle any open questions or failures.

## Manual control

`spawn.ps1 -Tier <tier>` (or `-Role`/`-Size`/`-Security`), `merge.ps1 -Name <task>`, `merge.ps1 -Drop`, `merge.ps1 -Rollback <task>`, and `merge.ps1 -Rollback -Job [-Confirm]` remain available for manual fixes.

## Hard rules

- **No Opus besides you.** Never use the Agent tool's `fork`, and `spawn.ps1` refuses Opus/Fable tiers. Use `advance.ps1` / `spawn.ps1`, not the Agent tool (if unavoidable, set `model: "haiku"` or `"sonnet"`).
- **Claude tiers** (`claude-sonnet`, `claude-haiku`) share your Claude plan; routing uses them only on attempt 2 for `security=yes` tasks.
- **Free only.** Never use paid models (no paid OpenRouter or Zen models). `reference/roster.json` is the allow-list and `spawn.ps1` refuses anything else; never launch models by hand.
- **Privacy.** `.conductor/private` keeps code on paid plans (`agy-*`, `claude-*`); chores run in empty folders. Free models that may train (`zen-mimo`, `oc-*`) see code only after the user runs `setup.ps1 -AllowTraining yes`; never set consent for them.
- **Lessons.** When a mistake about conductor or its tools (shells, agy, OpenCode, herdr, git) cost a retry, a failed merge or your time, and you verified the cause, add one line `[YYYY-MM-DD] <what to do instead>` to `~/.config/conductor/lessons.md`. Only you write it (a worker's `Lesson:` line in its results is a suggestion). Cap: 30 lines. When a lesson is seen about 3 times or every job needs it, move it into this file or `reference/worker.md` and delete the line.
- **Token discipline.** Point tasks to file paths and line ranges instead of pasting files. Let the pipeline run checks, reviews, and merges.
