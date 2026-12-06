# Codebase Details & Reuse Brainstormer (Round 2)

## 1. [Blocker] Unattended runner (A10) has no liveness telemetry, heartbeat, or crash-notification path
- **References:** `concepts_brief.md` Round 2 inputs, Round 2 Decision 1, A8, A10, A12; `review/skill/herdr/conductor-status/main.js:58-78`
- **Problem:** A10 moves the green path into a PowerShell runner that wakes Opus via `hc send` only on exceptions or completion, while Round 2 inputs expect long unattended runs watched from a phone. `conductor-status/main.js:61-66` only counts live panes with `conductor.tier`, and A8's `state/<task>.json` only tracks task states—nothing records whether the runner process itself is alive, what phase it is in, or if it crashed.
- **Failure scenario:** During an overnight run, the runner hits an unhandled error (e.g., `hc` JSON parse failure or `merge.ps1` crash) or hangs on `hc wait` after a worker dies silently. Opus stays asleep waiting for `hc send`. On the phone, `conductor-status` shows `idle`, and `status.ps1` shows tasks stuck in `checked` with no way to tell if the runner is still working or died hours ago.
- **Alternative:** Run the runner inside a labelled herdr pane (`conductor.role=runner`), wrap its loop in `try/catch/finally` that always `hc send`s Opus on unexpected exit, and write `.conductor/runner.json` (`pid`, `phase`, `current_task`, `heartbeat_at`) surfaced by both `status.ps1` and `conductor-status/main.js`.

## 2. [Blocker] PowerShell 5.1 JSON/UTF-8 traps will corrupt A8 state files and A2 roster parsing
- **References:** `concepts_brief.md` Round 2 Decision 2, A2, A4, A8; `review/skill/scripts/spawn.ps1:72`; `review/skill/setup.ps1:6,145`; `review/skill/scripts/openrouter-check.ps1:19`
- **Problem:** Round 2 Decision 2 keeps Windows PowerShell 5.1 alongside `pwsh` 7 and relies on `selftest` to catch 7-only syntax. However, v2 adds heavy JSON state (A2 `roster.ps1`, A8 `state/<task>.json` and `outcomes.jsonl`). In PS 5.1, `ConvertTo-Json` defaults to `-Depth 2` (silently truncating nested arrays/objects to `"System.Object[]"`), `ConvertFrom-Json` throws on JSON keys differing only by case, and `Set-Content -Encoding UTF8` (used in `spawn.ps1:72`) writes a UTF-8 BOM that breaks line-by-line JSONL readers. Today `spawn.ps1:45-63` `-SelfTest` only tests pure tiling math, not JSON/file helpers.
- **Failure scenario:** `outcomes.jsonl` or `state/<task>.json` is written in PS 5.1 with a BOM or truncated `attempts` array (`-Depth 2`). `status.ps1`, `conductor-status`, or a Python check script fails to parse the state file mid-run, breaking resume.
- **Alternative:** Put `Read-Json` and `Write-Json` (BOM-less `[IO.File]::WriteAllText` + explicit `-Depth 20`) in `scripts/platform.ps1`, ban raw `Set-Content`/`ConvertTo-Json` elsewhere, and add a JSON round-trip check to `-SelfTest` run on both 5.1 and 7.

