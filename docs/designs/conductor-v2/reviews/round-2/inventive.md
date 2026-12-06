# Inventive Catalyst Goldfish — Round 2 Brainstorm Critique

Target: `concepts_brief.md` (Round 2 inputs, settled decisions 1–3, resolutions A1–A13) and `review/skill/`.

## 1. Unattended Phone Runs vs. Blocking Questions & Opus 5h Limits (`Round 2 inputs`, `A10`, `A12`, `SKILL.md:78`)
- **Severity**: Blocker
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: Long unattended runs watched from a phone with no human gates (`Round 2 inputs`, `A12`) versus `A12` turning unanswered questions into `blocked` and `A10` waking Opus via `hc send` (`$20` Claude 5-hour window).
- **Problem & Failure Scenario**: While the user sleeps, Task 1 emits `[Q1]` and times out to `blocked`, stalling dependent tasks indefinitely. Worse, `A10` wakes Opus per exception (`question`, exhausted rework, conflict, blocking review): if Opus hits its 5-hour Claude cap mid-run, `hc send` wakes stall or fail while the runner has no degraded mode and the phone user sees no clear halt state.
- **Inventive Resolution Pattern**: **Beforehand Cushioning** + **Segmentation**. Require every `question` to carry a pre-declared safe default (after timeout, proceed with the flagged default or park only its dependent subgraph while independent lanes continue). Add an Opus-cap fallback in `A10`: if Opus is rate-limited/unresponsive, pause escalations cleanly and emit a single `status.ps1` summary.
- **Secondary Trade-offs**: Default-assumption runs risk rework if the phone user later overrides the choice.
- **Ideal Final Result (IFR)**: Independent lanes never stall on an unanswered phone prompt or an exhausted Opus window.

## 2. Cross-Family Review + Fail-Closed Privacy Deadlocks Non-agy & Security (`Round 2 inputs`, `Decision #3`, `A2`, `findings.md:33,43`, `routing.md:31`)
- **Severity**: Blocker
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: Supporting users without `agy` (`Zen + OpenRouter`, `Round 2 inputs`) and enforcing different-family + security reviews (`Decision #3`) versus `A2` failing closed on unconfirmed Zen (`findings.md:43`) and `oc-*` having `training: true`.
- **Problem & Failure Scenario**: Until Zen's policy is verified, `A2` blocks both Zen and NVIDIA `oc-*` from touching code—leaving non-agy users with zero coders/reviewers. Even if Zen is verified, a non-agy user must pair Zen (index 27–35) with OpenRouter free (index 4–14, 50 RPD, tool failures per `findings.md:33`), deadlocking `standard`/`large` tasks. For agy users on complex/security code (`routing.md:31`), `agy` codes so `Decision #3` forces weaker Zen or `training: true` OpenRouter to act as the `security` reviewer.
- **Inventive Resolution Pattern**: **Dynamics** + **Inversion** + **Extraction**. Drop the rigid cross-family rule when no second privacy-compliant family meets a minimum benchmark floor; invert to cold-context same-family adversarial checklist/test review (or `claude-haiku` for security-critical diffs only) plus deterministic SAST/secret checks. Give non-agy users an explicit setup opt-in for unverified Zen or local engines.
- **Secondary Trade-offs**: Same-family review shares blind spots; explicit opt-in shifts privacy judgment to setup.
- **Ideal Final Result (IFR)**: Review quality never drops below the coder's tier, and non-agy setups degrade gracefully instead of deadlocking.

## 3. "Small" Stateful Runner in PS 5.1 vs. Unattended Reliability (`Decision #1–2`, `A7`, `A8`, `A10`, `A13`, `SKILL.md:38`, `spawn.ps1:76`)
- **Severity**: Major
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: Consolidating orchestration, JSON state (`A8`), integration merge (`A7`), and exception batching (`A10`) into one PowerShell script supporting PS 5.1 (`Decision #2`) while claiming `A13` minimalism.
- **Problem & Failure Scenario**: PS 5.1 lacks `-AsHashtable`, parallel primitives, and throws terminating errors on native stderr (`spawn.ps1:76`). A long-lived PS 5.1 runner daemon monitoring `hc`, running checks, managing a persistent `conductor/stage` branch, and batching wakes can crash silently or desync if `claude` restarts (`SKILL.md:38`), leaving `.conductor/state/*.json` and staging branches orphaned.
- **Inventive Resolution Pattern**: **Inversion** + **Cheap Dispensables**. Replace a persistent runner loop with a stateless, re-entrant single-step CLI (`advance.ps1`) triggered on worker exit/timer: read `.conductor/state/*.json`, execute one idempotent transition, write state, exit. For `A7`, create and delete an ephemeral staging ref inside a single `merge.ps1` invocation rather than maintaining a long-lived `conductor/stage` branch.
- **Secondary Trade-offs**: Requires an external trigger (`hc` hook or short poll) to invoke `advance.ps1`.
- **Ideal Final Result (IFR)**: Any crash or restart resumes cleanly from disk with zero long-lived runner state.

