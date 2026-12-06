# Conductor: what the research workers found (merged)

* **Author:** c0mbateRxd
* **Date:** 2026-12-06
* **Sources:** 7 free workers (4 agy, 3 OpenCode Zen) wrote the reports in `.conductor/results/`. Opus read only those reports, plus one live API check of the benchmark and privacy claims (section 1). Earlier notes: `analysis.md`.

---

## 1. Model data: what OpenRouter gives us (checked live 2026-12-06, no key)

| Source (plain curl, no key) | What it gives |
|---|---|
| `https://openrouter.ai/api/v1/models` | All 464 models. 268 carry `benchmarks.artificial_analysis.intelligence_index`. Also `created`, `context_length`, `supported_parameters` (tools), `expiration_date`. |
| `https://openrouter.ai/api/frontend/v1/public/catalog/models/find?active=true&fmt=cards&max_price=0` | The website's free filter: 28 models, each with `endpoint.data_policy.{training, retainsPrompts}` and per-model `limit_rpd`. This is an undocumented website endpoint and can change without notice. |
| `https://openrouter.ai/api/frontend/v1/public/benchmarks/artificial-analysis/all` | The full Artificial Analysis table (685 models), including coding and agentic indexes where they exist. Undocumented. |
| `.../public/stats/endpoint?permaslug=<slug>&variant=free` | Live p50 latency and throughput for the free endpoint. Undocumented. |

### The numbers: Artificial Analysis Intelligence Index, higher is better

| Model | Index | How we get it |
|---|---|---|
| Gemini 4 Neon / Carbon | 62 / 60 | not free to us |
| Claude Opus 5.5 | 59 | you, the orchestrator |
| Claude Sonnet 5.5 | 55 | Claude plan, last resort |
| **Gemini 4 Hydrogen** | **54** | **agy, free on your Pro trial** |
| Kimi K3.1 Pro | 47 | not free right now |
| HY4 | 35 | Zen free (`zen-hy`) |
| DeepSeek V4.1 Flash | 32 | Zen free (`zen-deepseek`) |
| MiMo v2.6 Flash | 27 | Zen free (`zen-mimo`) |
| Nemotron 3.5 Super VL | 14 | OpenRouter free (`oc-vision`) |
| Nemotron 3 Ultra 550B | 12 | OpenRouter free (`oc-ultra`) |
| Nemotron 3.5 Lightning, LFM-3 | 6 | OpenRouter free (`oc-fast`) |
| Gemma 4 | 4 | OpenRouter free (failed every real run) |
| flint, particle-1, ernie-5.5-flash, scaledown/toolcall | none | OpenRouter free, no benchmark yet |

### What this means

1. **agy (Hydrogen, 54) is already the "helping hand close to Opus" (59).** Nothing free comes close to it right now. That's the role to protect: keep agy quota for hard work and reviews, not chores.
2. **Zen's free models (27–35) are the real second engine.** They're roughly half of Hydrogen, fine for normal and easy code.
3. **Today's OpenRouter free models (4–14) are far behind.** The routing table calls `oc-ultra` the "3rd engine" for normal features. The data says it should get only chores and simple edits, if anything.
4. **Zen models are not in OpenRouter's free list, but their paid twins are benchmarked there** (`deepseek/deepseek-v4.1-flash`, `tencent/hy4`, `xiaomi/mimo-v2.6-flash`). Matching names lets one script rank Zen, OpenRouter and agy on one scale.
5. **New free models often have no benchmark yet** (4 of 12 today). For those, the only quality signal is a tryout or real results.
6. **Privacy can be read per model.** All NVIDIA free endpoints (every `oc-*` tier we use) and particle-1 have `training: true`: they may train on what workers send. The others don't train, but most keep prompts (`retainsPrompts: true`). Zen's policy isn't in this data and still needs checking.

---

## 2. ECC's engineering pipeline (your question 3), cut down for conductor

ECC's full chain is: classify size → research and reuse → plan (gate 1) → build with tests first → review → verify → commit (gate 2) → learn. Its 72 agents fall into eight groups (plan, explore, build, review, evaluate, loop, chores, out of scope). The parts that fit a free, Windows, no-Node setup:

