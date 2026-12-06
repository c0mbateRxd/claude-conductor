# roster.ps1 - static tier selection, privacy/consent checks, agy quota cache, and circuit breakers.
# Dot-source to load functions, or run directly with -SelfTest.
param([switch]$SelfTest)

. (Join-Path $PSScriptRoot 'platform.ps1')

function Get-RosterConfigDir {
  if ($env:CONDUCTOR_CONFIG_DIR) { return $env:CONDUCTOR_CONFIG_DIR }
  Get-ConfigDir
}

function Resolve-RepoDir([string]$Repo) {
  if ($Repo) { return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Repo) }
  $root = Get-RepoRoot
  if ($root) { return $root }
  (Get-Location).ProviderPath
}

function Get-RosterData {
  Read-Json -Path (Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'reference') 'roster.json')
}

function ConvertTo-UtcDateTime($Value) {
  if ($null -eq $Value) { return $null }
  if ($Value -is [datetimeoffset]) { return $Value.UtcDateTime }
  if ($Value -is [datetime]) {
    if ($Value.Kind -eq [DateTimeKind]::Unspecified) { return [datetime]::SpecifyKind($Value, [DateTimeKind]::Utc) }
    return $Value.ToUniversalTime()
  }
  $dto = [datetimeoffset]::MinValue
  $styles = [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
  if ([datetimeoffset]::TryParse([string]$Value, [Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$dto)) {
    return $dto.UtcDateTime
  }
  $null
}

function Format-UtcIso([datetime]$Dt) {
  $Dt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
}

function Get-BreakersMap {
  $path = Join-Path (Get-RosterConfigDir) 'circuit-breakers.json'
  $raw = Read-Json -Path $path
  $map = @{}
  if ($raw) {
    foreach ($p in $raw.PSObject.Properties) { $map[$p.Name] = $p.Value }
  }
  $map
}

function Set-Breaker {
  param(
    [Parameter(Mandatory)][string]$Tier,
    [Parameter(Mandatory)]$Until
  )
  $dt = ConvertTo-UtcDateTime $Until
  if ($null -eq $dt) { throw "Invalid -Until timestamp: $Until" }
  $path = Join-Path (Get-RosterConfigDir) 'circuit-breakers.json'
  $map = Get-BreakersMap
  $map[$Tier] = Format-UtcIso $dt
  Write-JsonAtomic -Path $path -Object $map
}

function Test-Breaker {
  param([Parameter(Mandatory)][string]$Tier)
  $map = Get-BreakersMap
  if (-not $map.ContainsKey($Tier)) { return $false }
  $until = ConvertTo-UtcDateTime $map[$Tier]
  if ($null -eq $until) { return $false }
  $until -gt (Get-Date).ToUniversalTime()
}

function Test-TrainingAllowed {
  $consent = Read-Json -Path (Join-Path (Get-RosterConfigDir) 'consent.json')
  [bool]($consent -and $consent.PSObject.Properties['allow_training'] -and $consent.allow_training -eq $true)
}

function Test-ZenConsent {
  if (Test-TrainingAllowed) { return $true }
  $consent = Read-Json -Path (Join-Path (Get-RosterConfigDir) 'consent.json')
  [bool]($consent -and $consent.'opencode-zen' -and $consent.'opencode-zen'.allowed -eq $true)
}

function Test-PrivateRepo([string]$RepoDir) {
  Test-Path -LiteralPath (Join-Path (Join-Path $RepoDir '.conductor') 'private')
}

function Test-CodeAllowed {
  param(
    [Parameter(Mandatory)][string]$Tier,
    [string]$Repo
  )
  $roster = Get-RosterData
  $entry = $roster.tiers | Where-Object { $_.tier -eq $Tier } | Select-Object -First 1
  if (-not $entry) { return $false }
  $repoDir = Resolve-RepoDir $Repo
  $isPrivate = Test-PrivateRepo $repoDir
  if ($isPrivate -and ($entry.engine -notin @('agy', 'claude'))) { return $false }
  if (-not $entry.code_ok) {
    if (-not ((Test-TrainingAllowed) -and ($entry.privacy -in @('unknown', 'trains')) -and -not $isPrivate)) {
      return $false
    }
  }
  if ($entry.engine -eq 'opencode' -and $entry.privacy -eq 'no-train' -and -not (Test-ZenConsent)) { return $false }
  $true
}

function Get-AgyQuota {
  param(
    [string]$Repo,
    [string]$UsageText
  )
  $repoDir = Resolve-RepoDir $Repo
  $cachePath = Join-Path (Join-Path (Join-Path $repoDir '.conductor') 'state') 'quota.json'
  $now = (Get-Date).ToUniversalTime()

  if (-not $PSBoundParameters.ContainsKey('UsageText')) {
    $cached = Read-Json -Path $cachePath
    if ($cached -and $cached.at) {
      $at = ConvertTo-UtcDateTime $cached.at
      if ($at -and ($now - $at).TotalMinutes -lt 5) {
        $resetDt = ConvertTo-UtcDateTime $cached.five_reset
        $resetStr = if ($resetDt) { Format-UtcIso $resetDt } else { [string]$cached.five_reset }
        return @{
          five       = [int]$cached.five
          weekly     = if ($null -eq $cached.weekly) { $null } else { [int]$cached.weekly }
          five_reset = $resetStr
        }
      }
    }
    $cmd = Get-Command 'agy' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $cmd) { return $null }
    $res = Invoke-Native -Exe 'agy' -Args @('usage') -TimeoutSec 30
    if ($res.code -ne 0) {
      return @{ five = 0; weekly = $null; five_reset = Format-UtcIso $now.AddMinutes(30) }
    }
    $UsageText = $res.out
  }

  $five = $null
  $weekly = $null
  $fiveReset = $null
  foreach ($line in ($UsageText -split "\r?\n")) {
    if ($line -match 'Five Hour Limit Remaining\s+(\d+)%(?:\s+(\S+))?') {
      $five = [int]$Matches[1]
      if ($Matches[2]) { $fiveReset = $Matches[2] }
    } elseif ($line -match 'Weekly Limit Remaining\s+(\d+)%') {
      $weekly = [int]$Matches[1]
    }
  }

  if ($null -eq $five) {
    return @{ five = 0; weekly = $null; five_reset = Format-UtcIso $now.AddMinutes(30) }
  }
  $resetDt = ConvertTo-UtcDateTime $fiveReset
  $fiveReset = if ($resetDt) { Format-UtcIso $resetDt } else { Format-UtcIso $now.AddMinutes(30) }

  $out = @{ five = $five; weekly = $weekly; five_reset = $fiveReset }
  Write-JsonAtomic -Path $cachePath -Object @{
    at         = Format-UtcIso $now
    five       = $five
    weekly     = $weekly
    five_reset = $fiveReset
  }
  $out
}

function Select-Tier {
  param(
    [Parameter(Mandatory)][string]$Role,
    [Parameter(Mandatory)][string]$Size,
    [switch]$Security,
    [int]$Attempt = 1,
    [string]$Repo,
    [string]$UsageText
  )
  $roster = Get-RosterData
  $tierByName = @{}
  foreach ($t in $roster.tiers) { $tierByName[$t.tier] = $t }

  $wantSec = [bool]$Security
  $route = $roster.routes | Where-Object {
    $rSec = [bool]($_.PSObject.Properties['security'] -and $_.security)
    $_.role -eq $Role -and $_.size -eq $Size -and $_.attempt -eq $Attempt -and $rSec -eq $wantSec
  } | Select-Object -First 1
  if (-not $route -and $wantSec) {
    $route = $roster.routes | Where-Object {
      $rSec = [bool]($_.PSObject.Properties['security'] -and $_.security)
      $_.role -eq $Role -and $_.size -eq $Size -and $_.attempt -eq $Attempt -and -not $rSec
    } | Select-Object -First 1
  }
  if (-not $route) { return @{ tier = $null; reason = 'privacy'; until = $null } }

  $repoDir = Resolve-RepoDir $Repo
  $isPrivate = Test-PrivateRepo $repoDir
  $hasConsent = Test-ZenConsent
  $hasTraining = Test-TrainingAllowed
  $breakers = Get-BreakersMap
  $now = (Get-Date).ToUniversalTime()

  $afterStatic = @()
  $rejectReasons = @()
  $quotaUntil = $null

  foreach ($name in $route.tiers) {
    $t = $tierByName[$name]
    if (-not $t) { continue }
    # 1. Role
    if ($t.roles -notcontains $Role) { continue }
    # 2. code_ok and .conductor/private (non-chore only)
    if ($Role -ne 'chore') {
      $trainingOk = $hasTraining -and ($t.privacy -in @('unknown', 'trains')) -and -not $isPrivate
      if ((-not $t.code_ok -and -not $trainingOk) -or ($isPrivate -and $t.engine -notin @('agy', 'claude'))) {
        $rejectReasons += 'privacy'
        continue
      }
      # 3. Consent (opencode no-train requires consent for non-chore)
      if ($t.engine -eq 'opencode' -and $t.privacy -eq 'no-train' -and -not $hasConsent) {
        $rejectReasons += 'consent'
        continue
      }
    }
    # 4. Circuit breakers
    if ($breakers.ContainsKey($name)) {
      $bUntil = ConvertTo-UtcDateTime $breakers[$name]
      if ($bUntil -and $bUntil -gt $now) {
        $rejectReasons += 'quota'
        if ($null -eq $quotaUntil -or $bUntil -lt $quotaUntil) { $quotaUntil = $bUntil }
        continue
      }
    }
    $afterStatic += $t
  }

  # 5. Agy quota (lazy: only query if an agy tier is in the surviving candidates)
  $eligible = @()
  $quota = $null
  $hasAgyCandidate = [bool]($afterStatic | Where-Object { $_.engine -eq 'agy' } | Select-Object -First 1)
  if ($hasAgyCandidate) {
    if ($PSBoundParameters.ContainsKey('UsageText')) {
      $quota = Get-AgyQuota -Repo $repoDir -UsageText $UsageText
    } else {
      $quota = Get-AgyQuota -Repo $repoDir
    }
  }

  foreach ($t in $afterStatic) {
    if ($t.engine -eq 'agy') {
      if ($null -eq $quota) {
        $rejectReasons += 'agy_missing'
        continue
      }
      $weeklyOut = ($null -ne $quota.weekly -and [int]$quota.weekly -le 0)
      if ([int]$quota.five -le 0 -or $weeklyOut) {
        $rejectReasons += 'quota'
        $qUntil = ConvertTo-UtcDateTime $quota.five_reset
        if ($qUntil -and ($null -eq $quotaUntil -or $qUntil -lt $quotaUntil)) { $quotaUntil = $qUntil }
        continue
      }
    }
    $eligible += $t
  }

  if ($eligible.Count -gt 0) {
    # Under 20% five-hour quota, non-security work prefers non-agy (Zen) ahead of agy.
    if (-not $wantSec -and $null -ne $quota -and [int]$quota.five -lt 20) {
      $nonAgy = @($eligible | Where-Object { $_.engine -ne 'agy' })
      $agyOnly = @($eligible | Where-Object { $_.engine -eq 'agy' })
      $eligible = $nonAgy + $agyOnly
    }
    return @{ tier = $eligible[0].tier; reason = $null; until = $null }
  }

  $reason = if ($rejectReasons -contains 'quota') {
    'quota'
  } elseif ($rejectReasons -contains 'consent') {
    'consent'
  } elseif ($rejectReasons -contains 'privacy') {
    'privacy'
  } else {
    'quota'
  }
  $untilStr = if ($reason -eq 'quota' -and $null -ne $quotaUntil) { Format-UtcIso $quotaUntil } else { $null }
  @{ tier = $null; reason = $reason; until = $untilStr }
}

if ($SelfTest) {
  $ErrorActionPreference = 'Stop'
  function Assert-True($cond, [string]$msg) { if (-not $cond) { throw "Assertion failed: $msg" } }

  $tmp = Join-Path ([IO.Path]::GetTempPath()) "conductor-roster-selftest-$([guid]::NewGuid().ToString('N'))"
  $prevCfg = $env:CONDUCTOR_CONFIG_DIR
  try {
    $cfgDir = Join-Path $tmp 'cfg'
    $repoDir = Join-Path $tmp 'repo'
    New-Item -ItemType Directory -Force -Path $cfgDir | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $repoDir '.conductor') | Out-Null
    $env:CONDUCTOR_CONFIG_DIR = $cfgDir

    $goodUsage = "Gemini Models`tWeekly Limit Remaining`t89%`t2026-12-13T00:54:55Z`nGemini Models`tFive Hour Limit Remaining`t73%`t2026-12-06T05:54:55Z"
    $lowUsage = 'Gemini Models  Five Hour Limit Remaining  15%  2026-12-06T05:54:55Z'
    $zeroUsage = 'Gemini Models  Five Hour Limit Remaining  0%  2026-12-06T05:54:55Z'

    # Case 1: No consent -> no Zen for code (falls back to agy)
    Assert-True (-not (Test-CodeAllowed -Tier 'zen-deepseek' -Repo $repoDir)) 'zen-deepseek must require consent'
    Assert-True (-not (Test-CodeAllowed -Tier 'zen-mimo' -Repo $repoDir)) 'zen-mimo must not be code_ok'
    Assert-True (-not (Test-CodeAllowed -Tier 'oc-light' -Repo $repoDir)) 'oc-light must not be code_ok'
    Assert-True (Test-CodeAllowed -Tier 'agy-high' -Repo $repoDir) 'agy-high should be code_ok'
    $r = Select-Tier -Role 'coder' -Size 'small' -Repo $repoDir -UsageText $goodUsage
    Assert-True ($r.tier -eq 'agy-medium') "no consent should skip zen-deepseek and pick agy-medium, got $($r.tier)"

    # Grant consent -> Zen allowed for code
    Write-JsonAtomic -Path (Join-Path $cfgDir 'consent.json') -Object @{ 'opencode-zen' = @{ allowed = $true; at = '2026-12-06T00:00:00Z' } }
    Assert-True (Test-CodeAllowed -Tier 'zen-deepseek' -Repo $repoDir) 'zen-deepseek should be allowed with consent'
    $r = Select-Tier -Role 'coder' -Size 'small' -Repo $repoDir -UsageText $goodUsage
    Assert-True ($r.tier -eq 'zen-deepseek') "with consent small coder should pick zen-deepseek, got $($r.tier)"

    # Case 2: Agy under 20% -> Zen first for non-security; security stays on agy while > 0%
    $r = Select-Tier -Role 'coder' -Size 'standard' -Repo $repoDir -UsageText $goodUsage
    Assert-True ($r.tier -eq 'agy-medium') "normal quota standard coder should pick agy-medium, got $($r.tier)"
    Assert-True (-not (Test-TrainingAllowed)) 'allow_training should be false when missing'
    Assert-True (-not (Test-CodeAllowed -Tier 'zen-mimo' -Repo $repoDir)) 'zen-mimo must be refused without allow_training'
    $r = Select-Tier -Role 'coder' -Size 'standard' -Repo $repoDir -UsageText $lowUsage
    Assert-True ($r.tier -eq 'zen-deepseek') "under 20% quota standard coder should pick zen-deepseek, got $($r.tier)"
    $r = Select-Tier -Role 'coder' -Size 'standard' -Security -Repo $repoDir -UsageText $lowUsage
    Assert-True ($r.tier -eq 'agy-xhigh') "under 20% quota security coder should keep agy-xhigh, got $($r.tier)"

    # Case 3: Private repo -> only agy/claude for non-chore; chore unaffected
    [IO.File]::WriteAllText((Join-Path (Join-Path $repoDir '.conductor') 'private'), '')
    Assert-True (-not (Test-CodeAllowed -Tier 'zen-deepseek' -Repo $repoDir)) 'private repo must block zen-deepseek'
    Assert-True (Test-CodeAllowed -Tier 'agy-high' -Repo $repoDir) 'private repo must allow agy-high'
    Assert-True (Test-CodeAllowed -Tier 'claude-sonnet' -Repo $repoDir) 'private repo must allow claude-sonnet'
    $r = Select-Tier -Role 'coder' -Size 'small' -Repo $repoDir -UsageText $goodUsage
    Assert-True ($r.tier -eq 'agy-medium') "private repo small coder must pick agy-medium, got $($r.tier)"
    $r = Select-Tier -Role 'coder' -Size 'small' -Repo $repoDir -UsageText $zeroUsage
    Assert-True ($null -eq $r.tier -and $r.reason -eq 'quota' -and $r.until -eq '2026-12-06T05:54:55Z') "private repo 0% agy should wait for quota, got $($r.reason)/$($r.until)"
    $r = Select-Tier -Role 'chore' -Size 'small' -Repo $repoDir
    Assert-True ($r.tier -eq 'zen-mimo') "chore should ignore private/consent and pick zen-mimo, got $($r.tier)"

    # Case 4: Tripped breaker is skipped; expired breaker is ignored
    Remove-Item -LiteralPath (Join-Path (Join-Path $repoDir '.conductor') 'private') -Force
    $future1 = (Get-Date).ToUniversalTime().AddHours(1).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $future2 = (Get-Date).ToUniversalTime().AddHours(2).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $past = (Get-Date).ToUniversalTime().AddMinutes(-5).ToString('yyyy-MM-ddTHH:mm:ssZ')
    Set-Breaker -Tier 'zen-deepseek' -Until $future1
    Assert-True (Test-Breaker -Tier 'zen-deepseek') 'future breaker should be active'
    $r = Select-Tier -Role 'coder' -Size 'small' -Repo $repoDir -UsageText $goodUsage
    Assert-True ($r.tier -eq 'agy-medium') "tripped zen-deepseek should fall back to agy-medium, got $($r.tier)"
    Set-Breaker -Tier 'agy-medium' -Until $future2
    $r = Select-Tier -Role 'coder' -Size 'small' -Repo $repoDir -UsageText $goodUsage
    Assert-True ($null -eq $r.tier -and $r.reason -eq 'quota' -and $r.until -eq $future1) "all tripped should return earliest until $future1, got $($r.until)"
    Set-Breaker -Tier 'zen-deepseek' -Until $past
    Assert-True (-not (Test-Breaker -Tier 'zen-deepseek')) 'expired breaker should be inactive'

    # Quota parsing and 5-minute cache
    $q = Get-AgyQuota -Repo $repoDir -UsageText $goodUsage
    Assert-True ($q.five -eq 73 -and $q.weekly -eq 89 -and $q.five_reset -eq '2026-12-06T05:54:55Z') 'quota parse mismatch'
    $qCached = Get-AgyQuota -Repo $repoDir
    Assert-True ($qCached.five -eq 73 -and $qCached.weekly -eq 89) 'quota cache read mismatch'
    $qBad = Get-AgyQuota -Repo $repoDir -UsageText 'garbage output'
    Assert-True ($qBad.five -eq 0 -and $null -ne (ConvertTo-UtcDateTime $qBad.five_reset)) 'unparseable usage should fall back to 0% + 30m reset'

    # Case 5: allow_training opt-in and .conductor/private override
    Write-JsonAtomic -Path (Join-Path $cfgDir 'consent.json') -Object @{ allow_training = $true }
    Assert-True (Test-TrainingAllowed) 'allow_training should be true'
    Assert-True (Test-ZenConsent) 'allow_training should imply Zen consent'
    Assert-True (Test-CodeAllowed -Tier 'zen-mimo' -Repo $repoDir) 'zen-mimo should be allowed with allow_training'
    Assert-True (Test-CodeAllowed -Tier 'oc-ultra' -Repo $repoDir) 'oc-ultra should be allowed with allow_training'
    [IO.File]::WriteAllText((Join-Path (Join-Path $repoDir '.conductor') 'private'), '')
    Assert-True (-not (Test-CodeAllowed -Tier 'zen-mimo' -Repo $repoDir)) 'private repo must refuse zen-mimo even with allow_training'
    Assert-True (-not (Test-CodeAllowed -Tier 'oc-ultra' -Repo $repoDir)) 'private repo must refuse oc-ultra even with allow_training'
    Remove-Item -LiteralPath (Join-Path (Join-Path $repoDir '.conductor') 'private') -Force

    'selftest ok'
  } catch {
    Write-Host "roster selftest failed: $($_.Exception.Message)"
    exit 1
  } finally {
    $env:CONDUCTOR_CONFIG_DIR = $prevCfg
    if (Test-Path -LiteralPath $tmp) {
      Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}
