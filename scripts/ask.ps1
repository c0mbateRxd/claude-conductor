# ask.ps1 - workers ask Opus a question with a default; Opus answers.
# Worker: ask.ps1 -Name <me> -Question "..." -Default "..." [-Repo <path>]
# Opus:   ask.ps1 -Answer <worker name> "<text>" [-Repo <path>]
# Never writes state/<task>.json. Runs on PowerShell 5.1 and pwsh.
[CmdletBinding(PositionalBinding = $false)]
param(
  [string]$Name,
  [string]$Question,
  [string]$Default,
  [string]$Answer,
  [Parameter(Position = 0)][string]$Text,
  [string]$Repo,
  [switch]$SelfTest
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'platform.ps1')

function Invoke-Hc([string]$Address, [string]$Text) {
  try {
    $r = Invoke-Native -Exe 'hc' -Args @('send', $Address, $Text)
    return ($r.code -eq 0)
  } catch {
    return $false  # hc failures are not fatal
  }
}

# More than 10% of the five-hour window left. A missing file or unknown shape counts as unknown: send.
function Test-OpusQuota([string]$StatusPath) {
  if (-not (Test-Path -LiteralPath $StatusPath -PathType Leaf)) { return $true }
  $s = Read-Json -Path $StatusPath
  if ($null -eq $s -or $null -eq $s.rate_limits -or $null -eq $s.rate_limits.five_hour) { return $true }
  $used = $s.rate_limits.five_hour.used_percentage
  if ($null -eq $used) { return $true }
  $n = 0.0
  if ($used -is [double] -or $used -is [int] -or $used -is [long] -or $used -is [decimal]) {
    $n = [double]$used
  } elseif (-not [double]::TryParse([string]$used, [Globalization.NumberStyles]::Float,
      [Globalization.CultureInfo]::InvariantCulture, [ref]$n)) {
    return $true
  }
  return ((100.0 - $n) -gt 10.0)
}

function Add-InboxLine([string]$StateDir, $Item) {
  $path = Join-Path $StateDir 'inbox.jsonl'
  $line = (ConvertTo-Json -InputObject $Item -Compress) + "`n"
  [IO.File]::AppendAllText($path, $line, (New-Object Text.UTF8Encoding $false))
}

function Get-TaskName([string]$Worker) { $Worker -replace '-r\d+$', '' }

function Invoke-Ask {
  param([string]$Root, [string]$Worker, [string]$Question, [string]$Default, [string]$StatusPath)
  $stateDir = Join-Path (Join-Path $Root '.conductor') 'state'
  $job = Read-Json -Path (Join-Path $stateDir 'job.json')
  if ($null -eq $job -or -not $job.opus) { throw "No job.json with opus in $stateDir; run -Plan first." }
  $task = Get-TaskName $Worker
  $at = [DateTime]::UtcNow.ToString('o')
  Write-JsonAtomic -Path (Join-Path (Join-Path $stateDir $task) 'question.json') -Object ([pscustomobject]@{
    worker = $Worker; question = $Question; default = $Default; at = $at
  })
  $sent = $false
  if (Test-OpusQuota $StatusPath) {
    $msg = '{0} asks: {1} | default: {2} | answer: ask.ps1 -Answer {0} "..."' -f $Worker, $Question, $Default
    $sent = Invoke-Hc $job.opus $msg
  }
  Add-InboxLine $stateDir ([pscustomobject]@{
    at = $at; task = $task; kind = 'question'; text = "$Question (default: $Default)"; sent = $sent
  })
}

function Invoke-Answer {
  param([string]$Root, [string]$Worker, [string]$Text)
  $stateDir = Join-Path (Join-Path $Root '.conductor') 'state'
  $task = Get-TaskName $Worker
  [void](Invoke-Hc $Worker "Answer from the orchestrator: $Text")
  Write-JsonAtomic -Path (Join-Path (Join-Path $stateDir $task) 'answer.json') -Object ([pscustomobject]@{
    text = $Text; at = [DateTime]::UtcNow.ToString('o'); timeout = $false
  })
}

