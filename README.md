# conductor: a Claude Code skill for herdr

Claude (Opus) is the brain: it brainstorms with you, plans, splits the work into small tasks, and reviews every result. Cheaper or free agents do the typing (agy / Antigravity CLI, OpenCode with free OpenRouter models, and Claude Sonnet/Haiku only when really needed). Each worker gets its own pane in the [herdr](https://herdr.dev) app.

- **Visible workers, auto-tiled.** Your Claude keeps the left half of its tab, next to at most 3 *main* workers (`-Main`). Every other worker goes to a background **workers** tab. Both tabs tile into an even grid: each new pane splits the biggest one along its longer side.
  Placing a background worker flips the view to that tab for about a second, then your focus comes back.
- **$0 by design.** `spawn.ps1` has a fixed tier table that acts as an allow-list. Paid OpenRouter models and Opus/Fable workers are refused.
- **Token-lean.** Workers report back in one line with `hc send`. Claude reads that plus the git diff, never worker transcripts. Waiting costs nothing: reports arrive as Claude's next input.
- **Less hallucination.** Small tasks with explicit file ownership and a Check command. Claude re-runs every check itself.

## Requirements

- [herdr app](https://herdr.dev) (herdr-app + herdr-core, which provides `hc`). Start Claude inside it.
- [Claude Code](https://claude.com/claude-code), running Opus as the orchestrator.
- PowerShell 7 (`pwsh`).
- Any of these worker engines: [agy](https://antigravity.google) (Antigravity CLI), [OpenCode](https://opencode.ai) with an OpenRouter account.

Tested on Windows 11. Auto-tiling reads herdr-core's layout file at `%LOCALAPPDATA%\herdr-core\Default\docs.json`. On other OSes, or if that file's format changes, workers still open, but herdr places them itself.

## Install

```sh
git clone https://github.com/c0mbateRxd/claude-conductor ~/.claude/skills/conductor
```

Optional: make sure no subagent ever runs on Opus. Add this to `~/.claude/settings.json`:

```json
"env": { "CLAUDE_CODE_SUBAGENT_MODEL": "sonnet", "CLAUDE_CODE_SUBAGENT_MODEL_FORCE": "1" }
```

Optional, for agy: install ponytail / unslop or whatever skills you want workers to use. The worker rules ask for ponytail.

## Use

In a Claude pane inside herdr, in your project folder:

```
/conductor build <the thing>
```

Claude asks questions until the plan is clear, writes `.conductor/plan.md`, then spawns workers. The `.conductor/` folder ignores itself in git.

## Customize

- **Your models:** edit the tier table in `spawn.ps1` and the matching table in `routing.md`. Many free OpenRouter models can't call tools. Test one first with `opencode run -m openrouter/<id>:free --auto "create ok.txt"`.
- **Routing rules:** `routing.md`. Claude updates its "Observed" table as workers pass or fail.
- **Worker rules:** `worker.md`.

## Files

| file | what |
|---|---|
| `SKILL.md` | the orchestrator workflow Claude follows |
| `routing.md` | which tier for which task, fallbacks, load balancing |
| `worker.md` | rules every worker reads first |
| `spawn.ps1` | starts a worker with `hc` and tiles its pane: `-Main` = next to Claude (max 3), default = workers tab (`-SelfTest` checks the tiling math) |

## Known limits

- hc templates don't work on Windows (hc 0.1.21 runs them through `sh`), so workers start with plain `hc run`.
- herdr-app has a single window, so the 'second window' is a tab. If you type while a background worker is being placed, a keystroke can land in that worker.
- OpenCode workers report no status to hc. Their `hc send` report is the "done" signal.
- The first time agy or Claude runs in a new folder, it asks "trust this folder?". The orchestrator accepts it for the project folder only.

MIT licensed.
