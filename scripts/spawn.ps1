# spawn.ps1 -Name code-auth -Tier agy-high [-Model openrouter/...:free]
# spawn.ps1 -Name code-auth -Role coder -Size standard [-Security] [-Attempt 1]
# spawn.ps1 -Review code-auth
# spawn.ps1 -Name sh-tests -Tier shell -Command "python -m pytest"
# Opus keeps its own tab to itself. The name's prefix is the worker's category and decides its tab (any number of tabs):
#   code-*                                    -> "coders" tab, max 8 panes each; then "coders 2", "coders 3", ...
#   test- / dbg- / web- / sh- / misc- / rev-* -> "support" tab, no cap
# Each pane is labelled "<name> - <tier>" by the conductor-pane header mod (see setup.ps1).
# Runs on the PowerShell built into Windows (5.1) and on PowerShell 7.
# Agent workers read .conductor/tasks/<Name>.md. spawn.ps1 -SelfTest runs pure checks.
# In a git repo each agent worker gets its own worktree .conductor/wt/<task> (branch conductor/<task>);
# <task>-r2, -r3 and rev-<task> reuse it. -Chore gets an isolated empty folder .conductor/chore/<name>/.
param(
  [string]$Name,
  [string]$Tier,
  [string]$Role,
  [string]$Size,
  [switch]$Security,
  [int]$Attempt = 1,
  [switch]$Chore,
  [string]$Review,
  [string]$Model,
  [string]$Command,
  [switch]$NoWorktree,
  [switch]$SelfTest
)
$ErrorActionPreference = 'Stop'
$runSelfTest = [bool]$SelfTest  # roster.ps1 also declares -SelfTest and resets caller's variable on dot-source
. (Join-Path $PSScriptRoot 'platform.ps1')
. (Join-Path $PSScriptRoot 'roster.ps1')
[Console]::OutputEncoding = [Text.Encoding]::UTF8  # herdr-app / hc print UTF-8
$CoderCap = 8

# Tiling: each new pane splits the biggest pane in its tab (never Opus's) along its longer side.
function Get-Rects($n, [double]$x, [double]$y, [double]$w, [double]$h) {
  if ($n.type -eq 'block') { return [pscustomobject]@{ id = $n.id; w = $w; h = $h } }
  $kids = @($n.children)
  $ws = @($kids | ForEach-Object { $_.size.weight })
  $given = @($ws | Where-Object { $null -ne $_ })
  $fill = if ($given.Count -eq 0) { 1.0 } else { [math]::Max(0.05, (1 - ($given | Measure-Object -Sum).Sum) / [math]::Max(1, $kids.Count - $given.Count)) }
  $ws = @($ws | ForEach-Object { if ($null -eq $_) { $fill } else { [double]$_ } })
  $sum = ($ws | Measure-Object -Sum).Sum
  for ($i = 0; $i -lt $kids.Count; $i++) {
    $f = $ws[$i] / $sum
    if ($n.type -eq 'row') { Get-Rects $kids[$i] $x $y ($w * $f) $h; $x += $w * $f }
    else { Get-Rects $kids[$i] $x $y $w ($h * $f); $y += $h * $f }
  }
}
function Get-Placement($root, $myPane, [double]$aspect) {
  $c = @(Get-Rects $root 0 0 $aspect 1 | Where-Object id -ne $myPane)
  if (-not $c) { return @{ pane = $myPane; dir = 'right' } }
  $t = $c[0]; foreach ($x in $c) { if ($x.w * $x.h -gt $t.w * $t.h + 1e-9) { $t = $x } }  # first largest; ties keep tree order
  @{ pane = $t.id; dir = $(if ($t.w -ge $t.h) { 'right' } else { 'down' }) }
}
# Free = OpenRouter ':free' ids, or OpenCode's built-in (Zen) ids ending in '-free'. Never loosen this.
function Test-FreeModel($m) { $m -match '^openrouter/[^~\s]+:free$' -or $m -match '^opencode/[a-z0-9.-]+-free$' }
# Which tab gets the worker, given pane counts per tab name.
function Select-Tab([string]$name, $count) {
  if ($name -notlike 'code-*') { return 'support' }
  for ($i = 1; ; $i++) { $t = if ($i -eq 1) { 'coders' } else { "coders $i" }; if ([int]$count[$t] -lt $CoderCap) { return $t } }
}

function Write-TextAtomic([string]$Path, [string]$Content) {
  $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
  $dir = Split-Path -Parent $full
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $tmp = "$full.tmp.$([guid]::NewGuid().ToString('N'))"
  $utf8 = New-Object Text.UTF8Encoding $false
  try {
    [IO.File]::WriteAllText($tmp, $Content, $utf8)
    if (Test-Path -LiteralPath $full) { [IO.File]::Replace($tmp, $full, [NullString]::Value) }
    else { [IO.File]::Move($tmp, $full) }
  } catch {
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    throw
  }
}

# Task names fit <= 22 chars so derived names (rev-, sh-chk-, sh-mrg-, -r2) stay within herdr's 32-char cap.
function Test-WorkerName([string]$WorkerName) {
  if ($WorkerName -cnotmatch '^(code|test|dbg|web|sh|misc|rev)-[a-z0-9_-]+$' -or $WorkerName.Length -gt 32) { return $false }
  if ($WorkerName -cnotmatch '^(rev|sh)-' -and $WorkerName -cnotmatch '-r\d+$' -and $WorkerName.Length -gt 22) { return $false }
  $true
}

