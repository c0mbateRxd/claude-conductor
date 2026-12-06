<p align="center"><img src="assets/conductor-banner.svg" alt="conductor: Opus plans, free AI workers build, check, review and merge" width="100%"></p>

<p align="center">
  <img alt="Platform: Windows 10/11 | Linux (experimental)" src="https://img.shields.io/badge/Platform-Windows%2010%2F11%20%7C%20Linux%20(exp)-0078D4">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-green"></a>
  <img alt="Cost: free workers" src="https://img.shields.io/badge/Cost-free%20workers-brightgreen">
  <img alt="Claude Code skill" src="https://img.shields.io/badge/Claude%20Code-skill-d97757">
</p>

<p align="center"><strong>Claude (Opus) plans once. Free AI workers code, test, review, and merge unattended in <a href="https://herdr.dev">Herdr</a> panes.</strong></p>

<div align="center">

[What you get](#what-you-get) | [Quick start](#quick-start) | [How it works](#how-it-works) | [Comparison](#comparison) | [Usage](#usage) | [FAQ](#faq)

</div>

## What you get

Conductor is a Claude Code skill built for people on the **$20 Claude plan**, often paired with **Gemini Pro (`agy`)**, who want multi-task builds to finish while they step away or watch from a phone via **Herdr remote**.

- **Low Opus usage:** Opus plans the job, answers questions, and handles tasks that fail twice. A clock pane (`sh-pipeline`) runs checks, reviews, and merges automatically with zero Opus turns.
- **Free workers:** Tasks route across **agy** (Antigravity CLI, Gemini 4 Hydrogen), **OpenCode Zen** free models, and free **OpenRouter** models (for chores). Claude Sonnet is used only on attempt-2 rework for `security=yes` tasks.
- **Every worker visible:** Each worker, check, reviewer, and merge runs in its own labelled pane in the [Herdr app](https://herdr.dev), auto-tiled into **coders** and **support** tabs.
- **Safe merges and recovery:** Coders edit isolated git worktrees. Nothing lands on your branch until its task check, an independent review (for standard, large, and security tasks), and the whole-project check pass. Sleep, crashes, and closed sessions resume from disk state.

<p align="center"><img src="assets/herdr-run.svg" alt="Herdr during a conductor run: four coder panes, the support tab with the clock, a check and a reviewer, and the status bar" width="100%"></p>

| Tab | Holds | Panes per tab |
|---|---|---|
| Your tab | Opus only (`opus · orchestrator`) | 1 |
| **coders**, **coders 2**... | `code-*` workers (`<name> · <tier>`) | 8 (opens a new tab after 8) |
| **support** | `test-`, `dbg-`, `web-`, `sh-`, `misc-`, `rev-` panes (including `sh-pipeline`, `sh-chk-*`, `sh-mrg-*`) | No cap |

Tabs open without stealing focus and close when empty. A bottom status bar (`conductor-status`) shows active workers per tab, `N need you`, and remaining `agy`, `Claude`, and `OpenRouter` quotas.

## Quick start

**Requirements:**
- **Windows 10/11** (Windows PowerShell 5.1 or PowerShell 7) or **Linux** (`pwsh` required; Linux is experimental until a Linux user runs `scripts/selftest.ps1` and a dummy job; macOS is not supported).
- **Herdr app** (+ `hc` CLI), **Git** (a repo with at least one commit), and **Claude Code** on a Claude plan.
- **At least one worker engine:** Google account for `agy` and/or **OpenCode** (OpenCode Zen free models require consent recorded via `setup.ps1`).
- **Optional:** **OpenRouter** key for `oc-*` chore tiers and daily quota checks; **Node.js 20+** (Windows, with Edge or Chrome) for headless Playwright browser tools on `agy`.

No Node.js, npm, or PowerShell 7 is needed on Windows.

**1. Install conductor and missing tools.** Open **cmd** and run (use `$HOME` instead of `%USERPROFILE%` in PowerShell):
```bat
curl -fsSL -o "%TEMP%\conductor.zip" https://github.com/c0mbateRxd/claude-conductor/archive/refs/heads/main.zip && "%SystemRoot%\System32\tar.exe" -xf "%TEMP%\conductor.zip" -C "%TEMP%" && xcopy "%TEMP%\claude-conductor-main" "%USERPROFILE%\.claude\skills\conductor" /e /i /y /q >nul && powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\setup.ps1"
```
On Windows, `setup.ps1` installs missing tools using official installers and prompts for OpenCode Zen consent (or pass `-ZenConsent yes|no`). On Linux, clone into `~/.claude/skills/conductor` and run `pwsh -NoProfile -File "$HOME/.claude/skills/conductor/setup.ps1"`.

**2. Log in once, then open Herdr and re-run setup.** Open a **new** cmd window so PATH changes take effect:
```bat
claude && agy
```
Log in to Claude (`/exit` when done), sign in with Google for `agy` (`Ctrl+C` when done), and optionally run `opencode` and type `/connect` to paste a free key from [openrouter.ai/keys](https://openrouter.ai/keys). Then open the **Herdr app** and run the step 1 command again so pane labels, the status bar, and `agy` plugins finish installing. Re-run it anytime to update conductor.

**3. Start a build inside Herdr.** In your git project folder inside Herdr, start Claude and type:
```text
claude
/conductor build <what you want to build>
```
Run `/model opus` first if Claude is not already on Opus.

<details>
<summary>Details: what setup.ps1 installs and configures</summary>

On Windows, `setup.ps1` installs any missing tools using each tool's official installer:

| Tool | How |
|---|---|
| Herdr app (+ `hc`) | Herdr's installer from `releases.herdr.dev` |
| Git | `winget install Git.Git` |
| Claude Code | `claude.ai/install.cmd` |
| agy (Antigravity CLI) | `antigravity.google/cli/install.cmd` |
| OpenCode | Official standalone `opencode.exe` from `opencode.ai`, added to PATH (no npm) |

On Linux, `setup.ps1` checks requirements and prints install links.

Then `setup.ps1` configures the environment:
- Installs **ponytail**, **unslop**, and **elephant-goldfish** into Claude Code, imports them into `agy`, and adds **ponytail** and **unslop** to OpenCode.
- Adds the free **Context7** docs MCP (`https://mcp.context7.com/mcp`) to `agy` and OpenCode, and passes it per launch (`scripts/worker-mcp.json`) to Claude workers (never added to your own Claude/Opus session).
- Optionally saves your OpenRouter key for the daily limit check (`Enter` to skip). Paste the same key given to OpenCode's `/connect`. Add or update it later by copying the key and running `powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\scripts\openrouter-check.ps1" -SetKey` in cmd (use `$HOME` in PowerShell).
- Sets `CLAUDE_CODE_SUBAGENT_MODEL=sonnet` (`CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1`) in `~/.claude/settings.json`, backing up `settings.json.bak` first and skipping invalid JSON.
- **Optional Playwright:** if Node.js 20+ and Edge or Chrome are installed on Windows, adds headless Playwright browser tools to `agy`. Without Node it is skipped, and setup never installs Node.
- Installs the **status bar** (`conductor-status`) and pane labels (`conductor-pane` inside a cloned `conductor` layout; cloned layouts do not receive Herdr's future layout updates). Undo anytime with `herdr-app do layout.switch --name main`.
- Adds a local Claude Code `statusLine` command that saves plan usage to `~/.config/conductor/claude-status.json` (skipped if you already have a status line).
- Records OpenCode Zen consent in `~/.config/conductor/consent.json` (interactive prompt or `setup.ps1 -ZenConsent yes|no`).

</details>

## How it works

![How conductor v2 works](assets/workflow-v2.svg)

See [docs/designs/conductor-v2.md](docs/designs/conductor-v2.md) for the full design.

- **Clock pane (`sh-pipeline`):** `advance.ps1 -Plan` writes per-task state under `.conductor/state/` and starts `sh-pipeline`, which runs `advance.ps1 -All` every 20 seconds. Sleep gaps over 2 minutes shift all deadlines forward automatically.
- **Automatic check, review, and merge:** Each coder edits an isolated git worktree in `.conductor/wt/<task>` (sharing `node_modules`, `.venv`, and `venv`). When a worker writes `STATUS: done` and closes with `hc kill`, the clock commits the task branch and runs `check.ps1` in `sh-chk-<task>`. Standard, large, and `security=yes` tasks then run an independent reviewer (`rev-<task>`). Passing tasks merge via `merge.ps1` (`sh-mrg-<task>`) in an `_integration` worktree that runs `.conductor/project.md`'s whole-project check before fast-forwarding your branch. Uncommitted local edits pause the merge (`queued{user-edits}`) and retry on each tick.
- **Opus woken only when needed:** Workers do not send `done` messages to Opus. Opus is messaged only for questions (`ask.ps1`, which falls back to the worker's proposed default after 15 minutes if Opus is away or under 10% 5-hour quota), tasks that fail twice, `user-edits` merge blocks older than 30 minutes, and one summary when no task is active.
- **Role-based routing and retry ladder:** Tasks specify `role`, `size`, and `security`. `scripts/roster.ps1` reads `reference/roster.json`, routes non-security work to Zen when `agy` 5-hour quota drops below 20%, trips circuit breakers on rate limits, and escalates failed tasks to `-r2` on a stronger rung. See [reference/routing.md](reference/routing.md).
- **Privacy levels and `.conductor/private`:** Tiers in `reference/roster.json` are tagged `paid` (`agy-*`, `claude-*`), `no-train` (`zen-deepseek`, `zen-hy`, requiring Zen consent in `setup.ps1`), `unknown` (`zen-mimo`), or `trains` (`oc-*`). `spawn.ps1` refuses `unknown` and `trains` tiers for non-chore code. Creating `.conductor/private` restricts code to paid plans only. Chores run in empty `.conductor/chore/<name>` folders with no repo code.

## Comparison

| | **conductor** | **Claude subagents** | **Doing it alone** |
|---|---|---|---|
| **Claude plan usage** | Low: Opus plans, answers questions, and handles 2x failures; clock and workers run outside Claude (Sonnet used only on attempt-2 `security=yes` rework) | High: every subagent shares your Claude 5-hour and weekly quota | Medium to high: Opus writes every file, runs checks, and merges by hand |
| **Who writes code** | Free `agy` (Gemini 4 Hydrogen) and OpenCode Zen workers in isolated worktrees, verified by `check.ps1` and `rev-*` reviewers | Claude subagents inside one session | One Claude session, one task at a time |
| **Visibility** | Labelled Herdr panes per worker, check, reviewer, and merge; watchable from a phone via Herdr remote plus `status.ps1` | Hidden background output inside one terminal | One terminal pane |
| **Cost** | $20 Claude plan + free worker tiers (`agy`, OpenCode Zen, OpenRouter for chores) | $20 Claude plan runs out fast on multi-file builds | $20 Claude plan, serial speed |

## Usage

Choose the path by the size of the job:

| Job | Example | What to type |
|---|---|---|
| **Small** | A bug fix, a tweak | `/conductor fix <what's wrong>` |
| **Medium** | One feature | Talk it through with Opus, then `/conductor build <what we decided>` |
| **Big** | A new app, a large refactor | Design with `egm` (below), then `/conductor build from docs/designs/<name>.md` |

- **Check status:** Run `scripts/status.ps1` for one line per task (state, tier, age, blocking reason), clock heartbeat age, `agy` quota, and unread inbox count. Run `scripts/status.ps1 -Inbox` to print unread items and mark them read.
- **Resume mid-job:** If your session closes or crashes, start `claude` in the same folder inside Herdr and run `/conductor resume` (`advance.ps1 -Resume` reattaches to your terminal ID and restarts `sh-pipeline` if needed).
- **Roll back merges:** Run `scripts/merge.ps1 -Rollback <task>` to revert one merged task commit, or `scripts/merge.ps1 -Rollback -Job [-Confirm]` to preview or reset your branch to the `conductor/start-*` tag set before the first merge.

<details>
<summary>Full walkthrough for big jobs (with egm) and cost tips</summary>

**0. Start.** Open the Herdr app, then in a terminal there (`git init` is only needed for a new project; workers need git for worktrees):
```bat
cd /d C:\path\to\your\project
git init
claude
```
In Claude, type `/model opus` if it is not already on Opus.

**1. Brainstorm.** Type `/egm:egm-brainstorm <your idea in a few lines>`. Opus asks clarifying questions until it produces a concepts brief. Decide what it does, what it does not do, and the tech stack here.

**2. Write the design.** Type `/egm:egm-draft`. Opus writes the design doc section by section into `docs/designs/<name>.md` as you approve or edit each section.

**3. Review it with fresh eyes.** Type `/egm:egm-review docs/designs/<name>.md`. Independent reviewers read only the doc, without your chat, across five passes: scope, clarity, design, scope again, and readiness to build.

**4. Settle the findings.** Type `/egm:egm-resolve`. Accept the fixes you agree with and decide the trade-offs.

**5. Commit the design.** Workers' copies start from your last commit, so commit the doc before building:
```bat
git add -A && git commit -m "design: <name>"
```

**6. Clear Opus, then build.** Type `/clear` (the doc holds every decision, and a fresh context keeps each Opus turn cheaper), then:
```text
/conductor build from docs/designs/<name>.md
```
Opus splits the doc into small tasks, writes `.conductor/project.md` and `.conductor/tasks/*.md`, and runs `advance.ps1 -Plan` to start the clock pane.

**7. Watch, or walk away.** Workers appear in **coders** and **support** while `sh-pipeline` runs checks, reviews, retries, and integration merges automatically.

**8. Resume if needed.** If the session closes mid-job, start `claude` in the same folder and type `/conductor resume`.

**9. Finish.** When no task is active, Opus receives a summary message and reports what shipped, what was verified, and any open failures. Everything is merged into your branch, ready to push when you are satisfied.

**Tips for the best results at the lowest cost:**
- **egm reviewers run on Claude Sonnet,** which uses your Claude plan, not free models. Run `egm-review` once per big design; use `/egm:egm-review-loop` only for documents other people will read.
- **Do not build with `egm-lite`.** Its `exec` step writes code inside Opus's session with Claude models instead of free workers.
- **Medium jobs do not need egm.** A few messages with Opus followed by `/conductor build <what we decided>` builds from what you agreed without asking again.
- **Keep the design doc as the source of truth.** If you change your mind mid-build, update the doc, commit it, and tell Opus.

</details>

## Reference

<details>
<summary>Status bar, free limits, and privacy levels</summary>

### Status bar

The bottom bar in Herdr (`conductor-status`) shows live worker and quota status:
- **`conductor` pill:** identifies the conductor status bar (shows `idle` when no workers are running).
- **`* <tab> <n>`:** active workers in that tab; click to jump straight to the tab.
- **`N need you`:** number of workers currently waiting for your input or permission.
- **`agy 5h / wk`:** `agy` (Gemini) quota remaining in the 5-hour and weekly windows.
- **`Claude 5h / wk`:** your Claude plan remaining in the 5-hour and weekly windows (requires the `statusLine` added by setup; hidden if you already had a status line).
- **`OpenRouter 41/50`:** free requests remaining today out of your daily limit (requires a saved key; resets at midnight UTC).

Progress bars turn **amber** under 50% remaining and **red** under 20%. Hover over any part for an explanation. Everything runs locally and uses zero tokens.

### Free limits and privacy levels

- **`agy` (`paid` privacy):** Google account, Gemini 4 Hydrogen, main workhorse for all roles. `agy usage` prints 5-hour and weekly quota. Below 20% 5-hour remaining, non-security tasks prefer OpenCode Zen.
- **OpenCode Zen (`no-train` privacy for `zen-deepseek`, `zen-hy`):** handles non-private code and research once Zen consent is recorded via `setup.ps1 -ZenConsent yes|no` (`~/.config/conductor/consent.json`). On a `FreeUsageLimitError` (HTTP 429), a circuit breaker trips until 00:00 UTC and work routes elsewhere. `zen-mimo` is tagged `unknown` and restricted to chores.
- **OpenRouter (`trains` privacy, `oc-*`):** `code_ok: false`, used only for chores in empty `.conductor/chore/<name>` folders. Default limit is 50 requests a day (1000 a day after buying at least 10 lifetime credits on OpenRouter; checked by `scripts/openrouter-check.ps1`).
- **Claude Sonnet/Haiku (`paid` privacy):** share your Claude plan; routing uses `claude-sonnet` only on attempt 2 for `security=yes` tasks.
- **Private repositories:** create an empty `.conductor/private` file in a repo to restrict all code to paid plans (`agy-*`, `claude-*`).

</details>

<details>
<summary>Configuration and folder-trust behavior</summary>

- **Roster and routes:** edit `reference/roster.json` (machine-read) and `reference/routing.md` (Opus reference).
- **Private repositories:** create an empty `.conductor/private` file in a repo to keep all code on paid plans (`agy-*`, `claude-*`).
- **Zen consent:** toggle anytime with `setup.ps1 -ZenConsent yes|no`.
- **Coder tab size:** change `$CoderCap` at the top of `scripts/spawn.ps1`.
- **Worker rules:** edit `reference/worker.md`.
- **Allow-listed models:** `spawn.ps1` enforces `reference/roster.json` and refuses Opus and Fable tiers.
- **Automatic folder trust:** `spawn.ps1` answers the "trust this folder?" prompt for `agy` and Claude automatically when the prompt names that worker's own folder.

</details>

<details>
<summary>Project layout</summary>

```text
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

</details>

<details>
<summary>Known limits</summary>

- Built and tested on Windows 11. Custom tiling reads herdr-core's layout file (`%LOCALAPPDATA%\herdr-core\Default\docs.json`) on Windows; on Linux or when missing, Herdr places panes itself.
- `herdr-app` has one window, so the categories are tabs. Labels only appear in the `conductor` layout that setup installs. Placing a worker in a background tab flips the view there briefly before focus returns.
- Worktrees start from your last commit, so uncommitted changes are not in a worker's copy.
- `herdr` can only split a pane in half, so tabs with 8 or 16 panes tile evenly, while other counts mix two pane sizes. Coder tabs stop at 8 so they stay even.
- `hc` templates do not work on Windows (`hc` runs them through `sh`), so workers start with plain `hc run`.
- Linux support is experimental until a Linux user runs `scripts/selftest.ps1` and a dummy job.

</details>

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

**What happens if my laptop sleeps or Opus runs out of quota?**
`sh-pipeline` keeps running checks, reviews, and merges without Opus. Sleep gaps over 2 minutes shift all deadlines forward, `ask.ps1` questions fall back to the worker's proposed default after 15 minutes when Opus is away or under 10% 5-hour quota, and tasks waiting on `agy` 0% quota pause in `waiting{quota}` until reset.

## Contributing, security, and license

See [CONTRIBUTING.md](.github/CONTRIBUTING.md), [CODE_OF_CONDUCT.md](.github/CODE_OF_CONDUCT.md), and [SECURITY.md](.github/SECURITY.md). MIT licensed: see [LICENSE](LICENSE).
