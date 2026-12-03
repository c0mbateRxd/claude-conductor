# conductor: a Claude Code skill for herdr

Claude (Opus) is the brain: it brainstorms with you, plans, splits the work into small tasks, and reviews every result. Free agents do the typing: **agy** (Antigravity CLI, Gemini), **OpenCode** with its built-in free models and free OpenRouter models, and Claude Sonnet/Haiku only when really needed. Every worker gets its own pane in the [Herdr app](https://herdr.dev).

- **Organised tabs, auto-tiled, labelled.** Tabs open as needed, and each one tiles into an even grid:
  | tab | holds | panes per tab |
  |---|---|---|
  | your tab | Opus only, full size | 1 |
  | **coders**, **coders 2**, **coders 3**... | `code-*` workers | 8 (then the next coders tab opens) |
  | **support** | `test-` `dbg-` `web-` `sh-` `misc-` workers | no cap |

  Every pane header shows the worker and its tier, for example `code-auth · agy-high`. Opus's pane reads `opus · orchestrator`. Tabs appear without switching your view and disappear when empty.
- **Workers close themselves** once they report `done`. Blocked or failed workers stay open for Opus to handle. Plain terminals (`-Tier shell`) close when their command ends.
- **Load shared between agy and OpenCode.** Very complex code always goes to agy at max effort. Every other task type has a pair of free engines (normal code: agy / OpenCode DeepSeek; easy code and debugging: OpenCode / agy; crawling: OpenCode / agy...), and Opus picks whichever has fewer workers running. If a task keeps failing, it moves to the other engine one level stronger, then to Claude Sonnet as the last resort. Details in `routing.md`.
- **$0 by design.** `spawn.ps1` has a fixed tier table that acts as an allow-list. Paid models (anything not marked free on OpenRouter or OpenCode) and Opus/Fable workers are refused.
- **Token-lean.** Workers report in one line with `hc send`. Claude reads that plus the git diff, never worker transcripts. Waiting costs nothing.
- **Less hallucination.** Small tasks with explicit file ownership and a Check command. Claude re-runs every check itself.

## Setup (Windows, step by step in cmd)

**1. Install the Herdr app** (this also installs herdr-core / `hc`):
```bat
powershell -c "irm https://releases.herdr.dev/app/install.ps1 | iex"
```

**2. Install the tools** (skip any you already have):
```bat
winget install --id Git.Git -e
winget install --id Microsoft.PowerShell -e
winget install --id OpenJS.NodeJS.LTS -e
curl -fsSL https://claude.ai/install.cmd -o install.cmd && install.cmd && del install.cmd
curl -fsSL https://antigravity.google/cli/install.cmd -o install.cmd && install.cmd && del install.cmd
npm install -g @opencode/cli
```
Close cmd and open a **new** one, so the PATH updates.

**3. Log in to each agent once, then close it:**
- `claude`: log in when asked (Claude Pro/Max plan), then type `/exit`.
- `agy`: sign in with Google in the browser that opens, then exit (`Ctrl+C`).
- `opencode`: its built-in free models need no login. For extra free models, type `/connect`, choose **OpenRouter**, paste your free key from [openrouter.ai/keys](https://openrouter.ai/keys), then exit (or run `opencode auth login`). This part is optional.

**4. Open the Herdr app** (it's needed for the pane labels), then in any cmd window install conductor and run the setup with one copy-paste:
```bat
git clone https://github.com/c0mbateRxd/claude-conductor "%USERPROFILE%\.claude\skills\conductor" && pwsh -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\setup.ps1"
```
`setup.ps1` is safe to re-run. It:
1. Checks every tool and prints the install command for anything missing.
2. Installs the **ponytail**, **unslop** and **elephant-goldfish** plugins into Claude Code.
3. Imports the same plugins into agy (`agy plugin import claude`).
4. Adds ponytail to OpenCode and copies the unslop skill into `~/.config/opencode/skills`.
5. Sets `CLAUDE_CODE_SUBAGENT_MODEL=sonnet` (forced), so no subagent ever runs on Opus. It backs up `settings.json` first, and never touches it if it isn't valid JSON.
6. Installs the pane labels: a copy of Herdr's pane header (`conductor-pane`) inside a copy of your layout (`conductor`). Herdr's own layouts are read-only, and copies don't receive Herdr's future layout updates. To undo: `herdr-app do layout.switch --name main`.

**5. Use it.** Open the Herdr app, start `claude` in your project folder (on Opus), and type:
```
/conductor build <the thing>
```

**Update later:**
```bat
cd /d "%USERPROFILE%\.claude\skills\conductor" && git pull
```

## Free limits to know

- **agy** (Google account, Gemini 4 Hydrogen) is the main free workhorse. `agy usage` shows its 5-hour and weekly quota.
- **OpenCode's built-in free models** (`zen-*` tiers, such as DeepSeek V4.1 Flash) are the second free source. They have their own limits, and free preview models can be removed by OpenCode.
- **OpenRouter free models: only about 50 requests per day per account**, and one small task takes several of them. The skill uses them as a small extra and switches to agy or `zen-*` when the cap hits.
- **Claude Sonnet/Haiku workers** use your Claude plan, so the skill only uses them as a last resort.

## Customize

- **Models:** edit the tier table in `spawn.ps1` and the matching table in `routing.md`. Many free models can't call tools. Test one first: `opencode run -m opencode/<id>-free --auto "create ok.txt"` (or `openrouter/<id>:free`).
- **Coder tab size:** `$CoderCap` at the top of `spawn.ps1`.
- **Routing:** `routing.md`. Claude records which tiers pass or fail in a local, git-ignored `observed.md`.
- **Worker rules:** `worker.md`.

## Files

| file | what |
|---|---|
| `SKILL.md` | the orchestrator workflow Claude follows |
| `routing.md` | which tier for which task, fallbacks, free limits |
| `worker.md` | rules every worker reads first (report, then close yourself) |
| `spawn.ps1` | starts a worker with `hc`, picks its tab, tiles and labels its pane (`-SelfTest` checks the math) |
| `setup.ps1` | one-time setup, safe to re-run |

## Known limits

- Built and tested on Windows 11. Tiling reads herdr-core's layout file (`%LOCALAPPDATA%\herdr-core\Default\docs.json`). If that's missing (other OSes, or a format change), workers still open in the right tab, but herdr places them itself.
- herdr-app has one window, so the categories are tabs. Labels only appear in the `conductor` layout that setup installs. Placing a worker in a background tab flips the view there for about a second, then your focus comes back. A keystroke typed in that moment can land in the worker.
- herdr can only split a pane in half, so tabs with 8 or 16 panes tile perfectly evenly, while other counts mix two pane sizes (for example 12 = 8 small + 4 large). Coder tabs stop at 8, so they're always even.
- hc templates don't work on Windows (hc 0.1.21 runs them through `sh`), so workers start with plain `hc run`.
- OpenCode workers report no status to hc. Their `hc send` report is the "done" signal.
- The first time agy or Claude runs in a new folder, it asks "trust this folder?". The orchestrator accepts it for the project folder only.

MIT licensed.
