# Conductor v2: decisions from clarification (2026-12-06)

* **Author:** c0mbateRxd
* **Inputs:** `analysis.md` (analysis of the current skill and both repos), `findings.md` (merged reports from 7 research workers plus a live API check).

## Anchored hypothesis

Conductor v2 is a herdr-based orchestrator for Windows and Linux. Opus runs on a Claude plan as small as the $20 Pro plan, so it spends tokens only on brainstorming, planning, answering questions and final decisions. Agent tools described in a small engines file do the work.

At startup, a script that costs no Claude tokens builds the day's roster of free models:
- OpenRouter's free feed, with benchmarks, privacy flags and limits,
- Zen's free models, scored through their paid twins,
- agy quotas.

Routing then assigns models by role (chore, coder, strong helper/reviewer) instead of by name, and keeps code away from providers that train on prompts.

Jobs are sized, and each size runs a cut-down version of ECC's pipeline, with icm-architect's rules for files and state (D13: one shared project rules file, task contracts with one check, results and check verdicts as files, status rebuilt from disk, about 8,000 tokens per task):
1. tight task contracts,
2. script checks,
3. two independent free reviewers from different model families,
4. Opus's verdict on a diff pinned by its hash,
5. merges one at a time, with no human approval,
6. an outcome log.

Workers' questions go through Opus to the user.

## Decisions

