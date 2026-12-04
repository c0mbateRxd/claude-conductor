# Security

## Supported versions

Only the `main` branch is supported. Fixes land there; there are no release branches.

## Report a vulnerability

Do not open a public issue. Use GitHub's **Report a vulnerability** button on the Security tab of this repository. That opens a private advisory visible only to the maintainers.

Include what you did, what happened, and the version of Windows, PowerShell and Herdr you used.

## What this project handles

**The OpenRouter key.** Optional. When you add it, it is saved to `~/.config/conductor/openrouter.key`. The file's ACL is restricted to your user with `icacls`, so other accounts on the machine cannot read it. The key is never printed and never committed. `openrouter-check.ps1` sends it only to OpenRouter's own API.

**Workers run unattended.** Workers start their tools with auto-approve on: agy and Claude workers start with `--dangerously-skip-permissions`; OpenCode workers run under your OpenCode permission settings, which by default let them edit files and run commands without asking. A worker can therefore run any command and edit any file its tool can reach without asking. Only give conductor projects you are willing to let an agent change.

**Worktrees.** In a git repo each worker edits its own git worktree under `.conductor/wt/<task>`. That isolates project files between workers. It does not isolate global config: a worker can still read and change files in your home directory, and installed dependencies (`node_modules`, `.venv`, `venv`) are shared into every worktree.

**Folder trust.** agy and Claude ask "trust this folder?" for each new folder. `spawn.ps1` answers yes automatically, but only when the prompt names the worker's own folder. It does not accept trust for any other folder.

**The status line.** Setup adds a Claude Code `statusLine` command that copies Claude Code's own usage JSON to `~/.config/conductor/claude-status.json`. That file is local, read by the Herdr status bar, and nothing else is collected or sent anywhere.
