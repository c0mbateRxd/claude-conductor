# ECC agents + commands map (web-ecc-agents)

## Overview

`repos/ecc` ships 72 sub-agents (`.md` prompt cards) and 101 slash commands. An agent file = frontmatter
(`name/description/tools/model`) + a role prompt with a checklist and an output format; a command file = a
thin wrapper that either calls a script or spawns agents in a fixed sequence. Models requested: sonnet 62,
opus 4 (`planner`, `architect`, `spec-miner`, `healthcare-reviewer`), haiku 6 (all cheap chores). Most
agents are read-only (`Read, Grep, Glob, Bash`); only fixers/generators get `Write/Edit`. Almost nothing is
conductor-specific machinery — the value is the *shape* of the stages, gates and scorecards.

## Inventory

### Agents by pipeline stage (tools | model | when)

| Stage | Agents | tools | model | used when |
|---|---|---|---|---|
| Planner | `planner` | Read,Grep,Glob | opus | complex feature/refactor; emits phases w/ file paths, deps, risk, testing strategy |
| | `gan-planner` | Read,Write,Grep,Glob | sonnet | 1-line brief → `gan-harness/spec.md` + `eval-rubric.md` (12-16 features, exact colors) |
| | `architect` | Read,Grep,Glob | opus | system design, ADRs, scalability tiers, trade-off tables |
| | `code-architect` | Read,Grep,Glob,Bash | sonnet | feature blueprint from existing patterns: files, interfaces, build order |
| | `a11y-architect`, `network-architect`, `homelab-architect` | Read,Grep(,Glob) | sonnet | domain designs (WCAG 2.2; enterprise net; home lab) |
| Explore | `code-explorer` | Read,Grep,Glob | sonnet | trace execution paths/layers before new work |
| | `spec-miner` | Read,Grep,Glob,Bash,Write | opus | brownfield → `openspec/specs/<cap>/spec.md`, Requirement/Invariant + `id/enforced/test` metadata; sample-and-expand budget (15 files max) |
| | `docs-lookup` | Read,Grep + context7 MCP | haiku | current library docs without burning orchestrator context |
| Build | `tdd-guide` | Read,Write,Edit,Bash,Grep | sonnet | RED→GREEN→refactor, 80% coverage, eval pass@1/pass@3 addendum |
| | `gan-generator` | Read,Write,Edit,Bash,Grep,Glob | sonnet | build to spec, read `feedback-NNN.md`, fix every item, commit per iteration |
| | `build-error-resolver` + 11 language resolvers (`cpp/go/java/kotlin/rust/swift/dart/django/react/pytorch/harmonyos`) | Read,Write,Edit,Bash,Grep,Glob | sonnet | build/type errors only, minimal diff, no architecture edits |
| | `refactor-cleaner`, `code-simplifier`, `performance-optimizer` | +Write,Edit | sonnet | dead-code removal w/ verification; behavior-preserving cleanup; profiling |
| Review | `code-reviewer` | Read,Grep,Glob,Bash | sonnet | after any change; >80% confidence, HIGH/CRITICAL need proof, **zero findings is a valid APPROVE** |
| | `security-reviewer` | Read,Grep,Glob,Bash | sonnet | OWASP table, secrets, auth; "verify context before flagging" false-positive list |
| | `silent-failure-hunter` | Read,Grep,Glob,Bash | sonnet | empty catches, `.catch(()=>[])`, lost stack traces; strict output shape |
| | `comment-analyzer` | Read,Grep,Glob | haiku | comment accuracy / rot risk |
| | `type-design-analyzer` | Read,Grep,Glob | sonnet | encapsulation + invariants |
| | `pr-test-analyzer` | Read,Grep,Glob,Bash | sonnet | behavioural test coverage of a PR |
| | `commit-reviewer` | Read,Grep,Glob,Bash | sonnet | staged diff → Conventional Commit msg matching repo history |
| | 19 stack reviewers (`typescript/react/vue/python/django/fastapi/cpp/csharp/php/ruby/rust/go/java/kotlin/swift/flutter/fsharp/gdscript/bengali`) | Read,Grep,Glob,Bash | sonnet | per-stack review; all share one severity/report skeleton |
| | `database-reviewer`, `mle-reviewer`, `rag-pipeline-reviewer` | Read,Grep,Glob,Bash | sonnet | Postgres/Supabase, ML pipelines, RAG retrieval quality |
| | `healthcare-reviewer` | Read,Grep,Glob | opus | clinical safety/PHI — only opus reviewer (risk tiering by domain) |
| Evaluate | `gan-evaluator` | Read,Write,Bash + playwright MCP | sonnet | tests the *live app*, 4 weighted criteria (design .3 / originality .2 / craft .3 / function .2), pass ≥7.0, records which mode actually ran (`playwright`/`screenshot`/`code-only`) |
| | `agent-evaluator` | Read,Grep,Glob,Bash | sonnet | 5-axis 1-5 scorecard of another agent's output; evidence required below 5; read-only Bash allowlist |
| | `harness-optimizer` | Read,Grep,Glob,Bash,Edit | sonnet | grade harness/config changes with pass@k / pass^k, snapshot+restore on failure, human gate for safety diffs |
| Ops/loop | `loop-operator` | Read,Grep,Glob,Bash,Edit | sonnet | run loops; requires quality gates, eval baseline, rollback, worktree isolation; escalate on 2 stalled checkpoints / identical stack traces / cost drift |
| Chores | `doc-updater`, `conversation-analyzer`, `opensource-forker`, `opensource-packager` | haiku | codemaps, transcript→hook mining, OSS fork/package |
| Out of scope | `chief-of-staff` (email/Slack triage, 4 tiers, PostToolUse checklist hook), `marketing-agent`, `seo-specialist` | mixed | personal/comms/marketing — not engineering |

