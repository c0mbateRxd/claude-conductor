# Routing (read once per session, at first spawn)

## Tiers (spawn.ps1 `-Tier`; all $0)

| tier | runs | paid by | limits |
|---|---|---|---|
| `agy-low` / `agy-medium` / `agy-high` / `agy-xhigh` | agy, Gemini 4 Hydrogen at that effort | Google Pro trial | 5-hour + weekly quota shared by all agy workers (`agy usage`) |
| `oc-ultra` | OpenCode, nvidia nemotron-3-ultra 550B (free) | free | OpenRouter free: per-model rate limit plus a daily account cap |
| `oc-fast` | OpenCode, nvidia nemotron-3.5-lightning (free) | free | same |
| `oc-light` | OpenCode, baidu ernie-5.5-flash (free) | free | same |
| `oc-vision` | OpenCode, nvidia nemotron-3.5-super-vl (free; images) | free | same |
| `oc -Model openrouter/<id>:free` | any other free model (`opencode models` piped to `grep ':free$'`) | free | same; many free models can't use tools (gemma-4 and flint time out), so test first |
| `claude-haiku` / `claude-sonnet` | Claude Code | user's Claude plan, shared with you | see the Claude rule in SKILL.md |

Higher tier = more intensity. Rate limit or 429 = re-route, don't retry the same model.

**OpenRouter free has a hard cap of about 50 requests per day per account** ("free-models-per-day"). That's shared by all `oc-*` workers, and one small task takes several requests. Treat `oc-*` as a small daily extra. Free work goes mostly to **agy**. When OpenRouter says `free-models-per-day`, stop using `oc-*` for the rest of the day.

## Task to tier (first choice, then fallbacks in order)

| task | first | fallback |
|---|---|---|
| hard multi-file feature, tricky bug, concurrency, perf | `agy-xhigh` | `claude-sonnet` |
| normal feature / module | `agy-high` | `oc-ultra`, then `claude-sonnet` |
| debug loop (run tests, read errors, fix) | `agy-high` | `oc-ultra`, then `claude-sonnet` |
| small edit, write tests, boilerplate | `agy-medium` | `oc-fast` |
| mechanical (rename, format, config, docs) | `agy-low` | `oc-light` |
| web research / crawling / doc lookup | `agy-medium` | `oc-ultra` |
| image, screenshot, mockup to UI | `agy-high` | `oc-vision` |
| UI polish (add "use the unslop skill" to the task) | `agy-high` | `oc-ultra` |
| second opinion on a risky diff (optional) | `claude-haiku` | none |

## Load balancing (no worker cap)

- Many parallel workers: most go to agy, at a tier matching the difficulty. Use `oc-*` for a few small, independent tasks while the daily cap lasts.
- agy 5-hour quota under 25%: move small, mechanical and research work to `oc-*`. Under 5%: agy only for hard tasks.
- A worker failed from a limit or rate error (not a code error): re-route it, and don't count it as a rework round.

## Observed results

Kept in `observed.md` next to this file. It's git-ignored, so updates (`git pull`) never conflict. Read it with this file, prefer tiers that pass, and add a row after each review (create the file if missing).