function Get-TierEntry([string]$TierName, [string]$OcModel) {
  if ($TierName -eq 'oc') { return [pscustomobject]@{ tier = 'oc'; engine = 'opencode'; model = $OcModel } }
  if ($TierName -eq 'shell') { return [pscustomobject]@{ tier = 'shell'; engine = 'shell'; model = $null } }
  $entry = (Get-RosterData).tiers | Where-Object { $_.tier -eq $TierName } | Select-Object -First 1
  if (-not $entry) { throw "Unknown tier '$TierName'. See reference/routing.md." }
  $entry
}

function Get-WorkerArgv($Entry, [string]$Msg, [string]$Command) {
  switch ($Entry.engine) {
    'agy'      { return 'agy', '--model', $Entry.model, '--dangerously-skip-permissions', '-i', $Msg }
    'claude'   { return 'claude', '--mcp-config', (Join-Path $PSScriptRoot 'worker-mcp.json'), '--model', $Entry.model, '--dangerously-skip-permissions', $Msg }  # Context7 for this worker only
    'opencode' {
      if (-not (Test-FreeModel $Entry.model)) { throw "Refused, not a free model: $($Entry.model)" }
      return 'opencode', 'mini', '-m', $Entry.model, '--prompt', $Msg
    }
    'shell'    {
      if (-not $Command) { throw '-Tier shell needs -Command' }
      return (Get-PwshExe), '-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Command))  # encoded: quotes survive; pane closes when it ends
    }
    default    { throw "Unknown engine '$($Entry.engine)' for tier '$($Entry.tier)'." }
  }
}

function Select-ReviewTier {
  param(
    [Parameter(Mandatory)][string]$Task,
    [Parameter(Mandatory)][string]$Repo,
    [string]$SizeOverride,
    [switch]$SecurityOverride,
    [string]$UsageText
  )
  $state = Read-Json -Path (Join-Path (Join-Path $Repo '.conductor') "state/$Task.json")
  $coderTier = if ($state -and $state.tier) { [string]$state.tier } else { 'agy-high' }
  $revSize = if ($SizeOverride) { $SizeOverride } elseif ($state -and $state.size) { [string]$state.size } else { 'standard' }
  $revSec = [bool]$SecurityOverride -or [bool]($state -and $state.security)

  $roster = Get-RosterData
  $byTier = @{}
  foreach ($t in $roster.tiers) { $byTier[$t.tier] = $t }
  $coderEntry = $byTier[$coderTier]
  $coderEngine = if ($coderEntry) { [string]$coderEntry.engine } else { 'agy' }

  $quotaArgs = @{ Repo = $Repo }
  if ($PSBoundParameters.ContainsKey('UsageText')) { $quotaArgs.UsageText = $UsageText }

  if ($revSize -eq 'large' -or $revSec) {
    $agyOrder = @('agy-low', 'agy-medium', 'agy-high', 'agy-xhigh')
    $minIdx = [Array]::IndexOf($agyOrder, $coderTier)
    if ($minIdx -lt 0) { $minIdx = [Array]::IndexOf($agyOrder, 'agy-high') }
    $quota = Get-AgyQuota @quotaArgs
    if ($null -eq $quota) { throw 'No agy tier eligible for large/security review (agy_missing).' }
    $weeklyOut = ($null -ne $quota.weekly -and [int]$quota.weekly -le 0)
    if ([int]$quota.five -le 0 -or $weeklyOut) {
      throw "No agy tier eligible for large/security review (quota until $($quota.five_reset))."
    }
    for ($i = $minIdx; $i -lt $agyOrder.Count; $i++) {
      if (-not (Test-Breaker -Tier $agyOrder[$i])) { return $agyOrder[$i] }
    }
    throw 'No agy tier eligible for large/security review (quota).'
  }

  $selArgs = @{ Role = 'coder'; Size = $revSize; Repo = $Repo }
  if ($PSBoundParameters.ContainsKey('UsageText')) { $selArgs.UsageText = $UsageText }
  $sel = Select-Tier @selArgs
  if (-not $sel.tier) {
    if ($sel.reason -in @('privacy', 'consent')) {
      throw 'No free model may receive code: run setup and allow Zen, or install agy.'
    }
    $untilInfo = if ($sel.until) { " (until $($sel.until))" } else { '' }
    throw "No tier eligible for review ($($sel.reason))$untilInfo"
  }

  $selEntry = $byTier[$sel.tier]
  if ($selEntry -and $selEntry.privacy -in @('unknown', 'trains')) {
    throw 'No tier eligible for review (privacy)'
  }
  if ($selEntry -and $selEntry.engine -ne $coderEngine) { return $sel.tier }

  $route = $roster.routes | Where-Object {
    $rSec = [bool]($_.PSObject.Properties['security'] -and $_.security)
    $_.role -eq 'coder' -and $_.size -eq $revSize -and $_.attempt -eq 1 -and -not $rSec
  } | Select-Object -First 1
  $candidates = @()
  if ($route) { $candidates += @($route.tiers) }
  foreach ($t in $roster.tiers) {
    if ($t.code_ok -and ($t.roles -contains 'coder') -and ($t.engine -in @('agy', 'opencode')) -and ($candidates -notcontains $t.tier)) {
      $candidates += $t.tier
    }
  }

  $agyChecked = $false
  $agyOk = $false
  foreach ($cand in $candidates) {
    $ce = $byTier[$cand]
    if (-not $ce -or $ce.engine -eq $coderEngine) { continue }
    if ($ce.privacy -in @('unknown', 'trains')) { continue }
    if (-not (Test-CodeAllowed -Tier $cand -Repo $Repo)) { continue }
    if (Test-Breaker -Tier $cand) { continue }
    if ($ce.engine -eq 'agy') {
      if (-not $agyChecked) {
        $q = Get-AgyQuota @quotaArgs
        $agyOk = ($null -ne $q -and [int]$q.five -gt 0 -and ($null -eq $q.weekly -or [int]$q.weekly -gt 0))
        $agyChecked = $true
      }
      if (-not $agyOk) { continue }
    }
    return $cand
  }

  if ($coderEngine -eq 'opencode') {
    foreach ($cand in $candidates) {
      $ce = $byTier[$cand]
      if (-not $ce -or $ce.engine -ne 'opencode' -or $cand -eq $coderTier) { continue }
      if ($ce.privacy -in @('unknown', 'trains')) { continue }
      if ((Test-CodeAllowed -Tier $cand -Repo $Repo) -and -not (Test-Breaker -Tier $cand)) { return $cand }
    }
  }
  $sel.tier
}

