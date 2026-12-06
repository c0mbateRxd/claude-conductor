<p align="center"><img src="assets/conductor-banner.svg" alt="conductor: Opus plans, free AI workers build, check, review and merge" width="100%"></p>

<p align="center">
  <img alt="Platform: Windows 10/11 | Linux" src="https://img.shields.io/badge/Platform-Windows%2010%2F11%20%7C%20Linux-0078D4">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-green"></a>
  <img alt="Workers: free models" src="https://img.shields.io/badge/Workers-free%20models-brightgreen">
  <img alt="Claude Code skill" src="https://img.shields.io/badge/Claude%20Code-skill-d97757">
  <a href="https://herdr.dev"><img alt="Runs in Herdr" src="https://img.shields.io/badge/Runs%20in-Herdr-6e40c9"></a>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#start-using-conductor">Start using</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#models-and-privacy">Models and privacy</a> ·
  <a href="#faq">FAQ</a>
</p>

# conductor

Claude Opus is the smartest model on your plan, and the one you run out of first. conductor keeps Opus on the thinking: it plans the job, splits it into small tasks, and answers questions. Free AI workers do the typing, each in its own visible pane in the [Herdr app](https://herdr.dev). A clock pane then checks, reviews and merges their work, without waking Opus.

```text
you describe the job -> Opus plans -> free workers build -> check -> review -> merge -> your branch
```

> Opus thinks. Free models type. Nothing lands until it passes.

Built for the **$20 Claude plan**, and for anyone with **Gemini (agy)** on the side. Start a job, walk away, and follow it from your phone with Herdr remote.

| What you get | What it does for you |
|---|---|
| **Opus as planner only** | Opus plans, answers questions and handles tasks that fail twice. Everything else costs it 0 tokens. |
| **Free workers** | Code is written by agy (Gemini) and OpenCode Zen free models. Claude Sonnet is only a last resort for security fixes. |
| **A clock that keeps going** | The `sh-pipeline` pane checks, reviews and merges every 20 seconds, even while you or Opus are away. |
| **Safe merges** | Each task works in its own git copy. Nothing reaches your branch until a safety check, the task's own check, a second model's review and your whole-project check all pass. |
| **Every worker visible** | Each worker, check, reviewer and merge gets its own labelled pane, tiled into tabs. |
| **Privacy rules** | You choose which models may see your code. One file keeps a repo on paid plans only. |

## Install

> [!IMPORTANT]
> You need Windows 10/11 or Linux, the Herdr app, Git, Claude Code on a Claude plan, and at least one worker engine: a Google account for agy, or OpenCode. On Windows, setup installs whatever is missing. No Node.js, npm or PowerShell 7 needed.

**1. Install.** Open **cmd** and run:

```bat
curl -fsSL -o "%TEMP%\conductor.zip" https://github.com/c0mbateRxd/claude-conductor/archive/refs/heads/main.zip && "%SystemRoot%\System32\tar.exe" -xf "%TEMP%\conductor.zip" -C "%TEMP%" && xcopy "%TEMP%\claude-conductor-main" "%USERPROFILE%\.claude\skills\conductor" /e /i /y /q >nul && powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\setup.ps1"
```

**2. Log in once.** Open a **new** cmd window, then run:

```bat
claude && agy
```

Log in to Claude (`/exit` when done), then sign in with Google for agy (`Ctrl+C` when done). Then open the **Herdr app** and run the step 1 command again, so pane labels, the status bar and agy plugins finish installing.

**3. Build something.** In your project folder inside Herdr:

```text
claude
/conductor build <what you want to build>
```

Run `/model opus` first if Claude is not on Opus. Run the step 1 command again any time to update.

<details>
<summary><strong>Linux install</strong></summary>

Clone into `~/.claude/skills/conductor`, then run:

```bash
pwsh -NoProfile -File "$HOME/.claude/skills/conductor/setup.ps1"
```

You need `pwsh`, `herdr-app`, `git`, and `agy` or `opencode`. On Linux, setup checks what is installed and prints install links instead of installing.

</details>

<details>
<summary><strong>What setup installs and changes</strong></summary>

Missing tools come from each tool's official installer:

| Tool | Installed with |
|---|---|
| Herdr app (+ `hc`) | Herdr's installer from `releases.herdr.dev` |
| Git | `winget install Git.Git` |
| Claude Code | `claude.ai/install.cmd` |
| agy (Antigravity CLI) | `antigravity.google/cli/install.cmd` |
| OpenCode | the standalone `opencode.exe` from `opencode.ai`, added to PATH (no npm) |

Then setup:

- installs the **ponytail**, **unslop**, **elephant-goldfish**, **humanizer** and **crafting-effective-readmes** skills into Claude Code and agy, and adds all but elephant-goldfish to OpenCode. Workers use humanizer for any text people read and crafting-effective-readmes for READMEs automatically;
- adds the free **Context7** docs server to agy and OpenCode, and hands it to Claude workers per launch (never to your own Opus session);
- asks for your **OpenRouter** key (optional, `Enter` to skip) for the daily limit check;
- asks whether code may go to **OpenCode Zen** (see [Models and privacy](#models-and-privacy));
- forces Claude Code subagents to Sonnet (`CLAUDE_CODE_SUBAGENT_MODEL=sonnet`), backing up `settings.json` first;
- adds headless **Playwright** browser tools to agy, only if Node.js 20+ and Edge or Chrome are already installed;
- installs the **status bar** and pane labels (a `conductor` layout; undo with `herdr-app do layout.switch --name main`);
- adds a local Claude Code `statusLine` that saves your plan usage for the status bar, unless you already have one.

</details>

## Start using conductor

Pick the row that matches your job:

| What you are doing | Type this |
|---|---|
| Fixing a bug or a small tweak | `/conductor fix <what's wrong>` |
| Building one feature | Talk it through with Opus, then `/conductor build <what we decided>` |
| Building an app or a big refactor | Design it with egm first (below), then `/conductor build from docs/designs/<name>.md` |
| Checking progress | `status.ps1` (one line per task), or glance at the status bar |
| Answering a worker's question | `ask.ps1 -Answer <worker> "<reply>"` (Opus does this for you) |
| Coming back after a crash or restart | `/conductor resume` in the same folder |
| Undoing a merged task | `merge.ps1 -Rollback <task>`, or `merge.ps1 -Rollback -Job` for the whole job |

Scripts live in `~/.claude/skills/conductor/scripts/`.

<details>
<summary><strong>Big jobs: design first with egm</strong></summary>

1. **Brainstorm.** `/egm:egm-brainstorm <your idea>`. Opus asks questions until it has a concepts brief: what it does, what it doesn't, and the stack.
2. **Write the design.** `/egm:egm-draft` writes `docs/designs/<name>.md` section by section as you approve each one.
3. **Review it.** `/egm:egm-review docs/designs/<name>.md`. Fresh reviewers read only the doc, without your chat.
4. **Settle the findings.** `/egm:egm-resolve`. Accept the fixes you agree with.
5. **Commit the doc.** Workers start from your last commit: `git add -A && git commit -m "design: <name>"`.
6. **Clear and build.** `/clear`, then `/conductor build from docs/designs/<name>.md`.

**Saving your plan:** egm reviewers run on Claude Sonnet, so run `egm-review` once per design. Don't build with `egm-lite`: its `exec` step writes code in Opus's session. Medium jobs don't need egm.

</details>

## How it works

<p align="center"><img src="assets/how-it-works.svg" alt="How conductor works: plan, build, verify, land" width="720"></p>

1. **Plan.** Opus writes one small task file per change in `.conductor/tasks/`, each with its goal, the files it may touch and a check command. Then it starts the clock with `advance.ps1 -Plan` and goes quiet.
2. **Build.** The clock starts a worker per task, on a model picked by role and size from `reference/roster.json`. Each worker edits its own git worktree in `.conductor/wt/<task>`, writes `STATUS: done` and closes its own pane.
3. **Verify.** `check.ps1` first runs a safety check on the task's own changes: leaked keys, deleted tests, edited test or lint settings, silencing comments like `eslint-disable`, and file names that differ only by case. Then it runs the task's check. Standard, large and security tasks then get a fresh model as reviewer. A failure gets one retry on a stronger model, with the end of the error attached.
4. **Land.** `merge.ps1` squashes the exact commit the reviewer approved, runs your whole-project check in a separate `_integration` copy, and only then fast-forwards your branch.
5. **Opus wakes up** only for a worker's question, a task that failed twice (the message says why), a merge blocked over 30 minutes, and one summary at the end that shows how often each model passed, for example `agy-medium 3/3`.

The full design is in [the design doc](docs/designs/conductor-v2.md).

## What you see

<p align="center"><img src="assets/herdr-run.svg" alt="Herdr during a conductor run: four coder panes, the support tab with the clock, a check and a reviewer, and the status bar" width="100%"></p>

| Tab | What's in it |
|---|---|
| **your tab** | Opus only, labelled `opus · orchestrator` |
| **coders** | `code-*` workers, 8 per tab; a new coders tab opens when one is full |
| **support** | everything else: the clock (`sh-pipeline`), checks (`sh-chk-*`), reviewers (`rev-*`), merges (`sh-mrg-*`), tests and research |

Tabs open without stealing focus and close when empty. Panes are labelled `<name> · <model>`.

<details>
<summary><strong>The status bar</strong></summary>

- **conductor:** shows `idle` when nothing is running.
- **`<tab> <n>`:** live workers per tab. Click to jump there.
- **`N need you`:** workers waiting for your input.
- **agy 5h / wk** and **Claude 5h / wk:** quota left in each window.
- **OpenRouter 41/50:** free requests left today (needs a saved key; resets at 00:00 UTC).

Bars turn amber under 50% and red under 20%. Hover any item for details. It all runs locally and uses no tokens.

</details>

## Why conductor

| Without conductor | With conductor |
|---|---|
| Opus writes every file and burns your 5-hour window | Opus only plans; free workers write the code |
| Claude subagents share your Claude quota | Workers run on agy and OpenCode Zen, outside your Claude plan |
| Subagent output is hidden in one terminal | Every worker has its own pane you can watch, even from your phone |
| The same model writes and reviews the code | A second model reviews each standard, large or security task |
| You merge by hand and hope nothing broke | Each task is checked, reviewed and tested against the whole project before it merges |
| A closed laptop or session loses the job | State lives on disk; `/conductor resume` picks up where it stopped |

## Models and privacy

| Engine | Used for | Privacy | Limits |
|---|---|---|---|
| **agy** (Gemini, Google account) | Standard and large coding, security work, reviews and research | Paid plan | 5-hour and weekly quota. Under 20% left, routine work moves to Zen; at 0% tasks wait for the reset. |
| **OpenCode Zen** (`deepseek`, `hy4`) | Small coding tasks first, and anything when agy is low | No retention, no training (per OpenCode) | Daily cap. Code goes here only if you say yes in setup. |
| **OpenRouter** free models | Chores in empty folders; reading code for Opus only if you allow training | May train on prompts | 50 requests a day (1000 after buying 10 credits) |
| **Claude Sonnet / Haiku** | Second attempt on security tasks only | Your Claude plan | Shares your Claude quota |

- **Zen consent:** change it any time with `setup.ps1 -ZenConsent yes` or `no`. Without consent, code stays on agy.
- **Models that may train** (OpenRouter, and Zen's `mimo`) never see your code unless you run `setup.ps1 -AllowTraining yes`. Then they may read code to summarise it for Opus, and `mimo` may take small coding tasks as a last fallback. They never review and never write standard, large or security code. `status.ps1` shows `privacy: strict`, `zen` or `all`.
- **Private repos:** create an empty `.conductor/private` file to keep that repo's code on paid plans (agy and Claude) only.
- **Allow-list:** `spawn.ps1` launches only models listed in `reference/roster.json`, and never Opus.
- **Rate limits:** a model that hits its limit is skipped until it resets, and the task moves to the next one.
- **Model check:** `openrouter-check.ps1 -Models` warns when your OpenRouter key can spend credits, and lists models in `roster.json` that are gone or have a new benchmark score. It never edits the file.
- **Results:** every attempt is logged to `~/.config/conductor/outcomes.jsonl` (model, result, time taken), so you can see which models pass.

## FAQ

<details>
<summary><strong>The install line says the file doesn't exist</strong></summary>

You ran it in PowerShell, where `%USERPROFILE%` doesn't expand. Run it in **cmd**, or replace `%USERPROFILE%` with `$HOME`.

</details>

<details>
<summary><strong>A worker shows "blocked (permission)" right after it starts</strong></summary>

agy and Claude ask "trust this folder?" the first time they open a new worktree. `spawn.ps1` answers it within seconds, but only when the prompt names that worker's own folder.

</details>

<details>
<summary><strong>What happens if my laptop sleeps or Opus runs out of quota?</strong></summary>

The clock keeps checking, reviewing and merging without Opus. After a sleep, deadlines shift forward by the time you were away. Questions fall back to the worker's own default after 15 minutes. Tasks waiting on agy's quota pause until it resets.

</details>

<details>
<summary><strong>A task failed with <code>gate:</code> in its status</strong></summary>

The safety check found something in that task's own changes. `.conductor/state/<task>/check.log` lists each hit as `<rule>: <file>:<line>`, with keys cut to their first 4 characters. If the task really should delete a test, edit a test or lint setting, or add a silencing comment, list that exact file (no wildcards) under `# Files` in the task. Leaked keys never pass.

</details>

<details>
<summary><strong>Can workers run on Opus?</strong></summary>

No. `spawn.ps1` refuses Opus, and setup forces Claude Code subagents to Sonnet.

</details>

<details>
<summary><strong>The status bar says "OpenRouter: no key"</strong></summary>

Copy your OpenRouter key, then run this in cmd:

```bat
powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\scripts\openrouter-check.ps1" -SetKey
```

The key is saved in `~/.config/conductor/openrouter.key`, readable only by your user, and never printed.

</details>

<details>
<summary><strong>Does it work on macOS?</strong></summary>

No. Windows and Linux only.

</details>

## Reference

<details>
<summary><strong>Configuration</strong></summary>

| To change | Edit |
|---|---|
| Which models do which jobs | `reference/roster.json` (read by the scripts) and `reference/routing.md` (read by Opus) |
| Rules every worker follows | `reference/worker.md` |
| Coder panes per tab | `$CoderCap` at the top of `scripts/spawn.ps1` |
| Zen consent | `setup.ps1 -ZenConsent yes` or `no` |
| Let models that may train see code | `setup.ps1 -AllowTraining yes` or `no` |
| Mistakes Opus should not repeat | `~/.config/conductor/lessons.md` (Opus keeps it; 30 lines at most) |
| Keep one repo on paid plans | an empty `.conductor/private` file in that repo |

</details>

<details>
<summary><strong>Project layout</strong></summary>

```text
claude-conductor/
|-- SKILL.md                   the workflow Opus follows
|-- setup.ps1                  installs and configures everything; safe to re-run
|-- scripts/
|   |-- advance.ps1            the clock and task states (-Plan, -Resume, -Retry, -Drop)
|   |-- ask.ps1                worker questions, with a 15-minute default
|   |-- check.ps1              safety check, then the task's check in its worktree
|   |-- merge.ps1              integration merge, project check, -Rollback
|   |-- openrouter-check.ps1   OpenRouter free limit; -SetKey saves your key; -Models compares models
|   |-- platform.ps1           Windows/Linux helpers (links, locks, safe JSON writes)
|   |-- roster.ps1             picks a model, reads agy quota, tracks rate limits
|   |-- selftest.ps1           self-tests
|   |-- spawn.ps1              starts a worker, reviewer, chore or shell pane
|   |-- status.ps1             short status and inbox
|   +-- worker-mcp.json        Context7 docs, for Claude workers only
|-- reference/
|   |-- roster.json            models, privacy levels and routes
|   |-- routing.md             routing rules for Opus
|   +-- worker.md              rules every worker reads first
|-- herdr/conductor-status/    the Herdr status bar
|-- assets/                    README images
|-- docs/designs/              design documents
+-- .github/                   contributing, security, issue and PR templates
```

</details>

<details>
<summary><strong>Known limits</strong></summary>

- Built and tested on Windows 11. On Linux, Herdr places panes itself instead of conductor's even tiling.
- Workers start from your last commit, so uncommitted changes aren't in their copy.
- `herdr-app` has one window, so categories are tabs. Placing a worker in a background tab flips the view there for a moment.
- Herdr splits panes in half, so tabs tile evenly at 8 panes; other counts mix two sizes.
- Pane labels only show in the `conductor` layout that setup installs.

</details>

## Contributing and license

Issues and pull requests are welcome: see [CONTRIBUTING.md](.github/CONTRIBUTING.md), [CODE_OF_CONDUCT.md](.github/CODE_OF_CONDUCT.md) and [SECURITY.md](.github/SECURITY.md). MIT licensed, see [LICENSE](LICENSE).