| # | Decision | Source |
|---|---|---|
| D1 | **Platforms:** Windows and Linux, always inside herdr. One set of scripts that runs on Windows PowerShell 5.1 and `pwsh` 7; Windows-only calls (icacls, clipboard, `.exe` names, `\` paths) go behind a platform check. | user: "it should be able to run on linux, yes, but not without herdr" |
| D2 | **Bring your own agents:** each agent tool is an entry in an engines file (launch command, how to pass model and prompt, how to answer its trust prompt, how to read its quota). Adding a tool means editing that file, not the scripts. | user: "anyone can use whatever agents they want with a bit of modification" |
| D3 | **Claude plan is the scarcest resource.** Everyone running this has a paid Claude plan (Claude Code needs one), possibly only the $20 plan. Opus reads short verdict files, not reports; chores always go to free workers; Claude workers stay the last resort. | user: "the guy running this will ofc have claude premium plan (like i have the 20 usd plan)" |
| D4 | **Model roster at startup:** a script reads OpenRouter's free feed (the same data as the website's free filter, including each model's benchmarks and privacy policy), the full benchmark table, Zen's model list and agy quotas, and reports what's new, gone, or expiring. Routing uses roles, never fixed model names, so the loss of any one engine (for example agy when the Pro trial ends) only shifts roles. | user Q1 "will see when that happens", Q2 roster at init |
| D5 | **Random free models for chores; strong models saved for real work.** A chore may use any free model that passed a one-time smoke test (can it create a file and report). | user: "for random jobs it's not bad to use any random free models and save credits for actual work" |
| D6 | **Chores go to free workers at any time, including during brainstorming** (fetching pages, reading repos, listing models). No plan, worktree or review for a chore. | user: "even when claude is just brainstorming and needs to do some miscellaneous tasks ... it should use other agents" |
| D7 | **Human in the loop only for brainstorming and questions.** Workers get a `question` report type; Opus answers or relays to the user and sends the answer back. No approval for plans or merges. | user Q4; "no approval is needed before merging" |
| D8 | **Merges are automatic but reversible:** one commit per task on the current branch, never pushed by conductor. | Opus, to make D7 safe |
| D9 | **Job range:** from brainstorm-only to hackathon-scale builds to single bug fixes. Size (trivial / small / standard / large) decides which pipeline steps run. | user: "can range from just brainstorming to full scale hackathon builds or just fixing bugs" |
| D10 | **egm review runs on its own for large ideas**, with the Goldfish reviewers as free workers rather than Claude subagents. | user: "yes if that's better" |
| D11 | **Privacy:** code never goes to endpoints whose data policy says `training: true`; such models may still do chores on public data. Setup states plainly that free providers may keep prompts. A `.conductor/private` file limits a project to the user's paid plans (Claude, agy). Zen's policy still needs checking. | Opus recommendation, user said "maybe" |
| D12 | **Ambition:** "anything for the best results". Countered: added steps cost agy quota and Opus tokens, so the outcome log (model, size, verdict, rework rounds) is kept to show which steps pay off. | user Q5/Q6 |

## D13: what we take from icm-architect (RinDig/icm-architect)

ICM claims numbered folders can replace orchestration code, and its own guardrails say it loses for real-time multi-agent work, which conductor is. So we take its rules for files and state, not its folder layout. Sources: `.conductor/results/web-icm.md`, `analysis.md` section 3.

| # | ICM rule | In conductor v2 |
|---|---|---|
| D13.1 | Factory vs product: stable references apart from per-run output | One shared project rules file (style, test command, conventions); task files carry only what's new |
| D13.2 | `AGENTS.md` as the entry file most agents load by default, other names get a one-line pointer | Project rules reach any engine without per-tool code (supports D2). Only conductor's own file is trusted this way: repo instruction files from untrusted sources are the injection risk in `findings.md` section 3 |
| D13.3 | Stage contract: inputs split this-run / every-run, "do not load", process step 1 "if an input is missing, stop and say which", exactly one check | Task file template |
| D13.4 | A check that isn't a person writes `check.md`, first line `pass` or `fail: <why>` | Worker Check and reviewer verdicts are files; Opus reads those |
| D13.5 | Status lives on disk | Resume rebuilds the Status table from result and check files instead of trusting hand edits |
| D13.6 | A step's whole context stays under about 8,000 tokens | Size test when splitting tasks |
| D13.7 | Walk test: a memoryless agent orients from files alone | Acceptance test for resume |
| D13.8 | A pattern needs about three independent occurrences | Routing changes only after about 3 consistent outcome-log results |
| D13.9 | Restructure: inventory, find referrers (also outside the tree), propose a map, copy-verify-remove | Procedure for refactor/move tasks |
| D13.10 | Case-folded name collisions on Windows/macOS | merge.ps1 checks for them (matters more with Linux support) |

Not taken: numbered stage folders, generated index files, quote-checking scripts, turning conductor into a workspace generator.

## D14: what we take from Anthropic's published guidance

Source: `.conductor/results/web-anthropic-fs.md` (8 sources, URLs there). Anthropic states the same idea as ICM in general form: "the folder and file structure of an agent becomes a form of context engineering" (Building agents with the Claude Agent SDK, 2025-09-29).

| # | Anthropic rule | In conductor v2 |
|---|---|---|
| D14.1 | Workers write full output to the file system and pass back a short reference, to avoid a "game of telephone" (multi-agent research system) | Confirms D3/D13.4: `hc send` carries 3 lines plus a path; Opus reads verdict files |
| D14.2 | Scale effort to the task: simple = 1 agent, 3–10 tool calls; comparison = 2–4; complex = 10+ with split duties (same article) | The size table (D9) also sets worker count and effort per task |
| D14.3 | Long-running harness: a first-run initializer writes `init.sh`, a progress log and a feature list; later agents read progress + git log, do one feature, verify end to end, commit. "It is unacceptable to remove or edit tests." (Effective harnesses for long-running agents, 2025-11-26) | First conductor run in a project writes the shared rules file with the exact run/test commands. One task = one commit (D8). Weakening tests is a script-check failure |
| D14.4 | Keep instruction files short (under ~200 lines); put must-never-happen rules in enforcement, not prose (Claude Code best practices) | Shared rules file stays short; hard rules (free-only, no keys, protected test configs) live in scripts |
| D14.5 | "Ask what you can stop doing": harness workarounds go stale as models improve (Harness design, 2026-04-02) | The outcome log (D12) is also used to delete steps that stop paying. This is the counterweight to "anything for the best results" |
| D14.6 | Fixed content first, changing content last (cache hits) | Worker message order: worker rules, project rules, then task. Small gain for free engines, no cost |

## D15: what we take from openai/mcpfs

Source: `.conductor/results/web-openai-mcpfs.md`; repo `https://github.com/openai/mcpfs` (created 2026-12-01). It mounts MCP servers as a read-only file system so agents find tools by listing folders and reading each tool's `--help`, instead of loading every tool schema into the prompt.

| # | mcpfs idea | In conductor v2 |
|---|---|---|
| D15.1 | Tools found by browsing, each with its own `--help` (progressive disclosure for tools) | conductor's scripts get a header that doubles as `--help`; SKILL.md shrinks to the workflow and points to `scripts/<x>.ps1 -Help` for details. Opus loads SKILL.md every session, so a shorter SKILL.md saves tokens every session |
| D15.2 | Hard caps on catalog size and help output (64 MiB catalog, 64 KiB help) | The roster summary, verdict files and `hc send` reports get size caps; a script that would exceed one truncates and says so |
| D15.3 | Only mount trusted servers: tool scripts run with the user's credentials | Confirms the untrusted-repo rule (`findings.md` section 3) and D13.2 |
| D15.4 | A local search script over a snapshot, no network or model needed | A roster lookup like `roster.ps1 -Role coder` answers "which model now" without spawning a chore or reading the full roster |

Not taken: FUSE / virtio-fs mounts (Linux kernel and VM interfaces), the Rust build, bash-only wrappers.

## Hard constraints carried over

- Everything free except the user's own Claude plan (and agy while the trial lasts). Never paid OpenRouter or Zen models; the free-only check stays in code.
- No Opus subagents or forks.
- No Node/npm requirement.
- No user-level hooks without asking.
- Never put the user's email or keys in the repo.

## Open questions for the review

1. Does herdr's `hc` CLI behave the same on Linux (labels, send, trust prompts, tab placement)?
2. Zen's data policy for free models.
3. The website feed endpoints are undocumented: how does the roster script degrade when they change?
4. Two reviewers per task vs agy quota: at what size does peer review pay for itself?
5. How the engines file stays simple while covering trust-prompt handling, which today is per-tool code in spawn.ps1.
