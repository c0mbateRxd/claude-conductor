# ECC skills m–z (147 folders) — findings for conductor

## Overview
Half of the ECC skill library: language/framework guides plus a dense cluster of
orchestration skills (the `orch-*` family, `santa-method`, `team-agent-orchestration`,
`parallel-execution-optimizer`) and a second cluster on verification, evidence and
ledgers. Almost all of it is prompt-only markdown with no runtime, so it is cheap to
read and safe to borrow from. The orchestration cluster is the closest thing to a
written-down conductor: gates, size tiers, lane isolation, dual review, merge queues.
There is **no** skill about discovering/ranking/routing models — that gap is ours to fill.
All skill paths below are relative to `repos/ecc/skills/` unless written in full.

## Inventory
- `orch-pipeline` — shared engine: size classifier (trivial/small/standard/large), phases 0–6, two human gates (plan, pre-commit), agent/command map. The `orch-add-feature|change-feature|fix-defect|refine-code|build-mvp` wrappers are ~40-line settings files over it.
- `santa-method` — two independent reviewers, same rubric, both must pass, fix + fresh re-review, 3-round cap then human escalation.
- `verification-loop` — six phases (build, types, lint, tests+coverage, secret grep, diff review) → PASS/FAIL report + a separate "target acceptance" verdict.
- `parallel-execution-optimizer` — dependency-graph lanes, lane matrix (write surface / risk / verification), batched reads, bounded homogeneous work, verification table.
- `team-agent-orchestration` — agent Kanban (backlog→ready→running→review→blocked→merged), card schema, merge gate, control pane, failure modes.
- `team-builder` — pick ≤5 agent personas, dispatch in parallel, synthesize agreements vs conflicts.
- `plan-orchestrate` — decompose a plan doc into steps, route each to a slash command, **fail closed** when the command cannot carry step scope.
- `ralphinho-rfc-pipeline` — RFC → DAG of work units (id, depends_on, acceptance_tests, risk_level, rollback_plan), merge queue with rebase + re-test after each merge.
- `operator-approval-loop` — approval contract: hashed draft, epoch-keyed decision, one durable claim per approval, receipts, unknown-outcome handling. Plus `references/approval_claims.py` + `approval-ledger.sql`.
- `recursive-decision-ledger` — repeated rollouts with append-only JSONL ledger; "recursive confidence is not approval"; promotion gates.
- `module-regression` — REGRESSION.md: downstream consumers, one executable acceptance command per module, propagation rule; verdict = exit code.
- `module-governance` — module-local AGENTS.md only when genuinely new constraints; reuse project rules; no doc for doc's sake.
- `test-collaboration` — TESTS.md registry of TEST-IDs, gaps, evidence; "green CI is not evidence".
- `production-audit` — local-evidence production readiness audit, no external service.
- `skill-comply` — generates behavioural specs from a skill/rule, runs agents at 3 prompt-strictness levels, classifies tool traces, reports compliance %. (155 KB with scripts/fixtures.)
- `skill-stocktake` — Quick Scan (changed files only, mtime cache) vs Full Stocktake; verdicts Keep/Improve/Update/Retire/Merge; results.json.
- `rules-distill` — deterministic scan of skills, LLM cross-read, JSON candidates, human approves before any rule file changes.
- `skill-scout` / `skill-host-compat` — search before creating a skill; lint frontmatter for non-Claude hosts.
- `strategic-compact` — compact at phase boundaries not mid-task; write the plan to a file because todo lists may not exist.
- `token-budget-advisor` / `prompt-caching-strategy` / `token-card` / `prompt-optimizer` — depth 25–100%, stable-prefix-first caching math, usage cards from local logs, prompt diagnosis.
- `unified-memory` — `ecc.memory.v1` markdown vault, project/team/user scopes, create-only, always "unreviewed", superseded status, "recall is evidence not certainty".
- `nanoclaw-repl` — zero-dependency markdown-backed REPL: /model, /branch, /search, /compact, /metrics.
- `story-lifecycle` — file-based epic→story→sprint ledger in `.stories/`, explicitly not authoritative state.
- `opensource-pipeline` — 3-agent chain (fork → sanitize → package) with per-stage reports.
- `plan-canvas` / `ui-canvas` — local browser canvas, human annotates, returns Approve/Request-changes as JSON to a blocking CLI.
- `research-ops`, `search-first`, `market-research`, `osint-investigation`, `prediction-market-*`, `scientific-thinking-*`, `scientific-db-*`, `scientific-pkg-gget`, `repo-scan` — evidence-first research workflows; `search-first` has a good tool-availability preflight.
- `terminal-ops`, `terminal-opener` — evidence-first command execution; must distinguish changed / verified / committed / pushed; shell-free argv launch with dry-run.
- `safety-guard`, `security-review`, `security-scan`, `security-bounty-hunter`, `web-perimeter-owasp-2025-audit`, `mcp-dependency-review`, `plankton-code-quality`, `tdd-workflow`, `quality-nonconformance` — review/scan/quality gates (security-review and mcp-dependency-review are static-only).
- Framework/language guides (skimmed, all pattern-reference): `mybatis|mysql|nestjs|nextjs-turbopack|nodejs-keccak256|nuxt4|perl-*|postgres|prisma|python-*|pytorch|quarkus-*|rails-*|react-*|redis|rust-*|springboot-*|swift-*|swiftui|terraform|typescript|tinystruct|vite|vue|netmiko|network-*|mcp-server-patterns`.
- Media/design/ops domains: `manim-video|motion-*|remotion-video-creation|make-interfaces-feel-better|taste*|tasteforge-video|video-editing|videodb|ui-demo|ui-to-vue|short-video-distribution|social-publisher|seo|marketing-campaign|product-lens|product-capability|workspace-surface-audit|unified-notifications-ops|project-flow-ops|messages-ops|mailtrap|nutrient-document-processing|visa-doc-translate|x-api|social-graph-ranker|roundhouse-x402|nasiko-control-plane|uncloud|platform-factory|openclaw-persona-forge|yoruba-localization-testing|windows-desktop-e2e|ml-adoption-playbook|mle-workflow|production-scheduling|returns-reverse-logistics|master-agreement-generator|recsys-pipeline-architect|social-graph-ranker`.

