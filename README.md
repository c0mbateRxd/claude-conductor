<p align="center"><img src="assets/banner.svg" alt="conductor: Opus plans, free AI workers build" width="100%"></p>

<p align="center">
  <img alt="Platform: Windows 10/11" src="https://img.shields.io/badge/Platform-Windows%2010%2F11-0078D4">
  <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-green">
  <img alt="Cost: free models" src="https://img.shields.io/badge/Cost-free%20models-brightgreen">
  <img alt="Claude Code skill" src="https://img.shields.io/badge/Claude%20Code-skill-d97757">
</p>

<p align="center">Claude (Opus) plans, splits work, and reviews every diff while free AI workers (<strong>agy</strong>, <strong>OpenCode</strong>, and <strong>OpenRouter</strong>) build in parallel panes in the <a href="https://herdr.dev">Herdr app</a>.</p>

<div align="center">

[Quick start](#quick-start) · [How it works](#how-it-works) · [Usage](#usage) · [Status bar](#status-bar) · [FAQ](#faq)

</div>

## Why conductor

- **$0 workers:** tasks run on **agy** (Antigravity CLI, Gemini), **OpenCode** built-in free models, and free **OpenRouter** models, with Claude Sonnet/Haiku only as a last resort.
- **Every worker visible:** each worker runs in its own labelled pane in the [Herdr app](https://herdr.dev), auto-tiled into **coders** and **support** tabs.
- **Opus stays cheap:** Opus brainstorms, plans, and reviews 1-line `hc send` reports and git diffs, never worker transcripts.

## How it works

![How conductor works](assets/workflow.svg)

- **Isolated worktrees:** each agent edits its own git worktree in `.conductor/wt/<task>` (sharing `node_modules`, `.venv`, and `venv`), so parallel workers never overwrite each other.
- **Reviewed merges:** Opus re-runs every check and merges accepted worktrees with `merge.ps1` (or drops them with `-Drop`); conflicts leave your branch untouched.
- **Retry ladder:** failed tasks move to the other free engine one level stronger, with Claude Sonnet only as the last resort; see [routing.md](reference/routing.md).

## What you see

![Herdr with conductor running](assets/herdr-screen.svg)

Tabs open as needed, and each one tiles into an even grid:

| tab | holds | panes per tab |
|---|---|---|
| your tab | Opus only, full size | 1 |
| **coders**, **coders 2**, **coders 3**... | `code-*` workers | 8 (then the next coders tab opens) |
| **support** | `test-` `dbg-` `web-` `sh-` `misc-` workers | no cap |

## Features

- **Organised, labelled tabs:** panes show `<name> · <tier>` (for example `code-auth · agy-high`) and Opus reads `opus · orchestrator`. Tabs open without switching your view and disappear when empty.
- **Worktree isolation:** each worker edits `.conductor/wt/<task>` with shared `node_modules`, `.venv`, and `venv`; `merge.ps1` merges clean diffs and refuses conflicts without touching your branch.
- **Self-closing workers:** workers close when they report `done`, while blocked or failed workers stay open for Opus. Plain terminals (`-Tier shell`) close when their command ends.
- **Engine load balancing:** very complex code goes to `agy-xhigh`; other task types pair `agy` and `OpenCode` (plus `OpenRouter` at 1000/day) and escalate per [routing.md](reference/routing.md) up to Claude Sonnet.
- **$0 by design:** `spawn.ps1` enforces a fixed tier allow-list and refuses paid models and Opus/Fable workers.
- **Token-lean:** workers report in one line with `hc send`; Opus reads that plus the git diff, never worker transcripts, and waiting costs nothing.
- **Less hallucination:** small tasks specify exact files and a `Check` command that Opus re-runs itself; diffs over ~50 lines or touching auth, data, money, or deletes also get a `ponytail-review` pass.
- **Automatic folder trust:** `spawn.ps1` answers the "trust this folder?" prompt for `agy` and Claude automatically, only when the prompt names that worker's own folder.

## Requirements

- **Windows 10/11:** uses built-in cmd, `curl`, `tar`, and Windows PowerShell 5.1 (no PowerShell 7 needed).
- **Herdr app:** provides the tiled panes and `hc` CLI.
- **Claude Code with a Claude plan:** Opus runs as the orchestrator.
- **Google account for agy:** required for `agy` (Antigravity CLI, Gemini).
- **OpenRouter key (optional):** enables `oc-*` free models and daily quota tracking.
- **Node.js 20+ (optional):** only needed for headless Playwright browser tools on `agy` workers (alongside Edge or Chrome).

Setup installs any missing tools (`herdr-app`, Git, Claude Code, `agy`, and OpenCode) automatically.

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
Opus splits the doc into small tasks, shows a 3-line plan, and starts the workers. Each task points to its section of the doc.

**7. Watch, or walk away.** Workers appear in the **coders** and **support** tabs, and the bottom status bar shows running counts and whether any need you. Opus reviews each result, re-runs its check, merges passing worktrees, and retries failures on a stronger model.

**8. If the session closes mid-job,** start `claude` in the same folder and type `/conductor resume`.

**9. Finish.** Opus reports what shipped, what it verified, and any open risks. Everything is merged into your branch, ready to push when you are satisfied.

### Tips for the best results at the lowest cost

- **egm's reviewers run on Claude Sonnet,** which uses your Claude plan, not free models. Run `egm-review` once per big design; use `/egm:egm-review-loop` only for documents other people will read.
- **Do not build with `egm-lite`.** Its `exec` step writes code inside Opus's session with Claude models instead of free workers.
- **Medium jobs do not need egm.** A few messages with Opus followed by `/conductor build <what we decided>` builds from what you agreed without asking again.
- **Keep the design doc as the source of truth.** If you change your mind mid-build, update the doc, commit it, and tell Opus.

## Status bar

The bottom bar in Herdr (`conductor-status`) shows live worker and quota status:

- **`conductor` pill:** identifies the conductor status bar (shows `idle` when no workers are running).
- **`● <tab> <n>`:** active workers in that tab; click to jump straight to the tab.
- **`N need you`:** number of workers currently waiting for your input or permission.
- **`agy 5h / wk`:** `agy` (Gemini) quota remaining in the 5-hour and weekly windows.
- **`Claude 5h / wk`:** your Claude plan remaining in the 5-hour and weekly windows (requires the `statusLine` added by setup; hidden if you already had a status line).
- **`OpenRouter 41/50`:** free requests remaining today out of your daily limit (requires a saved key; resets at midnight UTC).

Progress bars turn **amber** under 50% remaining and **red** under 20%. Hover over any part for an explanation. Everything runs locally and uses zero tokens.

## Free limits and costs

- **agy** (Google account, Gemini 4 Hydrogen) is the main free workhorse. `agy usage` prints its 5-hour and weekly quota.
- **OpenCode's built-in free models** (`zen-*` tiers, such as DeepSeek V4.1 Flash) are the second free source. They have their own limits, free preview models can be removed by OpenCode, and OpenCode has no usage endpoint so the status bar does not show them. On a `FreeUsageLimitError` (HTTP 429), Opus moves tasks to `agy` or OpenRouter for the rest of the day.
- **OpenRouter free models:** 50 requests a day per account by default. Since one small task takes several requests, conductor treats them as spare capacity and switches to `agy` or `zen-*` when the cap hits.
- **Optional: unlock 1000 free requests a day on OpenRouter.** Buying at least 10 credits (about $10) in lifetime purchases raises the free-model limit to 1000 a day (smaller top-ups do not unlock it; OpenRouter charges a 5.5% fee, minimum $0.80). Using `:free` models spends none of those credits, and the unlock stays even though unused credits may expire after a year.
  - `openrouter-check.ps1` asks OpenRouter for your real daily limit without printing your key. At 1000 a day, OpenRouter becomes a full third engine alongside `agy` and OpenCode's free models; at 50 a day, routing stays as before.
- **Claude Sonnet/Haiku workers** share your Claude plan and are used only as a last resort.

## Configuration

- **Models:** edit the tier table in `scripts/spawn.ps1` and the matching table in `reference/routing.md`. Many free models cannot call tools, so test one first with `opencode run -m opencode/<id>-free --auto "create ok.txt"` (or `openrouter/<id>:free`).
- **Coder tab size:** change `$CoderCap` at the top of `scripts/spawn.ps1`.
- **Routing:** edit `reference/routing.md`. Claude records which tiers pass or fail in a local, git-ignored `reference/observed.md`.
- **Worker rules:** edit `reference/worker.md`.

## FAQ

**The install line says the file doesn't exist**

You are running it in PowerShell, where `%USERPROFILE%` does not expand. Run it in **cmd**, or replace `%USERPROFILE%` with `$HOME`.

**The status bar says OpenRouter: no key**

Copy your OpenRouter key to the clipboard and run `powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\scripts\openrouter-check.ps1" -SetKey` in cmd (in PowerShell, use `$HOME` instead of `%USERPROFILE%`).

**A worker shows blocked (permission) right after spawning**

`agy` and Claude prompt "trust this folder?" the first time they open a new worktree. `spawn.ps1` answers it automatically within seconds when the prompt names that worker's folder.

**Where is my OpenRouter key stored?**

It is saved in `~/.config/conductor/openrouter.key`, readable only by your Windows user (`icacls`), and is never printed.

**Does it work on macOS or Linux?**

No, Windows 10/11 only for now.

**Can workers run on Opus?**

No. `spawn.ps1` refuses Opus and Fable tiers, and setup sets Claude Code settings to force subagents to Sonnet.

## Project layout

```
claude-conductor/
├── SKILL.md                 the orchestrator workflow Claude follows
├── setup.ps1                installs and configures everything; safe to re-run
├── scripts/
│   ├── spawn.ps1            starts a worker: picks its tab, tiles and labels its pane (-SelfTest checks the math)
│   ├── merge.ps1            accepts a worker's copy (commit + merge) or drops it (-Drop)
│   ├── openrouter-check.ps1 OpenRouter free limit and requests left; -SetKey saves your key
│   └── worker-mcp.json      Context7 docs tool, passed to Claude workers only
├── reference/
│   ├── routing.md           which engine gets which task, the retry ladder, free limits
│   └── worker.md            rules every worker reads first
├── herdr/conductor-status/  the Herdr status bar mod
├── assets/                  README images
├── .github/                 contributing, security, code of conduct, issue and PR templates
├── CHANGELOG.md
└── LICENSE
```

## Known limits

<details>
<summary>Known limits</summary>

- Built and tested on Windows 11. Tiling reads herdr-core's layout file (`%LOCALAPPDATA%\herdr-core\Default\docs.json`). If that is missing (other OSes, or a format change), workers still open in the right tab, but herdr places them itself.
- `herdr-app` has one window, so the categories are tabs. Labels only appear in the `conductor` layout that setup installs. Placing a worker in a background tab flips the view there for about a second before focus returns; a keystroke typed in that moment can land in the worker.
- Worktrees start from your last commit, so Opus commits before each wave of workers. A worker that needs uncommitted work waits for it to be merged.
- `herdr` can only split a pane in half, so tabs with 8 or 16 panes tile evenly, while other counts mix two pane sizes (for example 12 = 8 small + 4 large). Coder tabs stop at 8 so they stay even.
- `hc` templates do not work on Windows (`hc` 0.1.21 runs them through `sh`), so workers start with plain `hc run`.
- OpenCode workers report no status to `hc`. Their `hc send` report is the "done" signal.
- The first time `agy` or Claude runs in a new folder, it asks "trust this folder?". The orchestrator accepts it for the project folder only.

</details>

## Contributing

See [CONTRIBUTING.md](.github/CONTRIBUTING.md). Please follow the [code of conduct](.github/CODE_OF_CONDUCT.md).

## Security

See [SECURITY.md](.github/SECURITY.md).

## License

MIT licensed. See [LICENSE](LICENSE).
