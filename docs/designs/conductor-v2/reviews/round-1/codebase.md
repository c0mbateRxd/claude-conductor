# Codebase Reuse & Details Brainstormer

## 1. [Blocker] D1 cross-platform claim contradicts Windows-hardcoded internals across scripts and herdr mod
- **References:** `decisions.md` D1; `review/skill/scripts/spawn.ps1:77,96,98,127,143`; `review/skill/scripts/merge.ps1:14`; `review/skill/scripts/openrouter-check.ps1:9-11,20`; `review/skill/herdr/conductor-status/main.js:49`
- **Problem:** D1 promises "one set of scripts" with platform checks, but the existing codebase hardcodes Windows in six distinct places: `git.exe` (`spawn.ps1:77`), NTFS `Junction` / `ReparsePoint` (`spawn.ps1:96`, `merge.ps1:14`), `\` path trimming (`spawn.ps1:98`), `powershell` binary (`spawn.ps1:127`, `main.js:49`), `$env:LOCALAPPDATA` for `herdr-core/Default/docs.json` (`spawn.ps1:143`), and `System.Windows.Forms` clipboard + `icacls` (`openrouter-check.ps1:9-20`).
- **Why it matters (failure scenario):** On Linux, `spawn.ps1` crashes on `git.exe` before creating a worktree, `docs.json` lookup throws and silently degrades tiling, `openrouter-check.ps1 -SetKey` throws on `Windows.Forms`, and `conductor-status` fails to render OpenRouter quota because `exec("powershell", ...)` does not exist.
- **Alternative:** Extract one small shared `scripts/platform.ps1` helper (OS detection, `pwsh` vs `powershell`, `git`, symlink vs junction, `chmod 600` vs `icacls`, `herdr-core` data path) instead of scattering `if ($IsWindows)` checks, and update `main.js:49` to invoke `pwsh` on non-Windows.

## 2. [Blocker] D12 / D13.5 / D14.5 outcome log and disk-rebuilt status lack a schema and correlation IDs
- **References:** `decisions.md` D12, D13.5, D13.8, D14.5; `review/skill/scripts/spawn.ps1:141`; `review/skill/scripts/merge.ps1:1-42`; `review/skill/SKILL.md:27-36`
- **Problem:** D12 and D14.5 depend on an outcome log (`model, size, verdict, rework rounds`) to prune steps and shift routing after ~3 occurrences (D13.8). Currently `merge.ps1` writes no log, `spawn.ps1:141` only labels `conductor.tier=$Tier` (not resolved model, role, or size), and `merge.ps1:7` strips `-r2` so rework history is lost.
- **Why it matters (failure scenario):** Under dynamic role routing (D4), when `code-auth-r2` fails at 3 AM or a session resumes (`SKILL.md:30`), disk files don't record which concrete model ran attempt 1 vs attempt 2, why it failed, or what size/checks ran. You cannot debug model regressions or compute pass rates per model.
- **Alternative:** Emit an append-only `.conductor/outcomes.jsonl` written by `spawn.ps1` (task, run_id, role, resolved_model, size, timestamp) and `merge.ps1` / script-check (verdict, rework_round, duration_s, reason). Rebuild `Status` deterministically from `tasks/*.md`, `check.md`, and `outcomes.jsonl`.

## 3. [Major] D8 ("one commit per task") contradicts `merge.ps1` (`--no-ff` merge)
- **References:** `decisions.md` D7, D8; `review/skill/scripts/merge.ps1:21,25-26`
- **Problem:** D8 states "one commit per task on the current branch" to make no-approval merges (D7) safely reversible. However, `merge.ps1:21` commits inside the worktree and `merge.ps1:26` runs `git merge --no-ff`, preserving all intermediate worker commits plus a merge commit.
- **Why it matters (failure scenario):** If a worker makes 4 partial commits before reporting `done`, auto-merge creates 5 commits with a merge node. Reverting requires `git revert -m 1 <sha>` and leaves noisy history, complicating rollbacks when an auto-merged task breaks a later merge.
- **Alternative:** Use `git merge --squash` followed by a single `git commit -m "$base: <summary>"` in `merge.ps1` (after the post-merge check passes), guaranteeing 1 linear commit per task revertible with `git revert <sha>`.

## 4. [Major] D2 declarative "engines file" underestimates `spawn.ps1` trust-prompt state machine
- **References:** `decisions.md` D2, Open Question 5; `review/skill/scripts/spawn.ps1:188-208`
- **Problem:** D2 proposes moving launch flags, model/prompt passing, quota checks, and trust-prompt handling into an engines config file. In `spawn.ps1:188-208`, trust-prompt handling is a 20-line polling state machine (`hc get --json`, `status.state == 'blocked'`, whitespace-stripped `hc read` regex, 600ms render delay, conditional `down` + 300ms + `enter`, and a 2s steady-`working` heuristic).
- **Why it matters (failure scenario):** Pushing timing/UI-scraping heuristics into a config file creates a brittle mini-DSL. Worse, if a new engine changes prompt wording or doesn't trip `hc`'s `blocked` state, the worker hangs silently for 5 minutes (`SKILL.md:83`) with no diagnostic log.
- **Alternative:** Keep the engines file strictly declarative (`cmd`, `model_flag`, `prompt_flag`, `trust_keys` or `auto_approve_flag`), and keep one shared `Wait-TrustPrompt` helper in `spawn.ps1` that logs timeout/mismatch details to `.conductor/events.log`.

## 5. [Major] D4 / D11 / D15.4 undocumented OpenRouter catalog/benchmark endpoints lack fail-closed caching
- **References:** `decisions.md` D4, D11, D15.4, Open Question 3; `findings.md:14-16`; `review/skill/scripts/openrouter-check.ps1:26-30`
- **Problem:** Startup routing and privacy filtering (`endpoint.data_policy.training`) depend on undocumented `openrouter.ai/api/frontend/v1/public/...` endpoints (`findings.md:14-16`). `decisions.md` doesn't specify behavior when the schema shifts or the request fails.
- **Why it matters (failure scenario):** If OpenRouter renames `data_policy.training` or returns a 5xx/HTML error, a naive parser either crashes startup or treats `training` as falsy—silently routing private project code to a `training: true` endpoint in violation of D11.
- **Alternative:** Validate expected fields explicitly in `roster.ps1`, cache the last valid snapshot (`~/.config/conductor/roster-cache.json` with `fetched_at`), and **fail closed** on privacy: if `training` cannot be verified as `false`, classify the model as `chore-only` (public data) and emit a 1-line warning with the error.

## 6. [Major] D13.4 / D14.1 silent worker deaths leave no exit telemetry for Resume or 3 AM triage
- **References:** `decisions.md` D13.4, D14.1; `review/skill/SKILL.md:30-34,83`
- **Problem:** `check.md` and `hc send` only exist when a worker finishes cleanly. When a free model hits a 429, `FreeUsageLimitError`, OOM, or tool timeout mid-run, `SKILL.md:34` says Resume sees "worker is gone and nothing changed: spawn it again on the same tier."
- **Why it matters (failure scenario):** A rate-limited or broken free model dies before writing `check.md`, and Resume blindly respawns it on the exact same broken tier, burning time and remaining quota in a loop.
- **Alternative:** On unexpected worker exit (detected via `hc get` / `hc wait` when no `STATUS done` arrived), capture the last 30 lines of `hc read <name>` and exit code to `.conductor/results/<name>.exit.log`, classify known rate-limit strings, and record the failure in `outcomes.jsonl` so Resume auto-routes to the alternate engine.

## 7. [Nit] D15.1 script `--help` headers should reuse PowerShell comment-based help
- **References:** `decisions.md` D15.1; `review/skill/scripts/spawn.ps1:1-10`; `review/skill/scripts/merge.ps1:1-4`; `review/skill/scripts/openrouter-check.ps1:1-4`
- **Problem:** All existing scripts already have concise `#` usage headers, while D15.1 proposes adding custom `-Help` header parsing to every script.
- **Why it matters (failure scenario):** Hand-rolling `-Help` parsing across multiple scripts duplicates boilerplate and risks drift between comments and `-Help` output.
- **Alternative:** Convert existing top comments to standard PowerShell comment-based help (`<# .SYNOPSIS ... #>`) with `Get-Help` (works identically in PS 5.1 and `pwsh` 7).