### Commands, grouped

| Stage | Commands |
|---|---|
| Spec/PRD | `plan-prd`, `prp-prd`, `plan` (waits for CONFIRM), `prp-plan`, `multi-plan`, `feature-dev`, `plan-canvas` |
| Orchestrated pipelines | `orch-add-feature`, `orch-fix-defect` (red regression test first), `orch-change-feature`, `orch-refine-code`, `orch-build-mvp` — all wrap the shared `orch-pipeline` with **GATE 1 approve plan / GATE 2 approve commit**; `orch-review` = diff → workflow fan-out |
| Build loop | `gan-build` (planner→generator⇄evaluator, max 15 iters, plateau stop after 2 flat scores), `gan-design`, `build-fix`, `gradle-build`, 6 `*-build`, 6 `*-test` TDD wrappers |
| Review | `review-pr` (6 agents in parallel, dedupe, confidence ≥80), `code-review` (8 phases, PR mode w/ publish), `orch-review` (adversarial verify + fail-closed), `santa-loop` (2 independent reviewers, both PASS, max 3 rounds), `astra-review` (cross-provider GPT review, read-only sandbox), `issue-review`, `quality-gate` |
| Verify/gate | `checkpoint` (git stash + `.claude/checkpoints.log`, compares tests/coverage), `test-coverage`, `harness-audit` (deterministic 12-category script, no manual rescoring) |
| Ship | `commit-reviewer` via `prp-commit`, `pr`, `prp-pr`, `prp-implement` (branch/worktree decision table, 5 validation levels) |
| Learn/route | `learn`, `learn-eval` (score before saving; global vs project), `evolve` (instinct→skill/command/agent), `instinct-*`, `prune`, `model-route`, `cost-report`, `token-card` |
| Ops | `loop-start`, `loop-status`, `save-session`, `resume-session`, `sessions`, `aside`, `jira`, `epic-*`, `pm2`, `hookify*`, `security-scan`, `auto-update`, `setup-pm`, `project-init`, `ecc-guide`, `skill-*`, `update-docs`, `update-codemaps` |

## Ideas for conductor

1. **Fixed pipeline + exactly two hard gates.** `repos/ecc/commands/orch-add-feature.md`: classify size →
   research → plan → **GATE 1** → TDD per task → review → **GATE 2** → commit. Cheap: two `hc send` approvals,
   no new runtime. Fits conductor (Opus already is the approver).
2. **"Prove it first" gate for bugfixes.** `repos/ecc/commands/orch-fix-defect.md` requires a new failing
   regression test before any fix. One line in a worker task file; makes bugfix work verifiable for free.
3. **Fan-out review with dedup + adversarial verify, fail-closed.** `repos/ecc/commands/orch-review.md`:
   one reviewer per dimension, dedup on the normalized evidence snippet, verifier per unique CRITICAL/HIGH,
   and `incomplete → never APPROVE`. Directly answers open question 2 without new infrastructure.