## 3. [Major] A4 forbids reading `herdr-core/docs.json`, breaking `spawn.ps1` tiling without a replacement API
- **References:** `concepts_brief.md` A4; `review/skill/scripts/spawn.ps1:132-135,143,165-178`
- **Problem:** A4 states "Pane placement uses `hc` / `herdr-app` commands only, never herdr's internal files." Yet `spawn.ps1:165-177` reads `%LOCALAPPDATA%\herdr-core\Default\docs.json` and `window.json` specifically because `herdr-app ls` (`spawn.ps1:132`) only lists `spaces -> tabs -> terminals` and does not expose the pane split tree (`root`) or window `bounds` needed by `Get-Placement`.
- **Failure scenario:** Implementing A4 as written removes `docs.json` reading, leaving `Get-Placement` with no layout tree—every spawn silently hits the `catch` fallback (`spawn.ps1:179-185`) and degrades to untiled placement.
- **Alternative:** Verify `herdr-app ls` / `herdr-app status` output alongside the `hc` Linux check (Key Decisions #1). If `herdr-app` still lacks split geometry, delete `Get-Rects`/`Get-Placement` (~35 lines in `spawn.ps1`) and let herdr place panes natively, rather than pretending `hc`/`herdr-app` supports it.

## 4. [Major] A7 integration merge + `-Rollback` lacks `merge_sha` in A8 state and risks dirtying the user's branch
- **References:** `concepts_brief.md` A7, A8; `review/skill/scripts/merge.ps1:25-41`
- **Problem:** A7 proposes either a temporary integration branch OR `git merge --squash --no-commit` before running `check.ps1`, plus `merge.ps1 -Rollback <task>`. Running `--squash --no-commit` directly on the user's branch leaves uncommitted squashed edits in the working tree while checks run. Meanwhile, A8's `state/<task>.json` stores `approved(head, diff)` but not the resulting `merge_sha`, while `merge.ps1:39-41` deletes the worktree and branch.
- **Failure scenario:** `check.ps1` crashes or times out during a `--squash --no-commit` check, leaving the user's main branch dirty so the next `merge.ps1` refuses to run (A7 dirty-tree check). Later, `-Rollback <task>` has to grep commit messages to guess which commit belonged to `<task>`.
- **Alternative:** Always run `check.ps1` in a temporary integration branch/worktree (never `--squash --no-commit` on the user's branch), and record `merge_sha` in `.conductor/state/<task>.json` so `-Rollback <task>` runs `git revert --no-edit <merge_sha>` deterministically.

## 5. [Major] A9 daily circuit breakers and Zen limits are per-repo or missing from cross-repo/UI state
- **References:** `concepts_brief.md` A2, A8, A9; `review/skill/herdr/conductor-status/main.js:17-55`; `review/skill/SKILL.md:83`
- **Problem:** A9 separates quick circuit breakers ("skip that model for the day" on 429/usage limit) from quality ranking, and `conductor-status/main.js` polls `agy` and `openrouter-check.ps1`. However, A8 only defines per-repo `.conductor/state/<task>.json` and `outcomes.jsonl`, and `conductor-status` has no Zen or circuit-breaker visibility. Rate limits and Zen's `FreeUsageLimitError` (`SKILL.md:83`) are account-wide, not per-repo.
- **Failure scenario:** `zen-deepseek` hits its daily cap in repo A. An hour later in repo B (or after restarting a session), `roster.ps1` has no record of the tripped breaker and spawns `zen-deepseek` again, burning rework rounds.
- **Alternative:** Persist daily circuit breakers (`model`, `reason`, `tripped_at`, `resets_at_utc`) in `~/.config/conductor/circuit-breakers.json` so `roster.ps1`, `spawn.ps1`, and `conductor-status/main.js` share one source of truth across repos.

## 6. [Major] A1 + Decision 3 "different family" review rule has no fallback when Zen is unconfirmed/exhausted and lacks skip-reason telemetry
- **References:** `concepts_brief.md` Round 2 Decision 3, A1, A2, A8; `review/skill/reference/routing.md:21-24`
- **Problem:** Decision 3 requires "Review is always from a different family than the coder" for standard/large tasks, while A2 marks Zen unconfirmed on privacy until checked and OpenRouter free is 50/day for users without credits. In a `.conductor/private` repo (or when Zen/OpenRouter hit daily caps), `agy` is the only valid free family. Furthermore, A8's `outcomes.jsonl` logs `verdict` but not *why* review was skipped (`small` vs `no_second_family`), `diff_lines`, or `check_exit`.
- **Failure scenario:** A user on a `.conductor/private` repo or with exhausted Zen/OpenRouter runs a `standard` task coded by `agy`. Because no second free family is allowed/available, the runner either stalls or escalates to `claude-sonnet`, burning the $20 Claude plan on a green diff.
- **Alternative:** Define an explicit policy when no second free family is available (e.g., same-family adversarial-test-only review or logged skip, never silent Claude escalation), and add `check_exit`, `diff_lines`, and `review_trigger` to `outcomes.jsonl`.

## 7. [Nit] `hc_address` and trust-prompt/runner diagnostics are missing from A8 state
- **References:** `concepts_brief.md` A3, A8, A12; `review/skill/scripts/spawn.ps1:141,188-208`
- **Problem:** `spawn.ps1:141` records `conductor.tier=$Tier` on the pane, and A8 stores `attempts` in `state/<task>.json`, but neither stores `hc_address` (`$w.address`) or a shared `.conductor/events.log` for trust-prompt timeouts (A3) and runner state transitions. At 3 AM, joining `hc ls` output to `state/<task>.json` or diagnosing why `Wait-TrustPrompt` timed out requires manual correlation.
- **Alternative:** Record `hc_address` per attempt in `state/<task>.json` and append one-line lifecycle/timeout events to `.conductor/events.log`.

Most important change: Run the A10 runner in a labelled herdr pane with a persisted `.conductor/runner.json` heartbeat and crash-trap `hc send` so unattended overnight runs never die silently.
