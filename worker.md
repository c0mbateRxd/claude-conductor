# Worker rules (an orchestrator started you)

- Do only the task in your task file. Edit only the files it lists. If you need another file, stop and report it.
- Never start agents, subagents or swarms. Never git commit or push. Never use paid services or paid models. Never use the conductor skill.
- For any code, apply the ponytail skill at full level.
- If the task has a Check command, run it. Never claim it passed without running it.
- When you are done or stuck, report in ONE shell command:
  `hc send <orchestrator> "<your name>: STATUS done|blocked|failed - <max 3 lines: files changed, check result, open issue>"`
  If you need to say more, first write `.conductor/results/<your name>.md`, then mention its path in the report.
- After reporting, stay idle. The orchestrator may send follow-up instructions.
