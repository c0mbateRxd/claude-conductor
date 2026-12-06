# ICM Architect → conductor research (worker web-icm)

## Overview

ICM ("Interpretable Context Methodology") is a skill for turning a process into a folder tree where the structure does the orchestration: numbered folders carry order, hierarchy scopes context, plain markdown carries state. Its unit is a *checked stage*: exact inputs, a short numbered process, one named check, a durable verdict file. It is deliberately single-agent and sequential — it claims one agent reading the right files replaces a multi-agent framework, and admits where that claim breaks. Everything is plain markdown + YAML + optional standard-library Python; no vendor lock, no npm. That makes most of its rules portable to conductor, whose task files, plan.md Status table and worker reports are already files-on-disk.

## Inventory

- `SKILL.md` — the method: 10 invariants, Build/Restructure modes, walk test, Guardrails ("where ICM loses"). The core source.
- `README.md` — install table for agent skills; restates two modes, three primitives, checks, walk test.
- `references/core.md` — five-layer hierarchy (L0–L4), contract format, naming, library rules, ~8k token rule. Highest-value file.
- `references/forms.md` — five forms (Pipeline, Record library, Knowledge bundle, Context map, System map), skeletons and failure modes.
- `references/system-map.md` — gated audit pipeline, live/leftover/ghost universes, change-impact index, Hits/Does not hit.
- `references/bundle-from-sources.md` — checked slices, quotes/claims/privacy rules, per-variant walk test.
- `assets/templates/stage-CONTEXT.md` — the stage contract stub (Inputs/Process/Outputs/Check) — direct analogue of a conductor task file.
- `assets/templates/CONTEXT.md` — root pipeline table; "status is whatever exists" + check.md pass rule.
- `assets/templates/entry.md` — L0 catalog: "Where things live", "Route by what just happened", one rule.
- `assets/templates/plan.md`, `concept.md`, `source.md`, `claim.md`, `bundle-schema.md`, `keep-out.txt` — knowledge-bundle note shapes and schema/privacy rules.
- `assets/templates/context-map-node.md`, `context-map-schema.md`, `object.md`, `process.md` — typed-node cards and `consumes:`/`produces:` change-impact frontmatter.
- `assets/templates/questionnaire.md` — configure the factory once; answers written to `_shared/`, never re-asked.
- `scripts/links.py` — stdlib check: every relative link/input resolves; `--graph` writes a JSONL graph.
- `scripts/quotes.py` — stdlib check: quotes match cited source; keep-out phrases fail anywhere outside raw.
- `scripts/index.py` — regenerates `_index.md` from frontmatter; never hand-edit.
- `scripts/viz.py` — draws graph JSONL to a self-contained `viz.html` (external JS libs).
- `LICENSE` — MIT; nothing actionable.

## Ideas for conductor

1. **Split task-file Context into working vs reference, and add a "Do NOT load" line.** ICM's contract names exact backticked inputs split `Working (this run)` / `Reference (every run)` then explicitly lists what an eager agent must not pull in (`references/core.md`, Contract format; `assets/templates/stage-CONTEXT.md`). Conductor's `# Context` is freeform; adding these three lines to the task template would cut worker context and hallucinated scope. Fits: it is just markdown and enforces the existing "point to paths, don't paste files" rule.

2. **Process step 1 = "if an input is missing or empty, stop and say which."** Universal first line of every ICM stage (`assets/templates/stage-CONTEXT.md` Process 1; `references/core.md` line 39). Put that one line in conductor task files; a worker blocked on a missing input then reports `blocked` with the exact path instead of guessing. Fits perfectly, no cost.

3. **One named check per task, stated as one concrete act — never a vague "review".** ICM: "Exactly one check, stated as something a person, a script or a small model does" (`references/core.md` line 50). Conductor Check is already a command; adopting the "one act" constraint would stop tasks with 2–3 fuzzy checks. Fits; reinforces SKILL step 6 "Run the Check yourself, never accept on the worker's word".

