<p align="center"><img src="assets/banner.svg" alt="conductor: Opus plans, free AI workers build" width="100%"></p>

<p align="center">
  <img alt="Platform: Windows 10/11" src="https://img.shields.io/badge/Platform-Windows%2010%2F11-0078D4">
  <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-green">
  <img alt="Cost: free models" src="https://img.shields.io/badge/Cost-free%20models-brightgreen">
  <img alt="Claude Code skill" src="https://img.shields.io/badge/Claude%20Code-skill-d97757">
</p>

Claude (Opus) is the brain: it brainstorms with you, plans, splits the work into small tasks, and reviews every result. Free agents do the typing: **agy** (Antigravity CLI, Gemini), **OpenCode** with its built-in free models and free OpenRouter models, and Claude Sonnet/Haiku only when really needed. Every worker gets its own pane in the [Herdr app](https://herdr.dev).

## How it works

![How conductor works](assets/architecture.svg)

- Opus plans each job, splits it into small tasks and reviews every result.
- Workers get a tier from a fixed cost table: agy, OpenCode's free models, or free OpenRouter models. Paid models are refused.
- Each worker edits its own git worktree, so copies never overwrite each other. Opus merges the good ones.
- Workers report back in one line. Opus reads that plus the git diff, never the transcript.
- A task that keeps failing moves to a stronger engine, with Claude Sonnet as the last resort.

## What you see

![Herdr with conductor running](assets/tabs.svg)

Tabs open as needed, and each one tiles into an even grid:

| tab | holds | panes per tab |
|---|---|---|
| your tab | Opus only, full size | 1 |
| **coders**, **coders 2**, **coders 3**... | `code-*` workers | 8 (then the next coders tab opens) |
| **support** | `test-` `dbg-` `web-` `sh-` `misc-` workers | no cap |

## Features

- **Organised tabs, auto-tiled, labelled.** Every pane header shows the worker and its tier, for example `code-auth · agy-high`. Opus's pane reads `opus · orchestrator`. Tabs appear without switching your view and disappear when empty.
- **Workers can't overwrite each other.** In a git repo each worker edits its own copy (a git worktree in `.conductor/wt/<task>`). Opus reviews each copy and merges it with `merge.ps1`. Conflicts are refused cleanly and your branch stays untouched. Installed dependencies (`node_modules`, `.venv`) are shared into each copy, so tests still run.
- **Workers close themselves** once they report `done`. Blocked or failed workers stay open for Opus to handle. Plain terminals (`-Tier shell`) close when their command ends.
- **Load shared between agy and OpenCode.** Very complex code always goes to agy at max effort. Every other task type has a pair of free engines (normal code: agy / OpenCode DeepSeek; easy code and debugging: OpenCode / agy; crawling: OpenCode / agy...), and Opus picks whichever has fewer workers running. If a task keeps failing, it moves to the other engine one level stronger, then to Claude Sonnet as the last resort. Details in `routing.md`.
- **$0 by design.** `spawn.ps1` has a fixed tier table that acts as an allow-list. Paid models (anything not marked free on OpenRouter or OpenCode) and Opus/Fable workers are refused.
- **Token-lean.** Workers report in one line with `hc send`. Claude reads that plus the git diff, never worker transcripts. Waiting costs nothing.
- **Less hallucination.** Small tasks with explicit file ownership and a Check command. Claude re-runs every check itself, and bigger or riskier diffs also get a `ponytail-review` pass before merging.
- **No "trust this folder?" stops.** agy and Claude ask that for every new folder (each worker copy is one). `spawn.ps1` answers yes automatically, but only when the prompt names that worker's own folder.

## Setup (Windows 10/11, in cmd)

No Node.js, npm or PowerShell 7 needed: setup uses only what ships with Windows (cmd, `curl`, `tar`, Windows PowerShell).

**1. Install everything.** Open **cmd** and paste this one line:
```bat
curl -fsSL -o "%TEMP%\conductor.zip" https://github.com/c0mbateRxd/claude-conductor/archive/refs/heads/main.zip && "%SystemRoot%\System32\tar.exe" -xf "%TEMP%\conductor.zip" -C "%TEMP%" && xcopy "%TEMP%\claude-conductor-main" "%USERPROFILE%\.claude\skills\conductor" /e /i /y /q >nul && powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\setup.ps1"
```
It downloads conductor and runs `setup.ps1`, which installs whatever is missing, each with its official installer:

| tool | how |
|---|---|
| Herdr app (+ `hc`) | Herdr's installer from releases.herdr.dev |
| Git | `winget install Git.Git` |
| Claude Code | claude.ai/install.cmd |
| agy (Antigravity CLI) | antigravity.google/cli/install.cmd |
| OpenCode | the official standalone `opencode.exe` from opencode.ai, put on your PATH (no npm) |

Then it sets everything up:
- Installs the **ponytail**, **unslop** and **elephant-goldfish** plugins into Claude Code, imports them into agy, and adds ponytail and unslop to OpenCode.
- Adds the free **Context7** docs MCP (`https://mcp.context7.com/mcp`) to agy and OpenCode, so workers look up current library APIs instead of guessing. Claude workers get it per launch (`worker-mcp.json`). It's never added to your own Claude/Opus, so it costs Opus no context.
- Optionally saves your OpenRouter key for the free-limit check (press Enter to skip). Paste the **same key** you gave OpenCode's `/connect`: OpenCode keeps its copy locked in its own database, so conductor needs its own. Without it the status bar shows "usage not tracked" and conductor assumes 50 requests a day. Skipped it, or changed keys? Copy the key, then run `powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\openrouter-check.ps1" -SetKey` in cmd (in PowerShell, write `$HOME` instead of `%USERPROFILE%`): it takes the key from your clipboard, clears the clipboard and checks the key with OpenRouter.
- Sets `CLAUDE_CODE_SUBAGENT_MODEL=sonnet` (forced), so no subagent ever runs on Opus. It backs up `settings.json` first, and never touches it if it isn't valid JSON.
- **Optional:** if Node.js 20+ and Edge or Chrome are already installed, it adds the **Playwright** browser MCP (headless, one isolated browser per worker) to agy, so agy workers can click through your app and test UI. Without Node it's skipped: everything else works the same, and setup never installs Node.
- Adds a **status bar** at the bottom of Herdr: live workers per tab (click one to open it), how many need you, and progress bars for what's left of your agy and Claude quotas (5-hour and weekly) and of OpenRouter's free requests today. Hover any part for an explanation. It all runs locally, so it costs no tokens.
  - For the Claude bars, setup adds a Claude Code `statusLine` that saves the plan usage Claude Code already has to `~/.config/conductor/claude-status.json`. It prints nothing and uses no tokens. If you already have a status line, setup keeps yours and the Claude bars stay hidden.
- Installs the pane labels: a copy of Herdr's pane header (`conductor-pane`) inside a copy of your layout (`conductor`). Copies don't get Herdr's future layout updates. To undo: `herdr-app do layout.switch --name main`.

**2. Log in once.** Open a **new** cmd window (so it sees the new tools), then:
- `claude`: log in (Claude Pro/Max plan), then type `/exit`.
- `agy`: sign in with Google in the browser that opens, then exit (`Ctrl+C`).
- `opencode`: nothing needed, since its built-in free models work without a login. Optional: type `/connect`, choose **OpenRouter** and paste a free key from [openrouter.ai/keys](https://openrouter.ai/keys) for more free models.

**3. Open the Herdr app and run the step 1 line again.** This finishes the parts that needed a login or Herdr running (agy plugins, pane labels). It's safe to re-run anytime, and it's also how you **update** conductor later.

**4. Use it.** See the workflow below.

## The workflow: from idea to built code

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
In Claude, type `/model opus` if it isn't already on Opus. (`git init` is only needed for a new project. Workers each get their own copy of the repo, and that needs git.)

**1. Brainstorm.** Type `/egm:egm-brainstorm <your idea in a few lines>`. Opus asks clarifying questions and you answer them, until it ends with a short concepts brief. Make the big decisions here: what it does, what it doesn't do, and the tech stack.

**2. Write the design.** Type `/egm:egm-draft`. Opus writes the design doc section by section into `docs/designs/<name>.md`, and you approve or change each section.

**3. Review it with fresh eyes.** Type `/egm:egm-review docs/designs/<name>.md`. Independent "goldfish" reviewers read only the doc, without your chat, and check it in five passes: scope, clarity, design, scope again, and readiness to build.

**4. Settle the findings.** Type `/egm:egm-resolve`. Go through what the reviewers found, accept the fixes you agree with, and decide the trade-offs.

**5. Commit the design.** Workers' copies start from your last commit, so this is how they get to read it:
```bat
git add -A && git commit -m "design: <name>"
```

**6. Free up Opus, then build.** Type `/clear` (the doc now holds every decision, and a fresh context makes each Opus turn cheaper), then:
```
/conductor build from docs/designs/<name>.md
```
Opus splits the doc into small tasks, shows you a 3-line plan and starts the workers. Each task points to its section of the doc.

**7. Watch, or walk away.** Workers appear in the **coders** and **support** tabs, and the status bar at the bottom shows how many are running and whether any need you. Opus reviews each result, re-runs its check, merges the good ones and retries the rest on a stronger model. You only need to answer when Opus asks you something.

**8. If the session closes mid-job,** start `claude` in the same folder and type `/conductor resume`.

**9. Finish.** Opus tells you what shipped, what it verified and any open risks. Everything is merged into your branch, so push when you're happy.

### Tips for the best results at the lowest cost
- **egm's reviewers run on Claude Sonnet,** which uses your Claude plan, not free models. Run `egm-review` once per big design. Use `/egm:egm-review-loop` only for documents other people will read.
- **Don't build with `egm-lite`.** Its "exec" step writes code inside Opus's session with Claude models. Conductor does the building with free workers instead.
- **Medium jobs don't need egm.** A few messages with Opus, then `/conductor build <what we decided>`, is enough: conductor builds from what you agreed without asking again.
- **Keep the design doc as the source of truth.** If you change your mind mid-build, update the doc, commit it, and tell Opus.

## Free limits to know

- **agy** (Google account, Gemini 4 Hydrogen) is the main free workhorse. `agy usage` shows its 5-hour and weekly quota.
- **OpenCode's built-in free models** (`zen-*` tiers, such as DeepSeek V4.1 Flash) are the second free source. They have their own limits, and free preview models can be removed by OpenCode. OpenCode publishes no daily number and has no way to check usage, so the status bar shows how many `zen-*` workers started today instead. When the limit hits, the worker gets a `FreeUsageLimitError` (HTTP 429), and Opus moves the task to agy or OpenRouter for the rest of the day.
- **OpenRouter free models: 50 requests a day per account**, and one small task takes several of them. So by default the skill uses them as a small extra and switches to agy or `zen-*` when the cap hits.
- **Optional: unlock 1000 free requests a day on OpenRouter.** OpenRouter raises the free-model limit to 1000 a day for accounts that have bought **at least 10 credits (about $10) in total**. Smaller top-ups don't unlock it. Using only `:free` models (the skill refuses anything else) spends none of those credits. The unlock counts lifetime purchases, so it stays even though OpenRouter may expire unused credits after a year. OpenRouter adds a 5.5% fee (minimum $0.80) on purchases.
  - `setup.ps1` asks for your OpenRouter key once (optional) and saves it readable only by you. At the start of each job Opus runs `openrouter-check.ps1`, which asks OpenRouter for your real daily limit and never prints the key. At 1000 a day, OpenRouter becomes a full third engine next to agy and OpenCode's own free models, so work spreads wider. At 50 a day, routing stays as before.
- **Claude Sonnet/Haiku workers** use your Claude plan, so the skill only uses them as a last resort.

## Customize

- **Models:** edit the tier table in `spawn.ps1` and the matching table in `routing.md`. Many free models can't call tools. Test one first: `opencode run -m opencode/<id>-free --auto "create ok.txt"` (or `openrouter/<id>:free`).
- **Coder tab size:** `$CoderCap` at the top of `spawn.ps1`.
- **Routing:** `routing.md`. Claude records which tiers pass or fail in a local, git-ignored `observed.md`.
- **Worker rules:** `worker.md`.

<details>
<summary>Files</summary>

| file | what |
|---|---|
| `SKILL.md` | the orchestrator workflow Claude follows |
| `routing.md` | which tier for which task, fallbacks, free limits |
| `worker.md` | rules every worker reads first (report, then close yourself) |
| `worker-mcp.json` | the Context7 MCP config passed to Claude workers only |
| `spawn.ps1` | starts a worker with `hc`, picks its tab, tiles and labels its pane (`-SelfTest` checks the math) |
| `merge.ps1` | accepts a worker's worktree (commit + merge) or drops it with `-Drop` |
| `herdr/conductor-status/` | the status bar mod for Herdr |
| `setup.ps1` | installs and sets up everything (Windows PowerShell 5.1, no Node), safe to re-run |
| `openrouter-check.ps1` | prints your OpenRouter free daily limit (50 or 1000) and how many requests are left today |

</details>

<details>
<summary>Known limits</summary>

- Built and tested on Windows 11. Tiling reads herdr-core's layout file (`%LOCALAPPDATA%\herdr-core\Default\docs.json`). If that's missing (other OSes, or a format change), workers still open in the right tab, but herdr places them itself.
- herdr-app has one window, so the categories are tabs. Labels only appear in the `conductor` layout that setup installs. Placing a worker in a background tab flips the view there for about a second, then your focus comes back. A keystroke typed in that moment can land in the worker.
- Worktrees start from your last commit, so Opus commits before each wave of workers. A worker that needs uncommitted work waits for it to be merged.
- herdr can only split a pane in half, so tabs with 8 or 16 panes tile perfectly evenly, while other counts mix two pane sizes (for example 12 = 8 small + 4 large). Coder tabs stop at 8, so they're always even.
- hc templates don't work on Windows (hc 0.1.21 runs them through `sh`), so workers start with plain `hc run`.
- OpenCode workers report no status to hc. Their `hc send` report is the "done" signal.
- The first time agy or Claude runs in a new folder, it asks "trust this folder?". The orchestrator accepts it for the project folder only.

</details>

MIT licensed.