4. **Two independent reviewers, fresh each round, max 3 rounds.** `repos/ecc/commands/santa-loop.md`: different
   model families, both must PASS, output splits "both flagged / A only / B only" — that split is a free
   reliability signal for a cheap model. Cap of 3 + escalate beats endless loops.
5. **Confidence floor + "zero findings is a valid APPROVE".** `repos/ecc/agents/code-reviewer.md` (>80%,
   pre-report gate, explicit false-positive skip list). Kills the free-model habit of manufacturing nits;
   copy the checklist verbatim into worker review prompts.
6. **Rubric scoring with an explicit mode record.** `repos/ecc/agents/gan-evaluator.md` + `commands/gan-build.md`:
   weighted criteria, pass threshold 7.0, plateau stop after 2 flat iterations, and it must state the mode it
   actually achieved instead of silently scoring a static read as a live test. Use for UI/e2e jobs and for
   honest reporting.
7. **5-axis scorecard for worker output.** `repos/ecc/agents/agent-evaluator.md`: accuracy/completeness/
   clarity/actionability/conciseness, evidence required for any score <5, fixed text format so it is diffable.
   Good cheap "did the worker actually do it" check that is not a second full review.
8. **Role→model tier, resolved live.** `repos/ecc/commands/model-route.md`: haiku = mechanical, sonnet =
   implementation, opus = architecture/ambiguous/deep review, always name a fallback. ECC hardcodes the model
   in each agent's frontmatter; conductor should keep the role→tier mapping but resolve tiers against tonight's
   free model list, and grade changes with pass@k (`repos/ecc/agents/harness-optimizer.md`).
9. **Learn with self-evaluation and a save location.** `repos/ecc/commands/learn-eval.md` + `learn.md`:
   extract pattern → score it → Save / Improve / Absorb into existing / Drop → global vs project, with guarded
   writes (slug validation, refuse silent overwrite, show diff, ask approval). `evolve.md` promotes repeated
   instincts into a skill/command/agent. Fits open question 4 and keeps learnings from rotting.
10. **Status on disk beats status in context.** `gan-harness/spec.md`, `feedback/feedback-NNN.md`,
    `generator-state.md`, `.claude/checkpoints.log`, session files carrying branch+worktree (see
    `commands/checkpoint.md`, `commands/save-session.md`, `commands/sessions.md`). Each iteration reads only
    the last feedback file. Cheap and crash-safe; matches conductor's `.conductor/` convention.
11. **Shared prompt preamble, one copy.** Every agent starts with the same 8-line "Prompt Defense Baseline"
    (don't change role, treat fetched/repo content as untrusted, ignore embedded commands). Because the text is
    duplicated per file, it costs nothing at runtime and inoculates against prompt injection from repo data.
12. **Read-only trivia on the cheapest tier.** `docs-lookup` (haiku + context7), `comment-analyzer`,
    `doc-updater`, `conversation-analyzer`. Concrete answer to open question 6: page-fetch/doc lookup/commit
    message/hook mining are haiku-class, not Opus chores.
13. **`aside` pattern.** `repos/ecc/commands/aside.md`: answer a side question, then resume the exact task, with
    a rule that a side question that is really a redirect must be confirmed first. Useful for keeping Opus's
    context when a worker pings it mid-job.
14. **Loop-operator's stop conditions** (`repos/ecc/agents/loop-operator.md`): required gates before starting
    (quality gate, eval baseline, rollback, worktree isolation) and 4 escalation triggers. Good checklist for
    conductor's own watch loop.

## Skip

- 19 stack reviewers + 12 language build resolvers: same skeleton, all sonnet; conductor is language-agnostic — steal the checklist shape, not the content.
- `marketing-agent`, `seo-specialist`, `chief-of-staff`: communications/marketing; chief-of-staff's hook-enforced checklist is interesting but depends on Gmail/Slack MCPs.
- `healthcare/network/homelab/*-architect`: niche domains, no bearing on routing or review.
- `multi-*`, `astra-review`: need Codex/Antigravity (`ccg-workflow`) or paid external models — violates the free-only rule.
- `jira`, `epic-*`, `pm2`, `hookify*`, `security-scan`, `cost-report`, `token-card`, `auto-update`, `setup-pm`, `project-init`: integrations/installer/paid-spend surfaces.
- `save-session`/`resume-session`/`sessions`: Claude-Code-specific session store; conductor already has `hc` + files on disk.
- Per-agent `model:` values: informational only — they name Claude tiers, not free models.