4. **Write the verdict to disk (`check.md`, first line `pass` or `fail: <why>`), not only to chat.** ICM: a non-person check writes `check.md` beside the output, and a fail stops the run (`SKILL.md` invariant 6; `assets/templates/stage-CONTEXT.md` Check). Conductor currently gets verdicts only via `hc send` (ephemeral) and Opus re-running Check. A results-side `check.md` would make review and Resume read state from disk, not from the transcript. Fits our Windows/PowerShell rule (plain text write); small change to worker.md + resume step.

5. **Derive Status from files, not hand edits.** ICM's root contract: "a stage is complete when its `output/` holds an artifact and any `check.md` there says pass. A placeholder that only keeps the empty folder in git does not count" (`assets/templates/CONTEXT.md` line 16). Conductor's plan.md Status table is manually edited on every state change (SKILL step 1). ICM suggests a cheap cross-check at Resume: results file present + check.md pass ⇒ `merged`/`review`; missing ⇒ re-spawn. Fits; turns the table into a verified cache rather than a remembered one.

6. **Explicit per-step token budget (~8,000 tokens), with L0/L1/L2 sizes.** ICM caps a step's full context (entry + contract + references + inputs) at ~8k and says "Prevent, don't compress"; catalogs L0 300–800, L1 200–500, L2 200–500, L3 500–2k tokens (`SKILL.md` invariant 7; `references/core.md` five-layer table and "Keeping steps small"; walk test line 104). Conductor has "keep context lean" but no number. Adopting "task file + its referenced files < 8k tokens" gives Opus a concrete test when splitting tasks. Fits; purely a guideline, no tooling.

7. **Factory vs product split, named and enforced.** ICM keeps stable references (`_shared/voice.md`, schemas, templates) apart from per-run outputs (`output/`, drafts) because "references constrain, inputs are worked on" (`SKILL.md` invariant 5; `references/core.md` L3 vs L4). Conductor already has this: `SKILL.md`/`reference/` = factory; `.conductor/tasks/`, `.conductor/plan.md`, `.conductor/wt/<task>/` = product. Naming the split would settle where reusable rules go (factory) vs job artifacts (worktree). Fits; also matches "method and instance live apart" (`core.md` Library rules).

8. **Run the walk test before declaring a job done.** Cold-agent checklist: orient in entry + ≤2 reads; every contract names exact inputs/job/output/check; status from disk; routing file holds no content; no fact in two places; links resolve; context under budget; every broken invariant explained (`SKILL.md` The walk test). Map it to a short end-of-job check Opus runs over `.conductor/tasks/` + plan.md, and to Resume's "compare with reality" step. Fits — it is a reading checklist, no code.

9. **"The catalog holds no books" — routing files point, never store.** ICM moves payload out of `AGENTS.md`/`CONTEXT.md` into shelves leaving a pointer (`references/core.md` Library rules; `assets/templates/entry.md`). Conductor's `SKILL.md` is already a router; the risk is pasting design-doc sections into task files. ICM backs the existing rule "point to paths and line ranges instead of pasting files" (SKILL step 1). Fits; write it as a one-line invariant.

10. **"One home per fact; a link beats a copy; generated indexes are never hand-edited."** (`references/core.md` Library rules; `scripts/index.py` writes `_index.md`). Maps to conductor's `observed.md` being git-ignored so routing updates never overwrite it (`reference/routing.md` line 66), and to task files pointing at design-doc sections. Fits; reinforces current design, no change needed except stating it.

11. **U-curve of human editing: Opus heavy at first and last, light in the middle.** ICM observes heavy human editing at direction-setting and final alignment, light in constrained middle stages (`references/forms.md` line 31). Conductor already spends Opus on brainstorm/plan and review/merge while workers run. This *justifies* the current allocation against "should Opus help mid-task?" pressure. Fits; a rationale, not a feature.

12. **Stop-after-each-slice gating with a reader before the next.** ICM's System-map and bundle pipelines: "stop after each slice; a person or a cold walk reads the output before the next slice starts" (`references/system-map.md` Audit pipeline; `references/bundle-from-sources.md` Build pipeline). Maps to conductor's dependency rule (a dependent task waits until its input is accepted) and review-before-merge. Fits; could be stated explicitly in plan.md dependencies.