function Resolve-SpawnTier {
  param(
    [string]$Tier,
    [string]$Role,
    [string]$Size,
    [switch]$Security,
    [int]$Attempt = 1,
    [switch]$Chore,
    [string]$Review,
    [string]$Model,
    [string]$Repo,
    [string]$UsageText
  )
  $isChore = [bool]$Chore -or ($Role -eq 'chore')
  if (-not $Tier) {
    if ($Review) {
      $revArgs = @{ Task = $Review; Repo = $Repo }
      if ($Size) { $revArgs.SizeOverride = $Size }
      if ($Security) { $revArgs.SecurityOverride = $true }
      if ($PSBoundParameters.ContainsKey('UsageText')) { $revArgs.UsageText = $UsageText }
      $Tier = Select-ReviewTier @revArgs
    } else {
      if ($isChore -and -not $Role) { $Role = 'chore' }
      if ($Role -eq 'chore' -and -not $Size) { $Size = 'small' }
      if (-not $Role -or -not $Size) {
        throw 'Usage: spawn.ps1 -Name code-auth (-Tier agy-high | -Role coder -Size standard) | -Review code-auth | -Name sh-x -Tier shell -Command "..."'
      }
      $selArgs = @{ Role = $Role; Size = $Size; Security = $Security; Attempt = $Attempt; Repo = $Repo }
      if ($PSBoundParameters.ContainsKey('UsageText')) { $selArgs.UsageText = $UsageText }
      $sel = Select-Tier @selArgs
      if (-not $sel.tier) {
        if ($sel.reason -in @('privacy', 'consent')) {
          throw 'No free model may receive code: run setup and allow Zen, or install agy.'
        }
        $untilInfo = if ($sel.until) { " (until $($sel.until))" } else { '' }
        throw "No tier eligible for role=$Role size=$Size ($($sel.reason))$untilInfo"
      }
      $Tier = $sel.tier
    }
  }
  $entry = Get-TierEntry -TierName $Tier -OcModel $Model
  if ($entry.engine -ne 'shell' -and -not $isChore -and -not $Review) {
    if (-not (Test-CodeAllowed -Tier $Tier -Repo $Repo)) {
      throw "Refused: tier '$Tier' is not allowed for non-chore code in this repo."
    }
  }
  $entry
}

function Build-ReviewTaskText([string]$TaskName, [string]$TaskPath, [string]$DiffRange, [string]$VerdictPath) {
  @(
    '# Goal'
    "Review task $TaskName (diff range $DiffRange) against its task file and report pass or fail."
    ''
    '# Context'
    "- Task file: $TaskPath"
    "- Diff range: git diff $DiffRange"
    '- Do not edit any file.'
    ''
    '# Output'
    "Write your verdict to $VerdictPath."
    'First line must be pass or fail, then up to 5 findings with file:line.'
  ) -join "`n"
}

function Ensure-GitExclude([string]$TopDir) {
  $commonRes = Invoke-Native -Exe 'git' -Args @('rev-parse', '--path-format=absolute', '--git-common-dir') -Cwd $TopDir
  if ($commonRes.code -ne 0 -or [string]::IsNullOrWhiteSpace($commonRes.out)) { return }
  $exclude = Join-Path $commonRes.out.Trim() 'info/exclude'
  # Local-only ignores (never committed): conductor's own files and Python bytecode stay out of worker commits.
  if (-not ((Test-Path -LiteralPath $exclude) -and (Select-String -Path $exclude -SimpleMatch '.conductor/' -Quiet))) {
    New-Item -ItemType Directory -Force (Split-Path -Parent $exclude) | Out-Null
    Add-Content -LiteralPath $exclude -Value '.conductor/', '__pycache__/', '*.pyc'
  }
}

function Invoke-RepoMigration([string]$RepoDir) {
  $condDir = Join-Path $RepoDir '.conductor'
  $verFile = Join-Path $condDir 'version'
  if (Test-Path -LiteralPath $verFile) { return }

  $gitRoot = Get-RepoRoot -Path $RepoDir
  if ($gitRoot) { Ensure-GitExclude -TopDir $gitRoot }

  $giFile = Join-Path $condDir '.gitignore'
  if (Test-Path -LiteralPath $giFile -PathType Leaf) {
    if (([IO.File]::ReadAllText($giFile)) -match '^\*(\r?\n)?$') {
      Remove-Item -LiteralPath $giFile -Force
    }
  }

  $wtDir = Join-Path $condDir 'wt'
  if (Test-Path -LiteralPath $wtDir -PathType Container) {
    $stateDir = Join-Path $condDir 'state'
    $inboxPath = Join-Path $stateDir 'inbox.jsonl'
    $utf8 = New-Object Text.UTF8Encoding $false
    foreach ($d in (Get-ChildItem -LiteralPath $wtDir -Directory)) {
      if ($d.Name -eq '_integration') { continue }
      $taskState = Join-Path $stateDir "$($d.Name).json"
      if (-not (Test-Path -LiteralPath $taskState)) {
        if (-not (Test-Path -LiteralPath $stateDir)) { New-Item -ItemType Directory -Force -Path $stateDir | Out-Null }
        $item = [ordered]@{
          at   = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
          task = $d.Name
          kind = 'v1-worktree'
          text = "finish with v1 merge.ps1 -Name $($d.Name) or drop it"
          sent = $false
        }
        [IO.File]::AppendAllText($inboxPath, ((ConvertTo-Json -InputObject $item -Compress -Depth 5) + "`n"), $utf8)
      }
    }
  }

  Write-TextAtomic -Path $verFile -Content '2'
}

