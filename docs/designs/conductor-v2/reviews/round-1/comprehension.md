# Comprehension Goldfish — Naive Reader Brainstorm Review (Conductor v2)

## 1. [Blocker] Undefined core stack & acronyms with no onboarding contract
- **Dimension:** UX & Developer Ergonomics
- **Usability Friction:** `decisions.md` (Anchored hypothesis, D1, D4, D10, D13–D15) assumes the reader already knows what `herdr`, `hc`, `agy`, `Zen` (`opencode`), `ECC`, `icm-architect`, `egm`, and `ponytail` are. Neither `decisions.md` nor `review/skill/SKILL.md` (lines 12, 21) defines them or states how to install/verify them.
- **Concrete Failure Scenario:** A friend (`analysis.md` line 13) or Linux user (D1) tries Conductor v2. They hit `HC_TERMINAL_ID` / `hc` / `agy` errors, cannot tell which tools are required vs optional, and stall before spawning a single worker.
- **Alternative / Ergonomic Requirement:** Add a 5-line "Stack & Prerequisites" table at the top of `SKILL.md` / `README.md` defining each tool, plus a `setup.ps1 -Check` preflight that reports missing binaries and exact install URLs.

## 2. [Blocker] Contradictory human-approval gates and undefined `question` UX
- **Dimension:** UX & Developer Ergonomics
- **Usability Friction:** `decisions.md` D7 states "Human in the loop only for brainstorming and questions... No approval for plans or merges." Yet `findings.md` line 54 says "You approve large plans", `findings.md` line 61 says "`project.md` lessons are proposed and approved", and D11 implies a setup consent prompt. Meanwhile, D7's worker `question` flow has no format, queue, or timeout behavior.
- **Concrete Failure Scenario:** A user kicks off a large build expecting zero mid-run gates (D7), steps away, and returns to a stalled run waiting on plan approval—or faces 4 interleaved worker questions with no indication of which worker is blocked or how to reply.
- **Alternative / Ergonomic Requirement:** Enforce one rule: interactive gates exist only in Setup and Brainstorm. Once Spawn starts, zero approval gates; worker `question` reports queue under numbered IDs (`[Q1 code-auth]`) and time out to `blocked` if unattended.

## 3. [Major] Declarative engines file (D2) hides fragile, hardcoded trust-prompt UX
- **Dimension:** UX & Developer Ergonomics
- **Usability Friction:** `decisions.md` D2 claims adding an agent tool only requires editing an engines file, including "how to answer its trust prompt." Yet Open Question 5 and `review/skill/scripts/spawn.ps1` (lines 116–129, 188–208) show per-tool CLI flags and fragile screen-scraping (`agy` = `enter` after 600ms; `claude` = `down` + 300ms + `enter`).
- **Concrete Failure Scenario:** A user adds a new CLI (e.g., `codex`) to the engines file. Its trust prompt expects `y` or omits the folder leaf name; the worker silently hangs for 15s and sits dead in a pane with no actionable error.
- **Alternative / Ergonomic Requirement:** Keep the engines schema minimal (`command`, `args`, `trust_keys` or `--trust-flag`, `quota_cmd`) and ship `engines-test.ps1 -Engine <name>` to verify trust + `hc send` in a temp folder with clear diagnostics.

## 4. [Major] Silent privacy fallback and opaque role-shifting on undocumented APIs
- **Dimension:** UX & Developer Ergonomics
- **Usability Friction:** `decisions.md` D4 relies on undocumented OpenRouter website endpoints (`findings.md` lines 14–16, Open Question 3) for privacy flags (`training: true`), and shifts roles automatically when an engine/quota disappears (e.g., `agy` Pro trial ends).
- **Concrete Failure Scenario:** OpenRouter changes its frontend JSON; the fallback `/api/v1/models` (`findings.md` line 72) lacks privacy flags, either breaking all OpenRouter workers or silently sending code to `training: true` models. Or `agy` quota runs out mid-job and `coder` silently drops from score 54 to 27–35, causing sudden rework spikes.
- **Alternative / Ergonomic Requirement:** Fail closed on privacy (unknown policy = `training: true` unless overridden) with a 1-line startup warning, and print every role substitution explicitly (`coder: agy -> zen-hy (quota exhausted)`).

## 5. [Major] Linux support (D1) conflicts with Windows-specific `herdr` internals
- **Dimension:** UX & Developer Ergonomics
- **Usability Friction:** `decisions.md` D1 promises Linux + Windows support inside `herdr` via PowerShell (`pwsh` 7), but `review/skill/scripts/spawn.ps1` hardcodes `$env:LOCALAPPDATA\herdr-core\Default\docs.json` (line 143), Windows Junctions (lines 94–97), and `herdr-app` UI commands (lines 132–185). Open Question 1 confirms Linux `hc` parity is unverified.
- **Concrete Failure Scenario:** A Linux user installs `pwsh`, runs `spawn.ps1`, and hits a raw PowerShell path/junction exception instead of a clear explanation of what `herdr` or `pwsh` requires on Linux.
- **Alternative / Ergonomic Requirement:** Isolate OS/herdr primitives behind a `Test-PlatformSupport` preflight that checks `pwsh`, `hc`, `herdr-app`, and symlink support, failing fast with exact remediation steps.

## 6. [Major] High cognitive load across sizes, contracts, and progressive-disclosure scripts
- **Dimension:** UX & Developer Ergonomics
- **Usability Friction:** `decisions.md` layers 4 sizes (D9), a 6-step pipeline, a 6-part task contract (D13.3), `AGENTS.md` (D13.2), `roster.ps1` (D15.4), and `--help` headers (D15.1) while shrinking `SKILL.md`. `findings.md` line 75 flags this exact bloat risk.
- **Concrete Failure Scenario:** A user debugging a stalled job must piece together state across `plan.md`, `check.md`, `results/*.md`, `outcome.log`, and `git worktree list`, unsure which pipeline steps even ran for a `small` vs `standard` task.
- **Alternative / Ergonomic Requirement:** Collapse to 3 sizes (`chore`, `small`, `large`) with zero-config defaults, and add a single `status.ps1` command that prints size, active workers, last `check.md` verdict, and next action in one view.

## 7. [Nit] `.conductor/private` vs free `chore` workers is ambiguous
- **Dimension:** UX & Developer Ergonomics
- **Usability Friction:** `decisions.md` D11 says `.conductor/private` restricts a project to paid plans (`Claude`, `agy`), while D5/D6 say chores always go to free workers.
- **Concrete Failure Scenario:** In a private repo, Opus needs a chore (reading local files) and either leaks repo context to a free model or burns scarce `agy`/Claude quota unexpectedly.
- **Alternative / Ergonomic Requirement:** State explicitly in D11: `.conductor/private` blocks all repo data from free models—even chores—allowing free chores only for public web lookups with zero repo context.

## 8. [Nit] Case-collision check (D13.10) lacks user-facing error contract; D14.6 is noise
- **Dimension:** UX & Developer Ergonomics
- **Usability Friction:** `decisions.md` D13.10 adds case-folded collision checks to `merge.ps1` without defining the error UX; D14.6 elevates prompt section ordering for cache hits to a numbered decision.
- **Concrete Failure Scenario:** A Linux worker creates `Utils.ts` alongside `utils.ts`; `merge.ps1` fails on Windows with a cryptic git checkout error.
- **Alternative / Ergonomic Requirement:** Require `merge.ps1` to print `"Case collision: <fileA> vs <fileB> — rename one before merging"`, and demote D14.6 to a 1-line comment in `spawn.ps1`.
