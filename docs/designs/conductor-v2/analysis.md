# Conductor: analysis before brainstorming

* **Author:** c0mbateRxd
* **Date:** 2026-12-06
* **Inputs read:** the conductor skill at commit 43fc096 (SKILL.md, reference/, scripts/, setup.ps1, the herdr mod), the ECC repo (affaan-m/ECC, shallow clone), the icm-architect repo (RinDig/icm-architect, full), and the live OpenRouter model list (public `/api/v1/models`, read 2026-12-06).

---

## 1. Conductor today: what is weak, what holds up

### Weak points (most important first)

1. **The model list is written into the code.** spawn.ps1 maps 11 tier names to exact model IDs (`nemotron-3-ultra-550b`, `ernie-5.5-flash-preview`, `deepseek-v4.1-flash-free` ...). routing.md repeats them. When a free model is removed, renamed or overtaken, someone has to edit both files and push, and every friend has to pull. Gemma 4 was already removed this way. This is the root of your question.
2. **Routing has no quality evidence behind it.** The task-to-tier table is opinion written on 2026-12-04. `observed.md` holds 9 rows, and all of them are smoke tests ("create a file"). Nothing records whether a model writes code that passes review. The "pick the engine with fewer live workers" rule balances load, not quality.
3. **Opus reviews everything itself.** Every diff, every Check run and every ponytail-review costs your Claude plan. Workers are free, but the review step grows with the number of workers. In a big job, Opus's own tokens are the real limit, not the free quotas.
4. **Your code goes to free providers, and nothing says so.** OpenRouter's `:free` models and Zen's free models are often free because the provider may log or train on prompts. Workers send source files. The README and SECURITY.md don't say this. For your own hobby code that may be fine. For a friend's work project it might not be.
5. **Learning is manual.** Opus is told to add a row to observed.md after each review. In practice this gets skipped, and it costs Opus tokens when it doesn't. merge.ps1 already knows the outcome of every task (accepted, dropped, re-spawned as `-r2`) and could write that row itself for free.
6. **Each task file repeats project context.** There is no shared file of project conventions (style, test command, folder rules) that every worker reads. Opus re-types context per task, which costs Opus tokens and lets tasks drift apart.
7. **No size rule beyond "under 10 lines, do it yourself".** The README has job sizes, but SKILL.md doesn't tell Opus how much ceremony (plan file, review depth, ponytail-review) each size gets.
8. **Windows + herdr only.** That's intended, but it caps who can use it: friends on macOS/Linux, or without herdr, can't.

### What holds up

- Git worktree per worker, merge.ps1 and the plan.md Status table give isolation, a review gate and resume. ECC's "team-agent-orchestration" recommends the same model (owner, scope, state, evidence, merge gate) and conductor already has it.
- Reports via `hc send` cost zero tokens while waiting. Neither reference repo has anything cheaper.
- Free-only is enforced in code (`Test-FreeModel` plus a selftest that refuses paid ids), not just stated in a prompt.
- Small tasks (about 3 files, one concern) is the same rule both repos land on.

---

## 2. ECC (affaan-m/ECC): what is worth borrowing

ECC is very large: 72 agents, 328 skills, hooks, a Rust control plane (ecc2), Node installers and an npm package. Most of it doesn't apply, and copying its size would contradict ponytail and your no-Node rule. Six ideas do apply:

| ECC idea | What it is there | What it could become in conductor |
|---|---|---|
| **Size classifier** (`orch-pipeline`, Step 0) | Scores each request trivial/small/standard/large on files touched, new dependencies and design ambiguity; takes the highest; anything touching security or a public API is at least standard. Each size runs a different set of phases. | One table in SKILL.md: size → plan file yes/no, review depth, ponytail-review yes/no, Claude allowed yes/no. |
| **Review fan-out + dedup + adversarial verify** (`workflows/orch-review`) | Several reviewers in parallel, each on one dimension; findings merged by the offending code snippet; each serious finding goes to a verifier that assumes "refuted" when unsure. Their test: 11 raw findings → 4 unique. Fails closed: a reviewer that dies means "not approved". | Free workers do the first-pass review (one `rev-*` worker per dimension). Opus reads only the deduplicated blocking list and decides. This moves most review tokens off your Claude plan. |
| **agent-eval** | Runs agents on fixed tasks in fresh worktrees, judges with a test command, records pass rate, time and consistency over repeated runs. | A tryout script: run a candidate free model on 3 fixed small coding tasks with Checks, store pass/time locally. This is the missing quality signal (weak point 2). |
| **Instincts with confidence** (`continuous-learning-v2`) | Hooks record outcomes; a background job turns them into small rules with a 0.3–0.9 confidence that rises with evidence. | Simpler: merge.ps1 appends one line per task (tier, task type, accepted / reworked / dropped). Routing prefers tiers with a higher pass rate once a few results exist. No hooks needed. |
| **Council** | For ambiguous decisions: the main model writes its own position first, then 3 fresh subagents (Skeptic, Pragmatist, Critic) get only the question, not the conversation, so they can't be anchored. | A "second opinion" role for a strong free model: before a large plan is spawned, one free worker attacks the plan. Cheap guard against Opus's own blind spots. |
| **Consent before sending data to another provider** (`council-multi-model`) | Shows exactly what will be sent to the other provider and waits for a yes. | A one-time setup question: "workers send your code to free model providers that may log it; OK?" plus a per-project opt-out file. |

