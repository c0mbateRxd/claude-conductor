# Inventive Catalyst Goldfish — Brainstorm Critique

Target: Conductor v2 (`decisions.md`, `findings.md`, `analysis.md`, `review/skill/`).

## 1. Dual LLM Review vs. Scarcest-Quota Reality (D3, D7, D8, D12, Open Q4)
- **Severity**: Blocker
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: Maximizing code safety without human merge approval (D7, D8, "two independent free reviewers from different model families" in `decisions.md` and `findings.md` §2 step 5) versus conserving the $20 Claude plan (D3) and scarce high-skill free quota (`agy` Hydrogen index 54 vs. Zen 27–35 vs. OpenRouter 4–14 at 50 RPD, `findings.md` §1, §3.4).
- **Why it matters**: In practice "two different families" collapses to `agy + Zen` per task. Every standard/large task burns `agy` twice (coder + reviewer) or leans on a much weaker Zen model while Opus reads only short verdict files (D3, D13.4, D14.1). When `agy` quota dips, D4's fallback shifts both coding and reviewing onto weaker models while D7 still auto-merges without human review—creating a silent double-failure gate.
- **Inventive Resolution Pattern**: **Extraction** + **Dynamics** + **Blessing in Disguise**.
  1. Extract all mechanical checks (tests, lint, typecheck, secret scan, config protection, case collisions D13.10) into deterministic zero-token `check.md` gates (`decisions.md` D13.4/D14.3).
  2. Replace fixed 2-reviewer ceremony with **dynamic risk-triggered review**: 0 LLM reviewers when a small/isolated diff passes strong deterministic tests; 1 cross-family reviewer only for untested paths, public APIs, security, or large diffs.
  3. Have cheap models write *adversarial tests* against the spec rather than prose reviews—a failing test proves a bug at zero Opus reading cost.
- **Secondary Operational Trade-offs**: Requires projects to have runnable tests; falls back to 1 reviewer when test coverage delta is zero.
- **Ideal Final Result (IFR)**: Deterministic scripts enforce all specifiable invariants for 0 tokens; `agy`/Opus quota is spent solely on unspecifiable intent and high-risk diffs.

## 2. Declarative BYO-Agent & Cross-Platform (D1, D2) vs. TUI Scraping & Prompt Injection (D13.2, Open Q1, Q5)
- **Severity**: Blocker
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: Adding agents via a simple engines file (D2) across Windows and Linux (D1) versus `review/skill/scripts/spawn.ps1` relying on Windows-only undocumented `herdr-core/Default/docs.json` (`spawn.ps1:143`), `pane.focus` stealing (`spawn.ps1:149-161`), and timed TUI screen-scraping (`hc read` + `Start-Sleep` + `hc keys`, `spawn.ps1:188-208`) with `--dangerously-skip-permissions` (`spawn.ps1:117-118`). Meanwhile D13.2 leans on `AGENTS.md` auto-loading, which `findings.md` §3.1 proves leaks untrusted repo instructions into workers.
- **Why it matters**: A declarative engines file cannot express fragile PTY sleep/keystroke state machines across OSes or new CLIs, causing silent hangs or blind trust acceptance. Worse, a `chore` worker (D6) reading an untrusted repo (`repos/`) auto-loads its `AGENTS.md` with permissions skipped—allowing prompt injection to execute host commands.
- **Inventive Resolution Pattern**: **Extraction** + **Cheap Dispensables** + **Intermediary**.
  1. Require engines in D2 to support non-interactive/headless execution or pre-seeded workspace trust instead of PTY keystroke scraping; move pane placement from `docs.json` (`spawn.ps1:143`) into `hc` primitives.
  2. Run untrusted-repo chores (`web-*`, `misc-*`) from an isolated scratch `cwd` that contains no repo `AGENTS.md`/`CLAUDE.md`/`GEMINI.md`, passing target files only as explicit read paths.
- **Secondary Operational Trade-offs**: CLIs lacking headless/pre-trust flags still need a thin per-CLI adapter; scratch-`cwd` reads require workers to follow absolute/relative path discipline.
- **Ideal Final Result (IFR)**: Engines are truly declarative one-block entries with zero TUI prompt scraping and zero untrusted instruction-file auto-loading.

## 3. Dynamic Startup Roster (D4, D5) vs. Undocumented APIs & Privacy Guarantees (D11, Open Q2, Q3)
- **Severity**: Major
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: Auto-building the daily model roster from undocumented OpenRouter website endpoints (`findings.md` §1) and running tryouts/smoke tests (D5, `analysis.md` §4) versus D11's hard privacy rule ("code never goes to `training: true`") and 50 RPD free caps (`routing.md:22`).
- **Why it matters**: The documented `/api/v1/models` fallback lacks `endpoint.data_policy.{training, retainsPrompts}` (`findings.md` §1, §3.2). If the undocumented `catalog/models/find` endpoint changes, the script either breaks startup, fails open (leaking proprietary code to `training: true` endpoints), or fails closed (halting all OpenRouter work). Auto-switching unbenchmarked models also destroys debugging predictability (`analysis.md` §4).
- **Inventive Resolution Pattern**: **Beforehand Cushioning** + **Inversion**.
  1. Cache the last verified `training: false` roster with TTL; if undocumented privacy metadata disappears or is unknown (Open Q2 for Zen), **fail closed for code tasks** (allow only cached/paid/local models) while still allowing public-data chores.
  2. Invert model validation: drop synthetic quota-burning tryouts; evaluate new free models *in production* on low-risk public chores (D5/D6/D11) and promote to `coder` only after ~3 clean outcomes (D13.8).
