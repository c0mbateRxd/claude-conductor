# Contributing

Thanks for helping. Keep changes small and focused.

## Report a bug

Open an issue with the bug report template. Include:

- Your Windows version (10 or 11).
- Your PowerShell version: run `$PSVersionTable.PSVersion`.
- Your Herdr version.
- The command you ran and its full output. Remove any keys or tokens first.

If a worker was involved, say which tier it ran on (for example `agy-high`, `zen-deepseek`).

## Propose a change

Send a pull request with one concern per PR. Small PRs are easier to review and safer to merge. Describe what changed and why. Use the pull request template.

## Rules

- Scripts must run on both Windows PowerShell 5.1 (the one built into Windows) and PowerShell 7.
- `spawn.ps1`, `setup.ps1`, `merge.ps1` and `openrouter-check.ps1` must stay ASCII-only. Windows PowerShell 5.1 misreads UTF-8 without a BOM.
- Never add a paid model to `spawn.ps1`'s tier table. That table is the free-only allow-list.
- Never require Node.js or PowerShell 7. Setup must work with what ships with Windows.

## Test

Both of these must print `selftest ok`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/spawn.ps1 -SelfTest
pwsh -NoProfile -File scripts/spawn.ps1 -SelfTest
```

If you change the Herdr status bar mod, also run:

```powershell
herdr-app check herdr/conductor-status
```

Update the README when behavior changes.
