# Research: openai/mcpfs (and related OpenAI agent file/memory guidance)

## Overview
`openai/mcpfs` exists at `https://github.com/openai/mcpfs` (Apache-2.0, Rust, early developer demo). It exposes one or more MCP servers as a read-only Linux filesystem (via FUSE 3 locally or `vhost-user` `virtio-fs` to a Linux guest VM). It solves context bloat and tool-protocol friction: instead of loading every MCP tool schema into an agent's prompt, agents browse `tools/`, `resources/`, `skills/`, and run a local `search` script using ordinary shell and file commands. Mounting processes the full catalog upfront, caches resources in memory (30s TTL / 256 entries / 16 MiB, invalidated on tool calls), and enforces strict caps (64 MiB catalog, 262,144 nodes, 64 KiB `--help` cap, 5s cancel timeout). Because tool scripts run with the backend's MCP credentials, OpenAI warns to mount only trusted MCP servers.

## Inventory
- `README.md` (`https://raw.githubusercontent.com/openai/mcpfs/main/README.md`): architecture, FUSE/virtio-fs usage, directory layout, cache/security model, ioctl ABI.
- `src/` (`main.rs`, `lib.rs`): `mcpfs` guest/CLI helper binary that encodes `--name VALUE` / JSON args and invokes mounted tools via ioctl.
- `fusefs/` (`src/fs.rs`, `src/main.rs`, `tests/mounted.py`): Linux FUSE 3 adapter for local mounts.
- `virtiofs/` (`src/fs.rs`, `src/transport.rs`, `tests/vhost_user.rs`): QEMU `vhost-user` `virtio-fs` daemon for Linux guest VMs (bounded concurrency: 8 deferred opens, 8 tool calls, 1024 open files).
- `ioctl/src/lib.rs`: Linux `APPEND` / `RUN` / `NEXT` ioctl ABI framing up to 8 MiB args and streamed JSON results.
- `vfs/src/`: core engine — `mcp.rs` (MCP discovery/calls), `tree.rs` (namespace/merging/`~value` collision rules), `cache.rs` (LRU + TTL + resource subscriptions), `catalog_budget.rs` (64 MiB discovery budget), `search.rs` (offline substring search script), `tool.sh` & `tool/help.rs` (Bash wrapper scripts with embedded `#` help + JSON fallback).
- `examples/` & `tests/mcp_server.py`: `fuse-single`, `fuse-multi`, `qemu-single`, `qemu-multi` demos and Python 3 test fixture.
- Related OpenAI guidance: Codex `AGENTS.md` (`https://developers.openai.com/codex/guides/agents-md/`, `https://agents.md/`) and OpenAI Agents SDK Sandbox `Memory()` / Sessions (`https://openai.github.io/openai-agents-python/sandbox/memory/`, `https://openai.github.io/openai-agents-python/sessions/`).

## Ideas for conductor
1. **Self-documenting CLI wrappers with embedded `--help` and JSON fallback** (`vfs/src/tool.sh`, `vfs/src/tool/help.rs` — `https://raw.githubusercontent.com/openai/mcpfs/main/vfs/src/tool.sh`)
   - *Idea:* Expose helper capabilities (roster lookup, `hc` wrappers, check runners) as plain scripts whose top comment block *is* `--help` and whose invocation accepts both `--flag value` and raw JSON stdin, with compact 1-line JSON output by default (`--pretty` optional).
   - *Fit:* **Fits well** with D1/D3/D13.6. Workers (agy, OpenCode) already know shell tools; reading a script header on demand costs zero Opus tokens and keeps worker prompts under ~8k tokens. Needs PowerShell 5.1/7 `.ps1` (or dual `.ps1`/`.sh`) instead of Bash-only.
2. **Offline catalog `search` script with embedded index** (`vfs/src/search.rs` — `https://raw.githubusercontent.com/openai/mcpfs/main/vfs/src/search.rs`)
   - *Idea:* Generate a single self-contained search command (e.g. searching task specs, model roster, or engine capabilities by substring) from an on-disk snapshot without spinning up an LLM or network call.
   - *Fit:* **Fits well** with D4/D5/D6/D13.5. A zero-token script searching `.conductor/` state or the daily model roster saves Opus context and avoids chore spawns for simple lookups.