- **Secondary Operational Trade-offs**: Cached privacy flags can lag brief provider policy edits; brand-new models wait for 3 chore passes before touching code.
- **Ideal Final Result (IFR)**: Upstream website API breakage never halts startup or leaks private code, and new models earn trust via useful chores instead of synthetic quota waste.

## 4. Parallel Worktrees vs. Serial Post-Merge Verification (D7, D8, `merge.ps1`, `findings.md` §2 step 7)
- **Severity**: Major
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: Spawning *n* parallel `code-*` worktrees from one `HEAD` (`SKILL.md:44,70`; `spawn.ps1:78-101`) versus merging serially onto the live branch and re-running checks after each merge (`findings.md` §2 step 7; `merge.ps1:25-33`) with no human gate (D7).
- **Why it matters**: Workers 2–5 are verified by scripts, reviewers, and Opus's pinned diff hash against the *pre-merge* `HEAD`. Once Worker 1 merges and alters a shared contract or dependency, Workers 2–5 can merge cleanly in git yet break tests post-merge—leaving the user's current branch broken mid-queue and invalidating every queued diff hash.
- **Inventive Resolution Pattern**: **Intermediary** + **Preliminary Action**.
  1. Merge approved worktrees into an ephemeral `conductor/stage` integration branch first, run the post-merge project check there, and fast-forward the user's branch only on green checks.
  2. Lock shared interfaces/exports in a preliminary step before spawning parallel lanes (`SKILL.md:43`) rather than checking only file-path disjointness.
- **Secondary Operational Trade-offs**: Adds one temporary branch to manage during `resume` (`SKILL.md:27-36`); rebasing queued worktrees still requires re-running deterministic checks.
- **Ideal Final Result (IFR)**: Parallel execution never leaves the user's branch broken between merges, and semantic conflicts fail safely off-branch.

## 5. Lean Opus Budget (D3, D13.6, D15.1) vs. Opus-in-the-Middle Plumbing (D7, `SKILL.md` §5–6)
- **Severity**: Major
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: Conserving Opus's $20 Claude plan tokens (D3) and shrinking `SKILL.md` (D15.1) while keeping Opus in the loop for every spawn wave, `plan.md` Status edit (`SKILL.md:25,36`), check run (`SKILL.md:89`), review dispatch, `merge.ps1` call, and worker question relay (`decisions.md` Anchored hypothesis).
- **Why it matters**: On a large build (D9) with rework rounds (`-r2`), each mechanical handoff adds a full Opus turn re-sending conversation context—burning the 5-hour Claude window on orchestration plumbing rather than architectural decisions (`analysis.md` §1 weak point 3).
- **Inventive Resolution Pattern**: **Self-Service** + **Segmentation**.
  1. Move deterministic state transitions (*check script -> reviewer spawn -> collect `check.md` -> stage-merge if green -> outcome log*) into a disk-backed PowerShell runner (D13.5), waking Opus via `hc send` only on exceptions (`question`, exhausted rework, merge conflict, or final sign-off).
  2. Batch worker `question` files instead of interrupting Opus per worker.
- **Secondary Operational Trade-offs**: Increases script surface slightly (must obey ponytail minimalism, `findings.md` §3.5) and requires clear state ownership between disk and `hc`.
- **Ideal Final Result (IFR)**: Opus consumes zero turns on green-path plumbing and wakes only for judgment calls and user questions.

## 6. Inline Platform Checks (D1) vs. Windows-Coupled Scripts (`spawn.ps1`, `openrouter-check.ps1`, `setup.ps1`)
- **Severity**: Nit
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: "One set of scripts" running on Windows PowerShell 5.1, `pwsh` 7, and Linux (D1) versus inline Windows APIs (`New-Item -ItemType Junction` in `spawn.ps1:96`, `System.Windows.Forms` + `icacls` in `openrouter-check.ps1:9-20`, Registry/`winget` in `setup.ps1:20,53`), noting PS 5.1 lacks `$IsWindows`.
- **Why it matters**: Scattering inline OS conditionals across every script invites subtle Linux/PS 5.1 breakage (e.g., `$IsWindows` evaluating `$null` in PS 5.1).
- **Inventive Resolution Pattern**: **Extraction** — extract one small `platform.ps1` shim (`$script:IsWin = $env:OS -eq 'Windows_NT'`, `New-DirLink`, `Protect-SecretFile`) dot-sourced by callers.
- **Secondary Operational Trade-offs**: One extra file to dot-source and test on both PS 5.1 and Linux `pwsh` 7.
- **Ideal Final Result (IFR)**: Orchestration scripts express OS-agnostic operations once with zero scattered platform branches.