## 4. Reviewer Adversarial Tests & Interface Checks Conflict with `A7`/`A8` (`A1`, `A7`, `A8`)
- **Severity**: Major
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: `A1` lets reviewers write adversarial tests and `A7` promises pre-spawn shared-interface checks versus `A8` staling approvals on diff changes and `A7` staging only task-allowed files.
- **Problem & Failure Scenario**: If a reviewer writes tests in the coder's worktree, it mutates the diff (invalidating `A8`'s hash) and gets dropped by `A7`'s allowed-files filter—or a weak reviewer writes a broken test that triggers false rework. Meanwhile, PS 5.1 cannot statically check shared interfaces across languages (`A7`), so that check quietly collapses into unverified prose.
- **Inventive Resolution Pattern**: **Extraction** + **Preliminary Action**. Write reviewer adversarial tests to `.conductor/tests/<task>-adv.*` and run them against a disposable copy of the worktree; commit them only if they catch a real defect. Replace `A7`'s cross-language interface check with a sequential Wave 0 contract task when shared APIs/types change.
- **Secondary Trade-offs**: Wave 0 serializes type/API edits before parallel fan-out.
- **Ideal Final Result (IFR)**: Adversarial tests verify code without tainting worktree diffs or approvals.

## 5. Banning `docs.json` Breaks Custom Tiling While `pane.focus` Steals Remote View (`A4`, `spawn.ps1:17-36,143-178`, `SKILL.md:72`)
- **Severity**: Major
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: `A4` forbids reading `herdr-core/Default/docs.json` (`spawn.ps1:143`) versus `Get-Placement` (`spawn.ps1:31,176`) requiring `docs.json`'s layout tree and `Set-Pane` stealing focus (`spawn.ps1:152`).
- **Problem & Failure Scenario**: Without `docs.json` (and `herdr-app ls` only returns flat tab/terminal lists per `spawn.ps1:134`), `Get-Placement` throws into the untiled fallback (`spawn.ps1:180`), while `pane.focus` interrupts the user's phone view mid-command.
- **Inventive Resolution Pattern**: **Blessing in Disguise**. Delete custom BSP tiling (`Get-Rects`, `Get-Placement`, `docs.json`, `window.json`, `Set-Pane` in `spawn.ps1:17-36,143-178`) and use herdr's native tab auto-tiling (`SKILL.md:72`) via `hc label` alone.
- **Secondary Trade-offs**: Gives up custom aspect-ratio split direction for simpler native grid tiling.
- **Ideal Final Result (IFR)**: Zero undocumented file reads, zero focus theft, and ~50 fewer lines of OS-coupled PowerShell.

## 6. Empty-`cwd` Chore Isolation & Impossible `spawn.ps1` Post-Check (`A6`, `spawn.ps1:210`)
- **Severity**: Major
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: `A6` isolates chores in an empty temp folder while reading `repos/` and relies on `spawn.ps1` checking `git status` after the chore.
- **Problem & Failure Scenario**: `spawn.ps1` exits immediately after launch (`spawn.ps1:210`), so it cannot check post-chore `git status`. Worse, with `--dangerously-skip-permissions`, a chore in an empty `cwd` can still execute shell commands injected inside the untrusted repo files it reads.
- **Inventive Resolution Pattern**: **Extraction**. Move the `git status` invariant into the completion/runner gate, and run untrusted-repo chores with shell/write tools disabled (read-only tool allow-list) instead of trusting an empty `cwd`.
- **Secondary Trade-offs**: Requires per-engine read-only flags in `A3`'s engines file.
- **Ideal Final Result (IFR)**: Untrusted file contents cannot execute host commands regardless of `cwd`.

## 7. `spawn.ps1:72` Wipes `!.conductor/private` (`A11`, `spawn.ps1:72`)
- **Severity**: Nit
- **Dimension**: Contradiction Elimination & Inventive Transforms
- **Contradiction**: `A11` commits `.conductor/private` via `!.conductor/private` in `.conductor/.gitignore` versus `spawn.ps1:72` overwriting `.conductor/.gitignore` with `*` on every spawn.
- **Problem & Failure Scenario**: The first worker spawn silently erases `!.conductor/private`, exposing or untrack-breaking the privacy marker across clones.
- **Inventive Resolution Pattern**: **Preliminary Action**. Write `.conductor/.gitignore` (including `!.conductor/private`) only once during init/if missing.
- **Secondary Trade-offs**: None.
- **Ideal Final Result (IFR)**: Privacy markers survive every spawn idempotently.

Single most important change: Replace `Decision #3`'s rigid "always different family" review rule and `A2`'s total non-agy deadlock with a capability-floored review policy (cold-context adversarial tests/checklists or `claude-haiku` for security when no compliant second family meets the floor, plus explicit setup opt-in for unverified Zen).
