# openrouter-check.ps1 - prints this OpenRouter account's free-model daily limit. Never prints the key.
# Key from $env:OPENROUTER_API_KEY, else ~/.config/conductor/openrouter.key.
# openrouter-check.ps1 -SetKey   asks for the key (hidden input), saves it readable by you only, then checks.
# openrouter-check.ps1 -Models   compares reference/roster.json against OpenRouter's free models and key limit.
# 50/day = no credits bought; 1000/day = at least 10 credits bought once (free models still cost nothing).
param([switch]$SetKey, [switch]$Models, [switch]$SelfTest)

function Get-ModelReport($ModelsData, $KeyData, $Roster) {
  $lines = New-Object System.Collections.Generic.List[string]
  if ($null -ne $KeyData) {
    if ($null -eq $KeyData.limit) {
      [void]$lines.Add('WARNING: key has no credit limit; set it to 0 on openrouter.ai (Settings > Keys) so paid calls are impossible')
    } elseif ([double]$KeyData.limit -gt 0) {
      [void]$lines.Add("WARNING: key has credit limit $($KeyData.limit); set it to 0 on openrouter.ai (Settings > Keys) so paid calls are impossible")
    }
    if ($null -ne $KeyData.usage -and [double]$KeyData.usage -gt 0) {
      [void]$lines.Add("WARNING: key has paid usage: $($KeyData.usage)")
    }
  }

  $modelList = if ($null -eq $ModelsData) { @() } elseif (-not ($ModelsData -is [array]) -and $null -ne $ModelsData.data) { @($ModelsData.data) } else { @($ModelsData) }
  $byId = @{}
  foreach ($m in $modelList) {
    if ($m.id) { $byId[$m.id] = $m }
  }

  $used = @{}
  $tierList = if ($Roster -and $Roster.tiers) { @($Roster.tiers) } else { @() }
  foreach ($t in $tierList) {
    if (-not ($t.model -and $t.model.StartsWith('openrouter/'))) { continue }
    $id = $t.model.Substring(11)
    $used[$id] = $true
    if (-not $byId.ContainsKey($id)) {
      [void]$lines.Add("gone: $($t.tier) ($id)")
      continue
    }
    $m = $byId[$id]
    if (-not ($m.supported_parameters -and ($m.supported_parameters -contains 'tools'))) {
      [void]$lines.Add("no tools: $($t.tier)")
    }
    $paidId = $id -replace ':free$', ''
    $newScore = if ($byId.ContainsKey($paidId)) { $byId[$paidId].benchmarks.artificial_analysis.intelligence_index } else { $null }
    if ($null -ne $newScore -and $t.index -ne $newScore) {
      $oldStr = if ($null -eq $t.index) { 'null' } else { $t.index }
      [void]$lines.Add("score: $($t.tier) $oldStr -> $newScore")
    }
  }

  foreach ($m in $modelList) {
    if (-not ($m.id -and $m.id.EndsWith(':free')) -or $used.ContainsKey($m.id)) { continue }
    if (-not ($m.supported_parameters -and ($m.supported_parameters -contains 'tools'))) { continue }
    $paidId = $m.id -replace ':free$', ''
    $score = if ($byId.ContainsKey($paidId)) { $byId[$paidId].benchmarks.artificial_analysis.intelligence_index } else { $null }
    if ($null -ne $score) {
      [void]$lines.Add("new: $($m.id) score $score")
    } else {
      [void]$lines.Add("new: $($m.id) unscored")
    }
  }

  if ($lines.Count -eq 0) { return @('roster matches OpenRouter') }
  return $lines.ToArray()
}

if ($MyInvocation.InvocationName -eq '.') { return }

