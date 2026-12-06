# Implementation Readiness Goldfish — Mode: BRAINSTORM

Reviewing Conductor v2 (`decisions.md`) for migration, backward compatibility, and rollout/rollback safety against v1 (`review/skill/`).

---

### 1. Mid-flight v1 `.conductor/` state and `observed.md` schema breakage
- **Severity:** Blocker
- **Dimension:** Migration & Backward Compatibility
- **Compatibility Hazard:** v1 persists job state in `.conductor/plan.md` with `| task | tier | status | note |` (`review/skill/SKILL.md:25`), fixed tier names (`reference/routing.md:7-17`), and `reference/observed.md` (`routing.md:66`). v2 replaces tiers with roles (`D4`), rebuilds Status from `check.md` and verdict files (`D13.4`, `D13.5`), introduces `.conductor/project.md` (`D13.1`, `D14.3`) and an outcome log (`D12`), and changes task contracts (`D13.3`). Concrete failure scenario: a user upgrades via `setup.ps1` while a repo has active v1 worktrees (`.conductor/wt/<task>`, branch `conductor/<task>` in `scripts/spawn.ps1:83-89`) with no `check.md` files; `/conductor resume` either fails parsing missing verdict files or misclassifies finished/review v1 worktrees and forces re-spawns over existing work.
- **Migration Requirement:** Add a `.conductor/version` (or `schema_version` in `plan.md`) marker. On v2 startup/resume, if v1 state exists without a version marker, refuse silent v2 adoption: either let the user finish/drain v1 tasks in legacy mode, or run a deterministic upgrader that seeds `plan.md`/outcome-log state from existing `plan.md` rows and preserves `observed.md` until drained.

