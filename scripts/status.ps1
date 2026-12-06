# status.ps1 [-Repo <path>] [-Inbox] [-SelfTest]
# Short status of a v2 job, readable on a phone. -Inbox prints unread items and marks them read.
param([string]$Repo, [switch]$Inbox, [switch]$SelfTest)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'platform.ps1')

$StateOrder = @('spawned', 'checking', 'reviewing', 'merging', 'waiting', 'queued',
  'rework', 'todo', 'failed', 'merged', 'closed', 'dropped')

function ConvertTo-Utc($Value) {
  if ($null -eq $Value) { return $null }
  if ($Value -is [datetime]) {
    if ($Value.Kind -eq [DateTimeKind]::Local) { return $Value.ToUniversalTime() }
    return [datetime]::SpecifyKind($Value, [DateTimeKind]::Utc)
  }
  $dto = [datetimeoffset]::MinValue
  $styles = [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
  if ([datetimeoffset]::TryParse([string]$Value, [Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$dto)) {
    return $dto.UtcDateTime
  }
  $null
}

function Format-Age($Span) {
  if ($null -eq $Span -or $Span.TotalSeconds -lt 0) { return '0s' }
  $s = [int]($Span.TotalSeconds)
  if ($s -lt 60) { return "${s}s" }
  $m = [int]($Span.TotalMinutes)
  if ($m -lt 60) { return "${m}m" }
  $h = [int][Math]::Floor($Span.TotalHours)
  if ($h -lt 24) { return ('{0}h{1:00}m' -f $h, ($m % 60)) }
  ('{0}d{1}h' -f [int][Math]::Floor($Span.TotalDays), ($h % 24))
}

# Items after the byte offset in inbox.read, plus the current file length.
function Read-InboxItems([string]$StateDir) {
  $res = [pscustomobject]@{ Length = 0; Items = @() }
  $path = Join-Path $StateDir 'inbox.jsonl'
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $res }
  $bytes = [IO.File]::ReadAllBytes($path)
  $res.Length = $bytes.Length
  $offset = 0
  $readPath = Join-Path $StateDir 'inbox.read'
  if (Test-Path -LiteralPath $readPath -PathType Leaf) {
    $parsed = 0
    if ([int]::TryParse(([IO.File]::ReadAllText($readPath)).Trim(), [ref]$parsed) -and
        $parsed -ge 0 -and $parsed -le $bytes.Length) { $offset = $parsed }
  }
  if ($bytes.Length -le $offset) { return $res }
  $chunk = [Text.Encoding]::UTF8.GetString($bytes, $offset, $bytes.Length - $offset)
  $items = @()
  foreach ($line in ($chunk -split "\r?\n")) {
    if (-not $line.Trim()) { continue }
    try { $it = $line | ConvertFrom-Json } catch { continue }
    if (-not $it) { continue }
    if ($it.kind -eq 'question' -and $it.task) {
      $ansPath = Join-Path (Join-Path $StateDir ([string]$it.task)) 'answer.json'
      if (Test-Path -LiteralPath $ansPath -PathType Leaf) {
        try { $ans = Read-Json -Path $ansPath } catch { $ans = $null }
        $ansAt = if ($ans) { ConvertTo-Utc $ans.at } else { $null }
        $itAt = ConvertTo-Utc $it.at
        if ($null -ne $ansAt -and $null -ne $itAt -and $ansAt -gt $itAt) { continue }
      }
    }
    $items += $it
  }
  $res.Items = $items
  $res
}

function Get-PrivacyLevel([string]$ConsentPath) {
  if (-not $ConsentPath -or -not (Test-Path -LiteralPath $ConsentPath -PathType Leaf)) { return 'strict' }
  $c = $null
  try { $c = Read-Json -Path $ConsentPath } catch { $c = $null }
  if (-not $c) { return 'strict' }
  if ($c.allow_training -eq $true) { return 'all' }
  if ($c.'opencode-zen' -and $c.'opencode-zen'.allowed -eq $true) { return 'zen' }
  'strict'
}

function Get-StatusHeader([string]$StateDir) {
  $now = (Get-Date).ToUniversalTime()
  $seg = @()

  $job = Read-Json -Path (Join-Path $StateDir 'job.json')
  $started = if ($job) { ConvertTo-Utc $job.started } else { $null }
  if ($started) { $seg += 'job ' + (Format-Age ($now - $started)) } else { $seg += 'job none' }

  $hbPath = Join-Path $StateDir 'heartbeat'
  if (-not (Test-Path -LiteralPath $hbPath -PathType Leaf)) {
    $seg += 'clock: none'
  } else {
    $hb = ConvertTo-Utc (([IO.File]::ReadAllText($hbPath)).Trim())
    if ($null -eq $hb -or ($now - $hb).TotalSeconds -gt 120) { $seg += 'clock: STALE' }
    else { $seg += 'clock: ' + (Format-Age ($now - $hb)) }
  }

  $quota = Read-Json -Path (Join-Path $StateDir 'quota.json')
  if ($quota -and $null -ne $quota.five) { $seg += "agy: $($quota.five)%" }

  $seg += 'privacy: ' + (Get-PrivacyLevel (Join-Path (Get-ConfigDir) 'consent.json'))
  $seg += 'inbox: ' + (@((Read-InboxItems $StateDir).Items).Count)
  $seg -join ' | '
}

function Format-TaskLine($t, [string]$Name, [string]$StateDir = '', [hashtable]$Tasks = $null) {
  $now = (Get-Date).ToUniversalTime()
  $head = $Name
  if ($t.state) { $head += " $($t.state)" }
  if ($t.tier) { $head += " $($t.tier)" }
  $since = ConvertTo-Utc $t.since
  if ($since) { $head += ' ' + (Format-Age ($now - $since)) }

  $blockedDep = $null
  if ($t.state -eq 'todo' -and $t.depends_on) {
    foreach ($depName in @($t.depends_on)) {
      if (-not $depName) { continue }
      $depKey = [string]$depName
      if ($Tasks -and $Tasks.ContainsKey($depKey)) {
        $dep = $Tasks[$depKey]
        $depDone = ($dep.state -eq 'merged') -or ($dep.kind -eq 'chore' -and $dep.state -eq 'closed')
        if (-not $depDone) { $blockedDep = $depKey; break }
      } else {
        $blockedDep = $depKey; break
      }
    }
  }

  $gateRule = $null
  if ($StateDir) {
    $chkPath = Join-Path (Join-Path $StateDir $Name) 'check.json'
    if (Test-Path -LiteralPath $chkPath -PathType Leaf) {
      try { $chk = Read-Json -Path $chkPath } catch { $chk = $null }
      if ($chk -and $null -ne $chk.exit -and [int]$chk.exit -ne 0 -and $chk.gate -and @($chk.gate).Count -gt 0) {
        $firstGate = [string](@($chk.gate)[0])
        $colon = $firstGate.IndexOf(':')
        $rule = if ($colon -gt 0) { $firstGate.Substring(0, $colon).Trim() } else { $firstGate.Trim() }
        if ($rule) { $gateRule = $rule }
      }
    }
  }

  $reason = ''
  if ($t.queued -and @($t.queued.files).Count -gt 0) {
    $reason = 'edits: ' + (@($t.queued.files) -join ',')
  } elseif ($blockedDep) {
    $reason = "blocked:$blockedDep"
  } elseif ($t.waiting -and $t.waiting.on -eq 'quota') {
    $until = ConvertTo-Utc $t.waiting.until
    $reason = if ($until) { 'quota ' + $until.ToLocalTime().ToString('HH:mm') } else { 'quota' }
  } elseif ($gateRule) {
    $reason = "gate:$gateRule"
  } elseif ($t.waiting -and $t.waiting.question) {
    $reason = [string]$t.waiting.question
  } elseif ($t.attempts -and @($t.attempts).Count -gt 0) {
    $reason = [string](@($t.attempts)[-1].class)
  }

  $line = $head
  if ($reason) {
    $room = 60 - $head.Length - 1
    if ($room -ge 4) {
      if ($reason.Length -gt $room) { $reason = $reason.Substring(0, $room) }
      $line = "$head $reason"
    }
  }
  if ($line.Length -gt 60) { $line = $line.Substring(0, 60) }
  $line
}

function Get-StatusOutput([string]$StateDir) {
  Get-StatusHeader $StateDir
  $tasks = @{}
  $entries = @()
  $doneCount = 0
  foreach ($f in @(Get-ChildItem -LiteralPath $StateDir -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
    if ($f.Name -eq 'job.json' -or $f.Name -eq 'quota.json') { continue }
    try { $t = Read-Json -Path $f.FullName } catch { $t = $null }
    if (-not $t) { continue }
    $name = if ($t.name) { [string]$t.name } else { $f.BaseName }
    $tasks[$name] = $t
    $entries += [pscustomobject]@{ name = $name; task = $t }
    if ($t.state -eq 'merged' -or $t.state -eq 'closed') { $doneCount++ }
  }
  $collapseDone = ($doneCount -gt 3)
  $rows = @()
  foreach ($e in $entries) {
    $st = [string]$e.task.state
    if ($collapseDone -and ($st -eq 'merged' -or $st -eq 'closed')) { continue }
    $idx = $StateOrder.IndexOf($st)
    if ($idx -lt 0) { $idx = $StateOrder.Count }
    $rows += [pscustomobject]@{
      idx  = $idx
      name = $e.name
      line = (Format-TaskLine $e.task $e.name -StateDir $StateDir -Tasks $tasks)
    }
  }
  if ($collapseDone) {
    $rows += [pscustomobject]@{ idx = $StateOrder.IndexOf('merged'); name = ''; line = "done: $doneCount" }
  }
  foreach ($r in @($rows | Sort-Object idx, name)) { $r.line }
}

function Get-InboxOutput([string]$StateDir) {
  $inbox = Read-InboxItems $StateDir
  foreach ($it in @($inbox.Items)) {
    $at = ConvertTo-Utc $it.at
    $hhmm = if ($at) { $at.ToLocalTime().ToString('HH:mm') } else { '--:--' }
    ('{0} {1} {2} {3}' -f $hhmm, $it.task, $it.kind, $it.text)
  }
  [IO.File]::WriteAllText((Join-Path $StateDir 'inbox.read'), [string]$inbox.Length,
    (New-Object Text.UTF8Encoding $false))
}

if ($SelfTest) {
  function Assert-True($cond, [string]$msg) { if (-not $cond) { throw "Assertion failed: $msg" } }
  $tmp = Join-Path ([IO.Path]::GetTempPath()) "conductor-status-$([guid]::NewGuid().ToString('N'))"
  try {
    $state = Join-Path (Join-Path $tmp '.conductor') 'state'
    New-Item -ItemType Directory -Force -Path $state | Out-Null
    $now = (Get-Date).ToUniversalTime()

    Write-JsonAtomic -Path (Join-Path $state 'job.json') -Object @{
      schema = 1; opus = 't1'; started = $now.AddMinutes(-90).ToString('o')
    }
    [IO.File]::WriteAllText((Join-Path $state 'heartbeat'), $now.AddSeconds(-10).ToString('o'))
    Write-JsonAtomic -Path (Join-Path $state 'quota.json') -Object @{
      at = $now.ToString('o'); five = 87; weekly = 40; five_reset = $now.AddMinutes(20).ToString('o')
    }
    Write-JsonAtomic -Path (Join-Path $state 'a.json') -Object @{
      schema = 1; name = 'code-alpha'; state = 'spawned'; tier = 'zen'
      since = $now.AddMinutes(-2).ToString('o')
      attempts = @(@{ tier = 'zen'; result = 'fail'; class = 'rate_limited' })
    }
    Write-JsonAtomic -Path (Join-Path $state 'b.json') -Object @{
      schema = 1; name = 'code-beta'; state = 'todo'; tier = 'agy'
      since = $now.AddMinutes(-4).ToString('o'); attempts = @()
    }
    Write-JsonAtomic -Path (Join-Path $state 'c.json') -Object @{
      schema = 1; name = 'code-gamma'; state = 'waiting'; tier = 'agy'
      since = $now.AddMinutes(-1).ToString('o'); attempts = @()
      waiting = @{ on = 'question'; question = 'Should I touch the API files? Answer yes or no' }
    }

    $i1 = @{ at = $now.AddMinutes(-1).ToString('o'); task = 'code-alpha'; kind = 'failed'; text = 'check failed'; sent = $false } | ConvertTo-Json -Compress
    $i2 = @{ at = $now.AddSeconds(-30).ToString('o'); task = 'code-gamma'; kind = 'question'; text = 'needs a decision'; sent = $false } | ConvertTo-Json -Compress
    $inboxFile = Join-Path $state 'inbox.jsonl'
    [IO.File]::WriteAllText($inboxFile, "$i1`n$i2`n", (New-Object Text.UTF8Encoding $false))

    # 1. Header and one line per task, in state order.
    $lines = @(Get-StatusOutput -StateDir $state)
    Assert-True ($lines.Count -eq 4) "expected 4 lines, got $($lines.Count): $($lines -join ' / ')"
    Assert-True ($lines[0] -match '^job 1h30m \| clock: ') "header mismatch: $($lines[0])"
    Assert-True ($lines[0] -match 'agy: 87%' -and $lines[0] -match 'privacy: (strict|zen|all)' -and $lines[0] -match 'inbox: 2') "header missing quota/privacy/inbox: $($lines[0])"
    Assert-True ($lines[1] -match '^code-alpha spawned zen ') "first should be spawned: $($lines[1])"
    Assert-True ($lines[2] -match '^code-gamma waiting ') "second should be waiting: $($lines[2])"
    Assert-True ($lines[3] -match '^code-beta todo ') "third should be todo: $($lines[3])"
    Assert-True ($lines[1] -match 'rate_limited$') "spawned reason should be the last class: $($lines[1])"
    Assert-True ($lines[2] -match 'Should I touch') "waiting reason should show the question: $($lines[2])"
    foreach ($l in $lines[1..($lines.Count - 1)]) { Assert-True ($l.Length -le 60) "line over 60 chars: $l" }

    # 2. Clock states.
    [IO.File]::WriteAllText((Join-Path $state 'heartbeat'), $now.AddMinutes(-5).ToString('o'))
    Assert-True ((Get-StatusHeader $state) -match 'clock: STALE') 'old heartbeat should be STALE'
    Remove-Item -LiteralPath (Join-Path $state 'heartbeat')
    Assert-True ((Get-StatusHeader $state) -match 'clock: none') 'missing heartbeat should be none'

    # 3. -Inbox prints the unread items once, then none.
    $unread = @(Get-InboxOutput -StateDir $state)
    Assert-True ($unread.Count -eq 2) "expected 2 inbox lines, got $($unread.Count)"
    Assert-True ($unread[0] -match '^\d\d:\d\d code-alpha failed check failed$') "inbox line 1 mismatch: $($unread[0])"
    Assert-True ($unread[1] -match '^\d\d:\d\d code-gamma question needs a decision$') "inbox line 2 mismatch: $($unread[1])"
    Assert-True (@(Get-InboxOutput -StateDir $state).Count -eq 0) 'second -Inbox call should print nothing'
    $read = [IO.File]::ReadAllText((Join-Path $state 'inbox.read')).Trim()
    Assert-True ($read -eq [string](Get-Item -LiteralPath $inboxFile).Length) "inbox.read offset mismatch: $read"
    Assert-True ((Get-StatusHeader $state) -match 'inbox: 0') 'header should show 0 unread after reading'

    # 4. Privacy levels from temp consent files (never touch ~/.config).
    $cMissing = Join-Path $tmp 'missing-consent.json'
    Assert-True ((Get-PrivacyLevel $cMissing) -eq 'strict') 'missing consent file should be strict'
    $cBad = Join-Path $tmp 'bad-consent.json'
    [IO.File]::WriteAllText($cBad, '{not json')
    Assert-True ((Get-PrivacyLevel $cBad) -eq 'strict') 'unreadable consent file should be strict'
    $cStrict = Join-Path $tmp 'strict-consent.json'
    Write-JsonAtomic -Path $cStrict -Object @{ allow_training = $false; 'opencode-zen' = @{ allowed = $false } }
    Assert-True ((Get-PrivacyLevel $cStrict) -eq 'strict') 'all false should be strict'
    $cZen = Join-Path $tmp 'zen-consent.json'
    Write-JsonAtomic -Path $cZen -Object @{ 'opencode-zen' = @{ allowed = $true } }
    Assert-True ((Get-PrivacyLevel $cZen) -eq 'zen') 'opencode-zen allowed should be zen'
    $cAll = Join-Path $tmp 'all-consent.json'
    Write-JsonAtomic -Path $cAll -Object @{ allow_training = $true; 'opencode-zen' = @{ allowed = $false } }
    Assert-True ((Get-PrivacyLevel $cAll) -eq 'all') 'allow_training true should be all'

    # 5. New reasons: blocked:<dep>, quota HH:mm, gate:<rule>.
    $rState = Join-Path $tmp 'reasons-state'
    New-Item -ItemType Directory -Force -Path $rState | Out-Null
    $qUntil = $now.AddMinutes(45)
    $qExpected = 'quota ' + $qUntil.ToLocalTime().ToString('HH:mm')
    Write-JsonAtomic -Path (Join-Path $rState 'dep-open.json') -Object @{
      schema = 1; name = 'dep-open'; state = 'spawned'; tier = 'zen'; since = $now.AddMinutes(-2).ToString('o')
    }
    Write-JsonAtomic -Path (Join-Path $rState 'dep-done.json') -Object @{
      schema = 1; name = 'dep-done'; state = 'merged'; tier = 'zen'; since = $now.AddMinutes(-5).ToString('o')
    }
    Write-JsonAtomic -Path (Join-Path $rState 't-blocked.json') -Object @{
      schema = 1; name = 't-blocked'; state = 'todo'; tier = 'agy'; since = $now.AddMinutes(-1).ToString('o')
      depends_on = @('dep-done', 'dep-open')
    }
    Write-JsonAtomic -Path (Join-Path $rState 't-quota.json') -Object @{
      schema = 1; name = 't-quota'; state = 'waiting'; tier = 'agy'; since = $now.AddMinutes(-1).ToString('o')
      waiting = @{ on = 'quota'; until = $qUntil.ToString('o') }
    }
    Write-JsonAtomic -Path (Join-Path $rState 't-gate.json') -Object @{
      schema = 1; name = 't-gate'; state = 'rework'; tier = 'zen'; since = $now.AddMinutes(-1).ToString('o')
      attempts = @(@{ tier = 'zen'; result = 'fail'; class = 'check_failed' })
    }
    Write-JsonAtomic -Path (Join-Path $rState 't-gate/check.json') -Object @{
      exit = 1; gate = @('secret: a.txt:3 (sk-o***)', 'suppression: b.ts:1')
    }
    $rLines = @(Get-StatusOutput -StateDir $rState)
    $blockedLine = @($rLines | Where-Object { $_ -match '^t-blocked ' })[0]
    $quotaLine = @($rLines | Where-Object { $_ -match '^t-quota ' })[0]
    $gateLine = @($rLines | Where-Object { $_ -match '^t-gate ' })[0]
    Assert-True ($blockedLine -match 'blocked:dep-open$') "expected blocked:dep-open, got: $blockedLine"
    Assert-True ($quotaLine -match ([regex]::Escape($qExpected) + '$')) "expected $qExpected, got: $quotaLine"
    Assert-True ($gateLine -match 'gate:secret$') "expected gate:secret, got: $gateLine"
    foreach ($l in $rLines[1..($rLines.Count - 1)]) { Assert-True ($l.Length -le 60) "reason line over 60 chars: $l" }

    # 6. Answered question is skipped by Read-InboxItems (byte offset stays unchanged).
    $qState = Join-Path $tmp 'q-state'
    New-Item -ItemType Directory -Force -Path $qState | Out-Null
    $qi1 = @{ at = $now.AddMinutes(-2).ToString('o'); task = 't-q'; kind = 'question'; text = 'old q'; sent = $false } | ConvertTo-Json -Compress
    $qi2 = @{ at = $now.AddMinutes(-1).ToString('o'); task = 't-f'; kind = 'failed'; text = 'err'; sent = $false } | ConvertTo-Json -Compress
    [IO.File]::WriteAllText((Join-Path $qState 'inbox.jsonl'), "$qi1`n$qi2`n", (New-Object Text.UTF8Encoding $false))
    Assert-True (@((Read-InboxItems $qState).Items).Count -eq 2) 'unanswered question should appear in inbox'
    Write-JsonAtomic -Path (Join-Path $qState 't-q/answer.json') -Object @{ text = 'yes'; at = $now.AddSeconds(-30).ToString('o') }
    $afterAns = Read-InboxItems $qState
    Assert-True (@($afterAns.Items).Count -eq 1 -and $afterAns.Items[0].kind -eq 'failed') 'answered question should be skipped'
    Assert-True ($afterAns.Length -eq (Get-Item -LiteralPath (Join-Path $qState 'inbox.jsonl')).Length) 'inbox Length should stay full file length'

    # 7. Collapse done: N when > 3 merged/closed tasks (3 -> 3 lines, 4 -> 1 line).
    $dState = Join-Path $tmp 'done-state'
    New-Item -ItemType Directory -Force -Path $dState | Out-Null
    foreach ($n in 1..3) {
      Write-JsonAtomic -Path (Join-Path $dState "m$n.json") -Object @{
        schema = 1; name = "m$n"; state = 'merged'; tier = 'zen'; since = $now.AddMinutes(-$n).ToString('o')
      }
    }
    $d3 = @(Get-StatusOutput -StateDir $dState)
    Assert-True ($d3.Count -eq 4 -and -not ($d3 -match '^done: ')) "3 merged tasks should show 3 lines, got: $($d3 -join ' / ')"
    Write-JsonAtomic -Path (Join-Path $dState 'm4.json') -Object @{
      schema = 1; name = 'm4'; state = 'closed'; tier = 'zen'; since = $now.AddMinutes(-4).ToString('o')
    }
    $d4 = @(Get-StatusOutput -StateDir $dState)
    Assert-True ($d4.Count -eq 2 -and $d4[1] -eq 'done: 4') "4 merged/closed tasks should collapse to done: 4, got: $($d4 -join ' / ')"

    'selftest ok'
  } catch {
    Write-Host "selftest failed: $($_.Exception.Message)"
    exit 1
  } finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
  }
  exit 0
}

$root = if ($Repo) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Repo) } else { Get-RepoRoot }
$state = if ($root) { Join-Path (Join-Path $root '.conductor') 'state' } else { $null }
if (-not $state -or -not (Test-Path -LiteralPath $state -PathType Container)) {
  Write-Output 'no v2 job here'
  exit 0
}
if ($Inbox) {
  Get-InboxOutput -StateDir $state
  exit 0
}
Get-StatusOutput -StateDir $state