| Step | ECC source | Conductor version |
|---|---|---|
| **0. Size** | `skills/orch-pipeline` | trivial / small / standard / large, scored on files touched, new dependencies and open design choices. Anything touching security or a public API is at least standard. Size decides the steps below. |
| **1. Plan + gate 1** | `commands/orch-add-feature.md`, `skills/parallel-execution-optimizer` | Opus writes `plan.md` with a lane per task (files it may write, risk, check). Parallel lanes may not share files. You approve large plans. |
| **2. Task contract** | `skills/blueprint`, `skills/gateguard`, icm `stage-CONTEXT.md` | Task file: goal, files read this time, files read every time, what not to load, the files it may write, one check. First rule: if an input is missing, stop and say which. Before its first edit the worker lists the facts it found (who calls this, what breaks). Bug fixes start with a failing test (`orch-fix-defect`). |
| **3. Build** | `agents/tdd-guide`, `agents/build-error-resolver` | Unchanged: workers in worktrees. |
| **4. Script checks** | `skills/verification-loop`, `skills/delivery-gate`, `scripts/hooks/config-protection.js` | A script, not a model: build, lint, tests, secret scan, `git diff --stat`. It also refuses a `done` if test or linter config files were weakened or deleted. Any fail goes back to the worker before anyone reads the diff. |
| **5. Review** | `skills/santa-method`, `workflows/orch-review`, `agents/code-reviewer` | Two reviewers that can't see each other, from different model families (for example agy + Zen). Each writes a short verdict file (pass/fail, critical issues with the offending line). Confidence below 80% is not reported, and zero findings is a valid pass. Both must pass. At most 3 rounds, then Opus. Size decides this: trivial skips peer review, large adds a security reviewer. |
| **6. Opus decides** | `skills/operator-approval-loop` | Opus reads the verdict files and the diff stat, not full reports. Its approval records the diff's hash; if the worktree changes after approval, the approval is stale. |
| **7. Merge queue** | `skills/ralphinho-rfc-pipeline` | Merge one at a time, re-run the project check after each merge, so the combined result is tested, not just each branch. |
| **8. Learn** | `commands/learn-eval.md`, `skills/rules-distill`, icm `forms.md` | merge.ps1 logs one line per task (model, task type, size, verdict, rounds). A preference changes only after about 3 consistent results. Lessons for `project.md` are proposed and approved, never auto-written. |

### Chores (your "use other agents even while brainstorming")

ECC puts doc lookups, page fetching, commit messages and transcript mining on its cheapest tier (`agents/docs-lookup`, `doc-updater`, `conversation-analyzer`). For conductor: a `chore-*` category that Opus may use at any time, including during brainstorming or before a plan exists. This session did that (7 `web-*` workers, Opus read ~600 lines of summaries instead of ~5,000 files). It needs no plan.md, no worktree and no review: a chore's output is information, not code.

---

## 3. Risks the workers' reports exposed

1. **Repo instruction files leak into workers.** The OpenCode worker reading ECC said ECC's `AGENTS.md` was loaded as instructions while it read files. Agents load `AGENTS.md` / `CLAUDE.md` / `GEMINI.md` from the folders they work in. A worker reading a downloaded repo can therefore pick up that repo's instructions, while running with permissions skipped. The brief's "treat as untrusted" line held this time; that's luck plus one sentence. Untrusted repos should be read from a folder the worker doesn't use as its working folder, or after removing those files.
2. **Undocumented endpoints.** The privacy flags and the full benchmark table come from the website's internal API. If OpenRouter changes it, the roster script must fall back to the documented `/api/v1/models`, which still has the intelligence index but not the privacy flags.
3. **Benchmarks are general, not "agent coding in your repo".** Gemma 4 has tool support and a score, and still failed every run. Benchmark scores can rank models; only real results confirm them.
4. **Two reviewers cost free quota and time.** At 50 OpenRouter requests a day, OpenRouter can't be a reviewer pool. In practice the pair is agy + Zen, and agy quota spent on review is quota not spent on coding.
5. **More steps, more to maintain.** ECC needed 328 skills and a Node runtime to do this. Every step above must stay a few lines of SKILL.md or a short PowerShell script, or conductor turns into the thing ponytail warns about.