### 2. Windows-only binaries, NTFS junctions, and paths break Linux rollout
- **Severity:** Blocker
- **Dimension:** Migration & Backward Compatibility
- **Compatibility Hazard:** `D1` promises one script set running on PowerShell 5.1 and `pwsh` 7 behind platform checks. Today `SKILL.md:17-18,49,91` and `herdr/conductor-status/main.js:49` hardcode `powershell -NoProfile -ExecutionPolicy Bypass`; `scripts/spawn.ps1:96` creates NTFS junctions (`New-Item -ItemType Junction`), `scripts/merge.ps1:14` deletes `ReparsePoint`s, `spawn.ps1:77,109,143` hardcodes `git.exe`, `reference\worker.md`, and `$env:LOCALAPPDATA\herdr-core\Default\docs.json`, `scripts/openrouter-check.ps1:9-20` uses `System.Windows.Forms` + `icacls`, and `setup.ps1:15-24` edits the Windows Registry. Concrete failure scenario: on Linux, `herdr/conductor-status/main.js:49` calls `powershell` (missing) and silently swallows the error (`catch { this.or = null; }` at line 52); `spawn.ps1` fails creating junctions on Linux filesystems and loses herdr tiling because `$env:LOCALAPPDATA` is unset. Also `setup.ps1` never installs `pwsh` on Linux.
- **Migration Requirement:** Detect `pwsh` vs `powershell` in `SKILL.md` instructions and `conductor-status/main.js` (preferring `pwsh` cross-platform), add a `pwsh` preflight/install step in a Linux bootstrap, branch `Junction` vs `SymbolicLink` (and Linux symlink cleanup without deleting target contents), use `Join-Path` everywhere instead of `\`, and map `$XDG_DATA_HOME`/`$XDG_CONFIG_HOME` for `herdr-core` and `herdr-app`.

### 3. Herdr mod upgrades and `engines` file lack versioning and validation
- **Severity:** Blocker
- **Dimension:** Migration & Backward Compatibility
- **Compatibility Hazard:** `setup.ps1:155-184` patches Herdr's `conductor-pane` mod only if `conductor\.tier` is absent (`setup.ps1:158`) and copies `conductor-status` (which checks `conductor.tier` at `main.js:63`). `D2` moves launch flags, model/prompt passing, quota checks, and trust-prompt handling (`spawn.ps1:188-208`) into a user-editable `engines` file. Concrete failure scenario: an upgraded v1 user skips re-running `setup.ps1` (or `setup.ps1:158` skips patching because `conductor.tier` is already present), leaving v1 Herdr mods reading removed labels or shelling out to old `openrouter-check.ps1` output formats. Meanwhile, a hand-edited `engines` file with wrong trust-prompt keys or missing quota parser hangs workers for 5 minutes (`SKILL.md:83`) or accepts a trust dialog on the wrong path.
- **Migration Requirement:** Stamp a version header in `conductor-pane/main.js` and `conductor-status/main.js` so `setup.ps1` upgrades stale mods cleanly (backing up `layouts/conductor.json` for rollback), and keep `conductor.tier` populated or alias it during transition. Define an explicit `engines` schema with a pre-spawn validator (`-SelfTest`) and keep trust-prompt keystrokes strictly gated on `hc read` matching the worker's own worktree leaf (`spawn.ps1:189,197`).

### 4. Auto-merge without approval (`D7`/`D8`) lacks pre-merge dirty-tree and post-merge rollback guards
- **Severity:** Major
- **Dimension:** Migration & Backward Compatibility
- **Compatibility Hazard:** `D7` drops human merge approval, relying on `D8` ("one commit per task on the current branch") for reversibility, while `findings.md` section 2 step 7 re-runs the project check after each merge. Currently `scripts/merge.ps1:26-41` merges directly into `$top` without checking if `$top` has uncommitted user changes, and immediately deletes the worktree (`line 39`) and `conductor/$base` branch (`line 41`). Concrete failure scenario: Task 1 merges cleanly, Task 2 merges on top, and the combined post-merge check fails; Task 2's worktree and branch are already deleted, and if the user had unstaged WIP in `$top`, reverting `HEAD` is unsafe.
- **Migration Requirement:** Refuse `merge.ps1` if `$top` has uncommitted tracked changes (unless `--autostash` is explicit), record the pre-merge `HEAD` SHA in `.conductor/plan.md` / outcome log, and defer worktree + `conductor/$base` deletion until *after* the post-merge combined check passes, paired with a `merge.ps1 -Rollback <task>` command.

### 5. Undocumented OpenRouter feed fallback (`D4`, `D11`) creates a fail-open privacy hazard
- **Severity:** Major
- **Dimension:** Migration & Backward Compatibility
- **Compatibility Hazard:** `D4` and `D11` depend on undocumented OpenRouter frontend endpoints (`findings.md:14-16`) for `data_policy.{training, retainsPrompts}`. `findings.md:72` proposes falling back to `/api/v1/models`, which lacks privacy flags. Concrete failure scenario: OpenRouter changes or blocks the frontend endpoint; the fallback roster lacks `training` flags and either silently ships private code to `training: true` providers (`findings.md:43`) or blocks all OpenRouter workers unexpectedly.
- **Migration Requirement:** Cache the last known-good policy snapshot with a short TTL (e.g., 7 days), and fail-closed for any model with missing or unverified `training` metadata (restrict to public-data chores only, never code). Keep `Test-FreeModel` (`spawn.ps1:38`) hardcoded as the billing safety floor regardless of roster feed output.

### 6. `AGENTS.md` entry file (`D13.2`) and `-Help` script migration (`D15.1`) risk collisions
- **Severity:** Major
- **Dimension:** Migration & Backward Compatibility
- **Compatibility Hazard:** `D13.2` proposes `AGENTS.md` as the shared project rules entry file, while `findings.md:71` notes agents automatically load `AGENTS.md`/`CLAUDE.md`/`GEMINI.md` from their working directory (and untrusted repos/subfolders leak instructions). Also `D15.1` moves `SKILL.md` details into `scripts/<x>.ps1 -Help`, whereas v1 scripts (`spawn.ps1:11`, `merge.ps1:5`, `openrouter-check.ps1:5`) reject `-Help`. Concrete failure scenario: running v2 in a repo with an existing `AGENTS.md` overwrites or conflicts with user rules, or a worker inspecting a third-party subfolder executes injected instructions; and mismatched v1/v2 script installs fail `-Help` calls immediately.
- **Migration Requirement:** Store Conductor's project rules in `.conductor/project.md` (`analysis.md:52`) instead of mutating root `AGENTS.md` unless opted in; isolate untrusted clones outside the repo root (or strip their instruction files before worker access). Add `-Help` to every script from day one of v2 and gate `SKILL.md` on a matching scripts version check.

### 7. `.conductor/private` (`D11`) is wiped by `.conductor/.gitignore` (`*`) and skipped on upgrades
- **Severity:** Nit
- **Dimension:** Migration & Backward Compatibility
- **Compatibility Hazard:** `spawn.ps1:72` writes `*` into `.conductor/.gitignore`, ignoring everything in `.conductor/`, and v1 users upgrading won't re-see the `D11` free-provider privacy prompt (`analysis.md:42`) unless `setup.ps1` enforces it. Concrete failure scenario: a team marks a repo `.conductor/private`, expects git to protect collaborators from leaking code to free models, and another clone ignores the untracked file and sends code to OpenRouter/Zen.
- **Migration Requirement:** Either move the flag out of `.conductor/` (or add `!.conductor/private` if tracked) and record one-time privacy notice acknowledgment in `~/.config/conductor/consent.json`, checked on first v2 spawn rather than only during fresh `setup.ps1`.