3. **Explicit hard budgets on discovery and output size** (`vfs/src/catalog_budget.rs`, `README.md` — `https://raw.githubusercontent.com/openai/mcpfs/main/vfs/src/catalog_budget.rs`)
   - *Idea:* Enforce a byte/entry cap during roster fetch and check/verdict generation (truncating or failing fast with a clear message if exceeded), matching `mcpfs`'s 64 MiB catalog / 64 KiB `--help` caps.
   - *Fit:* **Fits well** with D3/D13.4/D13.6. Prevents a noisy tool output or bloated model-feed response from blowing up Opus's or a free worker's context window.
4. **Mount-time trust boundary & untrusted-input isolation** (`README.md` security warning — `https://github.com/openai/mcpfs#mcpfs`)
   - *Idea:* `mcpfs` warns that mounting processes catalogs immediately and tool scripts run with the mounter's credentials, so only trusted servers should be mounted.
   - *Fit:* **Reinforces D11/D13.2.** Conductor must never auto-load `AGENTS.md`/`CLAUDE.md` from untrusted repos; only `.conductor/`'s own rules file is trusted, and private code must stay off `training: true` free endpoints.
5. **Namespace prefixing on collision & read-only shared references** (`vfs/src/tree.rs`, `README.md`)
   - *Idea:* When merging multiple sources, keep unique names unprefixed and prefix only collisions (`server:name`); separate read-only shared references from per-run state.
   - *Fit:* **Partially fits** (D13.1/D13.10). Useful for multi-engine/multi-worktree artifact naming and Windows case-folded collision checks, though conductor uses git worktrees rather than a merged VFS.
6. **Codex `AGENTS.md` + Agents SDK `Memory()` split** (`https://developers.openai.com/codex/guides/agents-md/`, `https://openai.github.io/openai-agents-python/sandbox/memory/`)
   - *Idea:* OpenAI splits static repo rules (`AGENTS.md`, human-maintained, proximity-resolved) from distilled workspace memory (`memories/MEMORY.md` generated after runs to avoid repeating setup/bug-fix discoveries).
   - *Fit:* **Confirms D12/D13.1/D13.2.** Conductor already uses `AGENTS.md` for static rules and an outcome log for routing; distilling 1-line "gotchas" into a small project memory file (only after ~3 occurrences per D13.8) fits without adding framework dependencies.

## Skip
- **Linux FUSE 3 (`fusefs/`) and QEMU `vhost-user` `virtio-fs` (`virtiofs/`):** Linux-only kernel/VM interfaces; violates D1 (Windows PowerShell 5.1 + Linux inside `herdr` panes, no VM hypervisor).
- **Rust compilation & C/OpenSSL toolchain (`Cargo.toml`, `ioctl/`):** Overkill for conductor; adds a heavy build dependency when scripts + `herdr` already run natively.
- **Bash-only tool wrapper runtime (`vfs/src/tool.sh`):** Assumes `/bin/bash`; Windows workers run PowerShell 5.1/7 unless WSL/Git Bash is guaranteed.
- **In-memory resource/subscription cache (`vfs/src/cache.rs`) & 5s MCP cancel timeout:** Conductor state lives on disk (D13.5) and tasks run longer than 5s in `herdr` panes.
- **OpenAI Agents SDK Python `SQLiteSession`/`RedisSession`/`OpenAIConversationsSession` (`https://openai.github.io/openai-agents-python/sessions/`):** Python SDK runtime state for API-hosted agent loops, irrelevant to `herdr` CLI pane workers.

## Sources
- `https://github.com/openai/mcpfs`
- `https://raw.githubusercontent.com/openai/mcpfs/main/README.md`
- `https://raw.githubusercontent.com/openai/mcpfs/main/vfs/src/tool.sh`
- `https://raw.githubusercontent.com/openai/mcpfs/main/vfs/src/search.rs`
- `https://raw.githubusercontent.com/openai/mcpfs/main/vfs/src/catalog_budget.rs`
- `https://raw.githubusercontent.com/openai/mcpfs/main/vfs/src/cache.rs`
- `https://developers.openai.com/codex/guides/agents-md/`
- `https://agents.md/`
- `https://openai.github.io/openai-agents-python/sandbox/memory/`
- `https://openai.github.io/openai-agents-python/sessions/`
