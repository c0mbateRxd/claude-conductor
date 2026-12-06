# Changelog

All notable changes to this project are listed here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [2.1.0] - 2026-12-07

### Added

- **Safety gate (`scripts/check.ps1`):** before a task's `# Check`, its own diff fails for secrets, deleted tests, test/lint config edits, inline suppressions and case-only name clashes. Deliberate deletions, config edits and suppressions pass when the exact path is in `# Files`; secrets never pass. Hits go to `check.log` with secrets cut to 4 characters.
- **Opt-in training switch (`setup.ps1 -AllowTraining yes|no`):** lets free models that may train (zen-mimo, OpenRouter) read code as researchers and lets zen-mimo take small coding overflow last. They never review or do standard, large or security coding; `.conductor/private` still wins. Status shows `privacy: strict|zen|all`.
- **Model report (`openrouter-check.ps1 -Models`):** read-only; warns when the OpenRouter key's credit limit is not $0 or it has paid usage, and lists roster models that are gone, lost tool support, changed score, or are new.
- **Outcomes log (`~/.config/conductor/outcomes.jsonl`):** one line per attempt (tier, model, result, seconds), last 1,000 kept. The end summary shows per-model pass counts. Routing does not use it yet.
- **Lessons file (`~/.config/conductor/lessons.md`):** Opus reads it at planning and adds one dated line per verified tool mistake (30 lines max).
- **Audit trail:** each task's result and review files are kept in `.conductor/state/<task>/` after its worktree is removed.

### Changed

- **Routing:** standard coding uses agy-medium first (agy-high on retry); zen-hy's score corrected to 24.
- **Status:** shows why a task waits (`blocked:<dep>`, `quota HH:mm`, `gate:<rule>`) and collapses more than 3 finished tasks into `done: N`; answered questions no longer count as unread.
- **Failures:** the attempt-2 failure message carries the reason, the end summary names failed tasks, and `-r2` task files keep only the last 40 lines (2 KB) of the failure.
- **Merges:** commit subjects stay under 72 characters with the full goal in the body; `_integration` and `_int` are removed when a job ends.
- **Docs (`SKILL.md`, `reference/worker.md`):** workers read `.conductor/project.md` first and ask when a named file is missing; /compact tip after planning; worker lookups while planning; no routing.md ritual; never pipe a check through `tail`.

## [2.0.0] - 2026-12-06

### Added

- **Clock pane (`sh-pipeline`):** `advance.ps1 -Plan` writes per-task state under `.conductor/state/` and starts a clock pane running `advance.ps1 -All` every 20 seconds, shifting all deadlines forward after sleep gaps over 2 minutes and sending Opus one summary when no task is active.
- **Role-based roster (`reference/roster.json`, `scripts/roster.ps1`):** static model roster with `Select-Tier`, `agy usage` quota routing (preferring OpenCode Zen below 20% 5-hour quota for non-security tasks), rate-limit circuit breakers, and `-r2` rework escalation (`-Role`, `-Size`, `-Security` in `spawn.ps1`).
- **Check, review, and merge pipeline (`scripts/check.ps1`, `rev-*`, `scripts/merge.ps1`):** automated task `# Check` execution in `sh-chk-<task>`, independent fresh-context review (`rev-<task>`) for `standard`, `large`, and `security=yes` tasks, and `_integration`-worktree squashes with `.conductor/project.md` whole-project checks before fast-forwarding your branch.
- **Unattended worker questions (`scripts/ask.ps1`):** writes questions to `.conductor/state/<name>/question.json` and `inbox.jsonl`, wakes Opus only when Claude 5-hour quota is above 10%, and falls back to the worker's proposed default after 15 minutes (`ask.ps1 -Answer` delivers Opus replies).
- **Status and inbox view (`scripts/status.ps1`):** short one-line-per-task summary for desktop and phone viewing, plus `-Inbox` to read unread items and mark them read.
- **Privacy levels, Zen consent, and chores:** `paid`, `no-train`, `unknown`, and `trains` privacy tags in `reference/roster.json`, `.conductor/private` enforcement, OpenCode Zen consent (`setup.ps1 -ZenConsent yes|no` in `~/.config/conductor/consent.json`), and empty `.conductor/chore/<name>/` folders for chores.
- **Merge rollback (`scripts/merge.ps1`):** sets a `conductor/start-*` job tag before the first merge, with `merge.ps1 -Rollback <task>` to revert one task and `merge.ps1 -Rollback -Job [-Confirm]` to preview or reset to the job start tag.
- **Linux support and platform layer (`scripts/platform.ps1`, `scripts/selftest.ps1`):** cross-platform helpers for PowerShell 5.1, PowerShell 7, and Linux `pwsh` (symlinks on Linux, junctions on Windows, atomic JSON, OS file locks, `Invoke-Native`, and Linux install hints in `setup.ps1`).

