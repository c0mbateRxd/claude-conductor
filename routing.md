# Routing (read once per session, at first spawn)

## Tiers (spawn.ps1 `-Tier`; all $0)

| tier | runs | paid by | limits |
|---|---|---|---|
| `agy-low` / `agy-medium` / `agy-high` / `agy-xhigh` | agy, Gemini 4 Hydrogen at that effort | Google Pro trial | 5-hour + weekly quota shared by all agy workers (`agy usage`) |
| `oc-ultra` | OpenCode, nvidia nemotron-3-ultra 550B (free) | free | OpenRouter free: per-model rate limit plus a daily account cap |
| `oc-fast` | OpenCode, nvidia nemotron-3.5-lightning (free) | free | same |
| `oc-light` | OpenCode, baidu ernie-5.5-flash (free) | free | same |
| `oc-vision` | OpenCode, nvidia nemotron-3.5-super-vl (free; images) | free | same |
| `zen-deepseek` | OpenCode built-in (Zen), DeepSeek V4.1 Flash (free); good coder | free, no key needed | OpenCode Zen free: its own limits, separate from OpenRouter |
| `zen-mimo` | OpenCode built-in, MiMo v2.6 Flash (free) | free | same |
| `zen-hy` | OpenCode built-in, HY4 Flash (free) | free | same |
| `oc -Model openrouter/<id>:free` | any other free model (`opencode models` piped to `grep ':free$'`) | free | same; many free models can't use tools (gemma-4 and flint time out), so test first |
| `oc -Model opencode/<id>-free` | any other OpenCode built-in free model (`opencode models opencode`) | free | Zen limits; ids without `-free` (like big-pickle) are refused, as they may be paid |
| `claude-haiku` / `claude-sonnet` | Claude Code | user's Claude plan, shared with you | see the Claude rule in SKILL.md |

Higher tier = more intensity. Rate limit or 429 = re-route, don't retry the same model.

**OpenRouter's free limit depends on the account.** `openrouter-check.ps1` (SKILL step 3) prints it:
- **50 a day** (no credits ever bought): one small task takes several requests, so `oc-*` is spare capacity only. The real pair is **agy** and **`zen-*`** (OpenCode's built-in free models, a separate allowance).
- **1000 a day** (10+ credits bought once; `:free` models still cost nothing): OpenRouter becomes a **third full engine**. Use the "3rd" column below. OpenRouter still allows only 20 requests a minute per account, so run at most 3 `oc-*` workers at once.

## Task to tier: share the load

Each task type has a **pair** of free engines, plus a 3rd when OpenRouter allows 1000 a day. Pick the one with fewer live workers right now (`hc ls`), so every engine stays busy. Pin to the first engine only where marked.

| task | pair (A / B) | 3rd (OpenRouter 1000/day) | pin |
|---|---|---|---|
| very complex: architecture, multi-file feature, concurrency, security, perf | `agy-xhigh` | – | always A |
| normal feature / module | `agy-high` / `zen-deepseek` | `oc-ultra` | A for the critical path |
| easy code: small edit, boilerplate, write tests | `zen-deepseek` / `agy-medium` | `oc-fast` | no |
| mechanical: rename, format, config, docs | `zen-mimo` / `oc-light` | `oc-fast` | no (spare agy) |
| debugging: run tests, read errors, fix | `zen-deepseek` / `agy-high` | `oc-ultra` | hard or flaky bug: `agy-xhigh` |
| web research, crawling, doc lookup | `zen-hy` / `agy-medium` | `oc-ultra` | no |
| image, screenshot, mockup to UI | `agy-high` / `oc-vision` | – | no |
| UI polish (add "use the unslop skill" to the task) | `agy-high` / `zen-deepseek` | `oc-ultra` | no |
| second opinion on a risky diff (optional) | `claude-haiku` | – | – |

**Browser tasks** (UI checks, click-through tests, JS-heavy pages): route to an `agy-*` tier only (if setup added Playwright) and add "use the playwright browser tools" to the task. OpenCode and Claude workers have no browser tools: OpenCode's background service never closes a Playwright browser, so setup leaves it out there.

At 50 a day, `oc-fast` / `oc-ultra` are only spare capacity for non-pinned rows while the cap lasts.

## When it keeps failing: the ladder

A failure is a `failed` report or a `done` that fails your review (wrong code, Check fails). Each rework is a new `-r2`, `-r3` worker with the exact failure written into its task.

1. **Attempt 1:** the tier from the table.
2. **Attempt 2:** the *other* engine of the pair, one level up (for example `zen-deepseek` -> `agy-high`, `agy-high` -> `agy-xhigh`). A fresh model often fixes what the first one kept getting wrong.
3. **Before attempt 3,** ask whether the task is too big or unclear. If yes, split or rewrite it and restart at attempt 1.
4. **Attempt 3 (last resort):** `claude-sonnet` (`claude-haiku` for trivial tasks).
5. **Sonnet fails too:** stop. Re-plan with the user. Don't loop.

Limit or rate errors aren't failures: re-route to the other engine of the pair without climbing the ladder.
If one tier fails 2 different tasks in a session, stop picking it for that task type, and note it in `observed.md`.

## Quotas

- agy 5-hour quota under 25% (`agy usage`): take B for every non-pinned row. Under 5%: agy only for pinned rows.
- OpenRouter says `free-models-per-day`, or the check shows under 20 left today: drop `oc-*` for the day (it resets at 00:00 UTC). A `zen-*` usage limit: drop `zen-*` for the day. Use the other family instead.
- Free preview models can disappear: "model not found" = drop that tier and tell the user.

## Observed results

Kept in `observed.md` next to this file. It's git-ignored, so updates never overwrite it. Read it with this file, prefer tiers that pass, and add a row after each review (create the file if missing).