if ($runSelfTest) {
  function Assert-True($cond, [string]$msg) { if (-not $cond) { throw "Assertion failed: $msg" } }
  $tree = '{"type":"row","children":[{"type":"block","id":"me","size":{"weight":0.5}},{"type":"column","size":{"weight":0.5},"children":[{"type":"block","id":"a"},{"type":"block","id":"b"}]}]}' | ConvertFrom-Json
  $solo = '{"type":"row","children":[{"type":"block","id":"me"}]}' | ConvertFrom-Json
  $one = '{"type":"row","children":[{"type":"block","id":"me","size":{"weight":0.5}},{"type":"block","id":"a","size":{"weight":0.5}}]}' | ConvertFrom-Json
  $p = Get-Placement $solo 'me' 1.6; if ("$($p.pane) $($p.dir)" -ne 'me right') { throw "solo: $($p.pane) $($p.dir)" }
  $p = Get-Placement $one 'me' 1.6; if ("$($p.pane) $($p.dir)" -ne 'a down') { throw "one: $($p.pane) $($p.dir)" }
  $p = Get-Placement $tree 'me' 1.6; if ("$($p.pane) $($p.dir)" -ne 'a right') { throw "two: $($p.pane) $($p.dir)" }
  $p = Get-Placement $one '' 1.6; if ("$($p.pane) $($p.dir)" -ne 'me down') { throw "no-exclude: $($p.pane) $($p.dir)" }
  if ((Select-Tab 'code-a' @{}) -ne 'coders') { throw 'first coder -> coders' }
  if ((Select-Tab 'code-a' @{ coders = 3 }) -ne 'coders') { throw 'code -> coders' }
  if ((Select-Tab 'code-a' @{ coders = 8 }) -ne 'coders 2') { throw 'coders full -> coders 2' }
  if ((Select-Tab 'code-a' @{ coders = 8; 'coders 2' = 8 }) -ne 'coders 3') { throw '-> coders 3' }
  if ((Select-Tab 'code-a' @{ coders = 5; 'coders 2' = 8 }) -ne 'coders') { throw 'reuse freed coders slot' }
  if ((Select-Tab 'dbg-a' @{ support = 40 }) -ne 'support') { throw 'support uncapped' }
  if ((Select-Tab 'web-a' @{ coders = 8 }) -ne 'support') { throw 'non-code never in coders' }
  if ((Select-Tab 'rev-code-a' @{ coders = 8 }) -ne 'support') { throw 'rev always in support' }
  foreach ($m in 'openrouter/nvidia/nemotron-3.5-lightning:free', 'opencode/deepseek-v4.1-flash-free') { if (-not (Test-FreeModel $m)) { throw "free refused: $m" } }
  foreach ($m in 'openrouter/anthropic/claude-opus', 'openrouter/~x:free', 'opencode/big-pickle', 'opencode/gpt-5', 'anthropic/x-free') { if (Test-FreeModel $m) { throw "paid allowed: $m" } }

  # Name length & category rules
  foreach ($okName in @(
    ('code-' + ('a' * 17)),
    ('test-' + ('a' * 17)),
    ('dbg-' + ('a' * 18)),
    ('web-' + ('a' * 18)),
    ('misc-' + ('a' * 17)),
    ('code-' + ('a' * 17) + '-r2'),
    ('rev-code-' + ('a' * 17)),
    ('sh-chk-code-' + ('a' * 17)),
    ('sh-mrg-code-' + ('a' * 17))
  )) {
    Assert-True (Test-WorkerName $okName) "valid name rejected: $okName"
  }
  foreach ($badName in @(
    ('code-' + ('a' * 18)),
    ('test-' + ('a' * 18)),
    ('dbg-' + ('a' * 19)),
    ('web-' + ('a' * 19)),
    ('misc-' + ('a' * 18)),
    ('rev-' + ('a' * 29)),
    'foo-bar',
    'code-Auth',
    'rev-'
  )) {
    Assert-True (-not (Test-WorkerName $badName)) "invalid name accepted: $badName"
  }

  # Model lookup from roster.json + engine switch argv for 3 tiers (agy, claude, opencode)
  $eAgy = Get-TierEntry -TierName 'agy-high'
  $aAgy = Get-WorkerArgv -Entry $eAgy -Msg 'hi'
  Assert-True ($eAgy.engine -eq 'agy' -and $eAgy.model -eq 'gemini-4-hydrogen-high' -and $aAgy[0] -eq 'agy' -and $aAgy[2] -eq 'gemini-4-hydrogen-high') 'agy-high lookup/argv mismatch'

  $eClaude = Get-TierEntry -TierName 'claude-sonnet'
  $aClaude = Get-WorkerArgv -Entry $eClaude -Msg 'hi'
  Assert-True ($eClaude.engine -eq 'claude' -and $eClaude.model -eq 'sonnet' -and $aClaude[0] -eq 'claude' -and $aClaude[4] -eq 'sonnet') 'claude-sonnet lookup/argv mismatch'

  $eZen = Get-TierEntry -TierName 'zen-deepseek'
  $aZen = Get-WorkerArgv -Entry $eZen -Msg 'hi'
  Assert-True ($eZen.engine -eq 'opencode' -and $eZen.model -eq 'opencode/deepseek-v4.1-flash-free' -and $aZen[0] -eq 'opencode' -and $aZen[3] -eq 'opencode/deepseek-v4.1-flash-free') 'zen-deepseek lookup/argv mismatch'

  $aOc = Get-WorkerArgv -Entry (Get-TierEntry -TierName 'oc' -OcModel 'openrouter/nvidia/nemotron-3.5-lightning:free') -Msg 'hi'
  Assert-True ($aOc[0] -eq 'opencode' -and $aOc[3] -eq 'openrouter/nvidia/nemotron-3.5-lightning:free') 'oc free lookup/argv mismatch'
  $threw = $false
  try { Get-WorkerArgv -Entry (Get-TierEntry -TierName 'oc' -OcModel 'openrouter/paid/model') -Msg 'hi' | Out-Null } catch { $threw = $true }
  Assert-True $threw 'oc paid model must throw'
  $aShell = Get-WorkerArgv -Entry (Get-TierEntry -TierName 'shell') -Msg '' -Command 'echo ok'
  Assert-True ($aShell[0] -eq (Get-PwshExe) -and $aShell[-2] -eq '-EncodedCommand') 'shell argv mismatch'

  # Pure isolated tests for zen-mimo refusal, consent message, review tier rules, and migration
  $tmp = Join-Path ([IO.Path]::GetTempPath()) "conductor-spawn-selftest-$([guid]::NewGuid().ToString('N'))"
  $prevCfg = $env:CONDUCTOR_CONFIG_DIR
  $origQuotaFn = (Get-Item Function:\Get-AgyQuota).ScriptBlock
  try {
    $cfgDir = Join-Path $tmp 'cfg'
    $repoDir = Join-Path $tmp 'repo'
    New-Item -ItemType Directory -Force -Path $cfgDir, (Join-Path $repoDir '.conductor/state') | Out-Null
    $env:CONDUCTOR_CONFIG_DIR = $cfgDir
    $goodUsage = "Gemini Models`tWeekly Limit Remaining`t89%`t2026-12-13T00:54:55Z`nGemini Models`tFive Hour Limit Remaining`t73%`t2026-12-06T05:54:55Z"

    # Refusal for zen-mimo as non-chore; allowed as chore
    $mimoErr = $null
    try { Resolve-SpawnTier -Tier 'zen-mimo' -Repo $repoDir | Out-Null } catch { $mimoErr = $_.Exception.Message }
    Assert-True ($null -ne $mimoErr -and $mimoErr -match 'Refused') "zen-mimo non-chore must be refused, got: $mimoErr"
    $mimoChore = Resolve-SpawnTier -Tier 'zen-mimo' -Chore -Repo $repoDir
    Assert-True ($mimoChore.tier -eq 'zen-mimo') 'zen-mimo with -Chore should be allowed'

    # Exact privacy/consent refusal message when no tier is eligible
    function script:Get-AgyQuota { param([string]$Repo, [string]$UsageText) $null }
    $noModelErr = $null
    try { Resolve-SpawnTier -Role 'coder' -Size 'small' -Repo $repoDir | Out-Null } catch { $noModelErr = $_.Exception.Message }
    Assert-True ($noModelErr -eq 'No free model may receive code: run setup and allow Zen, or install agy.') "unexpected no-model message: $noModelErr"
    Set-Item Function:\Get-AgyQuota -Value $origQuotaFn

    # Review tier selection + template text
    Write-JsonAtomic -Path (Join-Path $cfgDir 'consent.json') -Object @{ 'opencode-zen' = @{ allowed = $true; at = '2026-12-06T00:00:00Z' } }
    Write-JsonAtomic -Path (Join-Path $repoDir '.conductor/state/code-a.json') -Object @{ tier = 'agy-high'; size = 'standard'; security = $false }
    Assert-True ((Select-ReviewTier -Task 'code-a' -Repo $repoDir -UsageText $goodUsage) -eq 'zen-deepseek') 'standard review should pick cross-engine zen-deepseek'
    Write-JsonAtomic -Path (Join-Path $repoDir '.conductor/state/code-sec.json') -Object @{ tier = 'agy-xhigh'; size = 'standard'; security = $true }
    Assert-True ((Select-ReviewTier -Task 'code-sec' -Repo $repoDir -UsageText $goodUsage) -eq 'agy-xhigh') 'security review should pick agy >= coder'
    Write-JsonAtomic -Path (Join-Path $cfgDir 'consent.json') -Object @{ allow_training = $true }
    Set-Breaker -Tier 'zen-deepseek' -Until ((Get-Date).ToUniversalTime().AddHours(1).ToString('yyyy-MM-ddTHH:mm:ssZ'))
    Write-JsonAtomic -Path (Join-Path $repoDir '.conductor/state/code-sm.json') -Object @{ tier = 'agy-medium'; size = 'small'; security = $false }
    $revPrivErr = $null
    try { Select-ReviewTier -Task 'code-sm' -Repo $repoDir -UsageText 'Gemini Models  Five Hour Limit Remaining  0%  2026-12-06T05:54:55Z' | Out-Null } catch { $revPrivErr = $_.Exception.Message }
    Assert-True ($revPrivErr -eq 'No tier eligible for review (privacy)') "review must refuse unknown/trains tier, got: $revPrivErr"
    $revDoc = Build-ReviewTaskText -TaskName 'code-a' -TaskPath '.conductor/tasks/code-a.md' -DiffRange 'abc..def' -VerdictPath '.conductor/results/rev-code-a.md'
    Assert-True ($revDoc -match 'abc\.\.def' -and $revDoc -match '\.conductor/results/rev-code-a\.md' -and $revDoc -match 'Do not edit any file') 'review task template missing required fields'

    # Repo migration
    $migRepo = Join-Path $tmp 'mig'
    New-Item -ItemType Directory -Force -Path (Join-Path $migRepo '.conductor/wt/code-old'), (Join-Path $migRepo '.conductor/wt/code-tracked'), (Join-Path $migRepo '.conductor/wt/_integration'), (Join-Path $migRepo '.conductor/state') | Out-Null
    [IO.File]::WriteAllText((Join-Path $migRepo '.conductor/.gitignore'), "*`n")
    Write-JsonAtomic -Path (Join-Path $migRepo '.conductor/state/code-tracked.json') -Object @{ schema = 1; name = 'code-tracked' }
    Invoke-RepoMigration -RepoDir $migRepo
    Assert-True (([IO.File]::ReadAllText((Join-Path $migRepo '.conductor/version'))) -eq '2') 'migration version must be 2'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $migRepo '.conductor/.gitignore'))) 'migration must delete * .gitignore'
    $inboxLines = [IO.File]::ReadAllLines((Join-Path $migRepo '.conductor/state/inbox.jsonl'))
    Assert-True ($inboxLines.Count -eq 1 -and ($inboxLines[0] | ConvertFrom-Json).task -eq 'code-old' -and ($inboxLines[0] | ConvertFrom-Json).kind -eq 'v1-worktree') 'migration inbox mismatch'
    Invoke-RepoMigration -RepoDir $migRepo
    Assert-True (([IO.File]::ReadAllLines((Join-Path $migRepo '.conductor/state/inbox.jsonl'))).Count -eq 1) 'migration must run once'
  } finally {
    Set-Item Function:\Get-AgyQuota -Value $origQuotaFn
    $env:CONDUCTOR_CONFIG_DIR = $prevCfg
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
  }
  'selftest ok'; return
}