Not worth borrowing: the 72-agent catalogue (conductor's workers are general and get their role from the task file), ecc2's SQLite control plane (herdr already is the control pane), npm installers, language-specific reviewer agents.

---

## 3. icm-architect (RinDig/icm-architect): what is worth borrowing

ICM's claim is that folder structure can replace orchestration code: numbered folders are the order, a `CONTEXT.md` in each folder is the contract (inputs, process, outputs, check), and status is whatever exists on disk. It is built for sequential, checked work by one agent, and it says itself that it loses for real-time multi-agent work. So it is not a replacement for conductor, but four rules transfer:

1. **Factory vs. product.** Stable reference material (conventions, schemas, the test command) lives apart from per-run output. For conductor: one `.conductor/project.md` that every worker reads, so task files carry only what is new (weak point 6).
2. **Every step ends at a check, written to disk.** A check that isn't a person writes `check.md` whose first line is `pass` or `fail: <why>`. For conductor: the worker's Check result and Opus's review verdict land in a file in the worktree, so resume and the learning log read files, not chat.
3. **A token budget per step.** "A step reads its contract, its references and its inputs: under about 8,000 tokens." For conductor: a cap on task file size plus pointed reads, which also helps weaker free models.
4. **The walk test.** An agent with no memory must be able to tell where it is and what state things are in from files alone. Conductor's resume works this way already. The walk test is a way to check it: start a fresh Opus mid-job and see if resume gets it right.

Not worth borrowing: replacing worktrees and panes with numbered folders, or turning conductor into a workspace generator.

---

## 4. The model-selection problem in detail

### What the data shows today (OpenRouter, 2026-12-06)

- 464 models in total, **12 free**, and all 12 accept tool calls.
- New free models appear every few weeks (`flint-v1.1` on 2026-12-03, `scaledown/toolcall` on 2026-12-01, `particle-1` in October).
- Your own notes show that "accepts tools" is not the same as "works as an agent": gemma-4 is listed with tool support and failed every real run.
- The API gives `created`, `context_length`, `supported_parameters`, `expiration_date` (free previews announce their end date) and `description`. **It gives no quality score.**
- Opus's knowledge stops in mid-2026, so it cannot judge a model released after that from its name.

So "how does Claude pick the best agent" splits into three questions:

1. **Discovery:** which free models exist right now and can use tools? This is answerable by a script at zero Claude tokens (OpenRouter `/models`, `opencode models opencode`).
2. **Quality:** is a new model any good at agent coding? No API answers this. The options are public benchmarks (fetched from the web, reliability varies, may not cover brand-new free models), a local tryout (measured on your machine, costs free quota), or results from real tasks (most accurate, but only after the model has been used).
3. **Assignment:** given quality per model and task type, plus live quotas, who gets this task? That's routing.md's job, but it would read a ranked list instead of fixed names.

### A shape this could take

Discussion material, not a decision:

- **Roles instead of model names.** routing.md and spawn.ps1 speak in roles (`oc-coder`, `oc-fast`, `oc-vision`, `oc-reviewer`, maybe `oc-strong` for the "Opus-like helping hand"). A local file maps each role to the current best free model on this machine.
- **A refresh script** (daily, or when spawn hits "model not found"): lists free tool-capable models, drops expired ones, marks new candidates.
- **Tryout for new candidates:** 3 fixed tasks in a temp repo, judged by their Check commands, run by script with no Opus involvement. A candidate that beats the current holder of a role takes the role.
- **Real results feed back.** merge.ps1 logs accept/rework/drop per model, so the ranking keeps learning from real work.
- **The free-only check stays in code** whatever the ranking says.

### Risks of that shape (stress test)

- **Tryouts measure toy tasks.** A model can pass 3 small tasks and fail real ones. Real-result logging corrects this, but slowly, because you run few tasks per model.
- **Free quota spent on tryouts.** At 50 OpenRouter requests a day, one tryout round could use a large part of a day's allowance.
- **Auto-switching makes behaviour harder to predict.** A worker that was reliable yesterday may be a different model today. Debugging "why did this fail" gets harder unless every spawn records the exact model ID.
- **"Similar to Opus" free models are rare and short-lived.** A free frontier-class model may exist for a few weeks as a preview, then vanish or start costing money. Design for it coming and going, not for it being there.
- **Simplest alternative:** keep a hand-curated table, but have a script tell you when it's stale. Much less code, and you stay in control. This should be weighed against the automatic version, not skipped.
