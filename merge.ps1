# merge.ps1 -Name code-auth          accept: commit the worker's worktree and merge its branch into yours
# merge.ps1 -Name code-auth -Drop    reject: delete the worktree and its branch
# Run from the folder you spawned from. <task>-r2 etc. map to the same worktree as <task>.
# Runs on the PowerShell built into Windows (5.1) and on PowerShell 7.
param([Parameter(Mandatory = $true)][string]$Name, [switch]$Drop)
$ErrorActionPreference = 'Continue'  # git writes progress to stderr; exit codes are checked instead
$base = $Name -replace '-r\d+$', ''
$wt = Join-Path (Get-Location).Path ".conductor/wt/$base"
$branch = "conductor/$base"
if (-not (Test-Path $wt)) { "No worktree for $base at $wt"; exit 1 }
$top = (git rev-parse --show-toplevel).Trim()

# Remove the dependency junctions first, so neither git nor the cleanup can reach the real folders.
function Remove-Links { Get-ChildItem $wt -Force -Directory | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint } | ForEach-Object { [IO.Directory]::Delete($_.FullName) } }
try { Remove-Links } catch { "Could not remove dependency links in ${wt}: $($_.Exception.Message). Nothing changed."; exit 1 }

if (-not $Drop) {
  git -C $wt add -A
  $id = @(); if (-not (git config user.name)) { $id = '-c', 'user.name=conductor', '-c', 'user.email=conductor@localhost' }
  if (git -C $wt status --porcelain) {
    git -C $wt @id commit -q -m "$base (conductor worker)"
    if ($LASTEXITCODE -ne 0) { "Commit failed in $wt"; exit 1 }
  }
  # Decide on commits, not the working tree: a worker may have committed on its own.
  if ([int](git -C $top rev-list --count "HEAD..$branch") -gt 0) {
    git -C $top @id merge --no-ff -q -m "Merge $base" $branch 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
      git -C $top merge --abort 2>&1 | Out-Null
      "CONFLICT merging $base. Your branch is unchanged and the worktree is kept. Resolve it yourself if it's small, or drop it and re-spawn the task from the new HEAD."
      exit 1
    }
    $result = "merged $base"
  } else { $result = "no changes in $base (nothing merged)" }
} else { $result = "dropped $base" }

# The worker's finished pane keeps the folder open on Windows: close it first (accept or drop both end the task).
if (Get-Command hc -ErrorAction SilentlyContinue) { foreach ($n in @($Name, $base) | Select-Object -Unique) { hc kill $n 2>&1 | Out-Null; hc rm $n 2>&1 | Out-Null } }
# Windows can keep the folder busy for a moment after the worker exits: retry, then clean up by hand.
for ($i = 0; $i -lt 10 -and (Test-Path $wt); $i++) { git -C $top worktree remove --force $wt 2>&1 | Out-Null; if (Test-Path $wt) { Start-Sleep -Seconds 1 } }
if (Test-Path $wt) { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue; git -C $top worktree prune }
git -C $top branch -D $branch -q 2>&1 | Out-Null
if (Test-Path $wt) { "$result; worktree folder still busy, delete .conductor/wt/$base later" } else { $result }
