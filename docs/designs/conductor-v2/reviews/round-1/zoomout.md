# Contrarian YAGNI Brainstormer (Skeptical Architect) — Conductor v2 Critique

## Summary Assessment
Conductor v1 is ~285 lines of PowerShell (`review/skill/scripts/spawn.ps1`, `merge.ps1`, `openrouter-check.ps1`) plus a 102-line `review/skill/SKILL.md`. Conductor v2 (`decisions.md`) proposes adding a cross-OS/cross-shell engine DSL, an undocumented-API scraper + benchmark matcher, a 4-tier ECC-lite pipeline with dual-family peer review, Goldfish swarms on free models, and an outcome-learning loop—mostly to optimize around temporary free quotas and unproven multi-engine parity. Cut 70% of this before writing a line.

---

### 1. [Blocker] Dual-Family Peer Review & Model Roster Collapse Under Real Quotas
- **Severity**: Blocker
- **Dimension**: Contrarian / YAGNI & Code Minimization
- **Challenge/Risk** (`decisions.md` D4, D10, D12, Open Q4; `findings.md` §1, §3): `findings.md` lines 25–40 show only **two** viable free families exist: `agy` (Hydrogen, index 54, temporary Pro trial) and `Zen` (27–35). OpenRouter free models score 4–14 (`Nemotron`/`Gemma`) and hit a 50 req/day cap (`review/skill/reference/routing.md` line 22). Requiring two independent reviewers from different families per task—up to 3 rework rounds (`findings.md` line 58)—burns scarce `agy` quota on reviewing instead of coding (`findings.md` line 74). Worse, once the `agy` trial ends (D4, Hard constraints line 91), only Zen remains, breaking two-family review completely.
- **Alternative / Reuse Opportunity**: Reuse `review/skill/SKILL.md` lines 88–91. Run a zero-token verification script (tests/lint/diff-stat/no-test-deletion) first, then let Opus review only the diff (with `ponytail-review` on >50-line or high-risk diffs). Reserve a single free second-opinion reviewer strictly for `large` tasks.

### 2. [Blocker] Startup Scraper & Cross-Engine Matcher Depend on Undocumented Frontend APIs
- **Severity**: Blocker
- **Dimension**: Contrarian / YAGNI & Code Minimization
- **Challenge/Risk** (`decisions.md` D4, D5, D15.4, Open Q3; `findings.md` lines 14–16, 41, 72–73): Three of four OpenRouter feeds are undocumented website routes. When OpenRouter changes its frontend schema, the startup roster fails or drops privacy flags (`findings.md` line 72). Matching Zen models to paid twins (`findings.md` line 41) and auto-smoke-testing random free models (D5) adds complex scraping/scoring code for ~3 usable free models, while benchmarks still don't guarantee tool reliability (`gemma-4` scored and supported tools yet failed every run, `findings.md` line 73).
- **Alternative / Reuse Opportunity**: Use `analysis.md` line 93's own simpler option: keep the small static tier table (`review/skill/reference/routing.md`) and run a 20-line staleness check against the documented `/api/v1/models` + `opencode models opencode` that warns only if a listed ID vanished or expired.

### 3. [Major] Generic `engines` DSL & Cross-OS PowerShell 5.1/7/Linux Scope Explosion
- **Severity**: Major
- **Dimension**: Contrarian / YAGNI & Code Minimization
- **Challenge/Risk** (`decisions.md` D1, D2, Open Q1, Open Q5): Today's scripts rely heavily on Windows APIs: junctions (`spawn.ps1` line 96), reparse points (`merge.ps1` line 14), `icacls` and `System.Windows.Forms.Clipboard` (`openrouter-check.ps1` lines 9–20), Registry PATH edits (`setup.ps1` lines 19–24), and `%LOCALAPPDATA%\herdr-core\Default\docs.json` (`spawn.ps1` line 143). Meanwhile, `spawn.ps1` lines 188–208 run a timing-sensitive state machine (`600ms` sleep + `down`/`enter` keys) for trust prompts. Abstracting arbitrary trust prompts, quota parsers, and flags into a D2 `engines` config creates a fragile config-DSL harder to maintain than `spawn.ps1` lines 116–129's 13-line `switch`. Supporting Linux via PowerShell before verifying Linux `hc` parity (Open Q1) multiplies test cost for unverified demand.
- **Alternative / Reuse Opportunity**: Keep `spawn.ps1`'s concise `switch` adapter per CLI tool (only externalize static model IDs if desired). Answer Open Q1 on Linux first; defer Linux support until Windows v2 proves out, rather than writing PS 5.1/7/Linux polyfills upfront.

