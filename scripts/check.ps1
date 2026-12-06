# check.ps1 -Name code-auth [-Repo <main repo>] [-Timeout 1500]
# Runs the task's "# Check" command in its worktree and records state/<base>/check.log, then check.json.
# Runs on the PowerShell built into Windows (5.1) and on PowerShell 7. -SelfTest checks the three outcomes.
param([string]$Name, [string]$Repo, [int]$Timeout = 1500, [switch]$SelfTest)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'platform.ps1')

# The first non-empty line under a "# Check" heading is the command.
function Get-CheckCommand {
  param([Parameter(Mandatory)][string]$TaskPath)
  if (-not (Test-Path -LiteralPath $TaskPath -PathType Leaf)) { throw "No task file: $TaskPath" }
  $heading = $false
  foreach ($line in [IO.File]::ReadAllLines($TaskPath)) {
    if (-not $heading) {
      if ($line -match '^#\s+Check\s*$') { $heading = $true }
      continue
    }
    if ($line.Trim()) { return $line.Trim() }
  }
  return $null
}

function Invoke-TaskCheck {
  param([string]$Root, [string]$Base, [string]$TaskPath, [int]$TimeoutSec)
  $dir = Join-Path (Join-Path $Root '.conductor') "state/$Base"
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $cmd = Get-CheckCommand -TaskPath $TaskPath
  if (-not $cmd) {
    Write-JsonAtomic -Path (Join-Path $dir 'check.json') -Object ([pscustomobject]@{ exit = 0; note = 'no check' })
    return 0
  }
  $wt = Join-Path (Join-Path $Root '.conductor') "wt/$Base"
  $r = Invoke-Native -Exe (Get-PwshExe) -Args @('-NoProfile', '-Command', $cmd) -Cwd $wt -TimeoutSec $TimeoutSec
  $nl = [Environment]::NewLine
  $log = "command: $cmd$nl${nl}exit: $($r.code)$nl${nl}--- stdout ---$nl$($r.out)$nl--- stderr ---$nl$($r.err)$nl"
  [IO.File]::WriteAllText((Join-Path $dir 'check.log'), $log, (New-Object Text.UTF8Encoding $false))
  # check.json comes last, so a reader never sees it before the log it describes.
  Write-JsonAtomic -Path (Join-Path $dir 'check.json') -Object ([pscustomobject]@{
    exit = $r.code; at = [DateTime]::UtcNow.ToString('o'); timeout = ($r.code -eq 124)
  })
  return $r.code
}

if ($SelfTest) {
  function Assert-True($cond, [string]$msg) { if (-not $cond) { throw "Assertion failed: $msg" } }
  $tmp = Join-Path ([IO.Path]::GetTempPath()) "conductor-check-$([guid]::NewGuid().ToString('N'))"
  try {
    $repo = Join-Path $tmp 'repo'
    $wt = Join-Path $repo '.conductor/wt/sel'
    $tasks = Join-Path $repo '.conductor/tasks'
    $state = Join-Path $repo '.conductor/state/sel'
    New-Item -ItemType Directory -Force -Path $wt, $tasks | Out-Null
    function Write-Task([string]$file, [string]$check) {
      [IO.File]::WriteAllText($file, "# Meta role=chore size=small$([Environment]::NewLine)$([Environment]::NewLine)# Check$([Environment]::NewLine)$check$([Environment]::NewLine)")
    }
    $task = Join-Path $tasks 'sel.md'
    $json = Join-Path $state 'check.json'
    $log = Join-Path $state 'check.log'

    # 1. A passing check runs in the worktree.
    Write-Task $task 'Set-Content -Path marker.txt -Value pass; Write-Output pass'
    $code = Invoke-TaskCheck -Root $repo -Base 'sel' -TaskPath $task -TimeoutSec 60
    $j = Read-Json -Path $json
    Assert-True ($code -eq 0 -and $j.exit -eq 0 -and $j.timeout -eq $false) "pass: exit $code / $($j | ConvertTo-Json -Compress)"
    Assert-True (Test-Path -LiteralPath (Join-Path $wt 'marker.txt')) 'pass: check did not run in the worktree'
    Assert-True ((Test-Path -LiteralPath $log) -and ([IO.File]::ReadAllText($log) -match 'pass')) 'pass: log missing output'

    # 2. A failing check records its exit code.
    Write-Task $task "Write-Error 'boom'; exit 3"
    $code = Invoke-TaskCheck -Root $repo -Base 'sel' -TaskPath $task -TimeoutSec 60
    $j = Read-Json -Path $json
    Assert-True ($code -eq 3 -and $j.exit -eq 3 -and $j.timeout -eq $false) "fail: exit $code / $($j | ConvertTo-Json -Compress)"
    Assert-True ([IO.File]::ReadAllText($log) -match 'exit: 3') 'fail: log missing exit code'

    # 3. A check that outlives -Timeout is killed and recorded as 124.
    Write-Task $task 'Start-Sleep -Seconds 10'
    $code = Invoke-TaskCheck -Root $repo -Base 'sel' -TaskPath $task -TimeoutSec 2
    $j = Read-Json -Path $json
    Assert-True ($code -eq 124 -and $j.exit -eq 124 -and $j.timeout -eq $true) "timeout: exit $code / $($j | ConvertTo-Json -Compress)"

    # 4. No "# Check" section: exit 0 with a note.
    Write-Task $task ''
    $code = Invoke-TaskCheck -Root $repo -Base 'sel' -TaskPath $task -TimeoutSec 60
    $j = Read-Json -Path $json
    Assert-True ($code -eq 0 -and $j.exit -eq 0 -and $j.note -eq 'no check') "no check: exit $code / $($j | ConvertTo-Json -Compress)"

    'selftest ok'
  } catch {
    Write-Host "selftest failed: $($_.Exception.Message)"
    exit 1
  } finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
  }
  exit 0
}

if (-not $Name) { throw 'Usage: check.ps1 -Name <task> [-Repo <main repo>] [-Timeout 1500]' }
$root = if ($Repo) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Repo) } else { Get-RepoRoot }
if (-not $root) { throw 'Not inside a git repo; pass -Repo.' }
$base = $Name -replace '-r\d+$', ''
$task = Join-Path (Join-Path $root '.conductor') "tasks/$Name.md"
if (-not (Test-Path -LiteralPath $task)) { throw "No task file: $task" }
exit (Invoke-TaskCheck -Root $root -Base $base -TaskPath $task -TimeoutSec $Timeout)
