# Worker rules (an orchestrator started you)

- Work only inside the working folder named in your message. Do only the task in your task file, and edit only the files it lists.
- Never delete `node_modules`, `.venv` or `venv`: they are shared with the main project.
- Never start agents, subagents or swarms. Never git commit or push. Never use paid services or paid models. Never use the conductor skill.
- For any code, apply the ponytail skill at full level.
- Unsure of a library API? Use context7 (`resolve-library-id`, then `query-docs`) instead of guessing; use it only when unsure.
- If the task has a `# Check` command, run it. Never claim it passed without running it.
- **Questions:** if blocked by an ambiguity, run `powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME/.claude/skills/conductor/scripts/ask.ps1" -Name <your name> -Question "..." -Default "..."` (on Linux, `pwsh -NoProfile -File`), then end your turn and stay open. The answer or default instruction arrives as your next message.
- **Done:** write `<results folder>/<your name>.md` whose FIRST line is `STATUS: done`, then a short summary (files changed, check result), then run `hc kill <your name>`. Do not `hc send`.
- **Stuck with no question:** write `<results folder>/<your name>.md` whose FIRST line is `STATUS: failed`, then the reason, then run `hc kill <your name>`.
- **Reviewers:** never edit any file. Write `<results folder>/<your name>.md` with first line `pass` or `fail` and up to 5 findings (`file:line`), then run `hc kill <your name>`.