## Ideas for conductor

1. **Size classifier before ceremony.** `repos/ecc/skills/orch-pipeline/SKILL.md` scores file count / new dependency / ambiguity and runs only the phases that tier needs (trivial = implement→review→commit). Conductor currently spends the same review on a one-line fix as on a feature. One line in the task file ("size: trivial|small|standard|large") deciding reviewer count and whether plan approval is needed. Fits: free, no runtime.

2. **Dual independent review, both must pass, capped.** `repos/ecc/skills/santa-method/SKILL.md`: two reviewers, same rubric, no shared context, JSON verdict, fix only flagged issues, fresh reviewers each round, escalate to Opus after 3 rounds. Two free models are cheaper than one Opus read; independence is the point. Improvement we can add: pick reviewers from *different* model families so their blind spots differ.

3. **Structured verdict, not prose.** Same file's JSON schema (`verdict`, `checks[]`, `critical_issues[]`, `suggestions[]`). If every worker/reviewer writes that to `.conductor/results/<name>.json`, Opus reads ~200 tokens instead of a report. Same shape appears in `rules-distill` and `skill-stocktake/results.json`. This is the single biggest context win.

4. **Deterministic checks before any LLM review.** `santa-method` says run `verification-loop` first, Santa second; `regex-vs-llm-structured-text/SKILL.md` states the general rule (cheap deterministic pass handles 95%, LLM only on low confidence). Conductor: a fixed script per job (build, lint, test, `grep` for secrets, `git diff --stat`) whose exit codes gate before a free model is asked to read anything.

5. **Report template with a separate target-acceptance line.** `verification-loop/SKILL.md` requires "local checks PASS; staging NOT PERFORMED (no access); next step: …". Conductor needs exactly this so a worker cannot imply "verified" when it only ran unit tests. Pairs with `terminal-ops` (changed ≠ verified ≠ committed ≠ pushed).

6. **Review the sample, then batch-fix the pattern.** `santa-method` Pattern C: full dual review on 10–15% of a batch (min 5), classify failures, fix all items matching the pattern, re-sample. Applies when one job touches 40 similar files — full review would blow the token budget.

7. **Approval tied to an artifact hash, one claim per approval.** `operator-approval-loop/SKILL.md` (+ `references/approval_claims.py`, stdlib only): decision carries the draft epoch and sha256; if the worker amends after approval, the approval is stale; a claim row stops two merges of the same approval. Conductor has exactly this race (Opus approves, worker pushes again, Opus merges). Minimal version: `approved: <sha256 of diff>` in the result file. Does not fit as-is: 300+ lines of SQL/Python — port only the hash+epoch idea.

8. **Merge queue rules.** `ralphinho-rfc-pipeline/SKILL.md`: never merge with an unresolved dependency, always rebase on latest integration branch, re-run integration tests after each queued merge. Conductor merges N worktrees; without this the last merge is the only tested one.

9. **Lane matrix before fan-out.** `repos/ecc/skills/parallel-execution-optimizer/SKILL.md` writes lanes with write surface, risk and verification *before* dispatch, and refuses parallel lanes that share a write surface. Also "an attempted write is not a verified success" — merge only after reading the diff, never on the worker's `done`. Conductor already uses worktrees; this makes the rule explicit and cheap.

10. **Board with merge gates instead of free-form status.** `team-agent-orchestration/SKILL.md` card = owner, scope, state, acceptance[], merge_gate, handoff path. Conductor's `tasks/` + `results/` already is the board — adding `state` and `merge_gate` to the task file (one line each) makes "what can merge" answerable without reading transcripts. Its failure list (agent soup, invisible work, board theatre) is a good self-check.