13. **"If you change this: Hits / Does not hit", first-order only.** System-map object/process cards carry a change-impact index; "Does not hit names the obvious next noun that is the *wrong* one" (`references/system-map.md` Object card §5, `assets/templates/object.md`, `assets/templates/process.md`). Conductor review could ask a worker/refactor task to state what a diff hits and does not hit, giving Opus a cheap triage signal for the ~50-line review threshold. Partly fits: adds lines to reports; worth it only for risky diffs.

14. **"What points INTO the tree from outside is invisible from inside it."** ICM requires asking the owner for external consumers (configs, trackers, agents, scheduled jobs) because no in-tree file names them (`references/system-map.md` lines 88, 124). Maps to conductor's review of refactor tasks: a worker in a worktree cannot see consumers outside the repo. Add to `# Context` for refactors: "list external referrers before moving". Fits.

15. **Restructure discipline: inventory → find referrers → propose migration map → copy/verify/remove.** `SKILL.md` Restructure mode steps 1–6. Maps to conductor refactor tasks: never move in the inventory pass, get approval against referrers, migrate by copy-verify-remove leaving a link. Fits; useful as a `# Context` checklist for `code-*` refactor tasks.

16. **Windows case-folded collision warning.** ICM: on Windows/macOS renaming to `CONTEXT.md` silently overwrites an existing `context.md`, and a file inventory will not show it (`SKILL.md` line 90). Directly relevant: brief mandates Windows PowerShell 5.1. Add to conductor's merge/rename checks for task files. Fits; one line in review.

17. **"Three real stages beat seven imagined ones"; don't scaffold what has not repeated.** `SKILL.md` step 3; Guardrails ladder "chat → saved prompt/skill → folders + one agent, climb only when the rung below is repeating" (line 111). Maps to conductor's "one concern per task, ~3 files, no idle extras, fix under ~10 lines do it yourself". Fits; supports not over-spawning.

18. **Patterns require three independent occurrences.** A single complaint is a gripe; three teams landing on the same workflow is structure (`references/forms.md` line 114). Maps to learning: `observed.md` should record a tier preference after repeated evidence, not one success — consistent with routing.md's "one tier fails 2 different tasks ⇒ stop picking it". Fits.

19. **Checks can be tiny stdlib scripts, not frameworks.** `scripts/links.py` (links/inputs resolve, graph output), `scripts/quotes.py` (verbatim + keep-out enforcement, fails on negation-dropping cuts), `scripts/index.py` (regenerate index), all stdlib, run from workspace root (`SKILL.md` scripts; `references/bundle-from-sources.md` "What the tools enforce"). Conductor Checks are already `python -c`/PowerShell one-liners. A `_tools/` of reusable checks fits the no-npm rule; but note `quotes.py`/keep-out only make sense for source-quote work, not general jobs.

## Skip

- `README.md` install table and skill-folder naming — about installing the ICM skill in Codex/Gemini/Cursor, not orchestration behaviour.
- Naming conventions (`NN_kebab-name`, `@AGENTS.md`/`@./AGENTS.md` pointers, kebab vs Title Case) — workspace-identity rules with no analogue in conductor's task files.
- Context map / System map / Knowledge bundle *content schemas* (ai-level scoring, `data-<thing>.md`, citations `(key position)`, speaker/author split) — domain-specific note models, not conductor concerns.
- `scripts/viz.py` (cytoscape + marked from jsDelivr) — needs internet and a browser; violates nothing but is irrelevant to file-based review.
- `assets/templates/questionnaire.md` — one-time voice/brand config for content work; conductor needs no voice.
- "Working sessions end in artifacts" (`references/core.md` line 68) and "the workshop is the data event" — already covered by conductor's worker report + results-file rule.
- ICM's "one agent replaces a multi-agent framework" premise — note the tension: ICM explicitly says real-time multi-agent collaboration and mid-pipeline branching need framework code (Guardrails, line 113). Conductor *is* that framework, so adopt its per-step rules but not its rejection of orchestration; do not try to collapse conductor into a single agent.
