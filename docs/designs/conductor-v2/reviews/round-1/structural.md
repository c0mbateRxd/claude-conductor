# Structural Goldfish — Conductor v2 Brainstorm Critique

**Mode:** BRAINSTORM | **Scope:** `decisions.md` (D1–D15, Anchored hypothesis, Hard constraints, Open questions), `findings.md`, `review/skill/`

---

### 1. Blocker — Coupling to undocumented external APIs and internal `herdr` files
- **Dimension:** Long-Term Tech Debt & Maintainability
- **Tech Debt Description:** D4 builds the daily roster from two undocumented OpenRouter frontend endpoints (`findings.md` §1: `/api/frontend/v1/public/catalog/models/find` and `/public/benchmarks/artificial-analysis/all`). Meanwhile, `review/skill/scripts/spawn.ps1:143,165-166` already reads undocumented `herdr-core/Default/docs.json` and `.config/herdr-app/window.json` for pane placement. If OpenRouter changes its frontend JSON or adds bot protection, `training: true` privacy flags (D11) silently disappear—either blocking all free models or failing open and leaking source code. If `herdr` on Linux (D1) stores window state elsewhere, tab placement breaks.
- **Maintainability Requirement:** Decouple routing from provider scrapers behind a single local `roster.json` schema. Treat undocumented endpoints as optional enrichment only, fall back to documented `/api/v1/models`, and fail closed on privacy (`training: unknown` blocks code tasks under D11). Drop `docs.json` / `window.json` file-reading in v2; use `hc` / `herdr-app` CLI commands only.

### 2. Blocker — Split-brain state machine across `plan.md`, worktrees, `hc`, and merge queue
- **Dimension:** Long-Term Tech Debt & Maintainability
- **Tech Debt Description:** D13.5 says resume rebuilds Status from disk, yet state is scattered across `.conductor/plan.md`, `.conductor/wt/<task>/.conductor/results/` & `check.md` (inside disposable worktrees, `review/skill/SKILL.md:30,87`), `git worktree list`, and `hc ls`. Adding script checks, two independent reviewers, hash-pinned Opus approvals, and a sequential merge queue (Anchored hypothesis 1–6) multiplies intermediate states without a single source of truth. If `merge.ps1` hits a conflict (D8) or fails the post-merge check (`findings.md` §2 step 7) after Opus approved a diff hash, `HEAD` moves while the worktree still holds stale `check.md` / approval files; resume risks merging stale code or re-running paid `agy` reviewers.
- **Maintainability Requirement:** Establish one canonical, script-owned state file per task on the main worktree (e.g., `.conductor/state/<task>.json`) with explicit transitions (`spawned -> checked -> reviewed -> approved(head_sha, diff_sha) -> merged|dropped`). Scripts (`spawn.ps1`, `check.ps1`, `merge.ps1`) own state writes atomically; invalidate `approved` automatically whenever `HEAD` or `diff_sha` changes.

### 3. Major — Engines file abstraction leak: declarative config vs. TUI automation
- **Dimension:** Long-Term Tech Debt & Maintainability
- **Tech Debt Description:** D2 promises adding an agent tool means editing an engines file, not scripts—covering launch command, model/prompt passing, quota reading, and trust-prompt answering (Open Question 5). Today `review/skill/scripts/spawn.ps1:186-210` handles trust prompts via an imperative polling loop (`hc read`, regex, `hc keys down`, `Start-Sleep`, `hc keys enter`). Encoding multi-step keystroke timing into a declarative config turns the engines file into a brittle TUI-scraping DSL that breaks across terminals and OSes (D1).
- **Maintainability Requirement:** Keep the engines file strictly declarative (CLI binary, arg templates, model/prompt flags, quota command) and prefer non-interactive/auto-trust CLI flags where supported. Isolate any unavoidable TUI trust-prompt handling into an optional, named `trust_profile` helper in script code, and fail fast with a `blocked` notification if an unrecognized prompt appears.

### 4. Major — PowerShell 5.1 + `pwsh` 7 + Linux single-script constraint breeds compatibility shims
- **Dimension:** Long-Term Tech Debt & Maintainability
- **Tech Debt Description:** D1 requires one script set running on Windows PowerShell 5.1 and `pwsh` 7 (Windows and Linux). Today `review/skill/SKILL.md:17` invokes `powershell` and `review/skill/scripts/spawn.ps1:127` hardcodes `'powershell' ... '-EncodedCommand'`, which does not exist on Linux. PowerShell 5.1 also lacks `$IsWindows`/`$IsLinux`, multi-arg `Join-Path`, and `ConvertFrom-Json -AsHashtable`, and uses different default encodings. Over 2 years, scripts will accumulate version/OS conditionals and break silently on the untested side.
- **Maintainability Requirement:** Require `pwsh` 7+ on both Windows and Linux (dropping PS 5.1), OR enforce a selftest lint that bans PS 6+ syntax and runs CI on both PS 5.1 (Windows) and `pwsh` 7 (Linux). Centralize all OS, path, and process-spawn differences in one `platform.ps1` helper.

### 5. Major — Instruction-file collision and context-budget drift via `AGENTS.md`
- **Dimension:** Long-Term Tech Debt & Maintainability
- **Tech Debt Description:** D13.2 adopts `AGENTS.md` (with one-line pointers for other tools) alongside `project.md` (D13.1) and `worker.md`, while keeping task context under 8,000 tokens (D13.6). However, `findings.md` §3.1 shows agents auto-load `AGENTS.md`/`CLAUDE.md`/`GEMINI.md` from their working directory. Writing `AGENTS.md` in a user repo risks clobbering the repo's own agent instructions, or causing workers to load *both* the repo's rules and Conductor's rules—blowing the 8k token budget and creating conflicting directives (e.g., repo says "commit", `worker.md` says "never commit").
- **Maintainability Requirement:** Never create or overwrite root `AGENTS.md`/`CLAUDE.md` in user repos. Keep Conductor's instructions inside `.conductor/`, pass them explicitly in the spawn prompt in fixed-first order (D14.6), and run untrusted/chore reads in a clean directory free of repo instruction files.

### 6. Major — Noisy outcome log driving routing and step deletion
- **Dimension:** Long-Term Tech Debt & Maintainability
- **Tech Debt Description:** D12, D13.8, and D14.5 use `merge.ps1`'s outcome log to shift model routing after ~3 consistent results and to delete pipeline steps that stop paying. Without separating failure causes (`rate_limit` vs. `bad_task_spec` vs. `model_error`) or recording which pipeline version produced each row, 3 transient rate limits or ambiguous tasks can demote a strong model or justify removing a safety check permanently.
- **Maintainability Requirement:** Version the outcome log schema (`pipeline_version`, `failure_class`), keep it strictly append-only, and require a minimum sample floor (e.g., >=10 tasks) plus explicit user confirmation before deleting pipeline steps.

### 7. Nit — Pipeline matrix sprawl across job sizes, chores, and review tiers
- **Dimension:** Long-Term Tech Debt & Maintainability
- **Tech Debt Description:** Layering 4 job sizes (D9), 8 pipeline steps (`findings.md` §2), `chore-*` bypasses (D6), `egm` reviews (D10), and 2 reviewers risks recreating ECC's complexity (`findings.md` §3.5) inside `SKILL.md` and scripts, spending the Opus tokens D3 protects.
- **Maintainability Requirement:** Implement only two code paths (`chore`: no worktree/review; `code`: worktree + script check + `--reviewers 0|1|2`), driving all size differences (D9) from one small parameter table.
