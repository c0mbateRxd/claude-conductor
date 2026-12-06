# Comprehension Goldfish — Naive Reader Brainstorm Review (Conductor v2, round 2)

I read `concepts_brief.md` end to end, the three background docs, the seven round-1 reviews and the current skill code. I have no history with this project. I judged the A1–A13 resolutions and the three settled decisions against the round-2 facts, looking for UX and developer-ergonomics failures. I did not re-raise a round-1 issue unless its resolution fails below.

### 1. [Blocker] A2 + Round 2 inputs #2 — fail-closed privacy empties the coder pool for the non-agy audience
- **Problem:** A2 says a model without a confirmed `training: false` is chore-only, and Zen stays unconfirmed until checked. The documented `/api/v1/models` carries no privacy flags at all (`findings.md:13-14`); they live only in the undocumented website feed. Round 2 promises people without agy a "working, if weaker, setup (Zen + OpenRouter only)." With Zen unconfirmed and OpenRouter free models unconfirmed or `training: true` (`findings.md:43`), nothing is left that may write code.
- **Failure:** A Jio user without agy runs setup; the roster marks every free model chore-only; every code task dies at spawn with "no eligible coder." The weaker setup in the round-2 fact never worked.
- **Alternative:** Let the setup consent from A11 cover "unknown free provider may keep prompts," so Zen becomes a coder after explicit consent; keep fail-closed only for providers confirmed `training: true`. If that is unacceptable, delete the "Zen + OpenRouter only" promise and say non-agy users cannot run code yet.

### 2. [Major] A1 + Round 2 inputs #3 — "different family" is not the same as a competent reviewer
- **Problem:** agy (index 54) is the strongest coder; the only other families are Zen (27–35) and OpenRouter free (4–14, "failed every real run"). A1's risk-triggered review therefore has a weaker model judging a stronger model's diff. Independence was the goal, but the resolution buys it by downgrading review quality.
- **Failure:** A Zen reviewer finds nothing in a subtle auth bug written by agy, writes "pass"; the spec-derived adversarial tests miss that case; the merge ships a broken auth path. A weak reviewer's pass is not evidence.
- **Alternative:** Require the reviewer to be at least as capable as the coder. If only a weaker family is available, skip prose review, run the spec-derived adversarial tests, and record "no competent reviewer" in the verdict instead of reporting a pass.

### 3. [Major] A10 + Round 2 inputs #1 — the runner's wake points eat the scarce window
- **Problem:** The runner wakes Opus for every reviewer blocking finding and for the final summary. Standard gets 1 reviewer, large gets 1 + security, and each wake re-sends the conversation (see `review/skill/SKILL.md` sections 5–6). There is no budget meter in the runner.
- **Failure:** An 8-task large build gets three security findings; that is three Opus wakes plus the summary. On the $20 plan the 5-hour window is gone mid-build and the remaining lanes sit idle while the user is on a phone.
- **Alternative:** Let the runner apply the allowed one rework round itself and batch all blocking findings into one wake after a wave. Wake immediately only for a merge conflict or a question.

### 4. [Major] A8/A9 + Round 2 inputs #3 — "skip for the day" is wrong for a 5-hour quota
- **Problem:** A9's circuit breaker skips a model for the day on 429/usage limits, and A8 moves a dead task to the other engine. agy's limit is a 5-hour window (`review/skill/herdr/conductor-status/main.js:22`), not a day. Long unattended runs routinely cross 5 hours.
- **Failure:** agy's 5-hour quota empties at hour 3 of an 8-hour run; the runner skips agy for the day and sends every remaining coder to Zen for 5+ hours, even though agy refills before the job ends.
- **Alternative:** Tie the skip to the reported reset time. On a long unattended run, prefer waiting for the refill over downgrading the coder, and log the downgrade as a verdict Opus can see.

### 5. [Major] A12 + Round 2 inputs #3 — a timed-out question is a dead end
- **Problem:** "becomes `blocked` if unanswered for a set time" defines a terminal state, not a default path. With long unattended runs watched from a phone, no question can be answered in minutes.
- **Failure:** A coder posts `[Q1 code-auth]` at 2am; at 2:15 it flips to blocked and the runner has no resume rule. The user sees it at 8am; six hours of the run are lost. That is exactly the "anything that waits on the user stalls the job" fact round 2 claims to confirm.
- **Alternative:** Opus answers routine questions from `.conductor/project.md` by default. Only genuinely unanswerable ones escalate, and those get a logged provisional choice the runner proceeds on after timeout.

### 6. [Major] A5 — moving conductor's rules does not remove the repo's instruction files
- **Problem:** A5 stops conductor writing `AGENTS.md` and puts its rules in `.conductor/project.md`. It does not stop the repo's own `AGENTS.md` / `CLAUDE.md` / `GEMINI.md` from loading into code workers (`findings.md:71`); workers still run in worktrees that contain them.
- **Failure:** The user points conductor at a repo whose `AGENTS.md` says "always push when done." A code worker pushes, breaking D8's "never pushed," and nothing in A5 prevents it.
- **Alternative:** Put one line in every worker start message: "only `.conductor/project.md` is authority; ignore repo instruction files." Warn at spawn when those files exist in the worktree.

