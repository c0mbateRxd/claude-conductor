<p align="center"><img src="assets/banner.svg" alt="conductor: Opus plans, free AI workers build" width="100%"></p>

<p align="center">
  <img alt="Platform: Windows 10/11 | Linux (experimental)" src="https://img.shields.io/badge/Platform-Windows%2010%2F11%20%7C%20Linux%20(exp)-0078D4">
  <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-green">
  <img alt="Cost: free models" src="https://img.shields.io/badge/Cost-free%20models-brightgreen">
  <img alt="Claude Code skill" src="https://img.shields.io/badge/Claude%20Code-skill-d97757">
</p>

<p align="center">Claude (Opus) plans and handles exceptions while worker agents (<strong>agy</strong>, <strong>OpenCode</strong>, and <strong>OpenRouter</strong>) build, test, review, and merge in visible panes in the <a href="https://herdr.dev">Herdr app</a>.</p>

<div align="center">

[Quick start](#quick-start) | [How it works](#how-it-works) | [Usage](#usage) | [Status bar](#status-bar) | [FAQ](#faq)

</div>

## Why conductor

- **Low Opus usage:** Opus plans, answers questions, and handles failures. A clock pane runs checks, reviews, and merges automatically so a job keeps moving while you or Opus are idle.
- **Free workers:** tasks run on **agy** (Antigravity CLI, Gemini), **OpenCode Zen** free models, and free **OpenRouter** models (for chores), with Claude Sonnet used only on security rework.
- **Every worker visible:** each worker runs in its own labelled pane in the [Herdr app](https://herdr.dev), auto-tiled into **coders** and **support** tabs.

## How it works

![How conductor works](assets/workflow.svg)

See [docs/designs/conductor-v2.md](docs/designs/conductor-v2.md) for the full design.

- **Clock pane (`sh-pipeline`):** `advance.ps1 -Plan` writes per-task state under `.conductor/state/` and starts a clock pane that runs `advance.ps1 -All` every 20 seconds. Sleep gaps over 2 minutes shift all deadlines forward automatically.
- **Automatic check, review, and merge:** each coder edits an isolated git worktree in `.conductor/wt/<task>` (sharing `node_modules`, `.venv`, and `venv`). When a worker finishes, the clock commits the task branch and runs `check.ps1` in `sh-chk-<task>`. Standard, large, and `security=yes` tasks then run an independent reviewer (`rev-<task>`). Passing tasks merge via `merge.ps1` (`sh-mrg-<task>`) in an `_integration` worktree that runs `.conductor/project.md`'s whole-project check before fast-forwarding your branch.
- **Opus woken only when needed:** workers do not send `done` messages to Opus. Opus is messaged only for questions (`ask.ps1`, which falls back to the worker's proposed default after 15 minutes if Opus is away or under 10% 5-hour quota), tasks that fail twice, `user-edits` merge blocks older than 30 minutes, and one summary when no task is active.
- **Role-based routing and retry ladder:** tasks specify `role`, `size`, and `security`. `roster.ps1` reads `reference/roster.json`, routes non-security work to Zen when `agy` 5-hour quota drops below 20%, trips circuit breakers on rate limits, and escalates failed tasks to `-r2` on a stronger rung; see [reference/routing.md](reference/routing.md).
- **Privacy levels and `.conductor/private`:** tiers in `reference/roster.json` are tagged `paid` (`agy-*`, `claude-*`), `no-train` (`zen-deepseek`, `zen-hy`, requiring Zen consent in `setup.ps1`), `unknown` (`zen-mimo`), or `trains` (`oc-*`). `spawn.ps1` refuses `unknown` and `trains` tiers for non-chore code. Adding `.conductor/private` restricts code to paid plans only. Chores run in empty `.conductor/chore/<name>` folders with no repo code.

## What you see

![Herdr with conductor running](assets/herdr-screen.svg)

Tabs open as needed, and each one tiles into an even grid:

| tab | holds | panes per tab |
|---|---|---|
| your tab | Opus only, full size | 1 |
| **coders**, **coders 2**, **coders 3**... | `code-*` workers | 8 (then the next coders tab opens) |
| **support** | `test-`, `dbg-`, `web-`, `sh-`, `misc-`, `rev-` panes (including `sh-pipeline`, `sh-chk-*`, `sh-mrg-*`) | no cap |

## Features

- **Organised, labelled tabs:** panes show `<name> - <tier>` (for example `code-auth - agy-high`) and Opus reads `opus - orchestrator`. Tabs open without switching your view and disappear when empty.
- **Worktree isolation and safe merges:** each worker edits `.conductor/wt/<task>`; `merge.ps1` squashes and tests in `_integration` and retries cleanly if you have uncommitted local edits (`queued{user-edits}`).
- **Self-closing workers:** workers write `<results>/<name>.md` and close with `hc kill <name>`. No `hc send` is spent on routine completion.
- **Unattended questions:** `ask.ps1` writes the question to `.conductor/state/inbox.jsonl` and keeps the worker open for 15 minutes before instructing it to use its proposed default.
- **Crash and sleep recovery:** `/conductor resume` runs `advance.ps1 -Resume`, reattaches to your terminal ID, restarts `sh-pipeline` if stopped, and continues from the state files on disk.
- **Allow-listed models and privacy checks:** `spawn.ps1` enforces `reference/roster.json`, blocks paid Opus/Fable tiers, and checks `.conductor/private` and Zen consent before launching.
- **Automatic folder trust:** `spawn.ps1` answers the "trust this folder?" prompt for `agy` and Claude automatically when the prompt names that worker's own folder.

## Requirements

- **Windows 10/11** (Windows PowerShell 5.1 or PowerShell 7) or **Linux** (`pwsh` required; Linux is experimental until a Linux user runs `scripts/selftest.ps1` and a dummy job).
- **Herdr app:** provides the tiled panes and `hc` CLI.
- **Git:** a repository with at least one commit.
- **Claude Code with a Claude plan:** Opus runs as the orchestrator.
- **Google account for `agy` and/or OpenCode:** at least one coding engine (OpenCode Zen free tiers require consent recorded via `setup.ps1`).
- **OpenRouter key (optional):** enables `oc-*` chore tiers and daily quota tracking.
- **Node.js 20+ (optional):** only needed on Windows for headless Playwright browser tools on `agy` workers (alongside Edge or Chrome).

On Windows, `setup.ps1` installs any missing tools (`herdr-app`, Git, Claude Code, `agy`, and OpenCode) automatically. On Linux, it checks requirements and prints install links.

## Quick start

No Node.js, npm, or PowerShell 7 needed: setup uses only what ships with Windows.

**1. Install everything.** Open **cmd** and paste this one line (in PowerShell, write `$HOME` instead of `%USERPROFILE%`):
```bat
curl -fsSL -o "%TEMP%\conductor.zip" https://github.com/c0mbateRxd/claude-conductor/archive/refs/heads/main.zip && "%SystemRoot%\System32\tar.exe" -xf "%TEMP%\conductor.zip" -C "%TEMP%" && xcopy "%TEMP%\claude-conductor-main" "%USERPROFILE%\.claude\skills\conductor" /e /i /y /q >nul && powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\setup.ps1"
```

It downloads conductor and runs `setup.ps1`, which installs whatever is missing using each tool's official installer:

| tool | how |
|---|---|
| Herdr app (+ `hc`) | Herdr's installer from releases.herdr.dev |
| Git | `winget install Git.Git` |
| Claude Code | `claude.ai/install.cmd` |
| agy (Antigravity CLI) | `antigravity.google/cli/install.cmd` |
| OpenCode | the official standalone `opencode.exe` from opencode.ai, added to PATH (no npm) |

Then `setup.ps1` configures the environment:
- Installs **ponytail**, **unslop**, and **elephant-goldfish** into Claude Code, imports them into `agy`, and adds ponytail and unslop to OpenCode.
- Adds the free **Context7** docs MCP (`https://mcp.context7.com/mcp`) to `agy` and OpenCode, and passes it per launch (`worker-mcp.json`) to Claude workers (never added to your own Claude/Opus).
- Optionally saves your OpenRouter key for the daily limit check (Enter to skip). Paste the same key given to OpenCode's `/connect`. To add or update it later, copy the key and run `powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\scripts\openrouter-check.ps1" -SetKey` in cmd (use `$HOME` in PowerShell).
- Sets `CLAUDE_CODE_SUBAGENT_MODEL=sonnet` (`CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1`), backing up `settings.json` first and skipping invalid JSON.
- **Optional:** if Node.js 20+ and Edge or Chrome are installed, adds headless **Playwright** browser tools to `agy`. Without Node it is skipped and setup never installs Node.
- Adds the **status bar** (`conductor-status`) and pane labels (`conductor-pane` inside a cloned `conductor` layout; cloned layouts do not receive Herdr's future layout updates). Undo anytime with `herdr-app do layout.switch --name main`.
- Adds a local Claude Code `statusLine` command that saves plan usage to `~/.config/conductor/claude-status.json` (skipped if you already have a status line).

**2. Log in once.** Open a **new** cmd window so it sees the new tools, then:
- `claude`: log in (Claude Pro/Max plan), then type `/exit`.
- `agy`: sign in with Google in the browser that opens, then exit (`Ctrl+C`).
- `opencode`: built-in free models need no login. Optional: type `/connect`, choose **OpenRouter**, and paste a free key from [openrouter.ai/keys](https://openrouter.ai/keys).

**3. Open the Herdr app and run the step 1 line again.** This finishes the steps that needed an active login or Herdr running (`agy` plugins and pane labels). Re-run it anytime to update conductor.

**4. Use it.** See [Usage](#usage) below.

## Usage

Choose the path by the size of the job:

| job | example | what to type |
|---|---|---|
| **small** | a bug fix, a tweak | `/conductor fix <what's wrong>` |
| **medium** | one feature | talk it through with Opus, then `/conductor build <what we decided>` |
| **big** | a new app, a large refactor | the full path below: design with egm, then build with conductor |

### The full path (big jobs)

**0. Start.** Open the Herdr app, then in a terminal there:
```bat
cd /d C:\path\to\your\project
git init
claude
```
In Claude, type `/model opus` if it is not already on Opus. (`git init` is only needed for a new project; workers need git for worktrees.)

**1. Brainstorm.** Type `/egm:egm-brainstorm <your idea in a few lines>`. Opus asks clarifying questions until it produces a short concepts brief. Decide what it does, what it does not do, and the tech stack here.

**2. Write the design.** Type `/egm:egm-draft`. Opus writes the design doc section by section into `docs/designs/<name>.md` as you approve or edit each section.

**3. Review it with fresh eyes.** Type `/egm:egm-review docs/designs/<name>.md`. Independent reviewers read only the doc, without your chat, across five passes: scope, clarity, design, scope again, and readiness to build.

**4. Settle the findings.** Type `/egm:egm-resolve`. Accept the fixes you agree with and decide the trade-offs.

**5. Commit the design.** Workers' copies start from your last commit, so commit the doc before building:
```bat
git add -A && git commit -m "design: <name>"
```

**6. Free up Opus, then build.** Type `/clear` (the doc holds every decision, and a fresh context keeps each Opus turn cheaper), then:
```
/conductor build from docs/designs/<name>.md
```
Opus splits the doc into small tasks, writes `.conductor/project.md` and `.conductor/tasks/*.md`, and runs `advance.ps1 -Plan` to start the clock pane.

**7. Watch, or walk away.** Workers appear in **coders** and **support** while `sh-pipeline` runs checks, reviews, retries, and integration merges automatically. Run `status.ps1` anytime for a short status line per task.

**8. If the session closes mid-job,** start `claude` in the same folder and type `/conductor resume`.

**9. Finish.** When no task is active, Opus receives a summary message and reports what shipped, what was verified, and any open failures. Everything is merged into your branch, ready to push when you are satisfied.

### Tips for the best results at the lowest cost

- **egm's reviewers run on Claude Sonnet,** which uses your Claude plan, not free models. Run `egm-review` once per big design; use `/egm:egm-review-loop` only for documents other people will read.
- **Do not build with `egm-lite`.** Its `exec` step writes code inside Opus's session with Claude models instead of free workers.
- **Medium jobs do not need egm.** A few messages with Opus followed by `/conductor build <what we decided>` builds from what you agreed without asking again.
- **Keep the design doc as the source of truth.** If you change your mind mid-build, update the doc, commit it, and tell Opus.

## Status bar

The bottom bar in Herdr (`conductor-status`) shows live worker and quota status:

- **`conductor` pill:** identifies the conductor status bar (shows `idle` when no workers are running).
- **`* <tab> <n>`:** active workers in that tab; click to jump straight to the tab.
- **`N need you`:** number of workers currently waiting for your input or permission.
- **`agy 5h / wk`:** `agy` (Gemini) quota remaining in the 5-hour and weekly windows.
- **`Claude 5h / wk`:** your Claude plan remaining in the 5-hour and weekly windows (requires the `statusLine` added by setup; hidden if you already had a status line).
- **`OpenRouter 41/50`:** free requests remaining today out of your daily limit (requires a saved key; resets at midnight UTC).

Progress bars turn **amber** under 50% remaining and **red** under 20%. Hover over any part for an explanation. Everything runs locally and uses zero tokens.

## Free limits and costs

- **agy** (Google account, Gemini 4 Hydrogen) is the main free workhorse. `agy usage` prints its 5-hour and weekly quota. Below 20% 5-hour remaining, non-security tasks prefer OpenCode Zen.
- **OpenCode Zen free models** (`zen-deepseek`, `zen-hy`) handle non-private code and research once Zen consent is recorded in `~/.config/conductor/consent.json`. On a `FreeUsageLimitError` (HTTP 429), a circuit breaker trips until 00:00 UTC and work routes elsewhere. `zen-mimo` is chore-only (`unknown` privacy).
- **OpenRouter free models** (`oc-*`) are tagged `trains` (`code_ok: false`) and are used only for chores in empty folders. Default limit is 50 requests a day (1000 a day after buying at least 10 lifetime credits on OpenRouter; checked by `openrouter-check.ps1`).
- **Claude Sonnet/Haiku workers** share your Claude plan and are used only on attempt 2 for `security=yes` tasks.

## Configuration

- **Roster and routes:** edit `reference/roster.json` (machine-read) and `reference/routing.md` (Opus reference).
- **Private repositories:** create an empty `.conductor/private` file in a repo to keep all code on paid plans (`agy-*`, `claude-*`).
- **Coder tab size:** change `$CoderCap` at the top of `scripts/spawn.ps1`.
- **Worker rules:** edit `reference/worker.md`.

## FAQ

**The install line says the file doesn't exist**

You are running it in PowerShell, where `%USERPROFILE%` does not expand. Run it in **cmd**, or replace `%USERPROFILE%` with `$HOME`.

**The status bar says OpenRouter: no key**

Copy your OpenRouter key to the clipboard and run `powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\scripts\openrouter-check.ps1" -SetKey` in cmd (in PowerShell, use `$HOME` instead of `%USERPROFILE%`).

**A worker shows blocked (permission) right after spawning**

`agy` and Claude prompt "trust this folder?" the first time they open a new worktree. `spawn.ps1` answers it automatically within seconds when the prompt names that worker's folder.

**Where is my OpenRouter key stored?**

It is saved in `~/.config/conductor/openrouter.key`, restricted to your user account (`icacls` on Windows), and is never printed.

**Does it work on macOS or Linux?**

Linux is experimental until a Linux user runs `scripts/selftest.ps1` and a dummy job (requires `pwsh`, `herdr-app`, `git`, and `agy` or `opencode`). macOS is not supported.

**Can workers run on Opus?**

No. `spawn.ps1` refuses Opus and Fable tiers, and setup sets Claude Code settings to force subagents to Sonnet.

## Project layout

```
claude-conductor/
|-- SKILL.md                   the orchestrator workflow Claude follows
|-- setup.ps1                  installs and configures everything; safe to re-run
|-- scripts/
|   |-- advance.ps1            state machine and sh-pipeline clock (-Plan, -Resume, -Retry, -Drop)
|   |-- ask.ps1                worker questions with 15m default timeout and Opus -Answer
|   |-- check.ps1              runs a task's # Check in its worktree and writes check.json
|   |-- merge.ps1              integration-worktree squash, whole-project check, merge, and -Rollback
|   |-- openrouter-check.ps1   OpenRouter free limit and requests left; -SetKey saves your key
|   |-- platform.ps1           cross-platform helpers (links, locks, atomic JSON, git root)
|   |-- roster.ps1             Select-Tier, Test-CodeAllowed, agy quota cache, circuit breakers
|   |-- selftest.ps1           platform and spawn self-tests
|   |-- spawn.ps1              starts a worker, reviewer, chore, or shell pane
|   |-- status.ps1             short status view and -Inbox reader
|   +-- worker-mcp.json        Context7 docs tool, passed to Claude workers only
|-- reference/
|   |-- roster.json            static model roster, privacy tags, and route tables
|   |-- routing.md             role-based routing, privacy rules, and retry ladder
|   +-- worker.md              rules every worker reads first
|-- herdr/conductor-status/    the Herdr status bar mod
|-- assets/                    README images
|-- docs/designs/              design documents (including conductor-v2.md)
|-- .github/                   contributing, security, code of conduct, issue and PR templates
|-- CHANGELOG.md
+-- LICENSE
```

## Known limits

<details>
<summary>Known limits</summary>

- Built and tested on Windows 11. Custom tiling reads herdr-core's layout file (`%LOCALAPPDATA%\herdr-core\Default\docs.json`) on Windows; on Linux or when missing, Herdr places panes itself.
- `herdr-app` has one window, so the categories are tabs. Labels only appear in the `conductor` layout that setup installs. Placing a worker in a background tab flips the view there briefly before focus returns.
- Worktrees start from your last commit, so uncommitted changes are not in a worker's copy.
- `herdr` can only split a pane in half, so tabs with 8 or 16 panes tile evenly, while other counts mix two pane sizes. Coder tabs stop at 8 so they stay even.
- `hc` templates do not work on Windows (`hc` runs them through `sh`), so workers start with plain `hc run`.
- Linux support is experimental until a Linux user runs `scripts/selftest.ps1` and a dummy job.

</details>

## Contributing

See [CONTRIBUTING.md](.github/CONTRIBUTING.md). Please follow the [code of conduct](.github/CODE_OF_CONDUCT.md).

## Security

See [SECURITY.md](.github/SECURITY.md).

## License

MIT licensed. See [LICENSE](LICENSE).