if ($SelfTest) {
  function Assert-True($cond, [string]$msg) { if (-not $cond) { throw "Assertion failed: $msg" } }
  $tmp = Join-Path ([IO.Path]::GetTempPath()) "conductor-ask-$([guid]::NewGuid().ToString('N'))"
  try {
    $repo = Join-Path $tmp 'repo'
    $state = Join-Path $repo '.conductor/state'
    New-Item -ItemType Directory -Force -Path $state | Out-Null
    Write-JsonAtomic -Path (Join-Path $state 'job.json') -Object ([pscustomobject]@{
      schema = 1; opus = 't99'; branch = 'main'; tag = $null; started = '2026-01-01T00:00:00Z'
    })
    $inbox = Join-Path $state 'inbox.jsonl'
    $script:HcCalls = @()
    function Invoke-Hc([string]$Address, [string]$Text) {
      $script:HcCalls += ,([pscustomobject]@{ address = $Address; text = $Text })
      return $true
    }

    # 1. No claude-status: question.json, one inbox line, and a send to Opus.
    $noStatus = Join-Path $tmp 'no-status.json'
    Invoke-Ask -Root $repo -Worker 'code-x-r2' -Question 'Which db?' -Default 'sqlite' -StatusPath $noStatus
    $q = Read-Json -Path (Join-Path $state 'code-x/question.json')
    Assert-True ($q.worker -eq 'code-x-r2' -and $q.question -eq 'Which db?' -and $q.default -eq 'sqlite' -and $q.at) 'question.json mismatch'
    $lines = @(Get-Content -LiteralPath $inbox | Where-Object { $_.Trim() })
    Assert-True ($lines.Count -eq 1) "inbox lines: $($lines.Count)"
    $item = $lines[0] | ConvertFrom-Json
    Assert-True ($item.task -eq 'code-x' -and $item.kind -eq 'question' -and
      $item.text -eq 'Which db? (default: sqlite)' -and $item.sent -eq $true -and $item.at) 'inbox line mismatch'
    Assert-True ($script:HcCalls.Count -eq 1 -and $script:HcCalls[0].address -eq 't99' -and
      $script:HcCalls[0].text -match '^code-x-r2 asks: Which db\?') 'no-status send mismatch'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $state 'code-x.json'))) 'wrote state/code-x.json'

    # 2. Status showing 5% of the five-hour window left: no send, inbox line sent=false.
    $lowStatus = Join-Path $tmp 'low-status.json'
    Write-JsonAtomic -Path $lowStatus -Object ([pscustomobject]@{
      rate_limits = [pscustomobject]@{ five_hour = [pscustomobject]@{ used_percentage = 95 } }
    })
    Invoke-Ask -Root $repo -Worker 'code-y' -Question 'Retry?' -Default 'no' -StatusPath $lowStatus
    $lines = @(Get-Content -LiteralPath $inbox | Where-Object { $_.Trim() })
    Assert-True ($lines.Count -eq 2) "inbox lines after low status: $($lines.Count)"
    $item = $lines[1] | ConvertFrom-Json
    Assert-True ($item.sent -eq $false) 'low status should not send'
    Assert-True ($script:HcCalls.Count -eq 1) 'low status made an hc call'

    # 3. -Answer writes answer.json and sends to the worker.
    Invoke-Answer -Root $repo -Worker 'code-y' -Text 'yes'
    $a = Read-Json -Path (Join-Path $state 'code-y/answer.json')
    Assert-True ($a.text -eq 'yes' -and $a.timeout -eq $false -and $a.at) 'answer.json mismatch'
    Assert-True ($script:HcCalls.Count -eq 2 -and $script:HcCalls[1].address -eq 'code-y' -and
      $script:HcCalls[1].text -eq 'Answer from the orchestrator: yes') 'answer send mismatch'

    'selftest ok'
  } catch {
    Write-Host "selftest failed: $($_.Exception.Message)"
    exit 1
  } finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
  }
  exit 0
}

if ($Answer) {
  if (-not $Text) { throw 'Usage: ask.ps1 -Answer <worker name> "<text>" [-Repo <path>]' }
  $root = if ($Repo) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Repo) } else { Get-RepoRoot }
  if (-not $root) { throw 'Not inside a git repo; pass -Repo.' }
  Invoke-Answer -Root $root -Worker $Answer -Text $Text
  exit 0
}

if (-not $Name -or -not $Question -or $null -eq $Default) {
  throw 'Usage: ask.ps1 -Name <worker name> -Question "..." -Default "..." [-Repo <path>]'
}
$root = if ($Repo) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Repo) } else { Get-RepoRoot }
if (-not $root) { throw 'Not inside a git repo; pass -Repo.' }
Invoke-Ask -Root $root -Worker $Name -Question $Question -Default $Default -StatusPath (Join-Path (Get-ConfigDir) 'claude-status.json')
'End your turn now and stay open. The answer, or an instruction to use your default after 15 minutes, arrives as your next message.'
