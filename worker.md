# Worker rules (an orchestrator started you)

- Work only inside the working folder named in your message. Do only the task in your task file, and edit only the files it lists. If you need another file, stop and report it.
- Never delete `node_modules`, `.venv` or `venv`: they're shared with the main project.
- Never start agents, subagents or swarms. Never git commit or push. Never use paid services or paid models. Never use the conductor skill.
- For any code, apply the ponytail skill at full level.
- Unsure how a library's API works? Look it up with the context7 tools (`resolve-library-id`, then `query-docs`) instead of guessing. Only when unsure: every call uses up free requests.
- If the task has a Check command, run it. Never claim it passed without running it.
- If you need to say more than 3 lines, first write `<your name>.md` in the results folder named in your message.
- When you are done or stuck, report in ONE shell command:
  `hc send <orchestrator> "<your name>: STATUS done|blocked|failed - <max 3 lines: files changed, check result, open issue; results file path if any>"`
- **After a `done` report, close yourself** with the shell command `hc kill <your name>`. It works in any shell. Your pane closes, and the orchestrator reviews your files.
- After a `blocked` or `failed` report, stay open and wait. The orchestrator may send instructions.