### 7. [Major] A3 — "edit one file to add an agent" is false
- **Problem:** A3 says the engines file holds the fixed facts. The status mod hardcodes quota sources for agy, Claude and OpenRouter (`review/skill/herdr/conductor-status/main.js:17-55`, `87-97`), and `review/skill/setup.ps1:180` copies it on every run. A new engine is invisible there.
- **Failure:** A user adds `codex`; `engines-test.ps1` passes, but the status bar shows no quota for it. On a phone the user cannot tell a dead worker from an unmetered one.
- **Alternative:** Make the status mod read quota commands from the engines file, or drop the per-engine gauges from v2.

### 8. [Major] A4 — removing internal files removes the tiling data
- **Problem:** A4 says pane placement uses only `hc` / `herdr-app` commands, never herdr's internal files. The tiling math needs the split tree with weights, which comes from `docs.json` (`review/skill/scripts/spawn.ps1:31-36`, `165-176`). `herdr-app ls` gives pane counts, not that tree.
- **Failure:** Every worker lands in the untiled fallback (`spawn.ps1:179-185`). The selftest still passes because it feeds synthetic JSON (`spawn.ps1:45-63`), so nobody notices until tiles overlap on a phone screen.
- **Alternative:** Keep the tree read behind `platform.ps1`; prove `hc` exposes an equivalent before deleting it, and make the selftest exercise the live path.

### 9. [Major] Round 2 inputs #2 — the selftest does not test what it claims
- **Problem:** "runs under both 5.1 and 7 so 7-only syntax is caught." `spawn.ps1 -SelfTest` only exercises `Get-Rects`, `Select-Tab` and `Test-FreeModel` (lines 45–63); it never calls `platform.ps1`'s OS-specific branches.
- **Failure:** `platform.ps1` uses `$IsWindows` or `ConvertFrom-Json -AsHashtable`; 7 passes, but a 5.1 user gets "term not recognized" at first spawn — the exact bug class A4 was meant to catch.
- **Alternative:** Extend `-SelfTest` to call every `platform.ps1` helper with stub inputs under both shells, or admit 5.1 is not supported.

### 10. [Major] A13 — the counter-argument answers the wrong cost
- **Problem:** A13 answers token cost, but the reviewers objected to maintenance and cognitive cost (`findings.md:75`). The resolutions still add roughly ten scripts/modes to v1's three: scraper, platform helper, engines test, state/outcomes, integration merge, runner, question/status, migration, egm, learning.
- **Failure:** The runner dies on a 5.1 quirk mid-job; the user on a phone sees "idle"; no Opus is in the loop to diagnose, and the state file holds no raw stderr.
- **Alternative:** Cut egm and the learning loop from v2 (they need 8–10 results anyway, A9) and make the runner a thin loop over existing scripts with raw stdout/stderr in `outcomes.jsonl`.

### 11. [Nit] Round 2 inputs #3 + A1 — the egm quota threshold is arbitrary
- **Problem:** "agy above about 50%" gives no stable behavior: a long build spends its first 2.5 hours above the line and the rest below, so review depth changes mid-job for no user-visible reason.
- **Failure:** Two identical large jobs planned an hour apart get different plans; the one at 51% launches a 7-worker egm swarm, drains agy, and finishes with Zen coders.
- **Alternative:** Fix review depth once at brainstorm time from projected quota, or cap egm at a fixed small size regardless of remaining quota.

### 12. [Nit] A12 — prerequisites belong in the file Opus actually loads
- **Problem:** Round 1's first blocker was undefined tools. A12 puts the table in the README, but Opus loads `SKILL.md` every session (D15.1), and `concepts_brief.md`'s own Overview uses herdr, `hc`, agy, Zen, egm and ponytail without defining them.
- **Failure:** A fresh reader still cannot say which tools are required, and a new session's Opus never sees the README table.
- **Alternative:** Put a five-line prerequisites table at the top of `SKILL.md` and have the README link to it.

### 13. [Nit] A7 — one check cannot be scripted, one gate stalls the run
- **Problem:** "check parallel lanes don't share an interface" has no representation in `plan.md` (it lists files, not contracts) and no script. "Refuse to merge when the user has uncommitted tracked changes" is a gate in a design that promises no gates after first spawn.
- **Failure:** Two lanes change the same imported type signature in a "read-only" file; the combined check passes because no test covers the field, and the branch breaks — the original A7 scenario.
- **Alternative:** Drop the interface-check claim; require one combined check across lanes and list shared contracts in `plan.md`. Auto-stash user edits with a log instead of refusing.

Single most important change: resolve A2's fail-closed rule against the round-2 fact first — name at least one code-eligible free model for users without agy, or stop promising that those users can run code at all.