if ($Review -and $Chore) { throw 'Cannot combine -Review and -Chore.' }
if ($Review) {
  if (-not $Name) { $Name = "rev-$Review" }
  elseif ($Name -ne "rev-$Review") { throw "Name for -Review $Review must be rev-$Review, got $Name" }
}
if (-not $Name) { throw 'Usage: spawn.ps1 -Name code-auth (-Tier agy-high | -Role coder -Size standard) | -Review code-auth | -Name sh-x -Tier shell -Command "..."' }
if (-not $env:HC_TERMINAL_ID) { throw 'Not inside herdr (HC_TERMINAL_ID unset).' }
if (-not (Test-WorkerName $Name)) { throw "Name must be <category>-<id> (task names <= 22 chars, derived <= 32), category one of code test dbg web sh misc rev: $Name" }

$cwd = (Get-Location).Path
$isChore = [bool]$Chore -or ($Role -eq 'chore')
$entry = Resolve-SpawnTier -Tier $Tier -Role $Role -Size $Size -Security:$Security -Attempt $Attempt -Chore:$Chore -Review $Review -Model $Model -Repo $cwd
$Tier = $entry.tier
if ($entry.engine -eq 'shell' -and -not $Command) { throw '-Tier shell needs -Command' }
$task = Join-Path $cwd ".conductor/tasks/$Name.md"
if ($entry.engine -ne 'shell' -and -not $Review -and -not (Test-Path -LiteralPath $task)) { throw "Write the task first: $task" }