### 4. [Major] ECC-Lite Ceremony & Outcome Auto-Routing Turn a 285-Line Tool into Bloat
- **Severity**: Major
- **Dimension**: Contrarian / YAGNI & Code Minimization
- **Challenge/Risk** (`decisions.md` D9, D12, D13.5, D13.8, D14.3, D14.5): Adding a 4-size classifier, `check.md` contracts, diff-hash pinning (`decisions.md` line 21), on-disk Status rebuilders, serial merge-queue re-checks (`findings.md` line 60), and automatic routing changes after "about 3 consistent results" (D13.8) creates dozens of new failure modes (e.g., CRLF/LF hash mismatches, false-positive check blocks forcing Opus to debug Conductor using $20-plan tokens). Three runs per `(model, task_type, size)` cell is statistically noisy and lags behind free-model churn (`analysis.md` lines 66, 92).
- **Alternative / Reuse Opportunity**: Take only 3 high-ROI items from `analysis.md` §1: (1) `.conductor/project.md` shared conventions, (2) one pre-review `check.ps1` script (runs project tests/lint + checks test files weren't weakened), and (3) one-line outcome append in `merge.ps1` for human review—not auto-routing.

### 5. [Major] Privacy Flag Enforcement (`D11`) Is False Security
- **Severity**: Major
- **Dimension**: Contrarian / YAGNI & Code Minimization
- **Challenge/Risk** (`decisions.md` D11, Open Q2; `findings.md` lines 43, 72): Every current `oc-*` tier has `training: true`, Zen's policy is unknown (Open Q2), `retainsPrompts: true` applies to most others, and `training` lives in an undocumented endpoint. A per-endpoint `training: true` filter implies proprietary code is safe on other free tiers when prompts are still retained or policies unknown.
- **Alternative / Reuse Opportunity**: Drop endpoint-level `training` scraping. Show a blunt one-time setup warning that free engines may log/train on code, and support a single binary `.conductor/private` switch restricting workers to user-paid engines (`claude`/`agy`).

### 6. [Major] Repo-Root `AGENTS.md` (D13.2) Pollutes Projects & Risks Instruction Injection
- **Severity**: Major
- **Dimension**: Contrarian / YAGNI & Code Minimization
- **Challenge/Risk** (`decisions.md` D13.2, D15.3; `findings.md` §3 line 71): `AGENTS.md` / `CLAUDE.md` / `GEMINI.md` are auto-loaded by agents from their cwd. Putting Conductor's rules in repo-root `AGENTS.md` leaks orchestrator plumbing into shared repos (contradicting D13.1's factory-vs-product rule) and collides with existing project `AGENTS.md` files. Meanwhile, unisolated `chore-*` workers (`D6`) inspecting external folders run with `--dangerously-skip-permissions` (`spawn.ps1` lines 117–118) and auto-load untrusted `AGENTS.md` files.
- **Alternative / Reuse Opportunity**: Put project rules in `.conductor/project.md` and pass its path in `spawn.ps1`'s prompt (`$msg`, line 109), leaving repo-root `AGENTS.md` untouched. Run `chore-*` / external-repo readers in an empty temp cwd with no write access to the main repo.

### 7. [Major] Unchecked `chore-*` Workers (D5, D6) & Free-Model `egm` Swarms (D10)
- **Severity**: Major
- **Dimension**: Contrarian / YAGNI & Code Minimization
- **Challenge/Risk** (`decisions.md` D5, D6, D10; `findings.md` line 65): D6 relies on prose ("a chore's output is information, not code") for workers running with `--dangerously-skip-permissions` and no worktree—violating D14.4 ("enforcement, not prose"). Weak 4–14 index models can still edit repo files or execute injected instructions. Similarly, running full `egm` Goldfish swarms (6–8 workers) on free models (D10) blows OpenRouter's 50/day cap or drains `agy` quota while flooding Opus with low-signal critiques to filter.
- **Alternative / Reuse Opportunity**: Isolate chores in a temp cwd (or verify `git status` is clean afterward). Replace multi-worker free `egm` swarms with `analysis.md` line 41's simpler guard: 1 contrarian worker (`agy` or `zen-deepseek`) attacking a `large` plan before spawning.

### 8. [Nit] Script `--help` Progressive Disclosure & Output Caps (D15.1, D15.2)
- **Severity**: Nit
- **Dimension**: Contrarian / YAGNI & Code Minimization
- **Challenge/Risk** (`decisions.md` D15.1, D15.2): `review/skill/SKILL.md` is already 102 lines and Conductor only has 3 scripts (`spawn.ps1`, `merge.ps1`, `openrouter-check.ps1`). Unlike `mcpfs` mounting arbitrary MCP servers, adding `-Help` headers and truncation plumbing across 3 scripts adds boilerplate and forces Opus into extra `-Help` tool calls.
- **Alternative / Reuse Opportunity**: Keep `SKILL.md` around ~100 lines with inline usage examples (`SKILL.md` lines 17–18, 91), and keep the existing 3-line `hc send` rule in `review/skill/reference/worker.md` lines 9–11.
