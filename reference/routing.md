# Routing (read once per session, at first spawn)

`reference/roster.json` is the machine-read source of truth (`scripts/roster.ps1` reads it via `Select-Tier`). Do not hardcode models or edit the roster without updating `roster.json`.

## Routes (role x size x attempt -> tiers)

| role | size | attempt 1 | attempt 2 |
|---|---|---|---|
| `coder` | `small` | `zen-deepseek`, `agy-medium`, `zen-mimo` | `agy-high`, `zen-deepseek` |
| `coder` | `standard` | `agy-medium`, `zen-deepseek` | `agy-high`, `zen-deepseek` |
| `coder` | `large` | `agy-xhigh`, `zen-hy` | `agy-xhigh`, `zen-hy` |
| `coder` (`security=yes`) | any | `agy-xhigh`, `zen-hy` | `claude-sonnet`, `agy-xhigh`, `zen-hy` |
| `chore` | any | `zen-mimo`, `oc-light`, `oc-fast` | `oc-ultra`, `zen-mimo` |
| `researcher` | `small`, `standard` | `zen-hy`, `agy-medium`, `zen-mimo`, `oc-ultra` | `agy-high`, `zen-hy` |
| `researcher` | `large` | `agy-medium`, `zen-hy` | `agy-xhigh`, `zen-hy` |
| `vision` | `small`, `standard` | `agy-high` | `agy-xhigh` |
| `vision` | `large` | `agy-xhigh` | `agy-xhigh` |

`zen-mimo` and `oc-*` tiers have `code_ok: false`, so they stay chore-only unless `allow_training` is enabled.

## Privacy levels

- `paid` (`agy-*`, `claude-*`): user's paid plan; allowed everywhere, including `.conductor/private`.
- `no-train` (`zen-deepseek`, `zen-hy`): OpenCode Zen free; allowed for code/researcher only with consent (`~/.config/conductor/consent.json` `opencode-zen.allowed`), never in `.conductor/private`.
- `unknown` (`zen-mimo`) and `trains` (`oc-*`): chores only (empty folder, no repo code) by default. `Test-CodeAllowed` refuses them for non-chore spawns unless `allow_training` is set.

The `allow_training` flag in `consent.json` (set only by the user with `setup.ps1 -AllowTraining yes`) opts in to `unknown` and `trains` tiers for non-chore work and implies Zen consent. With it enabled, `zen-mimo` and `oc-ultra` can read code as researchers (`small` and `standard` attempt 1), and `zen-mimo` can take `coder` `small` attempt 1 overflow last. Those tiers never review code and never run `standard`, `large`, or `security=yes` coding tasks. `.conductor/private` still wins and restricts non-chore work to `agy-*` and `claude-*`.

## Selection, quota, and circuit breakers

`Select-Tier -Role -Size [-Security] [-Attempt] [-Repo]` filters candidates in order: role -> `code_ok` & `.conductor/private` -> Zen consent -> circuit breakers -> `agy usage` quota (5-min cache in `.conductor/state/quota.json`), then picks the first remaining tier.

- **Agy quota:** 5-hour remaining < 20% sends non-security work to Zen first. At 0% (or if `agy` is unavailable) with no fallback, tasks wait in `waiting{quota}` until `five_reset` (or 30 min if `agy usage` fails to parse).
- **Breakers:** `~/.config/conductor/circuit-breakers.json` maps `<tier>: <until>`. Zen and OpenRouter daily caps trip until 00:00 UTC; other rate/limit errors trip for 1 hour.
- **No eligible tier:** returns `$null` with reason `quota`, `privacy`, or `consent`. `privacy`/`consent` fails the task (`no_tier`) instead of waiting.

## The ladder

1. **Attempt 1:** first eligible tier from the route.
2. **Attempt 2:** fresh `-r2` worker with the exact failure; route picks the other engine one level up. `claude-sonnet` is used only on `security=yes` attempt 2, never as a silent fallback.
3. **Still failing:** split/rewrite the task (restart at attempt 1) or stop and re-plan with the user.
4. **Rate/limit errors:** trip the tier's breaker and re-route immediately without climbing the ladder.
