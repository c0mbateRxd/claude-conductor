# Changelog

All notable changes to this project are listed here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- Conductor skill: Opus brainstorms, plans, splits the job into small tasks, routes each to a free worker, and reviews and merges the results.
- Categorised Herdr tabs that open on demand and tile evenly: `coders`, `coders 2` and so on for `code-*` workers, `support` for the rest. Opus keeps its own tab.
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