Invoke-RepoMigration -RepoDir $cwd
$job = Read-Json -Path (Join-Path $cwd '.conductor/state/job.json')
$replyTo = if ($job -and $job.opus) { [string]$job.opus } else { $env:HC_TERMINAL_ID }

# Worktree: the worker edits its own copy, so parallel workers never overwrite each other.
$workDir = $cwd; $newWt = $false; $wt = $null; $base = $null
$results = Join-Path $cwd '.conductor/results'
if ($isChore) {
  $workDir = Join-Path $cwd ".conductor/chore/$Name"
  $copy = Join-Path $workDir 'tasks'; New-Item -ItemType Directory -Force $copy | Out-Null
  $results = Join-Path $workDir 'results'; New-Item -ItemType Directory -Force $results | Out-Null
  if ($entry.engine -ne 'shell') {
    Copy-Item -LiteralPath $task -Destination $copy -Force; $task = Join-Path $copy "$Name.md"
  }
} else {
  $topRes = if ($entry.engine -ne 'shell' -and (-not $NoWorktree -or $Review)) { Invoke-Native -Exe 'git' -Args @('rev-parse', '--show-toplevel') -Cwd $cwd }
  $top = if ($topRes -and $topRes.code -eq 0 -and -not [string]::IsNullOrWhiteSpace($topRes.out)) { $topRes.out.Trim() } else { $null }
  $hasHead = $top -and ((Invoke-Native -Exe 'git' -Args @('rev-parse', '--verify', '-q', 'HEAD') -Cwd $cwd).code -eq 0)
  if ($Review -and -not $hasHead) { throw "Not in a git repo with commits for -Review $Review" }
  if ($hasHead) {
    $top = [IO.Path]::GetFullPath($top)
    $base = if ($Review) { $Review } else { $Name -replace '-r\d+$', '' }
    $wt = Join-Path $cwd ".conductor/wt/$base"
    Ensure-GitExclude -TopDir $top
    if ($Review) {
      if (-not (Test-Path -LiteralPath $wt -PathType Container)) { throw "Worktree missing for -Review ${Review}: $wt" }
      $tipRes = Invoke-Native -Exe 'git' -Args @('rev-parse', '--verify', "refs/heads/conductor/$Review") -Cwd $top
      if ($tipRes.code -ne 0 -or [string]::IsNullOrWhiteSpace($tipRes.out)) { throw "Branch missing for -Review ${Review}: conductor/$Review" }
      $tip = $tipRes.out.Trim()
      $targetBranch = if ($job -and $job.branch) { [string]$job.branch } else {
        $br = (Invoke-Native -Exe 'git' -Args @('rev-parse', '--abbrev-ref', 'HEAD') -Cwd $cwd).out.Trim()
        if ($br -and $br -ne 'HEAD') { $br } else { 'HEAD' }
      }
      $mbRes = Invoke-Native -Exe 'git' -Args @('merge-base', $targetBranch, $tip) -Cwd $top
      if ($mbRes.code -ne 0 -or [string]::IsNullOrWhiteSpace($mbRes.out)) { throw "git merge-base failed for $targetBranch and $tip" }
      $diffRange = "$($mbRes.out.Trim())..$tip"
      Write-TextAtomic -Path $task -Content (Build-ReviewTaskText -TaskName $Review -TaskPath ".conductor/tasks/$Review.md" -DiffRange $diffRange -VerdictPath ".conductor/results/$Name.md")
    } elseif (-not (Test-Path -LiteralPath $wt)) {
      $hasBranch = (Invoke-Native -Exe 'git' -Args @('rev-parse', '--verify', '-q', "refs/heads/conductor/$base") -Cwd $top).code -eq 0
      $wtRes = if ($hasBranch) { Invoke-Native -Exe 'git' -Args @('worktree', 'add', '-q', $wt, "conductor/$base") -Cwd $top } else { Invoke-Native -Exe 'git' -Args @('worktree', 'add', '-q', '-b', "conductor/$base", $wt, 'HEAD') -Cwd $top }
      if ($wtRes.code -ne 0) { throw "git worktree add failed for $wt" }
      $newWt = $true
    }
    # Share installed dependencies (not in git) through dir links; merge.ps1 removes only the links.
    foreach ($d in 'node_modules', '.venv', 'venv') {
      $src = Join-Path $top $d; $dst = Join-Path $wt $d
      if ((Test-Path $src) -and -not (Test-Path $dst)) { New-DirLink -Path $dst -Target $src }
    }
    $sep = [char[]]@([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    $topNorm = $top.TrimEnd($sep)
    $cwdFull = [IO.Path]::GetFullPath($cwd)
    $rel = if ($cwdFull.Length -gt $topNorm.Length) { $cwdFull.Substring($topNorm.Length).TrimStart($sep) } else { '' }
    $workDir = if ($rel) { Join-Path $wt $rel } else { $wt }
    if (-not $Review) {
      $stRes = Invoke-Native -Exe 'git' -Args @('status', '--porcelain', '--untracked-files=no') -Cwd $top
      if (-not [string]::IsNullOrWhiteSpace($stRes.out)) { Write-Warning "Uncommitted changes in $top are not in the worker's copy. Commit before spawning." }
    }
  }
  # Every project path the worker sees must be inside its own folder, or it may edit the main folder instead.
  if ($wt) {
    $copy = Join-Path $workDir '.conductor/tasks'; New-Item -ItemType Directory -Force $copy | Out-Null
    Copy-Item -LiteralPath $task -Destination $copy -Force; $task = Join-Path $copy "$Name.md"
    if ($Review) {
      $srcTask = Join-Path $cwd ".conductor/tasks/$Review.md"
      $dstTask = Join-Path $copy "$Review.md"
      if ((Test-Path -LiteralPath $srcTask -PathType Leaf) -and -not (Test-Path -LiteralPath $dstTask -PathType Leaf)) {
        Copy-Item -LiteralPath $srcTask -Destination $dstTask -Force
      }
    }
    $proj = Join-Path $cwd '.conductor/project.md'
    if (Test-Path -LiteralPath $proj -PathType Leaf) {
      Copy-Item -LiteralPath $proj -Destination (Join-Path $workDir '.conductor/project.md') -Force
    }
    $results = Join-Path $workDir '.conductor/results'; New-Item -ItemType Directory -Force $results | Out-Null
  } elseif ($entry.engine -ne 'shell') {
    New-Item -ItemType Directory -Force $results | Out-Null
  }
}
$workerMd = Join-Path (Join-Path (Split-Path $PSScriptRoot) 'reference') 'worker.md'
$msg = "You are worker '$Name'; the orchestrator's hc address is $replyTo. Your working folder is ${workDir}: create and edit files only inside it. Read the rules in $workerMd, then do the task in $task. Write any results file to $results (inside your working folder; use this exact path)."
$argv = Get-WorkerArgv -Entry $entry -Msg $msg -Command $Command

# Pick the tab before starting anything, so a full tab refuses cleanly.
$ls = herdr-app ls | Out-String | ConvertFrom-Json
$mine = $null; $mySpace = $null
foreach ($s in $ls.spaces) { foreach ($t in $s.tabs) { foreach ($x in $t.terminals) { if ($x.terminal -eq $env:HC_TERMINAL_ID) { $mySpace = $s; $mine = [pscustomobject]@{ space = $s.id; tab = $t.id; pane = $x.pane; n = @($t.terminals).Count } } } } }
if (-not $mine) { throw 'Could not find this terminal in herdr-app ls.' }
$catTabs = @{}; $count = @{}
foreach ($t in $mySpace.tabs) { if ($t.name -match '^(coders( \d+)?|support)$' -and $t.id -ne $mine.tab) { $catTabs[$t.name] = $t; $count[$t.name] = @($t.terminals).Count } }
$tabName = Select-Tab $Name $count

# OpenCode's background service connects global MCP servers per folder only after the first request there, so a
# worker started in a fresh worktree gets no Context7 tools. Warm the folder until context7 reports connected.
if ($entry.engine -eq 'opencode') {
  for ($i = 0; $i -lt 8; $i++) {
    $mcp = Invoke-Native -Exe 'opencode' -Args @('mcp', 'list') -Cwd $workDir -TimeoutSec 30
    if ($mcp.code -ne 0 -or $mcp.out -match 'context7\s+(connected|failed)') { break }
    Start-Sleep -Seconds 1
  }
}

# Start hidden (no herdr labels) so herdr doesn't auto-place it; then give it a pane where the tiler says.
$hcArgs = @('run', '--bg', '--json', '--name', $Name, '--cwd', $workDir, '--label', "conductor.tier=$Tier")
if ($job) { $hcArgs += '--parent', $replyTo, '--outlive-parent', '--no-notify' }
$hcArgs += '--'
$hcArgs += $argv
$w = hc @hcArgs | ConvertFrom-Json
if (-not $w.address) { throw "hc run failed: $w" }
$isWin = $PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows
$docsPath = if ($isWin) { Join-Path $env:LOCALAPPDATA 'herdr-core/Default/docs.json' } else { $null }  # undocumented herdr-core file; fallback below
function Wait-Pane($id) {
  if ($docsPath) {
    for ($i = 0; $i -lt 50 -and -not (Select-String -Path $docsPath -SimpleMatch "`"$id`"" -Quiet); $i++) { Start-Sleep -Milliseconds 100 }
  } else {
    for ($i = 0; $i -lt 50 -and -not ((herdr-app ls | Out-String) -match "`"$id`""); $i++) { Start-Sleep -Milliseconds 100 }
  }
}

# terminal.keep splits the *focused* pane, so: wait until herdr knows the new terminal, focus the target,
# keep, wait for the pane to land (it grabs focus when it does), then hand focus back. For a target in
# another tab the person's view flips there for that moment.
function Set-Pane($target, $dir) {
  for ($i = 0; $i -lt 30 -and -not ((herdr-app ls | Out-String) -match "`"$($w.address)`""); $i++) { Start-Sleep -Milliseconds 100 }
  $back = (herdr-app status | Out-String | ConvertFrom-Json).focused_pane
  herdr-app do pane.focus --pane $target | Out-Null
  for ($k = 0; $k -lt 30; $k++) {
    $r = herdr-app do terminal.keep --terminal $w.address --place $dir | Out-String | ConvertFrom-Json
    if ($r.error -notmatch 'no running terminal') { break }
    Start-Sleep -Milliseconds 100
  }
  if (-not $r.error) { Wait-Pane $r.pane }
  if ($back) { herdr-app do pane.focus --pane $back | Out-Null }
  if ($r.error) { throw $r.error }
}

$where = $tabName
$tiled = $false
if ($isWin) {
  try {
    $tabs = ([IO.File]::ReadAllText($docsPath) | ConvertFrom-Json).'herdr-app'.value.spaces.tabs
    $wj = Join-Path $HOME '.config/herdr-app/window.json'
    $b = if (Test-Path $wj) { ([IO.File]::ReadAllText($wj) | ConvertFrom-Json).bounds }
    $aspect = if ($b) { $b[2] / $b[3] } else { 16 / 9 }
    if (-not $catTabs[$tabName]) {
      # First worker of this category: an unknown tab id makes herdr create the tab without switching the view.
      $id = 'tb' + [guid]::NewGuid().ToString('N')
      hc label $w.address "herdr.space=$($mine.space)" "herdr.tab=$id" | Out-Null
      Wait-Pane $w.address
      herdr-app do tab.rename --id $id --name $tabName | Out-Null
    } else {
      $p = Get-Placement ($tabs | Where-Object id -eq $catTabs[$tabName].id).root '' $aspect
      Set-Pane $p.pane $p.dir
    }
    $tiled = $true
  } catch {
    $where = "$tabName (untiled: $($_.Exception.Message))"
  }
} else {
  $where = "$tabName (untiled)"
}
if (-not $tiled) {
  # Fallback: still the right tab, but herdr places the pane itself (may be uneven).
  $id = if ($catTabs[$tabName]) { $catTabs[$tabName].id } else { 'tb' + [guid]::NewGuid().ToString('N') }
  hc label $w.address "herdr.space=$($mine.space)" "herdr.tab=$id" | Out-Null
  if (-not $catTabs[$tabName]) { Wait-Pane $w.address; herdr-app do tab.rename --id $id --name $tabName | Out-Null }
}
# agy/claude ask "trust this folder?" for every folder they haven't seen (each new worktree, a new project).
# Answer yes only when the prompt names this worker's own folder.
if ($Tier -match '^(agy|claude)-') {
  $leaf = [regex]::Escape(((Split-Path $workDir -Leaf) -replace '\s', ''))  # extra parens: a bare comma would be a 2nd argument
  $working = 0
  for ($i = 0; $i -lt 60; $i++) {  # up to 15 s
    $g = hc get $w.address --json | Out-String | ConvertFrom-Json
    if ($g.state -ne 'live') { break }
    $st = if ($g.status -is [string]) { $g.status } else { $g.status.state }  # hc reports {state, kind, msg}
    if ($st -eq 'blocked') {
      $scr = (hc read $w.address --lines 0 | Out-String) -replace '\s', ''
      if ($scr -match 'trust' -and $scr -match $leaf) {
        Start-Sleep -Milliseconds 600  # the dialog drops keys that arrive while it's still drawing
        if ($Tier -like 'claude-*') { hc keys $w.address down | Out-Null; Start-Sleep -Milliseconds 300 }  # claude lists "No, exit" first
        hc keys $w.address enter | Out-Null
      }
      break
    }
    # Startup can report "working" before the dialog appears: only a steady 2 s of it means "already trusted".
    if ($st -eq 'working') { $working++; if ($working -ge 8) { break } } else { $working = 0 }
    Start-Sleep -Milliseconds 250
  }
}
$in = if ($wt) { " (worktree .conductor/wt/$base)" } else { '' }
"spawned $Name ($Tier) as $($w.address) in $where$in"