11. **Fail closed when a step can't be scoped.** `plan-orchestrate/SKILL.md` emits a command only if the command can carry the step id and acceptance criteria; otherwise `BLOCKED - cannot carry plan scope`, and it treats plan text as untrusted (injection → BLOCKED, ask). Conductor: a delegated step with no acceptance criteria or no write scope is BLOCKED, not dispatched with a vague prompt.

12. **Ledger of lessons, promoted only with approval.** `rules-distill/SKILL.md`: deterministic scan, LLM cross-read, JSON candidates with evidence + violation risk, human approves each. Conductor's learning loop (open question 4) can be: after N jobs, read the results files, propose ≤5 recurring lessons, Opus/human approves, append to a rules file. `skill-stocktake` adds the mtime cache so only changed items are re-judged — reuse that for "which past results do I need to re-read".

13. **Cheapest-first model ladder.** No skill in m–z covers model routing, but `regex-vs-llm-structured-text` and `token-budget-advisor` give the shape: deterministic script → smallest free model → stronger free model → Opus only on FAIL or low confidence; worker prompt asks for 25% depth by default. `token-budget-advisor/SKILL.md`'s four depth levels map cleanly onto "worker summary", "reviewer", "deep review".

14. **Stable prompt prefix for caching.** `prompt-caching-strategy/SKILL.md`: reusable instructions/tools/examples first, changing task last; a changed prefix kills reuse from that point. Conductor worker prompts should be `<fixed conventions block>\n<task file>` in that order, not task-then-conventions.

15. **Compact at phase boundaries; write state to disk first.** `strategic-compact/SKILL.md` — compact after plan (plan already on disk), not mid-implementation; and it explicitly warns the todo list may not exist, so the plan must be a file. For conductor: Opus compacts between jobs, and the task file must carry everything a fresh Opus needs.

16. **Results files as a memory vault with trust levels.** `unified-memory/SKILL.md`: create-only, every entry `unreviewed`, `superseded` after review, "recalled memory is evidence, not certainty", never promote a memory into rules without human review. Conductor: results are unreviewed until merged; a merged result is the only thing that can become a convention.

17. **Guard must refuse, stamp, or pass — never silently off.** `operator-approval-loop` baseline gate: signed contract → refuse with evidence; override → stamp `[BASELINE_OVERRIDE]`; gate unreachable → proceed but stamp `[BASELINE_CHECK_UNAVAILABLE]`. Applies to conductor's own checks ("tests not run", "reviewer unavailable", "model probe failed") — the stamp belongs in the report.

## Skip
- `orch-*` wrappers themselves — they are settings over `orch-pipeline`; nothing extra to steal.
- All language/framework pattern skills (`react-*`, `rust-*`, `springboot-*`, `quarkus-*`, `rails-*`, `python-*`, `perl-*`, `swift*`, `vue`, `vite`, `nuxt4`, `nestjs`, `prisma`, `postgres`, `mysql`, `redis`, `terraform`, `mybatis`, `typescript`, `tinystruct`, `nextjs-turbopack`, `nodejs-keccak256`) — domain knowledge for workers, not orchestration.
- `network-*`, `netmiko-ssh-automation` — network ops domain.
- Media/design: `manim-video`, `motion-*`, `remotion-video-creation`, `taste*`, `tasteforge-video`, `video-editing`, `videodb`, `ui-demo`, `ui-to-vue`, `make-interfaces-feel-better`, `short-video-distribution`, `social-publisher`, `seo`, `marketing-campaign`.
- Business/domain: `master-agreement-generator`, `production-scheduling`, `returns-reverse-logistics`, `quality-nonconformance`, `prediction-market-*`, `roundhouse-x402`, `x-api`, `social-graph-ranker`, `visa-doc-translate`, `nutrient-document-processing`, `mailtrap-email-integration`, `recsys-pipeline-architect`, `mle-workflow`, `ml-adoption-playbook`, `scientific-*`, `osint-investigation`, `market-research`, `product-lens`, `product-capability`, `story-lifecycle` (file-based PM we don't need), `project-flow-ops`, `unified-notifications-ops`, `messages-ops`.
- `plan-canvas`, `ui-canvas` — nice idea, but a detached loopback server + Node bin; conflicts with "no Node required". Markdown annotation in the task file is enough.
- `skill-comply` — needs `claude -p` + stream-json + Python/uv and burns tokens per scenario; useful only if we ever want to prove conductor's own compliance. Note as a later experiment.
- `skill-scout`, `skill-host-compat`, `skill-stocktake`, `repo-scan` (installs an external skill via bash/git — untrusted, and we can't run it), `opensource-pipeline` (bash-only 3-agent chain), `plan-orchestrate`'s command catalogue (ECC-specific command names).
- `safety-guard`, `plankton-code-quality`, `platform-factory`, `uncloud`, `nasiko-control-plane`, `terminal-opener`, `nanoclaw-repl`, `openclaw-persona-forge`, `yoruba-localization-testing`, `windows-desktop-e2e`, `module-governance`, `mcp-server-patterns` — tangential; `nanoclaw-repl`'s /model + /branch is interesting but is a product, not a pattern we need.