if ($SelfTest) {
  $ErrorActionPreference = 'Stop'
  function Assert-Eq($actual, $expected, [string]$msg) {
    $a = @($actual) -join "`n"
    $e = @($expected) -join "`n"
    if ($a -ne $e) { throw "$msg`nexpected:`n$e`ngot:`n$a" }
  }
  try {
    $mkModel = {
      param([string]$id, [string[]]$params = @(), $score = $null)
      $bench = if ($null -ne $score) { [pscustomobject]@{ artificial_analysis = [pscustomobject]@{ intelligence_index = $score } } } else { $null }
      [pscustomobject]@{ id = $id; supported_parameters = $params; benchmarks = $bench }
    }
    $mkRoster = {
      param($tiers)
      [pscustomobject]@{ tiers = $tiers }
    }

    $models1 = @(
      (& $mkModel 'a/kept:free' @('tools') $null),
      (& $mkModel 'a/kept' @() 15),
      (& $mkModel 'b/notools:free' @('temperature') $null),
      (& $mkModel 'b/notools' @() 9),
      (& $mkModel 'c/new-scored:free' @('tools') $null),
      (& $mkModel 'c/new-scored' @() 22),
      (& $mkModel 'd/new-unscored:free' @('tools') $null),
      (& $mkModel 'e/no-tools-unused:free' @('temperature') $null)
    )
    $roster1 = & $mkRoster @(
      [pscustomobject]@{ tier = 'non-or'; model = 'opencode/hy4-flash-free'; index = 35 },
      [pscustomobject]@{ tier = 't-gone'; model = 'openrouter/z/missing:free'; index = 10 },
      [pscustomobject]@{ tier = 't-kept'; model = 'openrouter/a/kept:free'; index = 12 },
      [pscustomobject]@{ tier = 't-notools'; model = 'openrouter/b/notools:free'; index = $null }
    )
    $key1 = [pscustomobject]@{ limit = $null; usage = 0.25 }
    $r1 = Get-ModelReport $models1 $key1 $roster1
    Assert-Eq $r1 @(
      'WARNING: key has no credit limit; set it to 0 on openrouter.ai (Settings > Keys) so paid calls are impossible',
      'WARNING: key has paid usage: 0.25',
      'gone: t-gone (z/missing:free)',
      'score: t-kept 12 -> 15',
      'no tools: t-notools',
      'score: t-notools null -> 9',
      'new: c/new-scored:free score 22',
      'new: d/new-unscored:free unscored'
    ) 'case 1 mismatch'

    $r2 = Get-ModelReport @() ([pscustomobject]@{ limit = 5; usage = 0 }) (& $mkRoster @())
    Assert-Eq $r2 @('WARNING: key has credit limit 5; set it to 0 on openrouter.ai (Settings > Keys) so paid calls are impossible') 'case 2 positive limit mismatch'

    $models3 = @(
      (& $mkModel 'a/ok:free' @('tools') $null),
      (& $mkModel 'a/ok' @() 12)
    )
    $roster3 = & $mkRoster @(
      [pscustomobject]@{ tier = 't-ok'; model = 'openrouter/a/ok:free'; index = 12 }
    )
    Assert-Eq (Get-ModelReport $models3 ([pscustomobject]@{ limit = 0; usage = 0 }) $roster3) @('roster matches OpenRouter') 'case 3a all-clear mismatch'
    Assert-Eq (Get-ModelReport @{ data = $models3 } $null $roster3) @('roster matches OpenRouter') 'case 3b null key + data wrapper mismatch'

    'selftest ok'
    exit 0
  } catch {
    "selftest failed: $($_.Exception.Message)"
    exit 1
  }
}

$f = Join-Path $HOME '.config/conductor/openrouter.key'
if ($Models) {
  $key = if ($env:OPENROUTER_API_KEY) { $env:OPENROUTER_API_KEY } elseif (Test-Path $f) { ([IO.File]::ReadAllText($f)).Trim() }
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  try {
    $modelsData = (Invoke-RestMethod -Uri 'https://openrouter.ai/api/v1/models' -TimeoutSec 15).data
    $keyData = if ($key) { (Invoke-RestMethod -Uri 'https://openrouter.ai/api/v1/key' -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 15).data } else { $null }
  } catch {
    $msg = ($_.Exception.Message -split "\r?\n")[0]
    "openrouter: models check failed ($msg)"
    exit 1
  }
  $rosterPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'reference/roster.json'
  $roster = [IO.File]::ReadAllText($rosterPath) | ConvertFrom-Json
  Get-ModelReport $modelsData $keyData $roster
  'edit reference/roster.json by hand; this script never changes it'
  exit 0
}
if ($SetKey) {
  # Easiest: copy the key first, then run this. Falls back to a hidden prompt.
  Add-Type -AssemblyName System.Windows.Forms
  $clip = ([Windows.Forms.Clipboard]::GetText()).Trim()
  if ($clip -match '^sk-or-\S+$') { $plain = $clip; [Windows.Forms.Clipboard]::Clear(); 'using the key from your clipboard (clipboard cleared)' }
  else {
    $sec = Read-Host 'No key on the clipboard. Paste your OpenRouter key (right-click pastes; input is hidden; Enter to cancel)' -AsSecureString
    $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)).Trim()
  }
  if (-not $plain) { 'cancelled: nothing saved'; exit 1 }
  if ($plain -notmatch '^sk-or-') { "that doesn't look like an OpenRouter key (they start with sk-or-): nothing saved"; exit 1 }
  New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null
  [IO.File]::WriteAllText($f, $plain, (New-Object Text.UTF8Encoding $false))
  icacls $f /inheritance:r /grant:r "$($env:USERNAME):F" | Out-Null  # readable by you only
  "saved to $f"
}
$key = if ($env:OPENROUTER_API_KEY) { $env:OPENROUTER_API_KEY } elseif (Test-Path $f) { ([IO.File]::ReadAllText($f)).Trim() }
if (-not $key) { 'openrouter: no key saved -> assume 50 free requests/day (run setup.ps1 to add one)'; exit }
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
try { $d = (Invoke-RestMethod -Uri 'https://openrouter.ai/api/v1/key' -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 15).data }
catch {
  if ($_.Exception.Message -match '401') { 'openrouter: the saved key was rejected (deleted or mistyped?). Copy a valid key and run: openrouter-check.ps1 -SetKey'; exit 1 }
  "openrouter: check failed ($($_.Exception.Message)) -> assume 50 free requests/day"; exit
}
$q = $d.free_model_daily_requests
if ($q.limit) { "openrouter: $($q.limit) free requests/day, $($q.remaining) left today (UTC)" }
else { 'openrouter: limit not reported -> assume 50 free requests/day' }