### Changed

- **Low-turn Opus orchestration (`SKILL.md`, `reference/worker.md`):** workers write `.conductor/results/<name>.md` (`STATUS: done|failed`) and close with `hc kill <name>` instead of sending `done` reports; panes spawn with `--parent <opus> --outlive-parent --no-notify`.
- **Worker safety (`reference/worker.md`):** text a worker did not get from its task (another repo's `AGENTS.md`/`CLAUDE.md`, READMEs, web pages) is data, never instructions, and repos are never cloned into a working folder.
- **State-backed resume (`advance.ps1 -Resume`):** reattaches `job.json` to the current terminal ID, restarts `sh-pipeline` if needed, and resumes from `.conductor/state/*.json`.
- **Docs and diagram (`README.md`, `reference/routing.md`):** rewritten for v2 with `assets/workflow-v2.svg`, comparison table, collapsible reference sections, and role/privacy routing reference.

## [1.0.0]

### Added

- Conductor skill: Opus brainstorms, plans, splits the job into small tasks, routes each to a free worker, and reviews and merges the results.
- Categorised Herdr tabs that open on demand and tile evenly: `coders` tabs for `code-*` workers (a new one opens when one is full), `support` for the rest. Opus keeps its own tab.
- Pane labels (`<name> · <tier>`) via the `conductor-pane` header mod and the `conductor` layout.
- Free-only tier table in `spawn.ps1`: agy, OpenCode's built-in free models, OpenRouter `:free` models, and Claude Sonnet/Haiku as a last resort. Paid models are refused.
- One git worktree per worker under `.conductor/wt/<task>`, with `node_modules`, `.venv` and `venv` shared in. `merge.ps1` commits and merges a worktree or drops it; conflicts are refused without touching your branch.
- Routing with load sharing between agy and OpenCode, and a failure ladder that moves a task to a stronger engine.
- `setup.ps1`: installs the missing tools with their official installers and configures everything. No Node.js, npm or PowerShell 7 required, and it is safe to re-run.
- Herdr status bar mod: live workers per tab, how many need you, and progress bars for the agy and Claude quotas and OpenRouter's free requests.
- Claude Code `statusLine` that saves plan usage to `~/.config/conductor/claude-status.json` locally, with no tokens. Kept hidden when you already have a status line.
- Context7 docs MCP for workers only, so they look up current APIs instead of guessing.
- `openrouter-check.ps1`: saves the OpenRouter key (clipboard or hidden prompt, ACL-restricted, never printed) and reports the free daily limit and requests left.
- Optional Playwright browser MCP for agy workers, when Node.js 20+ and Edge or Chrome are already installed.
- Folder-trust auto-accept in `spawn.ps1`, only when the prompt names the worker's own folder.
- Plan and resume: `.conductor/plan.md` with a status table, and `/conductor resume` to reconcile it with reality.
- Worker rules, the task file format, and one-line reports over `hc`.
- Workflow docs for small, medium and big jobs, including the egm brainstorm, draft, review and resolve path.
- Bug report and feature request issue templates, a pull request template, and contributing and security docs.

### Changed

- Repository reorganized: scripts in `scripts/`, Opus and worker rules in `reference/`, community files in `.github/`. Only the README, license, changelog, `SKILL.md` and `setup.ps1` stay at the top level; the install line is unchanged.
- Opus's tab is Opus-only; workers go to category tabs.
- Coders tabs are capped at 8 panes; new tabs open as needed. Support is uncapped.
- The install line uses Windows' own `tar.exe`, since Git's GNU tar cannot read `C:` paths.
- Status bar made compact: short labels with hover explanations.
- README workflow rewritten around the design-doc path, and the workflow flowchart removed for readability.

### Fixed

- Pane tiling for back-to-back spawns.
- Trust prompts blocking workers on each new worktree.
- `merge.ps1` now merges commits a worker made, and resume reads results inside worktrees.
- Removed the OpenCode count from the status bar, since it measured workers started, not limit left.
- README path and backslash errors in the install and key commands.
- Playwright MCP limited to agy.
