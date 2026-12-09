# advance.ps1 - task state schema-1 reader/writer, -Plan, -Resume, -All, -Clock, -Retry, -Drop, and -SelfTest.
# Dot-source to load Read-TaskState, Write-TaskState, New-TaskState, Start-Clock, and pipeline helpers.
param(
  [switch]$Plan,
  [switch]$Add,
  [switch]$Resume,
  [switch]$All,
  [switch]$Clock,
  [int]$Gap = 0,
  [string]$Retry,
  [string]$Drop,
  [string]$Repo,
  [switch]$SelfTest
)

$_advSelfTest = [bool]$SelfTest
. (Join-Path $PSScriptRoot 'platform.ps1')
. (Join-Path $PSScriptRoot 'roster.ps1')
$SelfTest = $_advSelfTest
$script:AdvanceScriptDir = $PSScriptRoot
$script:AdvanceScriptPath = $PSCommandPath
$script:OutcomesPath = Join-Path (Get-ConfigDir) 'outcomes.jsonl'

function Get-Prop($Obj, [string]$Name, $Default = $null) {
  if ($null -eq $Obj) { return $Default }
  if ($Obj -is [System.Collections.IDictionary]) {
    if ($Obj.Contains($Name)) { return $Obj[$Name] }
    return $Default
  }
  $p = $Obj.PSObject.Properties[$Name]
  if ($null -ne $p) { return $p.Value }
  return $Default
}

function Test-HasProp($Obj, [string]$Name) {
  if ($null -eq $Obj) { return $false }
  if ($Obj -is [System.Collections.IDictionary]) { return $Obj.Contains($Name) }
  return ($null -ne $Obj.PSObject.Properties[$Name])
}

function Set-Prop($Obj, [string]$Name, $Value) {
  if ($Obj -is [System.Collections.IDictionary]) { $Obj[$Name] = $Value; return }
  if ($null -ne $Obj.PSObject.Properties[$Name]) { $Obj.$Name = $Value }
  else { $Obj | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

function ConvertTo-ObjectArray($Value) {
  if ($null -eq $Value) { return ,@() }
  return ,@($Value)
}

function Format-TaskStateArrays($State) {
  foreach ($prop in 'depends_on', 'files', 'attempts') {
    if (Test-HasProp $State $prop) {
      Set-Prop $State $prop (ConvertTo-ObjectArray $State.$prop)
    } else {
      Set-Prop $State $prop (ConvertTo-ObjectArray $null)
    }
  }
  if ((Test-HasProp $State 'queued') -and $null -ne $State.queued -and (Test-HasProp $State.queued 'files')) {
    Set-Prop $State.queued 'files' (ConvertTo-ObjectArray $State.queued.files)
  }
  $State
}

function Assert-TaskStateValid($State) {
  if ($null -eq $State) { throw 'Task state is null.' }
  if (-not (Test-HasProp $State 'schema')) { throw 'Task state missing schema.' }
  $schema = $State.schema
  if (-not (($schema -is [int] -or $schema -is [long]) -and $schema -eq 1)) {
    throw "Unsupported task state schema: expected 1, got '$schema'."
  }
  if (-not (Test-HasProp $State 'name') -or [string]::IsNullOrWhiteSpace([string]$State.name)) {
    throw 'Task state missing name.'
  }
  if (-not (Test-HasProp $State 'state') -or [string]::IsNullOrWhiteSpace([string]$State.state)) {
    throw 'Task state missing state.'
  }
}

function New-TaskState {
  param(
    [Parameter(Mandatory)][string]$Name,
    [Parameter(Mandatory)][ValidateSet('coder', 'chore', 'researcher', 'vision')][string]$Role,
    [Parameter(Mandatory)][ValidateSet('small', 'standard', 'large')][string]$Size,
    [switch]$Security,
    [string[]]$DependsOn = @(),
    [string[]]$Files = @(),
    [string]$State = 'todo',
    [string]$Since
  )
  $kind = if ($Role -eq 'chore') { 'chore' } else { 'task' }
  $branch = if ($kind -eq 'chore') { $null } else { "conductor/$Name" }
  $now = if ($Since) { $Since } else { [DateTime]::UtcNow.ToString('o') }
  [pscustomobject]@{
    schema       = 1
    name         = $Name
    kind         = $kind
    role         = $Role
    size         = $Size
    security     = [bool]$Security
    depends_on   = ConvertTo-ObjectArray $DependsOn
    files        = ConvertTo-ObjectArray $Files
    state        = $State
    prev_state   = $null
    since        = $now
    spawned_at   = $null
    deadline     = $null
    attempt      = 1
    pane_tries   = 0
    tier         = $null
    address      = $null
    pane         = $null
    branch       = $branch
    approved_tip = $null
    merged_sha   = $null
    review       = $null
    waiting      = $null
    queued       = $null
    intent       = $null
    attempts     = ConvertTo-ObjectArray @()
  }
}

function Read-TaskState {
  param([Parameter(Mandatory)][string]$Path)
  $state = Read-Json -Path $Path
  if ($null -eq $state) { return $null }
  Assert-TaskStateValid $state
  Format-TaskStateArrays $state
}

function Write-TaskState {
  param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)]$State
  )
  Assert-TaskStateValid $State
  # since = when the task entered its current state; stamp it here so every transition gets it.
  $old = if (Test-Path -LiteralPath $Path) { Read-Json -Path $Path } else { $null }
  if ($old -and [string]$old.state -ne [string]$State.state) { Set-Prop $State 'since' ([DateTime]::UtcNow.ToString('o')) }
  $normalized = Format-TaskStateArrays $State
  Write-JsonAtomic -Path $Path -Object $normalized
}

function Invoke-Hc {
  param([Parameter(Mandatory)][string[]]$ArgList)
  Invoke-Native -Exe 'hc' -Args $ArgList
}

function Invoke-Spawn {
  param(
    [Parameter(Mandatory)][string[]]$ArgList,
    [Parameter(Mandatory)][string]$Repo
  )
  $spawnScript = Join-Path $script:AdvanceScriptDir 'spawn.ps1'
  Invoke-Native -Exe (Get-PwshExe) -Args (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $spawnScript) + $ArgList) -Cwd $Repo
}

function Invoke-Git {
  param(
    [Parameter(Mandatory)][string[]]$ArgList,
    [Parameter(Mandatory)][string]$Cwd
  )
  Invoke-Native -Exe 'git' -Args $ArgList -Cwd $Cwd
}

function Invoke-AdvanceChild {
  param(
    [Parameter(Mandatory)][string]$Repo,
    [int]$GapSec = 0
  )
  $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:AdvanceScriptPath, '-All', '-Repo', $Repo)
  if ($GapSec -gt 0) { $argsList += @('-Gap', [string]$GapSec) }
  Invoke-Native -Exe (Get-PwshExe) -Args $argsList -Cwd $Repo
}

function Escape-PsSingleQuote([string]$Value) {
  $Value -replace "'", "''"
}

function Get-LiveTerminals {
  $res = Invoke-Hc -ArgList @('ls', '--json')
  if ($null -eq $res -or $res.code -ne 0) {
    $err = if ($res) { "$($res.err) $($res.out)".Trim() } else { 'null response' }
    throw "hc ls --json failed: $err"
  }
  if ([string]::IsNullOrWhiteSpace([string]$res.out)) { return @() }
  $parsed = if ($PSVersionTable.PSVersion.Major -ge 6) {
    ConvertFrom-Json -InputObject $res.out -NoEnumerate
  } else {
    ConvertFrom-Json -InputObject $res.out
  }
  if ($null -eq $parsed -or $null -eq (Get-Prop $parsed 'terminals')) { return @() }
  @($parsed.terminals | Where-Object { $null -ne $_ })
}

function Find-LivePane($Terminals, [string]$PaneName) {
  if (-not $PaneName) { return $null }
  foreach ($t in @($Terminals)) {
    if ((Get-Prop $t 'name') -eq $PaneName -and (Get-Prop $t 'state') -eq 'live') { return $t }
  }
  $null
}

function Remove-GonePane([string]$PaneName) {
  if (-not $PaneName) { return }
  try { $null = Invoke-Hc -ArgList @('rm', $PaneName) } catch {}
}

function Start-Clock {
  param([string]$Repo)
  $root = Resolve-ConductorRepo $Repo
  $stateDir = Join-Path (Join-Path $root '.conductor') 'state'
  $lockPath = Join-Path $stateDir 'clock.lock'
  $lk = Open-FileLock -Path $lockPath
  if ($null -eq $lk) { return }
  $lk.Dispose()

  $terminals = Get-LiveTerminals
  if (Find-LivePane $terminals 'sh-pipeline') { return }

  $cmd = "& '$(Escape-PsSingleQuote $script:AdvanceScriptPath)' -Clock -Repo '$(Escape-PsSingleQuote $root)'"
  $res = Invoke-Spawn -ArgList @('-Name', 'sh-pipeline', '-Tier', 'shell', '-Command', $cmd) -Repo $root
  if ($res.code -ne 0) {
    $after = Get-LiveTerminals
    if (Find-LivePane $after 'sh-pipeline') { return }
    throw "Failed to start clock pane: $($res.err) $($res.out)"
  }
}

function Resolve-ConductorRepo([string]$RepoPath) {
  if ($RepoPath) {
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($RepoPath)
    $root = Get-RepoRoot -Path $full
    if ($root) { return $root }
    return $full
  }
  $root = Get-RepoRoot
  if (-not $root) { throw 'Not inside a git repo; pass -Repo.' }
  $root
}

function Get-RepoBranch([string]$RepoRoot) {
  $r = Invoke-Git -ArgList @('symbolic-ref', '--short', 'HEAD') -Cwd $RepoRoot
  if ($r.code -eq 0 -and -not [string]::IsNullOrWhiteSpace($r.out)) { return $r.out.Trim() }
  $r2 = Invoke-Git -ArgList @('rev-parse', '--abbrev-ref', 'HEAD') -Cwd $RepoRoot
  if ($r2.code -eq 0 -and -not [string]::IsNullOrWhiteSpace($r2.out)) { return $r2.out.Trim() }
  throw "Could not determine git branch in $RepoRoot"
}

function Read-TaskFile {
  param([Parameter(Mandatory)][string]$Path)
  $name = [IO.Path]::GetFileNameWithoutExtension($Path)
  $errors = New-Object System.Collections.Generic.List[string]

  if ($name.Length -gt 22) {
    $errors.Add("${name}: task name length $($name.Length) exceeds 22 characters")
  }
  if ($name -cnotmatch '^(code|test|dbg|web|sh|misc)-[a-z0-9_-]+$') {
    $errors.Add("${name}: invalid task name (use <code|test|dbg|web|sh|misc>-<suffix> with lowercase letters, digits, '-' or '_')")
  }

  $lines = [IO.File]::ReadAllLines($Path)
  $metaLines = @($lines | Where-Object { $_ -match '^#\s+Meta(?:\s+(.*))?$' })
  if ($metaLines.Count -eq 0) {
    $errors.Add("${name}: missing '# Meta' line")
  } elseif ($metaLines.Count -gt 1) {
    $errors.Add("${name}: multiple '# Meta' lines")
  }

  $meta = @{}
  if ($metaLines.Count -ge 1) {
    $rest = ($metaLines[0] -replace '^#\s+Meta\s*', '').Trim()
    if ($rest) {
      foreach ($tok in ($rest -split '\s+')) {
        if ($tok -notmatch '^([a-z_]+)=(.*)$') {
          $errors.Add("${name}: invalid # Meta token '$tok'")
          continue
        }
        $k = $Matches[1]; $v = $Matches[2]
        if ($k -notin @('role', 'size', 'depends', 'security')) {
          $errors.Add("${name}: unknown # Meta key '$k'")
          continue
        }
        if ($meta.ContainsKey($k)) {
          $errors.Add("${name}: duplicate # Meta key '$k'")
          continue
        }
        $meta[$k] = $v
      }
    }
  }

  $role = $meta['role']
  if (-not $role) {
    $errors.Add("${name}: missing # Meta role")
  } elseif ($role -notin @('coder', 'chore', 'researcher', 'vision')) {
    $errors.Add("${name}: invalid role '$role'")
  }

  $size = $meta['size']
  if (-not $size) {
    $errors.Add("${name}: missing # Meta size")
  } elseif ($size -notin @('small', 'standard', 'large')) {
    $errors.Add("${name}: invalid size '$size'")
  }

  $security = $false
  if ($meta.ContainsKey('security')) {
    if ($meta['security'] -eq 'yes') { $security = $true }
    elseif ($meta['security'] -eq 'no') { $security = $false }
    else { $errors.Add("${name}: invalid security '$($meta['security'])' (expected yes or no)") }
  }

  $depends = New-Object System.Collections.Generic.List[string]
  if ($meta.ContainsKey('depends') -and $meta['depends'] -ne '') {
    foreach ($d in ($meta['depends'] -split ',')) {
      $dt = $d.Trim()
      if (-not $dt) {
        $errors.Add("${name}: empty entry in # Meta depends")
      } else {
        $depends.Add($dt)
      }
    }
  }

  $files = New-Object System.Collections.Generic.List[string]
  $inFiles = $false
  foreach ($line in $lines) {
    if (-not $inFiles) {
      if ($line -match '^#\s+Files\s*$') { $inFiles = $true }
      continue
    }
    if ($line -match '^#') { break }
    $t = $line.Trim()
    if ($t) { $files.Add(($t -replace '\\', '/')) }
  }

  [pscustomobject]@{
    name     = $name
    role     = $role
    size     = $size
    security = $security
    depends  = @($depends)
    files    = @($files)
    errors   = @($errors)
  }
}

function Get-TaskStateFiles([string]$StateDir) {
  if (-not (Test-Path -LiteralPath $StateDir)) { return @() }
  @(Get-ChildItem -LiteralPath $StateDir -Filter '*.json' -File | Where-Object { $_.Name -notin @('job.json', 'quota.json') })
}

function Invoke-Plan {
  param([string]$RepoPath, [switch]$AddMode)
  $root = Resolve-ConductorRepo $RepoPath
  $condDir = Join-Path $root '.conductor'
  $tasksDir = Join-Path $condDir 'tasks'
  $stateDir = Join-Path $condDir 'state'

  if (-not (Test-Path -LiteralPath $tasksDir)) {
    throw "No tasks directory: $tasksDir"
  }

  $taskFiles = @(Get-ChildItem -LiteralPath $tasksDir -Filter '*.md' -File | Sort-Object Name | Where-Object {
    $b = [IO.Path]::GetFileNameWithoutExtension($_.Name)
    ($b -notlike 'rev-*') -and ($b -notmatch '-r\d+$')
  })
  if ($taskFiles.Count -eq 0) {
    throw "No task files found in $tasksDir"
  }

  $errors = New-Object System.Collections.Generic.List[string]
  $parsed = @{}
  $ordered = New-Object System.Collections.Generic.List[object]

  foreach ($f in $taskFiles) {
    $t = Read-TaskFile -Path $f.FullName
    foreach ($e in $t.errors) { $errors.Add($e) }
    $parsed[$t.name] = $t
    $ordered.Add($t)
  }

  foreach ($t in $ordered) {
    foreach ($dep in $t.depends) {
      if (-not $parsed.ContainsKey($dep)) {
        $errors.Add("$($t.name): unknown dependency '$dep'")
      }
    }
  }

  # Cycle detection (3-color DFS: 0=unvisited, 1=visiting, 2=done).
  $color = @{}
  $reportedCycles = New-Object System.Collections.Generic.HashSet[string]
  function Visit-Node([string]$u) {
    $color[$u] = 1
    foreach ($v in $parsed[$u].depends) {
      if (-not $parsed.ContainsKey($v)) { continue }
      $c = $color[$v]
      if ($c -eq 1) {
        $edge = "$u->$v"
        if ($reportedCycles.Add($edge)) {
          $errors.Add("${u}: dependency cycle involving '$v'")
        }
      } elseif (-not $c) {
        Visit-Node $v
      }
    }
    $color[$u] = 2
  }
  foreach ($t in $ordered) {
    if (-not $color[$t.name]) { Visit-Node $t.name }
  }

  if ($errors.Count -gt 0) {
    throw ("Plan validation failed:" + [Environment]::NewLine + " - " + ($errors -join ([Environment]::NewLine + " - ")))
  }

  $existing = @(Get-TaskStateFiles -StateDir $stateDir)
  if (-not $AddMode -and $existing.Count -gt 0) {
    throw "State already exists in $stateDir; use -Plan -Add to add new tasks only."
  }

  $branch = Get-RepoBranch -RepoRoot $root
  $now = [DateTime]::UtcNow.ToString('o')

  foreach ($t in $ordered) {
    $statePath = Join-Path $stateDir "$($t.name).json"
    if ($AddMode -and (Test-Path -LiteralPath $statePath)) { continue }
    $st = New-TaskState -Name $t.name -Role $t.role -Size $t.size -Security:$t.security -DependsOn $t.depends -Files $t.files -Since $now
    Write-TaskState -Path $statePath -State $st
  }

  $jobPath = Join-Path $stateDir 'job.json'
  if (-not $AddMode -or -not (Test-Path -LiteralPath $jobPath)) {
    $job = [pscustomobject]@{
      schema          = 1
      opus            = $env:HC_TERMINAL_ID
      branch          = $branch
      tag             = $null
      started         = $now
      summary_sent_at = $null
    }
    Write-JsonAtomic -Path $jobPath -Object $job
  } elseif ($AddMode) {
    $job = Read-Json -Path $jobPath
    if ($job) {
      Set-Prop $job 'summary_sent_at' $null
      Write-JsonAtomic -Path $jobPath -Object $job
    }
  }

  Start-Clock -Repo $root
}

function Invoke-Resume {
  param([string]$RepoPath)
  $root = Resolve-ConductorRepo $RepoPath
  $stateDir = Join-Path (Join-Path $root '.conductor') 'state'
  $jobPath = Join-Path $stateDir 'job.json'
  if (-not (Test-Path -LiteralPath $jobPath)) {
    throw "No job.json found at $jobPath; run -Plan first."
  }

  $job = Read-Json -Path $jobPath
  if ($null -eq $job) { throw "Empty job.json at $jobPath" }
  Set-Prop $job 'opus' $env:HC_TERMINAL_ID
  Write-JsonAtomic -Path $jobPath -Object $job

  $counts = @{}
  foreach ($f in (Get-TaskStateFiles -StateDir $stateDir)) {
    $st = Read-TaskState -Path $f.FullName
    if ($null -eq $st) { continue }
    $k = [string]$st.state
    $counts[$k] = [int]$counts[$k] + 1
  }

  $summary = if ($counts.Count -eq 0) {
    'tasks: none'
  } else {
    $parts = foreach ($k in ($counts.Keys | Sort-Object)) { "$k=$($counts[$k])" }
    'tasks: ' + ($parts -join ', ')
  }
  Write-Output $summary

  Start-Clock -Repo $root
}

function Open-TaskLock {
  param([Parameter(Mandatory)][string]$LockPath, [int]$Retries = 0)
  for ($i = 0; $i -le $Retries; $i++) {
    $lk = Open-FileLock -Path $LockPath
    if ($null -ne $lk) { return $lk }
    if ($i -lt $Retries) { Start-Sleep -Milliseconds 100 }
  }
  $null
}

function Get-StateDeadline {
  param([string]$State, [string]$Size, [datetime]$Now)
  switch ($State) {
    'spawned' {
      $mins = switch ($Size) { 'small' { 30 } 'standard' { 60 } 'large' { 120 } default { 60 } }
      return $Now.AddMinutes($mins).ToString('o')
    }
    'checking'  { return $Now.AddMinutes(25).ToString('o') }
    'reviewing' { return $Now.AddMinutes(45).ToString('o') }
    'merging'   { return $Now.AddMinutes(30).ToString('o') }
    'waiting'   { return $Now.AddMinutes(15).ToString('o') }
    default     { return $null }
  }
}

function Get-UnreadInboxCount([string]$StateDir) {
  $path = Join-Path $StateDir 'inbox.jsonl'
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return 0 }
  $bytes = [IO.File]::ReadAllBytes($path)
  $offset = 0
  $readPath = Join-Path $StateDir 'inbox.read'
  if (Test-Path -LiteralPath $readPath -PathType Leaf) {
    $parsed = 0
    if ([int]::TryParse(([IO.File]::ReadAllText($readPath)).Trim(), [ref]$parsed) -and
        $parsed -ge 0 -and $parsed -le $bytes.Length) { $offset = $parsed }
  }
  if ($bytes.Length -le $offset) { return 0 }
  $chunk = [Text.Encoding]::UTF8.GetString($bytes, $offset, $bytes.Length - $offset)
  $answerTimes = @{}
  $count = 0
  foreach ($line in ($chunk -split "\r?\n")) {
    $trimmed = $line.Trim()
    if (-not $trimmed) { continue }
    $item = $null
    try { $item = ConvertFrom-Json -InputObject $trimmed } catch { $item = $null }
    if ($null -ne $item -and [string](Get-Prop $item 'kind' '') -eq 'question') {
      $taskName = [string](Get-Prop $item 'task' '')
      if (-not [string]::IsNullOrWhiteSpace($taskName)) {
        if (-not $answerTimes.ContainsKey($taskName)) {
          $ansDt = $null
          try {
            $ansPath = Join-Path (Join-Path $StateDir $taskName) 'answer.json'
            if (Test-Path -LiteralPath $ansPath -PathType Leaf) {
              $ansObj = Read-Json -Path $ansPath
              if ($ansObj) { $ansDt = ConvertTo-UtcDateTime (Get-Prop $ansObj 'at') }
            }
          } catch {}
          $answerTimes[$taskName] = $ansDt
        }
        $itemDt = ConvertTo-UtcDateTime (Get-Prop $item 'at')
        $ansAt = $answerTimes[$taskName]
        if ($null -ne $itemDt -and $null -ne $ansAt -and $ansAt -gt $itemDt) { continue }
      }
    }
    $count++
  }
  $count
}

function Test-OpusCanReceive {
  $cfgPath = Join-Path (Get-RosterConfigDir) 'claude-status.json'
  if (-not (Test-Path -LiteralPath $cfgPath -PathType Leaf)) { return $true }
  $data = $null
  try { $data = Read-Json -Path $cfgPath } catch { return $true }
  if ($null -eq $data) { return $true }
  $rl = Get-Prop $data 'rate_limits'
  if ($null -eq $rl) { return $true }
  $five = Get-Prop $rl 'five_hour'
  if ($null -eq $five) { return $true }
  $nowUtc = [DateTime]::UtcNow
  $nowEpoch = ($nowUtc - [DateTime]::SpecifyKind([datetime]'1970-01-01T00:00:00', [DateTimeKind]::Utc)).TotalSeconds
  $resetsAt = Get-Prop $five 'resets_at'
  if ($null -ne $resetsAt) {
    $rEpoch = 0.0
    if ([double]::TryParse([string]$resetsAt, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$rEpoch)) {
      if ($rEpoch -lt $nowEpoch) { return $true }
    } else {
      $rDt = ConvertTo-UtcDateTime $resetsAt
      if ($null -ne $rDt -and $rDt -lt $nowUtc) { return $true }
    }
  }
  $used = Get-Prop $five 'used_percentage'
  if ($null -ne $used) {
    $uVal = 0.0
    if ($used -is [double] -or $used -is [int] -or $used -is [long] -or $used -is [decimal]) {
      return ((100.0 - [double]$used) -gt 10.0)
    }
    if ([double]::TryParse([string]$used, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$uVal)) {
      return ((100.0 - $uVal) -gt 10.0)
    }
    return $true
  }
  $rem = Get-Prop $five 'remaining_percentage'
  if ($null -ne $rem) {
    $remVal = 0.0
    if ($rem -is [double] -or $rem -is [int] -or $rem -is [long] -or $rem -is [decimal]) {
      return ([double]$rem -gt 10.0)
    }
    if ([double]::TryParse([string]$rem, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$remVal)) {
      return ($remVal -gt 10.0)
    }
    return $true
  }
  $true
}

function Add-InboxItem {
  param(
    [Parameter(Mandatory)][string]$StateDir,
    $Job,
    [AllowNull()][string]$Task,
    [Parameter(Mandatory)][string]$Kind,
    [Parameter(Mandatory)][string]$Text,
    [switch]$SendOpus,
    [datetime]$Now = [DateTime]::UtcNow
  )
  $inboxPath = Join-Path $StateDir 'inbox.jsonl'
  $lockPath = Join-Path $StateDir 'inbox.lock'
  $utf8 = New-Object Text.UTF8Encoding $false
  $sent = $false  # send first so the inbox line records whether Opus was actually told
  if ($SendOpus -and $Job) {
    $opus = [string](Get-Prop $Job 'opus' '')
    if (-not [string]::IsNullOrWhiteSpace($opus) -and (Test-OpusCanReceive)) {
      $msg = if ($Task) { "${Task}: $Text" } else { $Text }
      try { $r = Invoke-Hc -ArgList @('send', $opus, $msg); $sent = ($r -and $r.code -eq 0) } catch {}
    }
  }
  $entry = [pscustomobject]@{
    at   = $Now.ToUniversalTime().ToString('o')
    task = $Task
    kind = $Kind
    text = $Text
    sent = $sent
  }
  $line = (ConvertTo-Json -InputObject $entry -Compress -Depth 5) + "`n"
  $lk = Open-TaskLock -LockPath $lockPath -Retries 10
  try {
    [IO.File]::AppendAllText($inboxPath, $line, $utf8)
  } finally {
    if ($lk) { $lk.Dispose() }
  }
}

function Get-WorkerResultsPath {
  param([string]$Root, $State, [string]$PaneName)
  $condDir = Join-Path $Root '.conductor'
  if ((Get-Prop $State 'kind') -eq 'chore') {
    $p1 = Join-Path (Join-Path (Join-Path $condDir 'chore') $State.name) "results/$PaneName.md"
    if (Test-Path -LiteralPath $p1 -PathType Leaf) { return $p1 }
    $p2 = Join-Path (Join-Path (Join-Path $condDir 'chore') $PaneName) "results/$PaneName.md"
    if (Test-Path -LiteralPath $p2 -PathType Leaf) { return $p2 }
    return $p1
  }
  $p1 = Join-Path (Join-Path (Join-Path $condDir 'wt') $State.name) ".conductor/results/$PaneName.md"
  if (Test-Path -LiteralPath $p1 -PathType Leaf) { return $p1 }
  # Weaker models sometimes drop the "wt/<task>/.conductor" part of the path and write to the main results folder.
  $p2 = Join-Path (Join-Path $condDir 'results') "$PaneName.md"
  if (Test-Path -LiteralPath $p2 -PathType Leaf) { return $p2 }
  $p1
}

function Clear-PaneOutputs {
  param([string]$Root, $State, [string]$TargetPane, [string]$Kind)
  $condDir = Join-Path $Root '.conductor'
  $taskStateDir = Join-Path (Join-Path $condDir 'state') $State.name
  $paths = New-Object System.Collections.Generic.List[string]
  if ($Kind -eq 'coder') {
    if ((Get-Prop $State 'kind') -eq 'chore') {
      $paths.Add((Join-Path (Join-Path (Join-Path $condDir 'chore') $State.name) "results/$TargetPane.md"))
      $paths.Add((Join-Path (Join-Path (Join-Path $condDir 'chore') $TargetPane) "results/$TargetPane.md"))
    } else {
      $wtRes = Join-Path (Join-Path (Join-Path $condDir 'wt') $State.name) '.conductor/results'
      $paths.Add((Join-Path $wtRes "$TargetPane.md"))
      $paths.Add((Join-Path (Join-Path $condDir 'results') "$TargetPane.md"))
      $paths.Add((Join-Path $wtRes "rev-$($State.name).md"))
      $paths.Add((Join-Path $taskStateDir 'check.json'))
      $paths.Add((Join-Path $taskStateDir 'check.log'))
      $paths.Add((Join-Path $taskStateDir 'merge.json'))
    }
  } elseif ($Kind -eq 'check') {
    $paths.Add((Join-Path $taskStateDir 'check.json'))
    $paths.Add((Join-Path $taskStateDir 'check.log'))
  } elseif ($Kind -eq 'review') {
    $paths.Add((Join-Path (Join-Path (Join-Path $condDir 'wt') $State.name) ".conductor/results/rev-$($State.name).md"))
    $paths.Add((Join-Path (Join-Path $condDir 'results') "rev-$($State.name).md"))
  } elseif ($Kind -eq 'merge') {
    $paths.Add((Join-Path $taskStateDir 'merge.json'))
  }
  foreach ($p in $paths) {
    if (Test-Path -LiteralPath $p -PathType Leaf) {
      Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
  }
}

function Remove-WorktreeAndBranch {
  param([string]$Repo, [string]$WtPath, [string]$BranchName)
  if (Test-Path -LiteralPath $WtPath) {
    foreach ($d in (Get-ChildItem -LiteralPath $WtPath -Force -Directory -ErrorAction SilentlyContinue)) {
      if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        try { Remove-DirLink -Path $d.FullName } catch {}
      }
    }
    $null = Invoke-Git -ArgList @('worktree', 'remove', '--force', $WtPath) -Cwd $Repo
    if (Test-Path -LiteralPath $WtPath) {
      $hasReparse = @(Get-ChildItem -LiteralPath $WtPath -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }).Count -gt 0
      if (-not $hasReparse) {
        Remove-Item -LiteralPath $WtPath -Recurse -Force -ErrorAction SilentlyContinue
        $null = Invoke-Git -ArgList @('worktree', 'prune') -Cwd $Repo
      }
    }
  }
  if ($BranchName) {
    $null = Invoke-Git -ArgList @('branch', '-D', $BranchName) -Cwd $Repo
  }
}

function Remove-TaskWorktreeAndBranch {
  param([string]$Repo, [string]$TaskName)
  $condDir = Join-Path $Repo '.conductor'
  $wt = Join-Path (Join-Path $condDir 'wt') $TaskName
  try {
    $wtRes = Join-Path $wt '.conductor/results'
    if (Test-Path -LiteralPath $wtRes -PathType Container) {
      $taskStateDir = Join-Path (Join-Path $condDir 'state') $TaskName
      $r2Path = Join-Path $wtRes "$TaskName-r2.md"
      $r1Path = Join-Path $wtRes "$TaskName.md"
      $candidates = @($r2Path, $r1Path | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | ForEach-Object { Get-Item -LiteralPath $_ })
      if ($candidates.Count -gt 0) {
        $newest = $candidates | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
        if (-not (Test-Path -LiteralPath $taskStateDir)) { New-Item -ItemType Directory -Force -Path $taskStateDir | Out-Null }
        Copy-Item -LiteralPath $newest.FullName -Destination (Join-Path $taskStateDir 'result.md') -Force
      }
      $revPath = Join-Path $wtRes "rev-$TaskName.md"
      if (Test-Path -LiteralPath $revPath -PathType Leaf) {
        if (-not (Test-Path -LiteralPath $taskStateDir)) { New-Item -ItemType Directory -Force -Path $taskStateDir | Out-Null }
        Copy-Item -LiteralPath $revPath -Destination (Join-Path $taskStateDir 'review.md') -Force
      }
    }
  } catch {}
  Remove-WorktreeAndBranch -Repo $Repo -WtPath $wt -BranchName "conductor/$TaskName"
  $choreDir = Join-Path (Join-Path $condDir 'chore') $TaskName
  if (Test-Path -LiteralPath $choreDir) {
    Remove-Item -LiteralPath $choreDir -Recurse -Force -ErrorAction SilentlyContinue
  }
}

function Test-AllowedFile([string]$RelPath, [string[]]$Patterns) {
  $norm = ($RelPath -replace '\\', '/') -replace '^\./', ''
  foreach ($pat in @($Patterns)) {
    if ([string]::IsNullOrWhiteSpace($pat)) { continue }
    $p = ($pat -replace '\\', '/') -replace '^\./', ''
    if ($norm -like $p) { return $true }
    if ($p.EndsWith('/') -and $norm.StartsWith($p)) { return $true }
  }
  return $false
}

function Get-PorcelainEntries([string]$Output) {
  $entries = New-Object System.Collections.Generic.List[object]
  if ([string]::IsNullOrEmpty($Output)) { return @() }
  if ($Output.IndexOf([char]0) -ge 0) {
    $tokens = $Output -split "`0"
    for ($i = 0; $i -lt $tokens.Length; $i++) {
      $tok = $tokens[$i]
      if ([string]::IsNullOrEmpty($tok) -or $tok.Length -lt 4) { continue }
      $xy = $tok.Substring(0, 2)
      $p1 = $tok.Substring(3)
      $p2 = $null
      if ($xy[0] -eq 'R' -or $xy[0] -eq 'C') {
        $i++
        if ($i -lt $tokens.Length) { $p2 = $tokens[$i] }
      }
      $entries.Add([pscustomobject]@{ xy = $xy; path = $p1; orig = $p2 })
    }
  } else {
    foreach ($line in ($Output -split "\r?\n")) {
      if ($line.Length -lt 4) { continue }
      $xy = $line.Substring(0, 2)
      $p = $line.Substring(3).Trim('"')
      $entries.Add([pscustomobject]@{ xy = $xy; path = $p; orig = $null })
    }
  }
  ,$entries.ToArray()
}

function Move-DisallowedWorktreeChanges {
  param([string]$Repo, $Job, $State, [string]$Wt, [datetime]$Now)
  $stateDir = Join-Path (Join-Path $Repo '.conductor') 'state'
  $strayBase = Join-Path (Join-Path $stateDir $State.name) 'stray'
  $stRes = Invoke-Git -ArgList @('status', '--porcelain', '-z', '-uall') -Cwd $Wt
  if ($stRes.code -ne 0) { throw "git status failed in ${Wt}: $($stRes.err)" }

  $strayFiles = New-Object System.Collections.Generic.List[string]
  $allowed = @($State.files)
  function Move-ToStray([string]$RelPath, [string]$FullPath) {
    if (-not (Test-Path -LiteralPath $FullPath -PathType Leaf)) { return }
    $dst = Join-Path $strayBase ($RelPath -replace '/', [IO.Path]::DirectorySeparatorChar)
    $dstDir = Split-Path -Parent $dst
    if ($dstDir -and -not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
    Move-Item -LiteralPath $FullPath -Destination $dst -Force
    $strayFiles.Add($RelPath)
  }
  foreach ($e in (Get-PorcelainEntries $stRes.out)) {
    $rel = ($e.path -replace '\\', '/') -replace '^\./', ''
    $origRel = if ($e.orig) { ($e.orig -replace '\\', '/') -replace '^\./', '' } else { $null }
    $full = Join-Path $Wt ($rel -replace '/', [IO.Path]::DirectorySeparatorChar)
    $item = Get-Item -LiteralPath $full -Force -ErrorAction SilentlyContinue
    if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }

    $isAllowed = (Test-AllowedFile $rel $allowed) -and ((-not $origRel) -or (Test-AllowedFile $origRel $allowed))
    if ($isAllowed) { continue }

    if ($e.xy -eq '??') {
      Move-ToStray $rel $full
    } elseif ($e.xy[0] -eq 'A') {
      $null = Invoke-Git -ArgList @('reset', '-q', 'HEAD', '--', $rel) -Cwd $Wt
      Move-ToStray $rel $full
    } elseif ($origRel) {
      $null = Invoke-Git -ArgList @('reset', '-q', 'HEAD', '--', $rel, $origRel) -Cwd $Wt
      $null = Invoke-Git -ArgList @('checkout', '--', $origRel) -Cwd $Wt
      Move-ToStray $rel $full
    } else {
      if ($e.xy[0] -ne ' ' -and $e.xy[0] -ne '?') {
        $null = Invoke-Git -ArgList @('reset', '-q', 'HEAD', '--', $rel) -Cwd $Wt
      }
      $null = Invoke-Git -ArgList @('checkout', '--', $rel) -Cwd $Wt
    }
  }

  if ($strayFiles.Count -gt 0) {
    Add-InboxItem -StateDir $stateDir -Job $Job -Task $State.name -Kind 'stray' -Text ("Moved untracked files outside # Files to state/$($State.name)/stray/: " + ($strayFiles -join ', ')) -Now $Now
  }

  $rem = Invoke-Git -ArgList @('status', '--porcelain') -Cwd $Wt
  if ($rem.code -eq 0 -and -not [string]::IsNullOrWhiteSpace($rem.out)) {
    $addRes = Invoke-Git -ArgList @('add', '-A') -Cwd $Wt
    if ($addRes.code -ne 0) { throw "git add failed in ${Wt}: $($addRes.err)" }
    $idArgs = @()
    $cfgName = Invoke-Git -ArgList @('config', 'user.name') -Cwd $Wt
    $cfgEmail = Invoke-Git -ArgList @('config', 'user.email') -Cwd $Wt
    if ($cfgName.code -ne 0 -or [string]::IsNullOrWhiteSpace($cfgName.out)) { $idArgs += @('-c', 'user.name=conductor') }
    if ($cfgEmail.code -ne 0 -or [string]::IsNullOrWhiteSpace($cfgEmail.out)) { $idArgs += @('-c', 'user.email=conductor@localhost') }
    $cmRes = Invoke-Git -ArgList ($idArgs + @('commit', '-q', '-m', "$($State.name): worker changes")) -Cwd $Wt
    if ($cmRes.code -ne 0) { throw "git commit failed in ${Wt}: $($cmRes.err) $($cmRes.out)" }
  }
}

function Save-ReworkFailureNote {
  param([string]$Root, [string]$TaskName, [string]$Class, [string]$Detail)
  $notePath = Join-Path (Join-Path (Join-Path $Root '.conductor') "state/$TaskName") 'failure.txt'
  $dir = Split-Path -Parent $notePath
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $text = "Failure class: $Class`n"
  if ($Detail) { $text += $Detail.Trim() + "`n" }
  [IO.File]::WriteAllText($notePath, $text, (New-Object Text.UTF8Encoding $false))
}

function New-ReworkTaskFile {
  param([string]$Root, $State)
  $condDir = Join-Path $Root '.conductor'
  $origPath = Join-Path (Join-Path $condDir 'tasks') "$($State.name).md"
  $r2Path = Join-Path (Join-Path $condDir 'tasks') "$($State.name)-r2.md"
  $baseContent = if (Test-Path -LiteralPath $origPath -PathType Leaf) { [IO.File]::ReadAllText($origPath) } else { "# Meta role=$($State.role) size=$($State.size)`n" }

  $taskStateDir = Join-Path $condDir "state/$($State.name)"
  $notePath = Join-Path $taskStateDir 'failure.txt'
  $chkLog = Join-Path $taskStateDir 'check.log'
  $detail = $null
  if (Test-Path -LiteralPath $notePath -PathType Leaf) {
    $detail = [IO.File]::ReadAllText($notePath)
  } else {
    $lastClass = if (@($State.attempts).Count -gt 0) { [string]@($State.attempts)[-1].class } else { 'failed' }
    $revFile = Join-Path (Join-Path (Join-Path $condDir 'wt') $State.name) ".conductor/results/rev-$($State.name).md"
    $resFile = Get-WorkerResultsPath -Root $Root -State $State -PaneName $State.name
    if ($lastClass -eq 'check_failed' -and (Test-Path -LiteralPath $chkLog -PathType Leaf)) {
      $detail = "Failure class: check_failed`n" + [IO.File]::ReadAllText($chkLog)
    } elseif ($lastClass -eq 'review_failed' -and (Test-Path -LiteralPath $revFile -PathType Leaf)) {
      $detail = "Failure class: review_failed`n" + [IO.File]::ReadAllText($revFile)
    } elseif (Test-Path -LiteralPath $resFile -PathType Leaf) {
      $detail = "Failure class: $lastClass`n" + [IO.File]::ReadAllText($resFile)
    } else {
      $detail = "Failure class: $lastClass"
    }
  }
  $lines = @($detail.Trim() -split "\r?\n")
  if ($lines.Count -gt 1) {
    $rest = (@($lines[1..($lines.Count - 1)] | Select-Object -Last 40)) -join "`n"
    if ($rest.Length -gt 2048) { $rest = $rest.Substring($rest.Length - 2048) }
    $detail = "$($lines[0])`n$rest"
  } else {
    $detail = $detail.Trim()
  }
  if (Test-Path -LiteralPath $chkLog -PathType Leaf) {
    $detail += "`n(full log: .conductor/state/$($State.name)/check.log)"
  }
  $content = $baseContent.TrimEnd() + "`n`n# Previous Failure (Attempt 1)`n" + $detail + "`n"
  [IO.File]::WriteAllText($r2Path, $content, (New-Object Text.UTF8Encoding $false))
}

function Test-RateLimitText([string]$Text) {
  if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
  $Text -match '(?i)(FreeUsageLimitError|free-models-per-day|rate[\s_-]*limit|usage[\s_-]*limit|daily[\s_-]*(cap|limit)|quota[\s_-]*exceeded|too many requests|\b429\b|exhausted.*capacity|resource_exhausted)'
}

function Get-BreakerUntil([string]$Tier, [string]$Text, [datetime]$Now) {
  if (($Tier -like 'zen-*' -or $Tier -like 'oc-*') -and ($Text -match '(?i)(FreeUsageLimitError|free-models-per-day|daily)')) {
    return [DateTime]::SpecifyKind($Now.ToUniversalTime().Date.AddDays(1), [DateTimeKind]::Utc)
  }
  $Now.ToUniversalTime().AddHours(1)
}

function Parse-SpawnOutput([string]$Output, [string]$FallbackTier) {
  $tier = $FallbackTier
  $addr = $null
  if ($Output -match 'spawned\s+\S+\s+\(([^)]+)\)\s+as\s+(\S+)') {
    $tier = $Matches[1]
    $addr = $Matches[2]
  } elseif ($Output -match '\bas\s+([A-Za-z0-9_-]+)') {
    $addr = $Matches[1]
  }
  [pscustomobject]@{ tier = $tier; address = $addr }
}

function Invoke-LockedSpawn {
  param(
    [Parameter(Mandatory)]$State,
    [Parameter(Mandatory)][string]$TaskPath,
    [Parameter(Mandatory)][string]$LockPath,
    [Parameter(Mandatory)][ref]$LockRef,
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$Action,
    [Parameter(Mandatory)][string]$OutputKind,
    [Parameter(Mandatory)][string]$TargetPane,
    [AllowNull()][string]$Tier,
    [AllowNull()][string]$BaseTip,
    [Parameter(Mandatory)][string[]]$SpawnArgs,
    [Parameter(Mandatory)][scriptblock]$ApplySuccess,
    [Parameter(Mandatory)][datetime]$Now,
    [AllowNull()]$SpawnResult = $null
  )
  $nowIso = $Now.ToString('o')
  Clear-PaneOutputs -Root $Root -State $State -TargetPane $TargetPane -Kind $OutputKind
  Set-Prop $State 'intent' ([pscustomobject]@{
    action   = $Action
    target   = $TargetPane
    tier     = $Tier
    base_tip = $BaseTip
    at       = $nowIso
  })
  Write-TaskState -Path $TaskPath -State $State
  if ($LockRef.Value) { $LockRef.Value.Dispose(); $LockRef.Value = $null }

  $spRes = Invoke-Spawn -ArgList $SpawnArgs -Repo $Root
  if ($SpawnResult -is [ref]) { $SpawnResult.Value = $spRes }
  $liveAddr = $null
  $ok = ($null -ne $spRes -and $spRes.code -eq 0)
  if (-not $ok) {
    try {
      $pane = Find-LivePane (Get-LiveTerminals) $TargetPane
      if ($pane) { $ok = $true; $liveAddr = Get-Prop $pane 'address' }
    } catch {}
  }

  $LockRef.Value = Open-TaskLock -LockPath $LockPath -Retries 10
  if ($null -eq $LockRef.Value) { return $false }
  $fresh = Read-TaskState -Path $TaskPath
  if ($null -eq $fresh) { return $false }

  if ((Get-Prop $fresh 'state') -in @('dropped', 'merged', 'closed')) {
    if ($ok) {
      try { $null = Invoke-Hc -ArgList @('kill', $TargetPane) } catch {}
      Remove-GonePane $TargetPane
    }
    foreach ($p in $fresh.PSObject.Properties) { Set-Prop $State $p.Name $p.Value }
    return $false
  }

  if (-not $ok) {
    Set-Prop $fresh 'intent' $null
    Write-TaskState -Path $TaskPath -State $fresh
    foreach ($p in $fresh.PSObject.Properties) { Set-Prop $State $p.Name $p.Value }
    return $false
  }

  $parsed = Parse-SpawnOutput -Output ([string](Get-Prop $spRes 'out' '')) -FallbackTier $Tier
  $addr = if ($parsed.address) { $parsed.address } else { $liveAddr }
  & $ApplySuccess $fresh $addr $parsed.tier
  Set-Prop $fresh 'intent' $null
  Write-TaskState -Path $TaskPath -State $fresh
  foreach ($p in $fresh.PSObject.Properties) { Set-Prop $State $p.Name $p.Value }
  $true
}

function Get-CoderSpawnArgs($State, [string]$PaneName, [int]$Attempt) {
  if ((Get-Prop $State 'kind') -eq 'chore') {
    $a = @('-Name', $PaneName, '-Role', $State.role, '-Size', $State.size, '-Chore')
  } else {
    $a = @('-Name', $PaneName, '-Role', $State.role, '-Size', $State.size)
    if ([bool](Get-Prop $State 'security' $false)) { $a += '-Security' }
  }
  if ($Attempt -gt 1) { $a += @('-Attempt', [string]$Attempt) }
  $a
}

function Get-CheckCommandString([string]$Root, [string]$TaskName) {
  $chk = Join-Path $script:AdvanceScriptDir 'check.ps1'
  "& '$(Escape-PsSingleQuote $chk)' -Name $TaskName -Repo '$(Escape-PsSingleQuote $Root)'"
}

function Get-MergeCommandString([string]$TaskName) {
  $mrg = Join-Path $script:AdvanceScriptDir 'merge.ps1'
  "& '$(Escape-PsSingleQuote $mrg)' -Name $TaskName"
}

function Get-TierModel([string]$Tier) {
  if ([string]::IsNullOrWhiteSpace($Tier)) { return $null }
  try {
    $roster = Get-RosterData
    if ($roster -and $roster.tiers) {
      $tObj = $roster.tiers | Where-Object { $_.tier -eq $Tier } | Select-Object -First 1
      if ($tObj) {
        $m = Get-Prop $tObj 'model'
        if ($m) { return [string]$m }
      }
    }
  } catch {}
  return $null
}

function Add-TaskAttempt {
  param(
    [Parameter(Mandatory)]$State,
    [Parameter(Mandatory)][string]$RepoName,
    [AllowNull()][string]$Tier,
    [Parameter(Mandatory)][string]$Result,
    [AllowNull()][string]$Class,
    [Parameter(Mandatory)][datetime]$Now,
    [AllowNull()][string]$MergeSha
  )
  $utcNow = $Now.ToUniversalTime()
  $nowIso = $utcNow.ToString('o')
  $tierVal = if ([string]::IsNullOrWhiteSpace($Tier)) { $null } else { $Tier }
  $classVal = if ([string]::IsNullOrWhiteSpace($Class)) { $null } else { $Class }
  $model = Get-TierModel $tierVal
  $seconds = $null
  $spawnedDt = ConvertTo-UtcDateTime (Get-Prop $State 'spawned_at')
  if ($null -ne $spawnedDt) {
    $seconds = [int][Math]::Max(0, [Math]::Round(($utcNow - $spawnedDt).TotalSeconds))
  }

  $entryObj = [ordered]@{
    tier    = $tierVal
    model   = $model
    result  = $Result
    class   = $classVal
    at      = $nowIso
    seconds = $seconds
  }
  if ($PSBoundParameters.ContainsKey('MergeSha')) { $entryObj['merge_sha'] = $MergeSha }
  $attempts = @(Get-Prop $State 'attempts' @()) + @([pscustomobject]$entryObj)
  Set-Prop $State 'attempts' $attempts

  try {
    if ($script:OutcomesPath) {
      $dir = Split-Path -Parent $script:OutcomesPath
      if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
      }
      $outcome = [pscustomobject][ordered]@{
        at      = $nowIso
        repo    = $RepoName
        task    = [string](Get-Prop $State 'name' '')
        tier    = $tierVal
        model   = $model
        role    = [string](Get-Prop $State 'role' '')
        size    = [string](Get-Prop $State 'size' '')
        attempt = [int](Get-Prop $State 'attempt' 1)
        result  = $Result
        class   = $classVal
        seconds = $seconds
      }
      $line = ($outcome | ConvertTo-Json -Compress) + "`n"
      $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
      [IO.File]::AppendAllText($script:OutcomesPath, $line, $utf8NoBom)
      $allLines = [IO.File]::ReadAllLines($script:OutcomesPath)
      if ($allLines.Length -gt 1000) {
        $keep = $allLines[($allLines.Length - 1000)..($allLines.Length - 1)]
        [IO.File]::WriteAllText($script:OutcomesPath, (($keep -join "`n") + "`n"), $utf8NoBom)
      }
    }
  } catch {}
}

function Set-NoTierOutcome {
  param($State, [string]$TaskPath, [string]$StateDir, $Job, [string]$Reason, [string]$Until, [string]$WaitingPrevState, [datetime]$Now, [switch]$ResetAttempt, [string]$Message)
  $nowIso = $Now.ToString('o')
  if ($Reason -eq 'quota') {
    $waitUntil = if ($Until) { $Until } else { $Now.AddMinutes(30).ToString('o') }
    if ($ResetAttempt) { Set-Prop $State 'attempt' 1 }
    Set-Prop $State 'prev_state' $WaitingPrevState
    Set-Prop $State 'state' 'waiting'
    Set-Prop $State 'since' $nowIso
    Set-Prop $State 'deadline' $null
    Set-Prop $State 'pane_tries' 0
    Set-Prop $State 'pane' $null
    Set-Prop $State 'address' $null
    Set-Prop $State 'intent' $null
    Set-Prop $State 'waiting' ([pscustomobject]@{
      on                   = 'quota'
      question             = $null
      default              = $null
      asked_at             = $null
      until                = $waitUntil
      paused_remaining_sec = $null
    })
    Write-TaskState -Path $TaskPath -State $State
    return
  }

  $msg = if ($Message) {
    $Message
  } elseif ($Reason -in @('privacy', 'consent')) {
    'No free model may receive code: run setup and allow Zen, or install agy.'
  } else {
    "No eligible tier ($Reason)."
  }
  $repoName = Split-Path -Leaf (Split-Path -Parent (Split-Path -Parent $StateDir))
  Add-TaskAttempt -State $State -RepoName $repoName -Tier $null -Result 'failed' -Class 'no_tier' -Now $Now
  Set-Prop $State 'state' 'failed'
  Set-Prop $State 'prev_state' $null
  Set-Prop $State 'since' $nowIso
  Set-Prop $State 'deadline' $null
  Set-Prop $State 'pane_tries' 0
  Set-Prop $State 'pane' $null
  Set-Prop $State 'address' $null
  Set-Prop $State 'intent' $null
  Write-TaskState -Path $TaskPath -State $State
  Add-InboxItem -StateDir $StateDir -Job $Job -Task $State.name -Kind 'failed' -Text $msg -SendOpus -Now $Now
}

function Invoke-RateLimitReroute {
  param($State, [string]$TaskPath, [string]$LockPath, [ref]$LockRef, [string]$Root, $Job, [string]$ReadOut, [datetime]$Now)
  $nowIso = $Now.ToString('o')
  $stateDir = Join-Path (Join-Path $Root '.conductor') 'state'
  $failedTier = [string](Get-Prop $State 'tier' '')
  $breakerUntil = $Now.AddHours(1)
  if ($failedTier) {
    $breakerUntil = Get-BreakerUntil -Tier $failedTier -Text $ReadOut -Now $Now
    Set-Breaker -Tier $failedTier -Until $breakerUntil
  }
  Add-TaskAttempt -State $State -RepoName (Split-Path -Leaf $Root) -Tier $failedTier -Result 'rate_limited' -Class 'rate_limited' -Now $Now

  $att = [int](Get-Prop $State 'attempt' 1)
  $sec = [bool](Get-Prop $State 'security' $false)
  $sel = Select-Tier -Role $State.role -Size $State.size -Security:$sec -Attempt $att -Repo $Root
  if ($sel.tier) {
    $targetPane = if ($att -gt 1) { "$($State.name)-r$att" } else { $State.name }
    $spawnArgs = Get-CoderSpawnArgs -State $State -PaneName $targetPane -Attempt $att
    $ok = Invoke-LockedSpawn -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root `
      -Action 'spawn_coder' -OutputKind 'coder' -TargetPane $targetPane -Tier $sel.tier -BaseTip $null `
      -SpawnArgs $spawnArgs -Now $Now -ApplySuccess {
        param($s, $addr, $t)
        Set-Prop $s 'state' 'spawned'
        Set-Prop $s 'prev_state' $null
        Set-Prop $s 'since' $nowIso
        Set-Prop $s 'spawned_at' $nowIso
        Set-Prop $s 'deadline' (Get-StateDeadline -State 'spawned' -Size $s.size -Now $Now)
        Set-Prop $s 'pane_tries' 0
        Set-Prop $s 'pane' $targetPane
        Set-Prop $s 'address' $addr
        Set-Prop $s 'tier' $t
      }
    if (-not $ok -and $null -ne $LockRef.Value -and (Get-Prop $State 'state') -notin @('dropped', 'merged', 'closed')) {
      if ($att -gt 1) {
        Set-Prop $State 'state' 'rework'
        Set-Prop $State 'attempt' 1
      } else {
        Set-Prop $State 'state' 'todo'
      }
      Set-Prop $State 'prev_state' $null
      Set-Prop $State 'since' $nowIso
      Set-Prop $State 'deadline' $null
      Set-Prop $State 'pane_tries' 0
      Set-Prop $State 'pane' $null
      Set-Prop $State 'address' $null
      Set-Prop $State 'intent' $null
      Write-TaskState -Path $TaskPath -State $State
    }
    return
  }

  $waitPrev = if ($att -gt 1) { 'rework' } else { 'todo' }
  $untilStr = if ($sel.until) { $sel.until } else { $breakerUntil.ToString('o') }
  $noTierReason = if ($sel.reason -in @('privacy', 'consent')) { [string]$sel.reason } else { 'quota' }
  Set-NoTierOutcome -State $State -TaskPath $TaskPath -StateDir $stateDir -Job $Job -Reason $noTierReason -Until $untilStr -WaitingPrevState $waitPrev -Now $Now -ResetAttempt:($att -gt 1)
}

function Enter-ReworkState {
  param($State, [string]$TaskPath, [string]$Root, [string]$Class, [string]$Tier, [string]$Detail, [datetime]$Now)
  $nowIso = $Now.ToString('o')
  Save-ReworkFailureNote -Root $Root -TaskName $State.name -Class $Class -Detail $Detail
  Add-TaskAttempt -State $State -RepoName (Split-Path -Leaf $Root) -Tier $Tier -Result 'failed' -Class $Class -Now $Now
  Set-Prop $State 'state' 'rework'
  Set-Prop $State 'prev_state' $null
  Set-Prop $State 'since' $nowIso
  Set-Prop $State 'deadline' $null
  Set-Prop $State 'pane_tries' 0
  Set-Prop $State 'pane' $null
  Set-Prop $State 'address' $null
  Set-Prop $State 'approved_tip' $null
  Set-Prop $State 'review' $null
  Set-Prop $State 'queued' $null
  Set-Prop $State 'intent' $null
  Write-TaskState -Path $TaskPath -State $State
}

function Fail-TaskInfra {
  param($State, [string]$TaskPath, [string]$StateDir, $Job, [string]$Tier, [string]$Message, [datetime]$Now)
  $nowIso = $Now.ToString('o')
  $repoName = Split-Path -Leaf (Split-Path -Parent (Split-Path -Parent $StateDir))
  Add-TaskAttempt -State $State -RepoName $repoName -Tier $Tier -Result 'failed' -Class 'infra' -Now $Now
  Set-Prop $State 'state' 'failed'
  Set-Prop $State 'prev_state' $null
  Set-Prop $State 'since' $nowIso
  Set-Prop $State 'deadline' $null
  Set-Prop $State 'pane_tries' 0
  Set-Prop $State 'pane' $null
  Set-Prop $State 'address' $null
  Set-Prop $State 'intent' $null
  Write-TaskState -Path $TaskPath -State $State
  Add-InboxItem -StateDir $StateDir -Job $Job -Task $State.name -Kind 'failed' -Text $Message -SendOpus -Now $Now
}

function Restore-FromWaiting {
  param($State, [string]$TaskPath, [datetime]$Now)
  $nowIso = $Now.ToString('o')
  $w = Get-Prop $State 'waiting'
  $rem = if ($w) { Get-Prop $w 'paused_remaining_sec' } else { $null }
  $restoredDeadline = if ($null -ne $rem) { $Now.AddSeconds([double]$rem).ToString('o') } else { $null }
  Set-Prop $State 'state' (Get-Prop $State 'prev_state')
  Set-Prop $State 'prev_state' $null
  Set-Prop $State 'waiting' $null
  Set-Prop $State 'since' $nowIso
  Set-Prop $State 'deadline' $restoredDeadline
  Set-Prop $State 'pane_tries' 0
  Write-TaskState -Path $TaskPath -State $State
}

function Test-QuestionTrigger {
  param($State, [string]$TaskPath, [string]$TaskStateDir, [datetime]$Now)
  if ($State.state -in @('merged', 'closed', 'dropped', 'failed', 'waiting')) { return $false }
  $qPath = Join-Path $TaskStateDir 'question.json'
  if (-not (Test-Path -LiteralPath $qPath -PathType Leaf)) { return $false }
  $q = $null
  try { $q = Read-Json -Path $qPath } catch { return $false }
  if ($null -eq $q) { return $false }

  $qRawAt = Get-Prop $q 'at' (Get-Prop $q 'asked_at')
  $qAt = if ($qRawAt) { ConvertTo-UtcDateTime $qRawAt } else { [IO.File]::GetLastWriteTimeUtc($qPath) }
  if ($null -eq $qAt) { $qAt = [IO.File]::GetLastWriteTimeUtc($qPath) }

  $lastRaw = Get-Prop $State 'last_question_at'
  if ($lastRaw) {
    $lastAt = ConvertTo-UtcDateTime $lastRaw
    if ($null -ne $lastAt -and $qAt -le $lastAt) { return $false }
  }

  $rem = $null
  if (Get-Prop $State 'deadline') {
    $dl = ConvertTo-UtcDateTime $State.deadline
    if ($dl) { $rem = [Math]::Max(0.0, ($dl - $Now).TotalSeconds) }
  }
  $qAtIso = $qAt.ToUniversalTime().ToString('o')
  Set-Prop $State 'prev_state' $State.state
  Set-Prop $State 'state' 'waiting'
  Set-Prop $State 'since' ($Now.ToString('o'))
  Set-Prop $State 'deadline' (Get-StateDeadline -State 'waiting' -Size $State.size -Now $Now)
  Set-Prop $State 'pane_tries' 0
  Set-Prop $State 'last_question_at' $qAtIso
  Set-Prop $State 'waiting' ([pscustomobject]@{
    on                   = 'question'
    question             = [string](Get-Prop $q 'question' (Get-Prop $q 'text' ''))
    default              = Get-Prop $q 'default'
    asked_at             = $qAtIso
    until                = $null
    paused_remaining_sec = $rem
  })
  Write-TaskState -Path $TaskPath -State $State
  $true
}

function Step-IntentRecovery {
  param($State, [string]$TaskPath, [string]$Root, $Terminals, [ref]$ActiveMerging, [datetime]$Now)
  $intent = Get-Prop $State 'intent'
  if ($null -eq $intent) { return $false }
  $act = [string](Get-Prop $intent 'action' '')
  $tgt = [string](Get-Prop $intent 'target' '')
  $live = Find-LivePane $Terminals $tgt
  $taskStateDir = Join-Path (Join-Path $Root '.conductor') "state/$($State.name)"
  $doneFile = switch ($act) {
    'spawn_coder'      { Test-Path -LiteralPath (Get-WorkerResultsPath -Root $Root -State $State -PaneName $tgt) }
    'spawn_rework'     { Test-Path -LiteralPath (Get-WorkerResultsPath -Root $Root -State $State -PaneName $tgt) }
    'commit_and_check' { Test-Path -LiteralPath (Join-Path $taskStateDir 'check.json') }
    'spawn_check'      { Test-Path -LiteralPath (Join-Path $taskStateDir 'check.json') }
    'spawn_review'     { Test-Path -LiteralPath (Join-Path (Join-Path $Root '.conductor') "wt/$($State.name)/.conductor/results/rev-$($State.name).md") }
    'spawn_merge'      { Test-Path -LiteralPath (Join-Path $taskStateDir 'merge.json') }
    default            { $false }
  }
  if (-not $live -and -not $doneFile) {
    if ($act -in @('spawn_coder', 'spawn_rework')) {
      Set-Prop $State 'intent' $null
      Write-TaskState -Path $TaskPath -State $State
    }
    return $false
  }

  $nowIso = $Now.ToString('o')
  $addr = if ($live) { Get-Prop $live 'address' } else { Get-Prop $State 'address' }
  switch ($act) {
    'spawn_coder' {
      $State.state = 'spawned'; $State.prev_state = $null; $State.since = $nowIso
      Set-Prop $State 'spawned_at' (Get-Prop $intent 'at' $nowIso)
      $State.deadline = Get-StateDeadline -State 'spawned' -Size $State.size -Now $Now
      $State.pane = $tgt; $State.address = $addr; $State.pane_tries = 0
      if (Get-Prop $intent 'tier') { $State.tier = $intent.tier }
    }
    'spawn_rework' {
      $State.state = 'spawned'; $State.prev_state = $null; $State.since = $nowIso
      Set-Prop $State 'spawned_at' (Get-Prop $intent 'at' $nowIso)
      $State.deadline = Get-StateDeadline -State 'spawned' -Size $State.size -Now $Now
      $State.attempt = 2; $State.pane = $tgt; $State.address = $addr; $State.pane_tries = 0
      if (Get-Prop $intent 'tier') { $State.tier = $intent.tier }
    }
    { $_ -in @('commit_and_check', 'spawn_check') } {
      $State.state = 'checking'; $State.prev_state = $null; $State.since = $nowIso
      $State.deadline = Get-StateDeadline -State 'checking' -Size $State.size -Now $Now
      $State.pane = $tgt; $State.address = $addr
    }
    'spawn_review' {
      $State.state = 'reviewing'; $State.prev_state = $null; $State.since = $nowIso
      $State.deadline = Get-StateDeadline -State 'reviewing' -Size $State.size -Now $Now
      $State.pane = $tgt; $State.address = $addr
      $rv = Get-Prop $State 'review'
      $intentBase = Get-Prop $intent 'base_tip'
      if (-not $rv -or ($intentBase -and [string](Get-Prop $rv 'base_tip' '') -ne [string]$intentBase)) {
        Set-Prop $State 'review' ([pscustomobject]@{ name = $tgt; tier = (Get-Prop $intent 'tier'); base_tip = $intentBase; tries = 0; verdict = $null })
      }
    }
    'spawn_merge' {
      if ($State.state -ne 'merging') { $ActiveMerging.Value++ }
      $State.state = 'merging'; $State.prev_state = $null; $State.since = $nowIso
      $State.deadline = Get-StateDeadline -State 'merging' -Size $State.size -Now $Now
      $State.pane = $tgt; $State.address = $addr
    }
  }
  Set-Prop $State 'intent' $null
  Write-TaskState -Path $TaskPath -State $State
  $true
}

function Step-TodoState {
  param($State, [string]$TaskPath, [string]$LockPath, [ref]$LockRef, [string]$Root, $Job, [hashtable]$TaskSnapshot, [datetime]$Now)
  $stateDir = Join-Path (Join-Path $Root '.conductor') 'state'
  foreach ($depName in @($State.depends_on)) {
    if (-not $TaskSnapshot.ContainsKey($depName)) { return }
    $dep = $TaskSnapshot[$depName]
    $depDone = ($dep.state -eq 'merged') -or ((Get-Prop $dep 'kind') -eq 'chore' -and $dep.state -eq 'closed')
    if (-not $depDone) { return }
  }

  $sec = [bool](Get-Prop $State 'security' $false)
  $sel = Select-Tier -Role $State.role -Size $State.size -Security:$sec -Attempt 1 -Repo $Root
  if (-not $sel.tier) {
    Set-NoTierOutcome -State $State -TaskPath $TaskPath -StateDir $stateDir -Job $Job -Reason $sel.reason -Until $sel.until -WaitingPrevState 'todo' -Now $Now
    return
  }

  $nowIso = $Now.ToString('o')
  $spawnArgs = Get-CoderSpawnArgs -State $State -PaneName $State.name -Attempt 1
  $null = Invoke-LockedSpawn -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root `
    -Action 'spawn_coder' -OutputKind 'coder' -TargetPane $State.name -Tier $sel.tier -BaseTip $null `
    -SpawnArgs $spawnArgs -Now $Now -ApplySuccess {
      param($s, $addr, $t)
      Set-Prop $s 'state' 'spawned'
      Set-Prop $s 'prev_state' $null
      Set-Prop $s 'since' $nowIso
      Set-Prop $s 'spawned_at' $nowIso
      Set-Prop $s 'deadline' (Get-StateDeadline -State 'spawned' -Size $s.size -Now $Now)
      Set-Prop $s 'attempt' 1
      Set-Prop $s 'pane_tries' 0
      Set-Prop $s 'pane' $s.name
      Set-Prop $s 'address' $addr
      Set-Prop $s 'tier' $t
    }
}

function Step-SpawnedState {
  param($State, [string]$TaskPath, [string]$LockPath, [ref]$LockRef, [string]$Root, $Job, $Terminals, [datetime]$Now)
  $nowIso = $Now.ToString('o')
  $paneName = if (Get-Prop $State 'pane') { [string]$State.pane } else { [string]$State.name }
  $live = Find-LivePane $Terminals $paneName
  $resultsPath = Get-WorkerResultsPath -Root $Root -State $State -PaneName $paneName

  if (-not $live) {
    if (Test-Path -LiteralPath $resultsPath -PathType Leaf) {
      $lines = [IO.File]::ReadAllLines($resultsPath)
      $first = if ($lines.Length -gt 0) { $lines[0].Trim() } else { '' }
      if ($first -match '^STATUS:\s*(done|blocked|failed)\b') {
        $statusWord = $Matches[1]
        if ($statusWord -eq 'done') {
          if ((Get-Prop $State 'kind') -eq 'chore') {
            Add-TaskAttempt -State $State -RepoName (Split-Path -Leaf $Root) -Tier $State.tier -Result 'done' -Class $null -Now $Now
            Set-Prop $State 'state' 'closed'
            Set-Prop $State 'prev_state' $null
            Set-Prop $State 'since' $nowIso
            Set-Prop $State 'deadline' $null
            Set-Prop $State 'pane_tries' 0
            Set-Prop $State 'pane' $null
            Set-Prop $State 'address' $null
            Set-Prop $State 'intent' $null
            Write-TaskState -Path $TaskPath -State $State
            Remove-GonePane $paneName
            return
          }

          Set-Prop $State 'intent' ([pscustomobject]@{ action = 'commit_and_check'; target = "sh-chk-$($State.name)"; at = $nowIso })
          Write-TaskState -Path $TaskPath -State $State
          $wt = Join-Path (Join-Path $Root '.conductor') "wt/$($State.name)"
          Move-DisallowedWorktreeChanges -Repo $Root -Job $Job -State $State -Wt $wt -Now $Now
          Remove-GonePane $paneName

          $chkPane = "sh-chk-$($State.name)"
          $chkCmd = Get-CheckCommandString -Root $Root -TaskName $State.name
          $null = Invoke-LockedSpawn -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root `
            -Action 'commit_and_check' -OutputKind 'check' -TargetPane $chkPane -Tier 'shell' -BaseTip $null `
            -SpawnArgs @('-Name', $chkPane, '-Tier', 'shell', '-Command', $chkCmd) -Now $Now -ApplySuccess {
              param($s, $addr, $t)
              Set-Prop $s 'state' 'checking'
              Set-Prop $s 'prev_state' $null
              Set-Prop $s 'since' $nowIso
              Set-Prop $s 'deadline' (Get-StateDeadline -State 'checking' -Size $s.size -Now $Now)
              Set-Prop $s 'pane_tries' 0
              Set-Prop $s 'pane' $chkPane
              Set-Prop $s 'address' $addr
            }
          return
        }
      }

      $body = [IO.File]::ReadAllText($resultsPath)
      Remove-GonePane $paneName
      Enter-ReworkState -State $State -TaskPath $TaskPath -Root $Root -Class 'worker_failed' -Tier ([string]$State.tier) -Detail $body -Now $Now
      return
    }

    # Pane gone and no results file: check screen once for immediate rate limit exit before declaring worker_died.
    $readOut = ''
    try {
      $r = Invoke-Hc -ArgList @('read', $paneName, '--lines', '20')
      if ($r -and $r.code -eq 0) { $readOut = [string]$r.out }
    } catch {}
    Remove-GonePane $paneName
    if (Test-RateLimitText $readOut) {
      Invoke-RateLimitReroute -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root -Job $Job -ReadOut $readOut -Now $Now
      return
    }
    Enter-ReworkState -State $State -TaskPath $TaskPath -Root $Root -Class 'worker_died' -Tier ([string]$State.tier) -Detail 'Worker exited without a results file.' -Now $Now
    return
  }

  $dl = ConvertTo-UtcDateTime (Get-Prop $State 'deadline')
  if ($null -ne $dl -and $Now -ge $dl) {
    $readOut = ''
    try {
      $r = Invoke-Hc -ArgList @('read', $paneName, '--lines', '20')
      if ($r -and $r.code -eq 0) { $readOut = [string]$r.out }
    } catch {}
    try { $null = Invoke-Hc -ArgList @('kill', $paneName) } catch {}
    Remove-GonePane $paneName
    if (Test-RateLimitText $readOut) {
      Invoke-RateLimitReroute -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root -Job $Job -ReadOut $readOut -Now $Now
      return
    }
    Enter-ReworkState -State $State -TaskPath $TaskPath -Root $Root -Class 'worker_died' -Tier ([string]$State.tier) -Detail 'Worker timed out and was killed.' -Now $Now
  }
}

function Resolve-ReviewSpawnFailure {
  param($State, [string]$TaskPath, [string]$StateDir, $Job, $SpawnRes, [string]$WaitingPrevState, [datetime]$Now)
  $rv = Get-Prop $State 'review'
  $rolledBack = $false
  if ($rv -and [int](Get-Prop $rv 'tries' 0) -ne 0) {
    Set-Prop $rv 'tries' 0
    $rolledBack = $true
  }
  $spMsg = if ($null -ne $SpawnRes) { ("$($SpawnRes.err) $($SpawnRes.out)").Trim() } else { '' }
  if ($spMsg -match '(?i)No free model may receive code|\((privacy|consent)\)') {
    Set-NoTierOutcome -State $State -TaskPath $TaskPath -StateDir $StateDir -Job $Job -Reason 'privacy' -Until $null -WaitingPrevState $WaitingPrevState -Now $Now
  } elseif ($spMsg -match '(?i)agy_missing') {
    Set-NoTierOutcome -State $State -TaskPath $TaskPath -StateDir $StateDir -Job $Job -Reason 'agy_missing' -Until $null -WaitingPrevState $WaitingPrevState -Now $Now -Message $spMsg
  } elseif ($spMsg -match '(?i)\(quota(?:\s+until\s+([^)]+))?\)(?:\s*\(until\s+([^)]+)\))?') {
    $uRaw = if ($Matches[1]) { $Matches[1] } elseif ($Matches[2]) { $Matches[2] } else { $null }
    $uDt = if ($uRaw) { ConvertTo-UtcDateTime $uRaw } else { $null }
    $uIso = if ($uDt) { $uDt.ToString('o') } else { $Now.AddMinutes(30).ToString('o') }
    Set-NoTierOutcome -State $State -TaskPath $TaskPath -StateDir $StateDir -Job $Job -Reason 'quota' -Until $uIso -WaitingPrevState $WaitingPrevState -Now $Now
  } elseif ($rolledBack) {
    Write-TaskState -Path $TaskPath -State $State
  }
}

function Step-CheckingState {
  param($State, [string]$TaskPath, [string]$LockPath, [ref]$LockRef, [string]$Root, $Job, $Terminals, [datetime]$Now)
  $nowIso = $Now.ToString('o')
  $stateDir = Join-Path (Join-Path $Root '.conductor') 'state'
  $taskStateDir = Join-Path $stateDir $State.name
  $chkPane = if (Get-Prop $State 'pane') { [string]$State.pane } else { "sh-chk-$($State.name)" }
  $live = Find-LivePane $Terminals $chkPane
  $chkJsonPath = Join-Path $taskStateDir 'check.json'

  if (Test-Path -LiteralPath $chkJsonPath -PathType Leaf) {
    if (-not $live) { Remove-GonePane $chkPane }
    $chk = Read-Json -Path $chkJsonPath
    $exitCode = if ($null -ne $chk -and $null -ne (Get-Prop $chk 'exit')) { [int]$chk.exit } else { 1 }
    if ($exitCode -ne 0) {
      $logPath = Join-Path $taskStateDir 'check.log'
      $detail = if (Test-Path -LiteralPath $logPath -PathType Leaf) { [IO.File]::ReadAllText($logPath) } else { "Check exited with code $exitCode." }
      Enter-ReworkState -State $State -TaskPath $TaskPath -Root $Root -Class 'check_failed' -Tier ([string]$State.tier) -Detail $detail -Now $Now
      return
    }

    $tipRes = Invoke-Git -ArgList @('rev-parse', "conductor/$($State.name)") -Cwd $Root
    if ($tipRes.code -ne 0 -or [string]::IsNullOrWhiteSpace($tipRes.out)) {
      $wt = Join-Path (Join-Path $Root '.conductor') "wt/$($State.name)"
      $tipRes = Invoke-Git -ArgList @('rev-parse', 'HEAD') -Cwd $wt
    }
    if ($tipRes.code -ne 0 -or [string]::IsNullOrWhiteSpace($tipRes.out)) { throw "Could not resolve branch tip for $($State.name)" }
    $tipSha = $tipRes.out.Trim()

    if ($State.size -eq 'small' -and -not [bool](Get-Prop $State 'security' $false)) {
      Set-Prop $State 'approved_tip' $tipSha
      Set-Prop $State 'state' 'reviewed'
      Set-Prop $State 'prev_state' $null
      Set-Prop $State 'since' $nowIso
      Set-Prop $State 'deadline' $null
      Set-Prop $State 'pane_tries' 0
      Set-Prop $State 'pane' $null
      Set-Prop $State 'address' $null
      Set-Prop $State 'intent' $null
      Write-TaskState -Path $TaskPath -State $State
      return
    }

    $revName = "rev-$($State.name)"
    $spRes = $null
    $ok = Invoke-LockedSpawn -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root `
      -Action 'spawn_review' -OutputKind 'review' -TargetPane $revName -Tier $null -BaseTip $tipSha `
      -SpawnArgs @('-Review', $State.name) -Now $Now -SpawnResult ([ref]$spRes) -ApplySuccess {
        param($s, $addr, $t)
        Set-Prop $s 'review' ([pscustomobject]@{ name = $revName; tier = $t; base_tip = $tipSha; tries = 0; verdict = $null })
        Set-Prop $s 'state' 'reviewing'
        Set-Prop $s 'prev_state' $null
        Set-Prop $s 'since' $nowIso
        Set-Prop $s 'deadline' (Get-StateDeadline -State 'reviewing' -Size $s.size -Now $Now)
        Set-Prop $s 'pane_tries' 0
        Set-Prop $s 'pane' $revName
        Set-Prop $s 'address' $addr
      }
    if (-not $ok -and $null -ne $LockRef.Value -and (Get-Prop $State 'state') -notin @('dropped', 'merged', 'closed')) {
      Resolve-ReviewSpawnFailure -State $State -TaskPath $TaskPath -StateDir $stateDir -Job $Job -SpawnRes $spRes -WaitingPrevState 'checking' -Now $Now
    }
    return
  }

  $dl = ConvertTo-UtcDateTime (Get-Prop $State 'deadline')
  $timedOut = ($null -ne $dl -and $Now -ge $dl)
  if (-not $live -or $timedOut) {
    if ($live -and $timedOut) { try { $null = Invoke-Hc -ArgList @('kill', $chkPane) } catch {} }
    Remove-GonePane $chkPane
    $tries = [int](Get-Prop $State 'pane_tries' 0)
    if ($tries -eq 0) {
      Set-Prop $State 'pane_tries' 1
      $chkCmd = Get-CheckCommandString -Root $Root -TaskName $State.name
      $ok = Invoke-LockedSpawn -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root `
        -Action 'spawn_check' -OutputKind 'check' -TargetPane $chkPane -Tier 'shell' -BaseTip $null `
        -SpawnArgs @('-Name', $chkPane, '-Tier', 'shell', '-Command', $chkCmd) -Now $Now -ApplySuccess {
          param($s, $addr, $t)
          Set-Prop $s 'since' $nowIso
          Set-Prop $s 'deadline' (Get-StateDeadline -State 'checking' -Size $s.size -Now $Now)
          Set-Prop $s 'pane' $chkPane
          Set-Prop $s 'address' $addr
        }
      if (-not $ok -and $null -ne $LockRef.Value -and (Get-Prop $State 'state') -notin @('dropped', 'merged', 'closed')) {
        Set-Prop $State 'pane_tries' 0
        Write-TaskState -Path $TaskPath -State $State
      }
    } else {
      Fail-TaskInfra -State $State -TaskPath $TaskPath -StateDir $stateDir -Job $Job -Tier ([string]$State.tier) -Message "Check pane $chkPane died twice (infra)." -Now $Now
    }
  }
}

function Step-ReviewingState {
  param($State, [string]$TaskPath, [string]$LockPath, [ref]$LockRef, [string]$Root, $Job, $Terminals, [datetime]$Now)
  $nowIso = $Now.ToString('o')
  $condDir = Join-Path $Root '.conductor'
  $stateDir = Join-Path $condDir 'state'
  $revObj = Get-Prop $State 'review'
  $revName = if ($revObj -and (Get-Prop $revObj 'name')) { [string]$revObj.name } elseif (Get-Prop $State 'pane') { [string]$State.pane } else { "rev-$($State.name)" }
  $baseTip = if ($revObj) { [string](Get-Prop $revObj 'base_tip' '') } else { '' }
  $revTier = if ($revObj) { [string](Get-Prop $revObj 'tier' '') } else { '' }
  $revTries = if ($revObj) { [int](Get-Prop $revObj 'tries' 0) } else { 0 }
  $wt = Join-Path (Join-Path $condDir 'wt') $State.name
  $verdictPath = Join-Path $wt ".conductor/results/$revName.md"
  $verdictMain = Join-Path (Join-Path $condDir 'results') "$revName.md"  # same shortened-path slip as worker results
  if (-not (Test-Path -LiteralPath $verdictPath -PathType Leaf) -and (Test-Path -LiteralPath $verdictMain -PathType Leaf)) { $verdictPath = $verdictMain }
  $live = Find-LivePane $Terminals $revName

  $dl = ConvertTo-UtcDateTime (Get-Prop $State 'deadline')
  $timedOut = ($null -ne $dl -and $Now -ge $dl)
  if ($live -and -not $timedOut) { return }

  $isVoid = $false
  if ($live -and $timedOut) {
    try { $null = Invoke-Hc -ArgList @('kill', $revName) } catch {}
    Remove-GonePane $revName
    $isVoid = $true
  } else {
    Remove-GonePane $revName
    $wtSt = Invoke-Git -ArgList @('status', '--porcelain') -Cwd $wt
    $wtHead = Invoke-Git -ArgList @('rev-parse', 'HEAD') -Cwd $wt
    $cleanWt = ($wtSt.code -eq 0 -and [string]::IsNullOrWhiteSpace($wtSt.out)) -and
               ($wtHead.code -eq 0 -and (-not $baseTip -or $wtHead.out.Trim() -eq $baseTip))
    $verdict = $null
    if ($cleanWt -and (Test-Path -LiteralPath $verdictPath -PathType Leaf)) {
      $lines = [IO.File]::ReadAllLines($verdictPath)
      $first = if ($lines.Length -gt 0) { $lines[0].Trim() } else { '' }
      if ($first -match '^(?i)(pass|fail)\b') { $verdict = $Matches[1].ToLowerInvariant() }
    }
    if (-not $cleanWt -or $null -eq $verdict) {
      $isVoid = $true
    } elseif ($verdict -eq 'pass') {
      if ($revObj) { Set-Prop $revObj 'verdict' 'pass' }
      Set-Prop $State 'approved_tip' $baseTip
      Set-Prop $State 'state' 'reviewed'
      Set-Prop $State 'prev_state' $null
      Set-Prop $State 'since' $nowIso
      Set-Prop $State 'deadline' $null
      Set-Prop $State 'pane_tries' 0
      Set-Prop $State 'pane' $null
      Set-Prop $State 'address' $null
      Set-Prop $State 'intent' $null
      Write-TaskState -Path $TaskPath -State $State
      return
    } else {
      if ($revObj) { Set-Prop $revObj 'verdict' 'fail' }
      $findings = [IO.File]::ReadAllText($verdictPath)
      Enter-ReworkState -State $State -TaskPath $TaskPath -Root $Root -Class 'review_failed' -Tier $revTier -Detail $findings -Now $Now
      return
    }
  }

  if ($isVoid) {
    if ($baseTip) { $null = Invoke-Git -ArgList @('reset', '--hard', $baseTip) -Cwd $wt }
    $null = Invoke-Git -ArgList @('clean', '-fd') -Cwd $wt
    if ($revTries -eq 0) {
      if (-not $revObj) {
        $revObj = [pscustomobject]@{ name = $revName; tier = $revTier; base_tip = $baseTip; tries = 1; verdict = $null }
        Set-Prop $State 'review' $revObj
      } else {
        Set-Prop $revObj 'tries' 1
      }
      $spRes = $null
      $ok = Invoke-LockedSpawn -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root `
        -Action 'spawn_review' -OutputKind 'review' -TargetPane $revName -Tier $null -BaseTip $baseTip `
        -SpawnArgs @('-Review', $State.name) -Now $Now -SpawnResult ([ref]$spRes) -ApplySuccess {
          param($s, $addr, $t)
          $rv = Get-Prop $s 'review'
          if ($rv) { Set-Prop $rv 'tries' 1; if ($t) { Set-Prop $rv 'tier' $t } }
          Set-Prop $s 'since' $nowIso
          Set-Prop $s 'deadline' (Get-StateDeadline -State 'reviewing' -Size $s.size -Now $Now)
          Set-Prop $s 'pane' $revName
          Set-Prop $s 'address' $addr
        }
      if (-not $ok -and $null -ne $LockRef.Value -and (Get-Prop $State 'state') -notin @('dropped', 'merged', 'closed')) {
        Resolve-ReviewSpawnFailure -State $State -TaskPath $TaskPath -StateDir $stateDir -Job $Job -SpawnRes $spRes -WaitingPrevState 'reviewing' -Now $Now
      }
    } else {
      Fail-TaskInfra -State $State -TaskPath $TaskPath -StateDir $stateDir -Job $Job -Tier $revTier -Message "Reviewer $revName void twice (infra)." -Now $Now
    }
  }
}

function Step-ReviewedState {
  param($State, [string]$TaskPath, [string]$LockPath, [ref]$LockRef, [string]$Root, [ref]$ActiveMerging, [datetime]$Now)
  if ($ActiveMerging.Value -gt 0) { return }
  $nowIso = $Now.ToString('o')
  $mrgPane = "sh-mrg-$($State.name)"
  $mrgCmd = Get-MergeCommandString -TaskName $State.name
  $ok = Invoke-LockedSpawn -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root `
    -Action 'spawn_merge' -OutputKind 'merge' -TargetPane $mrgPane -Tier 'shell' -BaseTip $null `
    -SpawnArgs @('-Name', $mrgPane, '-Tier', 'shell', '-Command', $mrgCmd) -Now $Now -ApplySuccess {
      param($s, $addr, $t)
      Set-Prop $s 'state' 'merging'
      Set-Prop $s 'prev_state' $null
      Set-Prop $s 'since' $nowIso
      Set-Prop $s 'deadline' (Get-StateDeadline -State 'merging' -Size $s.size -Now $Now)
      Set-Prop $s 'pane_tries' 0
      Set-Prop $s 'pane' $mrgPane
      Set-Prop $s 'address' $addr
    }
  if ($ok) { $ActiveMerging.Value++ }
}

function Step-MergingState {
  param($State, [string]$TaskPath, [string]$LockPath, [ref]$LockRef, [string]$Root, $Job, $Terminals, [ref]$ActiveMerging, [datetime]$Now)
  $nowIso = $Now.ToString('o')
  $stateDir = Join-Path (Join-Path $Root '.conductor') 'state'
  $taskStateDir = Join-Path $stateDir $State.name
  $mrgPane = if (Get-Prop $State 'pane') { [string]$State.pane } else { "sh-mrg-$($State.name)" }
  $mrgJsonPath = Join-Path $taskStateDir 'merge.json'
  $live = Find-LivePane $Terminals $mrgPane

  if (Test-Path -LiteralPath $mrgJsonPath -PathType Leaf) {
    if (-not $live) { Remove-GonePane $mrgPane }
    $mrg = Read-Json -Path $mrgJsonPath
    $res = if ($mrg) { [string](Get-Prop $mrg 'result' '') } else { '' }
    switch ($res) {
      'merged' {
        $sha = Get-Prop $mrg 'sha' (Get-Prop $mrg 'merged_sha')
        Remove-TaskWorktreeAndBranch -Repo $Root -TaskName $State.name
        foreach ($p in @($State.name, "$($State.name)-r2", "rev-$($State.name)", "sh-chk-$($State.name)", $mrgPane)) {
          Remove-GonePane $p
        }
        Add-TaskAttempt -State $State -RepoName (Split-Path -Leaf $Root) -Tier $State.tier -Result 'merged' -Class $null -Now $Now -MergeSha $sha
        Set-Prop $State 'merged_sha' $sha
        Set-Prop $State 'state' 'merged'
        Set-Prop $State 'prev_state' $null
        Set-Prop $State 'since' $nowIso
        Set-Prop $State 'deadline' $null
        Set-Prop $State 'pane_tries' 0
        Set-Prop $State 'pane' $null
        Set-Prop $State 'address' $null
        Set-Prop $State 'queued' $null
        Set-Prop $State 'intent' $null
        Write-TaskState -Path $TaskPath -State $State
        $ActiveMerging.Value = [Math]::Max(0, $ActiveMerging.Value - 1)
      }
      'user-edits' {
        $files = ConvertTo-ObjectArray (Get-Prop $mrg 'files')
        $prevQ = Get-Prop $State 'queued'
        $qPrevDt = if ($prevQ) { ConvertTo-UtcDateTime (Get-Prop $prevQ 'since') } else { $null }
        $qSince = if ($qPrevDt) { $qPrevDt.ToString('o') } else { $nowIso }
        $qNotified = if ($prevQ) { [bool](Get-Prop $prevQ 'notified' $false) } else { $false }
        if (-not $qNotified) {
          $qDt = ConvertTo-UtcDateTime $qSince
          if ($qDt -and ($Now - $qDt).TotalMinutes -ge 30) {
            Add-InboxItem -StateDir $stateDir -Job $Job -Task $State.name -Kind 'user-edits' `
              -Text ("Merge blocked >30m by uncommitted edits: " + (@($files) -join ', ')) -SendOpus -Now $Now
            $qNotified = $true
          }
        }
        Set-Prop $State 'queued' ([pscustomobject]@{ reason = 'user-edits'; files = $files; since = $qSince; notified = $qNotified })
        Set-Prop $State 'state' 'queued'
        Set-Prop $State 'prev_state' $null
        Set-Prop $State 'since' $nowIso
        Set-Prop $State 'deadline' $null
        Set-Prop $State 'pane_tries' 0
        Set-Prop $State 'pane' $null
        Set-Prop $State 'address' $null
        Set-Prop $State 'intent' $null
        Write-TaskState -Path $TaskPath -State $State
        $ActiveMerging.Value = [Math]::Max(0, $ActiveMerging.Value - 1)
      }
      { $_ -in @('branch_moved', 'busy') } {
        Set-Prop $State 'state' 'reviewed'
        Set-Prop $State 'prev_state' $null
        Set-Prop $State 'since' $nowIso
        Set-Prop $State 'deadline' $null
        Set-Prop $State 'pane_tries' 0
        Set-Prop $State 'pane' $null
        Set-Prop $State 'address' $null
        Set-Prop $State 'intent' $null
        Write-TaskState -Path $TaskPath -State $State
        $ActiveMerging.Value = [Math]::Max(0, $ActiveMerging.Value - 1)
      }
      default {
        $failClass = if ($res -eq 'conflict') { 'merge_conflict' } elseif ($res -in @('tip_moved', 'check_failed')) { $res } else { 'infra' }
        $detail = if ($mrg -and (Get-Prop $mrg 'message')) { [string]$mrg.message } else { "Merge failed with result '$res'." }
        Enter-ReworkState -State $State -TaskPath $TaskPath -Root $Root -Class $failClass -Tier ([string]$State.tier) -Detail $detail -Now $Now
        $ActiveMerging.Value = [Math]::Max(0, $ActiveMerging.Value - 1)
      }
    }
    return
  }

  $dl = ConvertTo-UtcDateTime (Get-Prop $State 'deadline')
  $timedOut = ($null -ne $dl -and $Now -ge $dl)
  if (-not $live -or $timedOut) {
    if ($live -and $timedOut) { try { $null = Invoke-Hc -ArgList @('kill', $mrgPane) } catch {} }
    Remove-GonePane $mrgPane
    $tries = [int](Get-Prop $State 'pane_tries' 0)
    if ($tries -eq 0) {
      Set-Prop $State 'pane_tries' 1
      $mrgCmd = Get-MergeCommandString -TaskName $State.name
      $ok = Invoke-LockedSpawn -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root `
        -Action 'spawn_merge' -OutputKind 'merge' -TargetPane $mrgPane -Tier 'shell' -BaseTip $null `
        -SpawnArgs @('-Name', $mrgPane, '-Tier', 'shell', '-Command', $mrgCmd) -Now $Now -ApplySuccess {
          param($s, $addr, $t)
          Set-Prop $s 'since' $nowIso
          Set-Prop $s 'deadline' (Get-StateDeadline -State 'merging' -Size $s.size -Now $Now)
          Set-Prop $s 'pane' $mrgPane
          Set-Prop $s 'address' $addr
        }
      if (-not $ok -and $null -ne $LockRef.Value) {
        if ((Get-Prop $State 'state') -in @('dropped', 'merged', 'closed')) {
          $ActiveMerging.Value = [Math]::Max(0, $ActiveMerging.Value - 1)
        } else {
          Set-Prop $State 'pane_tries' 0
          Write-TaskState -Path $TaskPath -State $State
        }
      }
    } else {
      Fail-TaskInfra -State $State -TaskPath $TaskPath -StateDir $stateDir -Job $Job -Tier ([string]$State.tier) -Message "Merge pane $mrgPane died twice (infra)." -Now $Now
      $ActiveMerging.Value = [Math]::Max(0, $ActiveMerging.Value - 1)
    }
  }
}

function Step-QueuedState {
  param($State, [string]$TaskPath, [string]$StateDir, $Job, [datetime]$Now)
  $nowIso = $Now.ToString('o')
  $q = Get-Prop $State 'queued'
  $qNotified = if ($q) { [bool](Get-Prop $q 'notified' $false) } else { $false }
  if (-not $qNotified) {
    $qSinceVal = if ($q -and $null -ne (Get-Prop $q 'since')) { Get-Prop $q 'since' } else { Get-Prop $State 'since' }
    $qDt = ConvertTo-UtcDateTime $qSinceVal
    if ($qDt -and ($Now - $qDt).TotalMinutes -ge 30) {
      $files = if ($q) { @($q.files) -join ', ' } else { '' }
      Add-InboxItem -StateDir $StateDir -Job $Job -Task $State.name -Kind 'user-edits' `
        -Text "Merge blocked >30m by uncommitted edits: $files" -SendOpus -Now $Now
      if ($q) { Set-Prop $q 'notified' $true }
    }
  }
  Set-Prop $State 'state' 'reviewed'
  Set-Prop $State 'prev_state' $null
  Set-Prop $State 'since' $nowIso
  Set-Prop $State 'deadline' $null
  Set-Prop $State 'pane_tries' 0
  Set-Prop $State 'intent' $null
  Write-TaskState -Path $TaskPath -State $State
}

function Step-ReworkState {
  param($State, [string]$TaskPath, [string]$LockPath, [ref]$LockRef, [string]$Root, $Job, [datetime]$Now)
  $nowIso = $Now.ToString('o')
  $stateDir = Join-Path (Join-Path $Root '.conductor') 'state'
  $att = [int](Get-Prop $State 'attempt' 1)
  if ($att -ge 2) {
    $lastClass = if (@($State.attempts).Count -gt 0) { [string]@($State.attempts)[-1].class } else { 'failed' }
    Set-Prop $State 'state' 'failed'
    Set-Prop $State 'prev_state' $null
    Set-Prop $State 'since' $nowIso
    Set-Prop $State 'deadline' $null
    Set-Prop $State 'pane_tries' 0
    Set-Prop $State 'pane' $null
    Set-Prop $State 'address' $null
    Set-Prop $State 'intent' $null
    Write-TaskState -Path $TaskPath -State $State
    $taskStateDir = Join-Path $stateDir $State.name
    $chkLog = Join-Path $taskStateDir 'check.log'
    $notePath = Join-Path $taskStateDir 'failure.txt'
    $revFile = Join-Path (Join-Path (Join-Path (Join-Path $Root '.conductor') 'wt') $State.name) ".conductor/results/rev-$($State.name).md"
    $reason = $null
    if (Test-Path -LiteralPath $chkLog -PathType Leaf) {
      $chkLines = @(([IO.File]::ReadAllText($chkLog)) -split "\r?\n")
      if ($chkLines.Count -gt 0 -and $chkLines[0] -like 'gate: FAIL*') {
        $hit = $chkLines | Select-Object -Skip 1 | Where-Object { $_.Trim() } | Select-Object -First 1
        if ($hit) { $reason = $hit.Trim() }
      }
    }
    if (-not $reason) {
      $src = @($notePath, $chkLog, $revFile) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
      if ($src) {
        $nonEmpty = @(([IO.File]::ReadAllText($src)) -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($nonEmpty.Count -gt 0) {
          $reason = (@($nonEmpty | Select-Object -Last 3)) -join ' | '
        }
      }
    }
    if ($reason -and $reason.Length -gt 300) { $reason = $reason.Substring(0, 300) }
    $msg = if ($reason) { "Task $($State.name) failed after attempt 2 ($lastClass): $reason" } else { "Task $($State.name) failed after attempt 2 ($lastClass)." }
    Add-InboxItem -StateDir $stateDir -Job $Job -Task $State.name -Kind 'failed' -Text $msg -SendOpus -Now $Now
    return
  }

  $sec = [bool](Get-Prop $State 'security' $false)
  $sel = Select-Tier -Role $State.role -Size $State.size -Security:$sec -Attempt 2 -Repo $Root
  if (-not $sel.tier) {
    Set-NoTierOutcome -State $State -TaskPath $TaskPath -StateDir $stateDir -Job $Job -Reason $sel.reason -Until $sel.until -WaitingPrevState 'rework' -Now $Now
    return
  }

  New-ReworkTaskFile -Root $Root -State $State
  $r2Pane = "$($State.name)-r2"
  $spawnArgs = Get-CoderSpawnArgs -State $State -PaneName $r2Pane -Attempt 2
  $null = Invoke-LockedSpawn -State $State -TaskPath $TaskPath -LockPath $LockPath -LockRef $LockRef -Root $Root `
    -Action 'spawn_rework' -OutputKind 'coder' -TargetPane $r2Pane -Tier $sel.tier -BaseTip $null `
    -SpawnArgs $spawnArgs -Now $Now -ApplySuccess {
      param($s, $addr, $t)
      Set-Prop $s 'state' 'spawned'
      Set-Prop $s 'prev_state' $null
      Set-Prop $s 'since' $nowIso
      Set-Prop $s 'spawned_at' $nowIso
      Set-Prop $s 'deadline' (Get-StateDeadline -State 'spawned' -Size $s.size -Now $Now)
      Set-Prop $s 'attempt' 2
      Set-Prop $s 'pane_tries' 0
      Set-Prop $s 'pane' $r2Pane
      Set-Prop $s 'address' $addr
      Set-Prop $s 'tier' $t
    }
}

function Step-WaitingState {
  param($State, [string]$TaskPath, [string]$TaskStateDir, [datetime]$Now)
  $w = Get-Prop $State 'waiting'
  $on = if ($w) { [string](Get-Prop $w 'on' '') } else { '' }
  if ($on -eq 'question') {
    $ansPath = Join-Path $TaskStateDir 'answer.json'
    if (Test-Path -LiteralPath $ansPath -PathType Leaf) {
      $raw = [IO.File]::ReadAllText($ansPath)
      $mtime = [IO.File]::GetLastWriteTimeUtc($ansPath).Ticks
      $sig = "${mtime}:$raw"
      if ($sig -ne [string](Get-Prop $State 'last_answer_marker' '')) {
        Set-Prop $State 'last_answer_marker' $sig
        Restore-FromWaiting -State $State -TaskPath $TaskPath -Now $Now
        return
      }
    }
    $dl = ConvertTo-UtcDateTime (Get-Prop $State 'deadline')
    if ($null -ne $dl -and $Now -ge $dl) {
      $defVal = if ($w) { Get-Prop $w 'default' } else { $null }
      $msg = if ($defVal) { "No answer: proceed with your default ($defVal) and record it as an assumption." } else { 'No answer: proceed with your default and record it as an assumption.' }
      $target = if (Get-Prop $State 'pane') { [string]$State.pane } elseif (Get-Prop $State 'address') { [string]$State.address } else { [string]$State.name }
      try { $null = Invoke-Hc -ArgList @('send', $target, $msg) } catch {}
      Write-JsonAtomic -Path $ansPath -Object ([pscustomobject]@{ timeout = $true; at = $Now.ToString('o'); default = $defVal })
      $raw = [IO.File]::ReadAllText($ansPath)
      $mtime = [IO.File]::GetLastWriteTimeUtc($ansPath).Ticks
      Set-Prop $State 'last_answer_marker' "${mtime}:$raw"
      Restore-FromWaiting -State $State -TaskPath $TaskPath -Now $Now
    }
    return
  }

  $untilDt = if ($w) { ConvertTo-UtcDateTime (Get-Prop $w 'until') } else { $null }
  if ($null -eq $untilDt -or $Now -ge $untilDt) {
    Restore-FromWaiting -State $State -TaskPath $TaskPath -Now $Now
  }
}

function Step-TaskState {
  param(
    [Parameter(Mandatory)][string]$TaskPath,
    [Parameter(Mandatory)][string]$Root,
    $Job,
    $Terminals,
    [ref]$ActiveMerging,
    [datetime]$Now,
    [int]$GapSec,
    [hashtable]$TaskSnapshot
  )
  $baseName = [IO.Path]::GetFileNameWithoutExtension($TaskPath)
  $stateDir = Join-Path (Join-Path $Root '.conductor') 'state'
  $lockPath = Join-Path $stateDir "$baseName.lock"
  $lock = Open-TaskLock -LockPath $lockPath -Retries 0
  if ($null -eq $lock) { return }
  $lockRef = [ref]$lock
  try {
    $st = Read-TaskState -Path $TaskPath
    if ($null -eq $st) { return }
    if ($st.state -in @('merged', 'closed', 'dropped')) {
      $TaskSnapshot[$st.name] = $st
      return
    }

    if ($GapSec -gt 0 -and (Get-Prop $st 'deadline')) {
      $dl = ConvertTo-UtcDateTime $st.deadline
      if ($null -ne $dl) {
        Set-Prop $st 'deadline' ($dl.AddSeconds($GapSec).ToString('o'))
        Write-TaskState -Path $TaskPath -State $st
      }
    }

    if (Step-IntentRecovery -State $st -TaskPath $TaskPath -Root $Root -Terminals $Terminals -ActiveMerging $ActiveMerging -Now $Now) {
      $TaskSnapshot[$st.name] = $st
      return
    }

    $taskStateDir = Join-Path $stateDir $st.name
    if (Test-QuestionTrigger -State $st -TaskPath $TaskPath -TaskStateDir $taskStateDir -Now $Now) {
      $TaskSnapshot[$st.name] = $st
      return
    }

    switch ([string]$st.state) {
      'todo'      { Step-TodoState -State $st -TaskPath $TaskPath -LockPath $lockPath -LockRef $lockRef -Root $Root -Job $Job -TaskSnapshot $TaskSnapshot -Now $Now }
      'spawned'   { Step-SpawnedState -State $st -TaskPath $TaskPath -LockPath $lockPath -LockRef $lockRef -Root $Root -Job $Job -Terminals $Terminals -Now $Now }
      'checking'  { Step-CheckingState -State $st -TaskPath $TaskPath -LockPath $lockPath -LockRef $lockRef -Root $Root -Job $Job -Terminals $Terminals -Now $Now }
      'reviewing' { Step-ReviewingState -State $st -TaskPath $TaskPath -LockPath $lockPath -LockRef $lockRef -Root $Root -Job $Job -Terminals $Terminals -Now $Now }
      'reviewed'  { Step-ReviewedState -State $st -TaskPath $TaskPath -LockPath $lockPath -LockRef $lockRef -Root $Root -ActiveMerging $ActiveMerging -Now $Now }
      'merging'   { Step-MergingState -State $st -TaskPath $TaskPath -LockPath $LockPath -LockRef $lockRef -Root $Root -Job $Job -Terminals $Terminals -ActiveMerging $ActiveMerging -Now $Now }
      'queued'    { Step-QueuedState -State $st -TaskPath $TaskPath -StateDir $stateDir -Job $Job -Now $Now }
      'rework'    { Step-ReworkState -State $st -TaskPath $TaskPath -LockPath $LockPath -LockRef $lockRef -Root $Root -Job $Job -Now $Now }
      'waiting'   { Step-WaitingState -State $st -TaskPath $TaskPath -TaskStateDir $taskStateDir -Now $Now }
    }
    $latest = Read-TaskState -Path $TaskPath
    if ($latest) { $TaskSnapshot[$latest.name] = $latest }
  } finally {
    if ($lockRef.Value) { $lockRef.Value.Dispose() }
  }
}

function Test-TaskBlocked([string]$Name, [hashtable]$TaskSnapshot, [hashtable]$Memo, [hashtable]$Visiting) {
  if ($Memo.ContainsKey($Name)) { return $Memo[$Name] }
  if (-not $TaskSnapshot.ContainsKey($Name)) { return $false }
  $st = $TaskSnapshot[$Name]
  if ($st.state -in @('failed', 'dropped')) { $Memo[$Name] = $true; return $true }
  if ($st.state -ne 'todo') { $Memo[$Name] = $false; return $false }
  if ($Visiting.ContainsKey($Name)) { return $false }
  $Visiting[$Name] = $true
  $blocked = $false
  foreach ($d in @($st.depends_on)) {
    if (Test-TaskBlocked -Name $d -TaskSnapshot $TaskSnapshot -Memo $Memo -Visiting $Visiting) {
      $blocked = $true
      break
    }
  }
  $Visiting.Remove($Name)
  $Memo[$Name] = $blocked
  $blocked
}

function Get-JobIdleStatus([hashtable]$TaskSnapshot) {
  $memo = @{}
  $blocked = 0
  $merged = 0
  $failed = 0
  $active = $false
  foreach ($k in $TaskSnapshot.Keys) {
    $st = $TaskSnapshot[$k]
    if ($st.state -in @('merged', 'closed')) { $merged++ }
    elseif ($st.state -eq 'failed') { $failed++ }
    elseif ($st.state -eq 'todo') {
      if (Test-TaskBlocked -Name $k -TaskSnapshot $TaskSnapshot -Memo $memo -Visiting @{}) {
        $blocked++
      } else {
        $active = $true
      }
    }
    elseif ($st.state -ne 'dropped') { $active = $true }  # any other state (reviewed, rework, ...) is still moving
  }
  [pscustomobject]@{
    idle    = (-not $active)
    merged  = $merged
    failed  = $failed
    blocked = $blocked
  }
}

function Invoke-AdvanceAll {
  param([string]$RepoPath, [int]$GapSec = 0)
  $root = Resolve-ConductorRepo $RepoPath
  $stateDir = Join-Path (Join-Path $root '.conductor') 'state'
  $jobPath = Join-Path $stateDir 'job.json'
  if (-not (Test-Path -LiteralPath $jobPath -PathType Leaf)) {
    throw "No job.json found at $jobPath; run -Plan first."
  }
  $job = Read-Json -Path $jobPath
  if ($null -eq $job) { throw "Empty job.json at $jobPath" }

  $terminals = Get-LiveTerminals
  $files = @(Get-TaskStateFiles -StateDir $stateDir | Sort-Object Name)
  $snapshot = @{}
  $activeMerging = 0
  foreach ($f in $files) {
    $s = Read-TaskState -Path $f.FullName
    if ($null -ne $s) {
      $snapshot[$s.name] = $s
      if ($s.state -eq 'merging') { $activeMerging++ }
    }
  }

  $now = [DateTime]::UtcNow
  foreach ($f in $files) {
    Step-TaskState -TaskPath $f.FullName -Root $root -Job $job -Terminals $terminals `
      -ActiveMerging ([ref]$activeMerging) -Now $now -GapSec $GapSec -TaskSnapshot $snapshot
  }

  $status = Get-JobIdleStatus $snapshot
  $jobFresh = Read-Json -Path $jobPath
  if (-not $status.idle) {
    if ($jobFresh -and (Test-HasProp $jobFresh 'summary_sent_at') -and $null -ne $jobFresh.summary_sent_at) {
      Set-Prop $jobFresh 'summary_sent_at' $null
      Write-JsonAtomic -Path $jobPath -Object $jobFresh
    }
    return 0
  }

  $sentAt = if ($jobFresh) { Get-Prop $jobFresh 'summary_sent_at' } else { $null }
  if ([string]::IsNullOrWhiteSpace([string]$sentAt)) {
    $unread = Get-UnreadInboxCount -StateDir $stateDir
    $summary = "$($status.merged) merged, $($status.failed) failed, $($status.blocked) blocked, $unread inbox"
    $failedNames = @($snapshot.Keys | Where-Object { $snapshot[$_].state -eq 'failed' } | Sort-Object)
    if ($failedNames.Count -gt 0) { $summary += "; failed: $($failedNames -join ', ')" }
    $tierStats = @{}
    foreach ($k in $snapshot.Keys) {
      foreach ($att in @(Get-Prop $snapshot[$k] 'attempts' @())) {
        $t = [string](Get-Prop $att 'tier' '')
        if ([string]::IsNullOrWhiteSpace($t)) { continue }
        $r = [string](Get-Prop $att 'result' '')
        if ($r -notin @('merged', 'failed')) { continue }
        if (-not $tierStats.ContainsKey($t)) { $tierStats[$t] = @{ pass = 0; total = 0 } }
        $tierStats[$t].total++
        if ($r -eq 'merged') { $tierStats[$t].pass++ }
      }
    }
    if ($tierStats.Count -gt 0) {
      $modelParts = foreach ($t in ($tierStats.Keys | Sort-Object)) { "$t $($tierStats[$t].pass)/$($tierStats[$t].total)" }
      $summary += "; models: $($modelParts -join ', ')"
    }
    Add-InboxItem -StateDir $stateDir -Job $jobFresh -Task $null -Kind 'summary' -Text $summary -SendOpus -Now $now
    try {
      $intWt = Join-Path (Join-Path (Join-Path $root '.conductor') 'wt') '_integration'
      Remove-WorktreeAndBranch -Repo $root -WtPath $intWt -BranchName '_int'
    } catch {}
    Set-Prop $jobFresh 'summary_sent_at' ($now.ToString('o'))
    Write-JsonAtomic -Path $jobPath -Object $jobFresh
  }
  return 3
}

function Invoke-Clock {
  param([string]$RepoPath, [int]$SleepSec = 20)
  $root = Resolve-ConductorRepo $RepoPath
  $stateDir = Join-Path (Join-Path $root '.conductor') 'state'
  $clockLock = Open-FileLock -Path (Join-Path $stateDir 'clock.lock')
  if ($null -eq $clockLock) { return }
  $hbPath = Join-Path $stateDir 'heartbeat'
  $utf8 = New-Object Text.UTF8Encoding $false
  $lastTick = $null
  $errStreak = 0
  if (Test-Path -LiteralPath $hbPath -PathType Leaf) {
    $lastTick = ConvertTo-UtcDateTime (([IO.File]::ReadAllText($hbPath)).Trim())
  }

  try {
    $jobPath = Join-Path $stateDir 'job.json'
    while ($true) {
      $tickStart = [DateTime]::UtcNow
      $gapSec = 0
      if ($null -ne $lastTick) {
        $elapsed = ($tickStart - $lastTick).TotalSeconds
        if ($elapsed -gt 120.0) { $gapSec = [int][Math]::Floor($elapsed) }
      }
      [IO.File]::WriteAllText($hbPath, $tickStart.ToString('o'), $utf8)

      $exitCode = 0
      $errMsg = $null
      try {
        $res = Invoke-AdvanceChild -Repo $root -GapSec $gapSec
        $exitCode = $res.code
        if ($exitCode -ne 0 -and $exitCode -ne 3) {
          $errMsg = "advance.ps1 -All exited $($exitCode): $($res.err) $($res.out)".Trim()
        }
      } catch {
        $exitCode = 1
        $errMsg = "advance.ps1 -All threw: $($_.Exception.Message)"
      }

      if ($errMsg) {
        $errStreak++
        $job = if (Test-Path -LiteralPath $jobPath) { Read-Json -Path $jobPath } else { $null }
        # Tell Opus once per streak: a clock that fails every tick would otherwise stall the job silently.
        Add-InboxItem -StateDir $stateDir -Job $job -Task $null -Kind 'clock_error' -Text $errMsg -Now ([DateTime]::UtcNow) -SendOpus:($errStreak -eq 3)
      } else { $errStreak = 0 }

      $tickEnd = [DateTime]::UtcNow
      [IO.File]::WriteAllText($hbPath, $tickEnd.ToString('o'), $utf8)
      $lastTick = $tickEnd

      if ($exitCode -eq 3) { break }
      if ($SleepSec -gt 0) { Start-Sleep -Seconds $SleepSec }
    }
  } finally {
    $clockLock.Dispose()
  }
}

function Invoke-Retry {
  param([Parameter(Mandatory)][string]$Name, [string]$RepoPath)
  $root = Resolve-ConductorRepo $RepoPath
  $stateDir = Join-Path (Join-Path $root '.conductor') 'state'
  $taskPath = Join-Path $stateDir "$Name.json"
  if (-not (Test-Path -LiteralPath $taskPath -PathType Leaf)) { throw "Unknown task '$Name': $taskPath" }
  $lock = Open-TaskLock -LockPath (Join-Path $stateDir "$Name.lock") -Retries 10
  if ($null -eq $lock) { throw "Task '$Name' lock is busy." }
  try {
    $st = Read-TaskState -Path $taskPath
    if ($st.state -ne 'failed') { throw "Task '$Name' is in state '$($st.state)', expected 'failed'." }
    Set-Prop $st 'state' 'todo'
    Set-Prop $st 'prev_state' $null
    Set-Prop $st 'since' ([DateTime]::UtcNow.ToString('o'))
    Set-Prop $st 'spawned_at' $null
    Set-Prop $st 'deadline' $null
    Set-Prop $st 'attempt' 1
    Set-Prop $st 'pane_tries' 0
    Set-Prop $st 'tier' $null
    Set-Prop $st 'address' $null
    Set-Prop $st 'pane' $null
    Set-Prop $st 'approved_tip' $null
    Set-Prop $st 'review' $null
    Set-Prop $st 'waiting' $null
    Set-Prop $st 'queued' $null
    Set-Prop $st 'intent' $null
    Write-TaskState -Path $taskPath -State $st
  } finally {
    $lock.Dispose()
  }
  $jobPath = Join-Path $stateDir 'job.json'
  if (Test-Path -LiteralPath $jobPath -PathType Leaf) {
    $job = Read-Json -Path $jobPath
    if ($job) {
      Set-Prop $job 'summary_sent_at' $null
      Write-JsonAtomic -Path $jobPath -Object $job
    }
  }
  Start-Clock -Repo $root
}

function Invoke-Drop {
  param([Parameter(Mandatory)][string]$Name, [string]$RepoPath)
  $root = Resolve-ConductorRepo $RepoPath
  $stateDir = Join-Path (Join-Path $root '.conductor') 'state'
  $taskPath = Join-Path $stateDir "$Name.json"
  if (-not (Test-Path -LiteralPath $taskPath -PathType Leaf)) { throw "Unknown task '$Name': $taskPath" }
  $lock = Open-TaskLock -LockPath (Join-Path $stateDir "$Name.lock") -Retries 10
  if ($null -eq $lock) { throw "Task '$Name' lock is busy." }
  try {
    $st = Read-TaskState -Path $taskPath
    $panes = @((Get-Prop $st 'pane'), $Name, "$Name-r2", "sh-chk-$Name", "rev-$Name", "sh-mrg-$Name") |
      Where-Object { $_ } | Select-Object -Unique
    foreach ($p in $panes) {
      try { $null = Invoke-Hc -ArgList @('kill', $p) } catch {}
      Remove-GonePane $p
    }
    Remove-TaskWorktreeAndBranch -Repo $root -TaskName $Name
    Set-Prop $st 'state' 'dropped'
    Set-Prop $st 'prev_state' $null
    Set-Prop $st 'since' ([DateTime]::UtcNow.ToString('o'))
    Set-Prop $st 'spawned_at' $null
    Set-Prop $st 'deadline' $null
    Set-Prop $st 'pane_tries' 0
    Set-Prop $st 'pane' $null
    Set-Prop $st 'address' $null
    Set-Prop $st 'waiting' $null
    Set-Prop $st 'queued' $null
    Set-Prop $st 'intent' $null
    Write-TaskState -Path $taskPath -State $st
  } finally {
    $lock.Dispose()
  }
  Start-Clock -Repo $root
}

function Invoke-AdvanceSelfTest {
  function Assert-True($cond, [string]$msg) { if (-not $cond) { throw "Assertion failed: $msg" } }
  $tmp = Join-Path ([IO.Path]::GetTempPath()) "conductor-advance-$([guid]::NewGuid().ToString('N'))"
  $prevHc = $env:HC_TERMINAL_ID
  $prevCfg = $env:CONDUCTOR_CONFIG_DIR
  $prevOutcomesPath = $script:OutcomesPath
  $mock = [pscustomobject]@{
    live      = New-Object 'System.Collections.Generic.List[object]'
    readOut   = @{}
    hcCalls   = New-Object 'System.Collections.Generic.List[object]'
    spawns    = New-Object 'System.Collections.Generic.List[object]'
    sends     = New-Object 'System.Collections.Generic.List[object]'
    kills     = New-Object 'System.Collections.Generic.List[string]'
    rms       = New-Object 'System.Collections.Generic.List[string]'
    usageText = "Gemini Models`tWeekly Limit Remaining`t89%`t2026-12-13T00:54:55Z`nGemini Models`tFive Hour Limit Remaining`t73%`t2026-12-06T05:54:55Z"
    nextAddr  = 10
  }

  function Invoke-Hc {
    param([Parameter(Mandatory)][string[]]$ArgList)
    $mock.hcCalls.Add($ArgList)
    $sub = $ArgList[0]
    if ($sub -eq 'ls') {
      $json = ConvertTo-Json -InputObject ([pscustomobject]@{ terminals = $mock.live.ToArray() }) -Depth 5 -Compress
      return [pscustomobject]@{ code = 0; out = $json; err = '' }
    }
    if ($sub -eq 'read') {
      $t = $ArgList[1]
      $txt = if ($mock.readOut.ContainsKey($t)) { $mock.readOut[$t] } else { '' }
      return [pscustomobject]@{ code = 0; out = $txt; err = '' }
    }
    if ($sub -eq 'send') {
      $mock.sends.Add([pscustomobject]@{ target = $ArgList[1]; text = $ArgList[2] })
      return [pscustomobject]@{ code = 0; out = ''; err = '' }
    }
    if ($sub -eq 'kill') {
      $mock.kills.Add($ArgList[1])
      for ($i = $mock.live.Count - 1; $i -ge 0; $i--) {
        if ($mock.live[$i].name -eq $ArgList[1]) { $mock.live.RemoveAt($i) }
      }
      return [pscustomobject]@{ code = 0; out = ''; err = '' }
    }
    if ($sub -eq 'rm') {
      $mock.rms.Add($ArgList[1])
      return [pscustomobject]@{ code = 0; out = ''; err = '' }
    }
    return [pscustomobject]@{ code = 0; out = ''; err = '' }
  }

  function Invoke-Spawn {
    param([Parameter(Mandatory)][string[]]$ArgList, [Parameter(Mandatory)][string]$Repo)
    $mock.spawns.Add([pscustomobject]@{ args = $ArgList; repo = $Repo })
    $nameIdx = [Array]::IndexOf($ArgList, '-Name')
    $revIdx = [Array]::IndexOf($ArgList, '-Review')
    $tierIdx = [Array]::IndexOf($ArgList, '-Tier')
    $pName = if ($nameIdx -ge 0) { $ArgList[$nameIdx + 1] } elseif ($revIdx -ge 0) { "rev-$($ArgList[$revIdx + 1])" } else { 'pane' }
    $pTier = if ($tierIdx -ge 0) { $ArgList[$tierIdx + 1] } elseif ($revIdx -ge 0) { 'agy-high' } else { 'zen-deepseek' }
    $mock.nextAddr++
    $addr = "t$($mock.nextAddr)"
    $mock.live.Add([pscustomobject]@{ name = $pName; address = $addr; state = 'live' })
    return [pscustomobject]@{ code = 0; out = "spawned $pName ($pTier) as $addr in coders"; err = '' }
  }

  function Get-AgyQuota {
    param([string]$Repo, [string]$UsageText)
    $five = 73; $weekly = 89; $reset = '2026-12-06T05:54:55Z'
    if ($mock.usageText -match 'Five Hour Limit Remaining\s+(\d+)%(?:\s+(\S+))?') {
      $five = [int]$Matches[1]
      if ($Matches[2]) { $reset = $Matches[2] }
    }
    if ($mock.usageText -match 'Weekly Limit Remaining\s+(\d+)%') { $weekly = [int]$Matches[1] }
    @{ five = $five; weekly = $weekly; five_reset = $reset }
  }

  try {
    $cfgDir = Join-Path $tmp 'cfg'
    New-Item -ItemType Directory -Force -Path $cfgDir | Out-Null
    $env:CONDUCTOR_CONFIG_DIR = $cfgDir
    $script:OutcomesPath = Join-Path $cfgDir 'outcomes.jsonl'
    Write-JsonAtomic -Path (Join-Path $cfgDir 'consent.json') -Object @{ 'opencode-zen' = @{ allowed = $true; at = '2026-12-06T00:00:00Z' } }

    $repo = Join-Path $tmp 'repo'
    $tasksDir = Join-Path $repo '.conductor/tasks'
    $stateDir = Join-Path $repo '.conductor/state'
    New-Item -ItemType Directory -Force -Path $tasksDir | Out-Null

    $g1 = Invoke-Native -Exe 'git' -Args @('init', '-q', '-b', 'main') -Cwd $repo
    if ($g1.code -ne 0) {
      $g1 = Invoke-Native -Exe 'git' -Args @('init', '-q') -Cwd $repo
      Assert-True ($g1.code -eq 0) "git init failed: $($g1.err)"
    }
    [IO.File]::WriteAllText((Join-Path $repo 'README.md'), "init`n")
    $g2 = Invoke-Native -Exe 'git' -Args @('add', '-A') -Cwd $repo
    Assert-True ($g2.code -eq 0) "git add failed: $($g2.err)"
    $g3 = Invoke-Native -Exe 'git' -Args @('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-q', '-m', 'init') -Cwd $repo
    Assert-True ($g3.code -eq 0) "git commit failed: $($g3.err)"
    $expectedBranch = Get-RepoBranch -RepoRoot $repo

    # 1. Build 3 task files (one depending on another, one chore) plus rev-* and *-r2 to verify skipping.
    [IO.File]::WriteAllText((Join-Path $tasksDir 'code-db.md'), "# Meta role=coder size=small security=no`n`n# Files`nsrc/db.ps1`n")
    [IO.File]::WriteAllText((Join-Path $tasksDir 'code-api.md'), "# Meta role=coder size=standard depends=code-db security=yes`n`n# Files`nsrc/api.ps1`n")
    [IO.File]::WriteAllText((Join-Path $tasksDir 'misc-notes.md'), "# Meta role=chore size=small`n")
    [IO.File]::WriteAllText((Join-Path $tasksDir 'rev-code-db.md'), "# Meta role=bogus size=bogus`n")
    [IO.File]::WriteAllText((Join-Path $tasksDir 'code-db-r2.md'), "# Meta role=bogus size=bogus`n")

    $env:HC_TERMINAL_ID = 't1'
    Invoke-Plan -RepoPath $repo
    Assert-True (@($mock.spawns | Where-Object { $_.args -contains 'sh-pipeline' }).Count -eq 1) '-Plan should call Start-Clock and spawn sh-pipeline'
    $mock.spawns.Clear()

    Assert-True (-not (Test-Path -LiteralPath (Join-Path $stateDir 'rev-code-db.json'))) 'rev-* should be skipped'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $stateDir 'code-db-r2.json'))) '*-r2 should be skipped'

    $job = Read-Json -Path (Join-Path $stateDir 'job.json')
    Assert-True ($job.schema -eq 1 -and $job.opus -eq 't1' -and $job.branch -eq $expectedBranch -and $null -eq $job.tag -and $job.started) 'job.json mismatch'

    $db = Read-TaskState -Path (Join-Path $stateDir 'code-db.json')
    $api = Read-TaskState -Path (Join-Path $stateDir 'code-api.json')
    $chore = Read-TaskState -Path (Join-Path $stateDir 'misc-notes.json')

    Assert-True ($db.schema -eq 1 -and $db.kind -eq 'task' -and $db.role -eq 'coder' -and $db.size -eq 'small' -and $db.security -eq $false) 'code-db meta mismatch'
    Assert-True ($db.state -eq 'todo' -and $db.attempt -eq 1 -and $db.pane_tries -eq 0) 'code-db state mismatch'
    Assert-True ($db.depends_on -is [array] -and $db.depends_on.Count -eq 0) 'code-db depends_on should be empty array'
    Assert-True ($db.files -is [array] -and $db.files.Count -eq 1 -and $db.files[0] -eq 'src/db.ps1') 'code-db 1-item files array mismatch'
    Assert-True ($db.attempts -is [array] -and $db.attempts.Count -eq 0) 'code-db attempts should be empty array'

    Assert-True ($api.kind -eq 'task' -and $api.security -eq $true) 'code-api meta mismatch'
    Assert-True ($api.depends_on -is [array] -and $api.depends_on.Count -eq 1 -and $api.depends_on[0] -eq 'code-db') 'code-api 1-item depends_on array mismatch'
    Assert-True ($api.files -is [array] -and $api.files.Count -eq 1 -and $api.files[0] -eq 'src/api.ps1') 'code-api 1-item files array mismatch'

    Assert-True ($chore.kind -eq 'chore' -and $chore.role -eq 'chore' -and $null -eq $chore.branch) 'misc-notes chore mismatch'
    Assert-True ($chore.files -is [array] -and $chore.files.Count -eq 0) 'misc-notes files should be empty array'

    # 2. -Plan again refuses; -Plan -Add with a new file adds only it.
    $refused = $false
    try { Invoke-Plan -RepoPath $repo } catch { $refused = $true }
    Assert-True $refused '-Plan again should refuse when state exists'

    $db.state = 'merged'
    Write-TaskState -Path (Join-Path $stateDir 'code-db.json') -State $db
    [IO.File]::WriteAllText((Join-Path $tasksDir 'code-ui.md'), "# Meta role=coder size=small depends=code-api security=no`n`n# Files`nsrc/ui.ps1`n")
    Invoke-Plan -RepoPath $repo -AddMode
    Assert-True (@($mock.spawns | Where-Object { $_.args -contains 'sh-pipeline' }).Count -eq 0) 'Start-Clock must not respawn when sh-pipeline is live'

    $dbAfter = Read-TaskState -Path (Join-Path $stateDir 'code-db.json')
    Assert-True ($dbAfter.state -eq 'merged') '-Plan -Add overwrote existing code-db state'
    $ui = Read-TaskState -Path (Join-Path $stateDir 'code-ui.json')
    Assert-True ($null -ne $ui -and $ui.state -eq 'todo' -and $ui.depends_on[0] -eq 'code-api') '-Plan -Add did not add code-ui'

    # 3. -Resume updates opus and prints one-line count per state.
    $env:HC_TERMINAL_ID = 't99'
    $resumeOut = Invoke-Resume -RepoPath $repo
    $job2 = Read-Json -Path (Join-Path $stateDir 'job.json')
    Assert-True ($job2.opus -eq 't99') "-Resume did not update job.json opus: $($job2.opus)"
    Assert-True ($resumeOut -is [string] -and $resumeOut -match 'merged=1' -and $resumeOut -match 'todo=3') "-Resume summary mismatch: $resumeOut"

    # 4. Cycle (and invalid meta/length) rejected with no files written.
    $cycRepo = Join-Path $tmp 'cyc-repo'
    $cycTasks = Join-Path $cycRepo '.conductor/tasks'
    $cycState = Join-Path $cycRepo '.conductor/state'
    New-Item -ItemType Directory -Force -Path $cycTasks | Out-Null
    $gc1 = Invoke-Native -Exe 'git' -Args @('init', '-q') -Cwd $cycRepo
    Assert-True ($gc1.code -eq 0) 'cyc git init failed'
    [IO.File]::WriteAllText((Join-Path $cycTasks 'code-a.md'), "# Meta role=coder size=small depends=code-b`n")
    [IO.File]::WriteAllText((Join-Path $cycTasks 'code-b.md'), "# Meta role=coder size=small depends=code-a`n")
    [IO.File]::WriteAllText((Join-Path $cycTasks 'code-name-way-too-long-x.md'), "# Meta role=coder size=small depends=missing-task`n")
    [IO.File]::WriteAllText((Join-Path $cycTasks 'code-Auth.md'), "# Meta role=coder size=small`n")
    $cycErr = $null
    try { Invoke-Plan -RepoPath $cycRepo } catch { $cycErr = $_.Exception.Message }
    Assert-True ($null -ne $cycErr -and $cycErr -match 'cycle' -and $cycErr -match 'exceeds 22' -and $cycErr -match 'missing-task' -and $cycErr -match 'lowercase') "cycle/validation error incomplete: $cycErr"
    Assert-True (-not (Test-Path -LiteralPath $cycState)) 'cycle rejection must write nothing'

    # 5. Round-trip the 4 example states and verify 1-item arrays stay arrays.
    $rtDir = Join-Path $tmp 'roundtrip'
    New-Item -ItemType Directory -Force -Path $rtDir | Out-Null
    $sTodo = New-TaskState -Name 'code-plain' -Role 'coder' -Size 'small' -DependsOn @('code-db') -Files @('one.ps1')
    $pTodo = Join-Path $rtDir 'todo.json'
    Write-TaskState -Path $pTodo -State $sTodo
    $rTodo = Read-TaskState -Path $pTodo
    Assert-True ($rTodo.state -eq 'todo' -and $rTodo.depends_on -is [array] -and $rTodo.depends_on.Count -eq 1 -and $rTodo.files -is [array] -and $rTodo.files.Count -eq 1) 'roundtrip todo failed'

    $sRev = New-TaskState -Name 'code-rev' -Role 'coder' -Size 'standard' -Files @('rev.ps1') -State 'reviewed'
    $sRev.approved_tip = 'deadbeef1234'
    $sRev.review = [pscustomobject]@{ name = 'rev-code-rev'; tier = 'agy-high'; base_tip = 'deadbeef1234'; tries = 0; verdict = 'pass' }
    $pRev = Join-Path $rtDir 'reviewed.json'
    Write-TaskState -Path $pRev -State $sRev
    $rRev = Read-TaskState -Path $pRev
    Assert-True ($rRev.state -eq 'reviewed' -and $rRev.approved_tip -eq 'deadbeef1234' -and $rRev.review.name -eq 'rev-code-rev' -and $rRev.review.verdict -eq 'pass') 'roundtrip reviewed failed'

    $sQueued = New-TaskState -Name 'code-q' -Role 'coder' -Size 'small' -State 'queued'
    $sQueued.queued = [pscustomobject]@{ reason = 'user-edits'; files = @('a.txt') }
    $pQueued = Join-Path $rtDir 'queued.json'
    Write-TaskState -Path $pQueued -State $sQueued
    $rQueued = Read-TaskState -Path $pQueued
    Assert-True ($rQueued.state -eq 'queued' -and $rQueued.queued.reason -eq 'user-edits' -and $rQueued.queued.files -is [array] -and $rQueued.queued.files.Count -eq 1 -and $rQueued.queued.files[0] -eq 'a.txt') 'roundtrip queued 1-item array failed'

    $sRework = New-TaskState -Name 'code-rw' -Role 'coder' -Size 'standard' -State 'rework'
    $sRework.attempts = @([pscustomobject]@{ tier = 'agy-medium'; result = 'failed'; class = 'check_failed'; at = '2026-12-06T00:00:00Z' })
    $pRework = Join-Path $rtDir 'rework.json'
    Write-TaskState -Path $pRework -State $sRework
    $rRework = Read-TaskState -Path $pRework
    Assert-True ($rRework.state -eq 'rework' -and $rRework.attempts -is [array] -and $rRework.attempts.Count -eq 1 -and $rRework.attempts[0].class -eq 'check_failed') 'roundtrip rework 1-item attempts failed'

    $badState = [pscustomobject]@{ schema = 2; name = 'x'; state = 'todo' }
    $badRejected = $false
    try { Write-TaskState -Path (Join-Path $rtDir 'bad.json') -State $badState } catch { $badRejected = $true }
    Assert-True $badRejected 'Write-TaskState must reject schema != 1'

    # 6. Pipeline (-All, -Gap, -Retry, -Drop) tests on a fresh repo.
    $pipeRepo = Join-Path $tmp 'pipe-repo'
    $pTasks = Join-Path $pipeRepo '.conductor/tasks'
    $pState = Join-Path $pipeRepo '.conductor/state'
    New-Item -ItemType Directory -Force -Path $pTasks, $pState | Out-Null
    $pg1 = Invoke-Native -Exe 'git' -Args @('init', '-q', '-b', 'main') -Cwd $pipeRepo
    if ($pg1.code -ne 0) { $pg1 = Invoke-Native -Exe 'git' -Args @('init', '-q') -Cwd $pipeRepo; Assert-True ($pg1.code -eq 0) 'pipe git init failed' }
    [IO.File]::WriteAllText((Join-Path $pipeRepo 'README.md'), "root`n")
    [IO.File]::WriteAllText((Join-Path $pipeRepo '.git/info/exclude'), ".conductor/`n")
    $null = Invoke-Native -Exe 'git' -Args @('add', '-A') -Cwd $pipeRepo
    $pg2 = Invoke-Native -Exe 'git' -Args @('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-q', '-m', 'init') -Cwd $pipeRepo
    Assert-True ($pg2.code -eq 0) 'pipe git commit failed'
    $mainBranch = Get-RepoBranch -RepoRoot $pipeRepo

    Write-JsonAtomic -Path (Join-Path $pState 'job.json') -Object ([pscustomobject]@{
      schema = 1; opus = 't1'; branch = $mainBranch; tag = $null; started = [DateTime]::UtcNow.ToString('o'); summary_sent_at = $null
    })

    # Helper to create real git worktree + branch for a task.
    function New-FakeWt([string]$tName) {
      $wtPath = Join-Path $pipeRepo ".conductor/wt/$tName"
      $wr = Invoke-Native -Exe 'git' -Args @('worktree', 'add', '-q', '-b', "conductor/$tName", $wtPath, 'HEAD') -Cwd $pipeRepo
      Assert-True ($wr.code -eq 0) "worktree add failed for ${tName}: $($wr.err)"
      New-Item -ItemType Directory -Force -Path (Join-Path $wtPath '.conductor/results') | Out-Null
      $wtPath
    }

    # Case 1: todo with deps unmerged stays; independent todo spawns.
    [IO.File]::WriteAllText((Join-Path $pTasks 'code-a.md'), "# Meta role=coder size=small`n`n# Files`na.ps1`n")
    [IO.File]::WriteAllText((Join-Path $pTasks 'code-b.md'), "# Meta role=coder size=standard depends=code-a`n`n# Files`nb.ps1`n")
    Write-TaskState -Path (Join-Path $pState 'code-a.json') -State (New-TaskState -Name 'code-a' -Role 'coder' -Size 'small' -Files @('a.ps1'))
    Write-TaskState -Path (Join-Path $pState 'code-b.json') -State (New-TaskState -Name 'code-b' -Role 'coder' -Size 'standard' -DependsOn @('code-a') -Files @('b.ps1'))

    $mock.live.Clear(); $mock.spawns.Clear(); $mock.sends.Clear(); $mock.kills.Clear(); $mock.rms.Clear()
    $rc = Invoke-AdvanceAll -RepoPath $pipeRepo
    Assert-True ($rc -is [int] -and $rc -eq 0) "expected exit 0 when active, got $rc"
    $sa = Read-TaskState -Path (Join-Path $pState 'code-a.json')
    $sb = Read-TaskState -Path (Join-Path $pState 'code-b.json')
    Assert-True ($sa.state -eq 'spawned' -and $sa.pane -eq 'code-a' -and $sa.attempt -eq 1) "code-a should spawn, got $($sa.state)"
    Assert-True ($sb.state -eq 'todo') "code-b should stay todo while code-a unmerged, got $($sb.state)"
    Assert-True ($mock.spawns.Count -eq 1 -and ($mock.spawns[0].args -contains 'code-a') -and ($mock.spawns[0].repo -eq $pipeRepo)) 'spawn args/cwd mismatch for code-a'

    # Case 2: spawned + gone + STATUS: done -> checking with sh-chk spawn (+ revert outside, stray moved, commit on branch).
    $wtA = New-FakeWt 'code-a'
    [IO.File]::WriteAllText((Join-Path $wtA 'a.ps1'), "a v1`n")
    [IO.File]::WriteAllText((Join-Path $wtA 'README.md'), "tampered`n")
    [IO.File]::WriteAllText((Join-Path $wtA 'stray.txt'), "oops`n")
    [IO.File]::WriteAllText((Join-Path $wtA '.conductor/results/code-a.md'), "STATUS: done`n")
    $mock.live.Clear(); $mock.spawns.Clear(); $mock.rms.Clear()
    $rc = Invoke-AdvanceAll -RepoPath $pipeRepo
    Assert-True ($rc -eq 0) 'expected 0 during checking transition'
    $sa = Read-TaskState -Path (Join-Path $pState 'code-a.json')
    Assert-True ($sa.state -eq 'checking' -and $sa.pane -eq 'sh-chk-code-a') "code-a should be checking, got $($sa.state)"
    $chkSpawn = @($mock.spawns | Where-Object { $_.args -contains 'sh-chk-code-a' })
    Assert-True ($chkSpawn.Count -eq 1 -and ($chkSpawn[0].args -contains 'shell') -and (($chkSpawn[0].args -join ' ') -match 'check\.ps1')) 'sh-chk-code-a spawn mismatch'
    Assert-True ($mock.rms -contains 'code-a') 'hc rm should run on handled gone pane code-a'
    Assert-True (([IO.File]::ReadAllText((Join-Path $wtA 'README.md'))).Trim() -eq 'root') 'tracked file outside # Files must be reverted'
    Assert-True (Test-Path -LiteralPath (Join-Path $pState 'code-a/stray/stray.txt')) 'untracked file outside # Files must move to stray/'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $wtA 'stray.txt'))) 'stray file must be removed from worktree'
    Assert-True ((Invoke-Native -Exe 'git' -Args @('status', '--porcelain') -Cwd $wtA).out.Trim() -eq '') 'allowed changes should be committed cleanly'

    # Case 5a: checking exit 0 for small -> reviewed with approved_tip.
    Write-JsonAtomic -Path (Join-Path $pState 'code-a/check.json') -Object @{ exit = 0 }
    $mock.live.Clear(); $mock.spawns.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sa = Read-TaskState -Path (Join-Path $pState 'code-a.json')
    $tipA = (Invoke-Native -Exe 'git' -Args @('rev-parse', 'conductor/code-a') -Cwd $pipeRepo).out.Trim()
    Assert-True ($sa.state -eq 'reviewed' -and $sa.approved_tip -eq $tipA) "small passing check should go to reviewed with approved_tip, got $($sa.state)"

    # Case 6 & 7: reviewed -> merging (only one merging at a time), user-edits -> queued -> back to reviewed -> merged -> dependent spawns.
    $wtC = New-FakeWt 'code-c'
    $tipC = (Invoke-Native -Exe 'git' -Args @('rev-parse', 'conductor/code-c') -Cwd $pipeRepo).out.Trim()
    $sc = New-TaskState -Name 'code-c' -Role 'coder' -Size 'small' -State 'reviewed' -Files @('c.ps1')
    $sc.approved_tip = $tipC
    Write-TaskState -Path (Join-Path $pState 'code-c.json') -State $sc
    $mock.live.Clear(); $mock.spawns.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sa = Read-TaskState -Path (Join-Path $pState 'code-a.json')
    $sc = Read-TaskState -Path (Join-Path $pState 'code-c.json')
    Assert-True ($sa.state -eq 'merging' -and $sc.state -eq 'reviewed') "only one task may enter merging: a=$($sa.state), c=$($sc.state)"

    # user-edits -> queued (and keep code-c in reviewed by making it wait on merge slot only after code-a leaves merging)
    Write-JsonAtomic -Path (Join-Path $pState 'code-a/merge.json') -Object @{ result = 'user-edits'; files = @('README.md') }
    $mock.live.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sa = Read-TaskState -Path (Join-Path $pState 'code-a.json')
    Assert-True ($sa.state -eq 'queued' -and $sa.queued.reason -eq 'user-edits' -and $sa.queued.files[0] -eq 'README.md') "user-edits should move to queued, got $($sa.state)"

    # Next pass: queued -> reviewed (while code-c may merge; test queued -> reviewed explicitly).
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sa = Read-TaskState -Path (Join-Path $pState 'code-a.json')
    Assert-True ($sa.state -eq 'reviewed') "queued should return to reviewed next pass, got $($sa.state)"

    # Merge code-c and code-a cleanly, then verify dependent code-b spawns.
    Write-JsonAtomic -Path (Join-Path $pState 'code-c/merge.json') -Object @{ result = 'merged'; sha = 'c111111' }
    $mock.live.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sc = Read-TaskState -Path (Join-Path $pState 'code-c.json')
    Assert-True ($sc.state -eq 'merged' -and $sc.merged_sha -eq 'c111111') "code-c should be merged, got $($sc.state)"

    $null = Invoke-AdvanceAll -RepoPath $pipeRepo # code-a reviewed -> merging
    Write-JsonAtomic -Path (Join-Path $pState 'code-a/merge.json') -Object @{ result = 'merged'; sha = 'a222222' }
    $mock.live.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo # code-a -> merged; code-b runs after code-a alphabetically so spawns same pass!
    $sa = Read-TaskState -Path (Join-Path $pState 'code-a.json')
    $sb = Read-TaskState -Path (Join-Path $pState 'code-b.json')
    Assert-True ($sa.state -eq 'merged' -and $sa.merged_sha -eq 'a222222') 'code-a should be merged'
    Assert-True (Test-Path -LiteralPath (Join-Path $pState 'code-a/result.md') -PathType Leaf) 'result.md should be saved after merged task cleanup'
    Assert-True ($sb.state -eq 'spawned' -and $sb.pane -eq 'code-b') "code-b should spawn after code-a merged, got $($sb.state)"
    $mergedAttemptA = @($sa.attempts | Where-Object { $_.result -eq 'merged' }) | Select-Object -First 1
    Assert-True ($null -ne $mergedAttemptA -and (Test-HasProp $mergedAttemptA 'model') -and -not [string]::IsNullOrWhiteSpace([string]$mergedAttemptA.model)) 'merged attempt entry in state must have model'
    Assert-True (Test-Path -LiteralPath $script:OutcomesPath -PathType Leaf) 'outcomes.jsonl should exist after pipeline scenario'
    $outcomeLines = @([IO.File]::ReadAllLines($script:OutcomesPath) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    Assert-True ($outcomeLines.Count -ge 1) 'outcomes.jsonl must have at least one line'
    $firstOutcome = $outcomeLines[0] | ConvertFrom-Json
    Assert-True ((Test-HasProp $firstOutcome 'tier') -and (Test-HasProp $firstOutcome 'result') -and (Test-HasProp $firstOutcome 'seconds')) 'outcomes.jsonl entry must have tier, result, and seconds keys'
    Assert-True ($firstOutcome.repo -eq (Split-Path -Leaf $pipeRepo)) 'outcomes.jsonl repo must be folder name only'

    # Case 5b & 6 (standard task -> reviewing -> pass -> reviewed):
    $wtB = New-FakeWt 'code-b'
    [IO.File]::WriteAllText((Join-Path $wtB 'b.ps1'), "b v1`n")
    $null = Invoke-Native -Exe 'git' -Args @('add', '-A') -Cwd $wtB
    $null = Invoke-Native -Exe 'git' -Args @('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-q', '-m', 'b1') -Cwd $wtB
    $tipB = (Invoke-Native -Exe 'git' -Args @('rev-parse', 'HEAD') -Cwd $wtB).out.Trim()
    $sb.state = 'checking'; $sb.pane = 'sh-chk-code-b'
    Write-TaskState -Path (Join-Path $pState 'code-b.json') -State $sb
    Write-JsonAtomic -Path (Join-Path $pState 'code-b/check.json') -Object @{ exit = 0 }
    $mock.live.Clear(); $mock.spawns.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sb = Read-TaskState -Path (Join-Path $pState 'code-b.json')
    Assert-True ($sb.state -eq 'reviewing' -and $sb.review.base_tip -eq $tipB) "standard check pass should spawn reviewer, got $($sb.state)"
    Assert-True (@($mock.spawns | Where-Object { $_.args -contains '-Review' -and $_.args -contains 'code-b' }).Count -eq 1) 'expected -Review code-b spawn'

    [IO.File]::WriteAllText((Join-Path $wtB '.conductor/results/rev-code-b.md'), "pass`n")
    $mock.live.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sb = Read-TaskState -Path (Join-Path $pState 'code-b.json')
    Assert-True ($sb.state -eq 'reviewed' -and $sb.approved_tip -eq $tipB) "review pass should set approved_tip and reviewed, got $($sb.state)"

    # Mark code-b merged so remaining tests isolate clean failure/deadline/question/idle paths.
    $sb.state = 'merged'; Write-TaskState -Path (Join-Path $pState 'code-b.json') -State $sb

    # Case 3 & 4: STATUS: failed -> rework -> -r2 spawn at attempt 2 -> rework at attempt 2 -> failed + inbox.
    [IO.File]::WriteAllText((Join-Path $pTasks 'code-f.md'), "# Meta role=coder size=small`n`n# Files`nf.ps1`n")
    $wtF = New-FakeWt 'code-f'
    [IO.File]::WriteAllText((Join-Path $wtF '.conductor/results/code-f.md'), "STATUS: failed - broken widget`n")
    $sf = New-TaskState -Name 'code-f' -Role 'coder' -Size 'small' -State 'spawned' -Files @('f.ps1')
    $sf.pane = 'code-f'; $sf.tier = 'zen-deepseek'; $sf.deadline = [DateTime]::UtcNow.AddMinutes(30).ToString('o')
    Write-TaskState -Path (Join-Path $pState 'code-f.json') -State $sf
    $mock.live.Clear(); $mock.spawns.Clear(); $mock.sends.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sf = Read-TaskState -Path (Join-Path $pState 'code-f.json')
    Assert-True ($sf.state -eq 'rework' -and $sf.attempts[0].class -eq 'worker_failed') "STATUS: failed should move to rework, got $($sf.state)"

    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sf = Read-TaskState -Path (Join-Path $pState 'code-f.json')
    Assert-True ($sf.state -eq 'spawned' -and $sf.attempt -eq 2 -and $sf.pane -eq 'code-f-r2') "rework should spawn -r2 at attempt 2, got $($sf.state)/$($sf.attempt)"
    $r2Sp = @($mock.spawns | Where-Object { $_.args -contains 'code-f-r2' -and $_.args -contains '-Attempt' -and $_.args -contains '2' })
    Assert-True ($r2Sp.Count -eq 1) '-r2 spawn missing -Attempt 2'
    Assert-True (([IO.File]::ReadAllText((Join-Path $pTasks 'code-f-r2.md'))) -match 'broken widget') 'code-f-r2.md should contain failure details'

    $mock.live.Clear() # code-f-r2 gone with no results -> worker_died -> rework at attempt 2 -> failed + inbox
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sf = Read-TaskState -Path (Join-Path $pState 'code-f.json')
    Assert-True ($sf.state -eq 'rework' -and $sf.attempt -eq 2) 'gone -r2 should move to rework at attempt 2'
    $mock.sends.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sf = Read-TaskState -Path (Join-Path $pState 'code-f.json')
    Assert-True ($sf.state -eq 'failed') "rework at attempt 2 should fail, got $($sf.state)"
    Assert-True (@($mock.sends | Where-Object { $_.target -eq 't1' -and $_.text -match 'code-f failed after attempt 2' }).Count -eq 1) 'failed task should notify Opus when claude-status missing'
    $sf.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-f.json') -State $sf

    # Case 8: deadline passed with -Gap compensation, then rate-limit reroute, then worker_died.
    $sg = New-TaskState -Name 'code-g' -Role 'coder' -Size 'small' -State 'spawned' -Files @('g.ps1')
    $sg.pane = 'code-g'; $sg.tier = 'zen-deepseek'; $sg.deadline = [DateTime]::UtcNow.AddMinutes(-5).ToString('o')
    Write-TaskState -Path (Join-Path $pState 'code-g.json') -State $sg
    $mock.live.Clear(); $mock.kills.Clear()
    $mock.live.Add([pscustomobject]@{ name = 'code-g'; address = 't50'; state = 'live' })
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo -GapSec 600
    $sg = Read-TaskState -Path (Join-Path $pState 'code-g.json')
    Assert-True ($sg.state -eq 'spawned' -and $mock.kills.Count -eq 0) '-Gap larger than overdue time must keep worker alive'
    Assert-True ((ConvertTo-UtcDateTime $sg.deadline) -gt [DateTime]::UtcNow) 'deadline should have shifted into the future'

    # Now expire deadline with FreeUsageLimitError -> breaker + reroute on agy-medium at attempt 1.
    $sg.deadline = [DateTime]::UtcNow.AddMinutes(-1).ToString('o')
    Write-TaskState -Path (Join-Path $pState 'code-g.json') -State $sg
    $mock.readOut['code-g'] = 'Error: FreeUsageLimitError daily cap'
    $mock.spawns.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sg = Read-TaskState -Path (Join-Path $pState 'code-g.json')
    Assert-True ($mock.kills -contains 'code-g') 'overdue live pane must be killed'
    Assert-True (Test-Breaker -Tier 'zen-deepseek') 'rate limit must trip circuit breaker'
    Assert-True ($sg.state -eq 'spawned' -and $sg.attempt -eq 1 -and (@($sg.attempts | Where-Object { $_.class -eq 'rate_limited' }).Count -eq 1)) 'rate limit must record rate_limited and keep attempt 1'

    # Now expire deadline with normal output -> worker_died.
    $sg.deadline = [DateTime]::UtcNow.AddMinutes(-1).ToString('o')
    Write-TaskState -Path (Join-Path $pState 'code-g.json') -State $sg
    $mock.readOut[$sg.pane] = 'still thinking...'
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sg = Read-TaskState -Path (Join-Path $pState 'code-g.json')
    Assert-True ($sg.state -eq 'rework' -and @($sg.attempts)[-1].class -eq 'worker_died') 'non-rate-limit deadline should rework as worker_died'
    $sg.state = 'merged'; Write-TaskState -Path (Join-Path $pState 'code-g.json') -State $sg

    # Case 9: question.json -> waiting{question}; answer.json -> back; and 15m timeout -> answer.json {timeout}.
    $sq = New-TaskState -Name 'code-q' -Role 'coder' -Size 'small' -State 'spawned' -Files @('q.ps1')
    $sq.pane = 'code-q'; $sq.tier = 'agy-medium'; $sq.deadline = [DateTime]::UtcNow.AddMinutes(20).ToString('o')
    Write-TaskState -Path (Join-Path $pState 'code-q.json') -State $sq
    $qAt1 = [DateTime]::UtcNow.ToString('o')
    Write-JsonAtomic -Path (Join-Path $pState 'code-q/question.json') -Object @{ question = 'Use JSON?'; default = 'yes'; at = $qAt1 }
    $mock.live.Clear(); $mock.live.Add([pscustomobject]@{ name = 'code-q'; address = 't60'; state = 'live' })
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sq = Read-TaskState -Path (Join-Path $pState 'code-q.json')
    Assert-True ($sq.state -eq 'waiting' -and $sq.prev_state -eq 'spawned' -and $sq.waiting.on -eq 'question' -and $sq.waiting.question -eq 'Use JSON?') "question.json should move to waiting{question}, got $($sq.state)"

    Write-JsonAtomic -Path (Join-Path $pState 'code-q/answer.json') -Object @{ answer = 'no'; at = [DateTime]::UtcNow.AddSeconds(1).ToString('o') }
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sq = Read-TaskState -Path (Join-Path $pState 'code-q.json')
    Assert-True ($sq.state -eq 'spawned' -and $null -eq $sq.waiting -and $null -ne $sq.deadline) "answer.json should restore prev_state spawned, got $($sq.state)"

    # Second question with 15m timeout.
    $qAt2 = [DateTime]::UtcNow.AddSeconds(5).ToString('o')
    Write-JsonAtomic -Path (Join-Path $pState 'code-q/question.json') -Object @{ question = 'Pick port?'; default = '8080'; at = $qAt2 }
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sq = Read-TaskState -Path (Join-Path $pState 'code-q.json')
    Assert-True ($sq.state -eq 'waiting' -and $sq.waiting.on -eq 'question') 'second question should enter waiting{question}'
    $sq.deadline = [DateTime]::UtcNow.AddMinutes(-1).ToString('o')
    Write-TaskState -Path (Join-Path $pState 'code-q.json') -State $sq
    $mock.sends.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sq = Read-TaskState -Path (Join-Path $pState 'code-q.json')
    $ansTo = Read-Json -Path (Join-Path $pState 'code-q/answer.json')
    Assert-True ($sq.state -eq 'spawned' -and $ansTo.timeout -eq $true) 'question timeout must write answer.json {timeout} and restore prev_state'
    Assert-True (@($mock.sends | Where-Object { $_.target -eq 'code-q' -and $_.text -match 'default' }).Count -eq 1) 'question timeout must hc send default instruction'

    # Test -Drop kills pane and sets dropped; -Retry resets failed to todo.
    Invoke-Drop -Name 'code-q' -RepoPath $pipeRepo
    $sq = Read-TaskState -Path (Join-Path $pState 'code-q.json')
    Assert-True ($sq.state -eq 'dropped' -and ($mock.kills -contains 'code-q')) '-Drop should kill pane and set dropped'

    $sf2 = New-TaskState -Name 'code-r' -Role 'coder' -Size 'small' -State 'failed'
    $sf2.attempt = 2
    Write-TaskState -Path (Join-Path $pState 'code-r.json') -State $sf2
    Invoke-Retry -Name 'code-r' -RepoPath $pipeRepo
    $sr = Read-TaskState -Path (Join-Path $pState 'code-r.json')
    Assert-True ($sr.state -eq 'todo' -and $sr.attempt -eq 1) '-Retry should reset failed task to todo attempt 1'
    $sr.state = 'merged'; Write-TaskState -Path (Join-Path $pState 'code-r.json') -State $sr

    # Case 10: idle -> exit 3 and exactly one summary send (plus claude-status <= 10% gating).
    $intWtTest = Join-Path $pipeRepo '.conductor/wt/_integration'
    $intWr = Invoke-Native -Exe 'git' -Args @('worktree', 'add', '-q', '-b', '_int', $intWtTest, 'HEAD') -Cwd $pipeRepo
    Assert-True ($intWr.code -eq 0) "failed to create _integration worktree for test: $($intWr.err)"
    $mock.live.Clear(); $mock.sends.Clear()
    $rc1 = Invoke-AdvanceAll -RepoPath $pipeRepo
    $rc2 = Invoke-AdvanceAll -RepoPath $pipeRepo
    Assert-True ($rc1 -is [int] -and $rc1 -eq 3 -and $rc2 -eq 3) "idle passes must return 3, got $rc1 / $rc2"
    $sumSends = @($mock.sends | Where-Object { $_.target -eq 't1' -and $_.text -match 'merged' })
    Assert-True ($sumSends.Count -eq 1) "idle must send summary exactly once, got $($sumSends.Count)"
    Assert-True ($sumSends[0].text -match 'models:') "idle summary must contain models:, got: $($sumSends[0].text)"
    Assert-True (-not (Test-Path -LiteralPath $intWtTest)) '_integration dir must be removed after idle summary'
    $intBrCheck = Invoke-Native -Exe 'git' -Args @('rev-parse', '--verify', '_int') -Cwd $pipeRepo
    Assert-True ($intBrCheck.code -ne 0) '_int branch must be deleted after idle summary'
    $jDone = Read-Json -Path (Join-Path $pState 'job.json')
    Assert-True (-not [string]::IsNullOrWhiteSpace([string]$jDone.summary_sent_at)) 'summary_sent_at must be saved in job.json'
    $sumLine = @(Get-Content -LiteralPath (Join-Path $pState 'inbox.jsonl') | Where-Object { $_ -match '"summary"' })[-1] | ConvertFrom-Json
    Assert-True ($sumLine.sent -eq $true) 'inbox summary line must record sent=true after a successful send'

    # claude-status.json with <= 10% left suppresses hc send while still appending to inbox.jsonl.
    Set-Prop $jDone 'summary_sent_at' $null
    Write-JsonAtomic -Path (Join-Path $pState 'job.json') -Object $jDone
    Write-JsonAtomic -Path (Join-Path $cfgDir 'claude-status.json') -Object @{
      rate_limits = @{ five_hour = @{ used_percentage = 92; resets_at = ([DateTimeOffset]::UtcNow.AddHours(2).ToUnixTimeSeconds()) } }
    }
    $mock.sends.Clear()
    $rc3 = Invoke-AdvanceAll -RepoPath $pipeRepo
    Assert-True ($rc3 -eq 3) 'idle with low Opus quota must still exit 3'
    Assert-True ($mock.sends.Count -eq 0) 'claude-status <= 10% left must suppress hc send'

    # Case 11: extra transitions (review void cleanup + infra, check fail/respawn, merge branch_moved/conflict, quota wait, no_tier, -Clock, CLI exit 3).
    # 11a. Reviewing dirty worktree -> void cleanup -> retry once -> 2nd void -> failed (infra).
    $wtV = New-FakeWt 'code-v'
    $tipV = (Invoke-Native -Exe 'git' -Args @('rev-parse', 'HEAD') -Cwd $wtV).out.Trim()
    [IO.File]::WriteAllText((Join-Path $wtV 'stray-rev.txt'), "dirty`n")
    [IO.File]::WriteAllText((Join-Path $wtV '.conductor/results/rev-code-v.md'), "pass`n")
    $sv = New-TaskState -Name 'code-v' -Role 'coder' -Size 'standard' -State 'reviewing' -Files @('v.ps1')
    $sv.pane = 'rev-code-v'; $sv.tier = 'agy-high'
    $sv.review = [pscustomobject]@{ name = 'rev-code-v'; tier = 'agy-high'; base_tip = $tipV; tries = 0; verdict = $null }
    Write-TaskState -Path (Join-Path $pState 'code-v.json') -State $sv
    $mock.live.Clear(); $mock.spawns.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sv = Read-TaskState -Path (Join-Path $pState 'code-v.json')
    Assert-True ($sv.state -eq 'reviewing' -and $sv.review.tries -eq 1) 'first void review should reset and respawn reviewer'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $wtV 'stray-rev.txt'))) 'void review must clean untracked files'
    $mock.live.Clear() # missing verdict -> 2nd void -> infra fail
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sv = Read-TaskState -Path (Join-Path $pState 'code-v.json')
    Assert-True ($sv.state -eq 'failed' -and @($sv.attempts)[-1].class -eq 'infra') 'second void review should fail as infra'
    $sv.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-v.json') -State $sv

    # 11b. Checking dead pane -> respawn once (pane_tries=1) -> 2nd death -> failed (infra).
    $sk = New-TaskState -Name 'code-k' -Role 'coder' -Size 'small' -State 'checking' -Files @('k.ps1')
    $sk.pane = 'sh-chk-code-k'; $sk.tier = 'zen-deepseek'
    Write-TaskState -Path (Join-Path $pState 'code-k.json') -State $sk
    $mock.live.Clear(); $mock.spawns.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sk = Read-TaskState -Path (Join-Path $pState 'code-k.json')
    Assert-True ($sk.state -eq 'checking' -and $sk.pane_tries -eq 1) 'first check pane death should respawn with pane_tries=1'
    $mock.live.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sk = Read-TaskState -Path (Join-Path $pState 'code-k.json')
    Assert-True ($sk.state -eq 'failed' -and @($sk.attempts)[-1].class -eq 'infra') 'second check pane death should fail as infra'
    $sk.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-k.json') -State $sk

    # 11c. Merging branch_moved -> reviewed; conflict -> rework (merge_conflict).
    $sm = New-TaskState -Name 'code-m' -Role 'coder' -Size 'small' -State 'merging' -Files @('m.ps1')
    $sm.pane = 'sh-mrg-code-m'
    Write-TaskState -Path (Join-Path $pState 'code-m.json') -State $sm
    Write-JsonAtomic -Path (Join-Path $pState 'code-m/merge.json') -Object @{ result = 'branch_moved' }
    $mock.live.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sm = Read-TaskState -Path (Join-Path $pState 'code-m.json')
    Assert-True ($sm.state -eq 'reviewed') 'branch_moved should return to reviewed'
    $sm.state = 'merging'; $sm.pane = 'sh-mrg-code-m'; Write-TaskState -Path (Join-Path $pState 'code-m.json') -State $sm
    Write-JsonAtomic -Path (Join-Path $pState 'code-m/merge.json') -Object @{ result = 'conflict'; message = 'conflict in m.ps1' }
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sm = Read-TaskState -Path (Join-Path $pState 'code-m.json')
    Assert-True ($sm.state -eq 'rework' -and @($sm.attempts)[-1].class -eq 'merge_conflict') 'conflict should move to rework (merge_conflict)'
    $sm.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-m.json') -State $sm

    # 11d. Quota wait and no_tier (consent/private).
    $mock.usageText = 'Gemini Models  Five Hour Limit Remaining  0%  2099-01-01T00:00:00Z'
    $sw = New-TaskState -Name 'code-w' -Role 'coder' -Size 'small' -Security -State 'todo' -Files @('w.ps1')
    Write-TaskState -Path (Join-Path $pState 'code-w.json') -State $sw
    # Security small attempt 1 route is agy-xhigh, zen-hy; mark private so only agy-xhigh is allowed (0% -> quota wait).
    [IO.File]::WriteAllText((Join-Path $pipeRepo '.conductor/private'), '')
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sw = Read-TaskState -Path (Join-Path $pState 'code-w.json')
    Assert-True ($sw.state -eq 'waiting' -and $sw.prev_state -eq 'todo' -and $sw.waiting.on -eq 'quota') "0% agy in private repo should enter waiting{quota}, got $($sw.state)"
    $sw.waiting.until = [DateTime]::UtcNow.AddMinutes(-1).ToString('o')
    Write-TaskState -Path (Join-Path $pState 'code-w.json') -State $sw
    $mock.usageText = 'Gemini Models  Five Hour Limit Remaining  80%  2099-01-01T00:00:00Z'
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sw = Read-TaskState -Path (Join-Path $pState 'code-w.json')
    Assert-True ($sw.state -eq 'todo') 'expired waiting{quota} should return to prev_state todo'
    $sw.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-w.json') -State $sw
    Remove-Item -LiteralPath (Join-Path $pipeRepo '.conductor/private') -Force

    # 11e. -Clock loop: measures >120s gap, logs non-0/3 child errors to inbox, exits on code 3, frees clock.lock.
    $clockLog = New-Object 'System.Collections.Generic.List[object]'
    function Invoke-AdvanceChild {
      param([Parameter(Mandatory)][string]$Repo, [int]$GapSec = 0)
      $clockLog.Add([pscustomobject]@{ repo = $Repo; gap = $GapSec })
      if ($clockLog.Count -eq 1) { return [pscustomobject]@{ code = 1; out = ''; err = 'boom' } }
      return [pscustomobject]@{ code = 3; out = ''; err = '' }
    }
    [IO.File]::WriteAllText((Join-Path $pState 'heartbeat'), [DateTime]::UtcNow.AddSeconds(-300).ToString('o'))
    Invoke-Clock -RepoPath $pipeRepo -SleepSec 0
    Assert-True ($clockLog.Count -eq 2 -and $clockLog[0].gap -ge 295) "clock gap calculation mismatch: $($clockLog[0].gap)"
    $clkLk = Open-FileLock -Path (Join-Path $pState 'clock.lock')
    Assert-True ($null -ne $clkLk) 'clock.lock must be released when Invoke-Clock exits'
    $clkLk.Dispose()
    Assert-True (([IO.File]::ReadAllText((Join-Path $pState 'inbox.jsonl'))) -match 'clock_error') 'clock error should be written to inbox.jsonl'

    # 11f. Real CLI subprocess check for -All exit code 3 when idle.
    Remove-Item -LiteralPath (Join-Path $cfgDir 'claude-status.json') -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText((Join-Path $pState 'job.json'), (ConvertTo-Json -InputObject ([pscustomobject]@{
      schema = 1; opus = ''; branch = $mainBranch; tag = $null; started = [DateTime]::UtcNow.ToString('o'); summary_sent_at = [DateTime]::UtcNow.ToString('o')
    }) -Depth 5))
    $cliRes = Invoke-Native -Exe (Get-PwshExe) -Args @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:AdvanceScriptPath, '-All', '-Repo', $pipeRepo) -Cwd $pipeRepo
    Assert-True ($cliRes.code -eq 3) "CLI advance.ps1 -All when idle must exit 3, got $($cliRes.code) ($($cliRes.err))"

    # 12. Regression checks for advance.ps1 bug fixes.
    # 12a. Test-OpusCanReceive tolerates ISO resets_at and non-numeric percentages.
    Write-JsonAtomic -Path (Join-Path $cfgDir 'claude-status.json') -Object @{
      rate_limits = @{ five_hour = @{ used_percentage = 'n/a'; resets_at = '2099-01-01T00:00:00Z' } }
    }
    Assert-True (Test-OpusCanReceive) 'non-numeric used_percentage with ISO resets_at should not crash and allow send'
    Write-JsonAtomic -Path (Join-Path $cfgDir 'claude-status.json') -Object @{
      rate_limits = @{ five_hour = @{ used_percentage = 95; resets_at = '2099-01-01T00:00:00Z' } }
    }
    Assert-True (-not (Test-OpusCanReceive)) 'ISO future resets_at with 5% remaining should suppress send'
    Remove-Item -LiteralPath (Join-Path $cfgDir 'claude-status.json') -Force -ErrorAction SilentlyContinue

    # 12b. Remove-TaskWorktreeAndBranch skips recursive delete if a junction could not be removed.
    $linkTarget = Join-Path $tmp 'shared-nm'
    New-Item -ItemType Directory -Force -Path $linkTarget | Out-Null
    [IO.File]::WriteAllText((Join-Path $linkTarget 'keep.txt'), 'safe')
    $wtGuard = Join-Path $pipeRepo '.conductor/wt/code-lnk'
    New-Item -ItemType Directory -Force -Path $wtGuard | Out-Null
    New-DirLink -Path (Join-Path $wtGuard 'node_modules') -Target $linkTarget
    $origRmLink = (Get-Item Function:\Remove-DirLink).ScriptBlock
    try {
      function Remove-DirLink { param([Parameter(Mandatory)][string]$Path) throw 'locked' }
      Remove-TaskWorktreeAndBranch -Repo $pipeRepo -TaskName 'code-lnk'
      Assert-True (Test-Path -LiteralPath (Join-Path $linkTarget 'keep.txt')) 'junction target must survive when Remove-DirLink fails'
    } finally {
      Set-Item Function:\Remove-DirLink -Value $origRmLink
      Remove-DirLink -Path (Join-Path $wtGuard 'node_modules')
      Remove-Item -LiteralPath $wtGuard -Recurse -Force -ErrorAction SilentlyContinue
    }

    # 12c. Move-DisallowedWorktreeChanges commits when git user.name is set without user.email.
    $wtEmail = New-FakeWt 'code-em'
    [IO.File]::WriteAllText((Join-Path $wtEmail 'em.ps1'), "em v1`n")
    $se = New-TaskState -Name 'code-em' -Role 'coder' -Size 'small' -Files @('em.ps1')
    $prevGitGlob = $env:GIT_CONFIG_GLOBAL
    $prevGitNoSys = $env:GIT_CONFIG_NOSYSTEM
    $emptyGitCfg = Join-Path $tmp 'empty.gitconfig'
    [IO.File]::WriteAllText($emptyGitCfg, '')
    try {
      $env:GIT_CONFIG_GLOBAL = $emptyGitCfg
      $env:GIT_CONFIG_NOSYSTEM = '1'
      $null = Invoke-Native -Exe 'git' -Args @('config', '--local', 'user.name', 'OnlyName') -Cwd $wtEmail
      $null = Invoke-Native -Exe 'git' -Args @('config', '--local', '--unset-all', 'user.email') -Cwd $wtEmail
      Move-DisallowedWorktreeChanges -Repo $pipeRepo -Job $jDone -State $se -Wt $wtEmail -Now ([DateTime]::UtcNow)
      Assert-True ((Invoke-Native -Exe 'git' -Args @('status', '--porcelain') -Cwd $wtEmail).out.Trim() -eq '') 'commit should succeed when only user.name is set'
    } finally {
      $env:GIT_CONFIG_GLOBAL = $prevGitGlob
      $env:GIT_CONFIG_NOSYSTEM = $prevGitNoSys
      Remove-TaskWorktreeAndBranch -Repo $pipeRepo -TaskName 'code-em'
    }

    # 12d. Invoke-LockedSpawn does not overwrite a task dropped during unlocked spawn.ps1.
    $sd = New-TaskState -Name 'code-drp' -Role 'coder' -Size 'small' -State 'todo' -Files @('d.ps1')
    Write-TaskState -Path (Join-Path $pState 'code-drp.json') -State $sd
    $origMockSpawn = (Get-Item Function:\Invoke-Spawn).ScriptBlock
    try {
      function Invoke-Spawn {
        param([Parameter(Mandatory)][string[]]$ArgList, [Parameter(Mandatory)][string]$Repo)
        if ($ArgList -contains 'code-drp') {
          $cur = Read-TaskState -Path (Join-Path $pState 'code-drp.json')
          $cur.state = 'dropped'
          Write-TaskState -Path (Join-Path $pState 'code-drp.json') -State $cur
          $mock.live.Add([pscustomobject]@{ name = 'code-drp'; address = 't88'; state = 'live' })
          return [pscustomobject]@{ code = 0; out = 'spawned code-drp (zen-deepseek) as t88 in coders'; err = '' }
        }
        & $origMockSpawn -ArgList $ArgList -Repo $Repo
      }
      $mock.live.Clear(); $mock.kills.Clear()
      $null = Invoke-AdvanceAll -RepoPath $pipeRepo
      $sdAfter = Read-TaskState -Path (Join-Path $pState 'code-drp.json')
      Assert-True ($sdAfter.state -eq 'dropped' -and ($mock.kills -contains 'code-drp')) 'Invoke-LockedSpawn must not resurrect dropped task'
    } finally {
      Set-Item Function:\Invoke-Spawn -Value $origMockSpawn
    }

    # 12e. Rate-limit reroute spawn failure returns to todo/rework without burning worker_died.
    $srl = New-TaskState -Name 'code-rl' -Role 'coder' -Size 'small' -State 'spawned' -Files @('rl.ps1')
    $srl.pane = 'code-rl'; $srl.tier = 'zen-deepseek'; $srl.deadline = [DateTime]::UtcNow.AddMinutes(-1).ToString('o')
    Write-TaskState -Path (Join-Path $pState 'code-rl.json') -State $srl
    $mock.live.Clear(); $mock.live.Add([pscustomobject]@{ name = 'code-rl'; address = 't89'; state = 'live' })
    $mock.readOut['code-rl'] = 'Error: 429 rate limit'
    try {
      function Invoke-Spawn {
        param([Parameter(Mandatory)][string[]]$ArgList, [Parameter(Mandatory)][string]$Repo)
        if ($ArgList -contains 'code-rl') { return [pscustomobject]@{ code = 1; out = ''; err = 'transient spawn error' } }
        & $origMockSpawn -ArgList $ArgList -Repo $Repo
      }
      $null = Invoke-AdvanceAll -RepoPath $pipeRepo
      $srlAfter = Read-TaskState -Path (Join-Path $pState 'code-rl.json')
      Assert-True ($srlAfter.state -eq 'todo' -and $srlAfter.attempt -eq 1 -and (@($srlAfter.attempts | Where-Object { $_.class -eq 'worker_died' }).Count -eq 0)) "rate-limit reroute spawn failure must return to todo, got $($srlAfter.state)"
    } finally {
      Set-Item Function:\Invoke-Spawn -Value $origMockSpawn
    }
    $srlAfter.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-rl.json') -State $srlAfter

    # 12f. Intent recovery updates stale review.base_tip on new review while preserving void retry tries=1; rework/retry clear review.
    $sri = New-TaskState -Name 'code-ri' -Role 'coder' -Size 'standard' -State 'checking' -Files @('ri.ps1')
    $sri.approved_tip = 'oldtip'; $sri.review = [pscustomobject]@{ name = 'rev-code-ri'; tier = 'agy-high'; base_tip = 'oldtip'; tries = 1; verdict = 'fail' }
    Enter-ReworkState -State $sri -TaskPath (Join-Path $pState 'code-ri.json') -Root $pipeRepo -Class 'review_failed' -Tier 'agy-high' -Detail 'fix' -Now ([DateTime]::UtcNow)
    $sriCheck = Read-TaskState -Path (Join-Path $pState 'code-ri.json')
    Assert-True ($null -eq $sriCheck.review -and $null -eq $sriCheck.approved_tip) 'Enter-ReworkState must clear stale review and approved_tip'

    $sri.state = 'checking'; $sri.review = [pscustomobject]@{ name = 'rev-code-ri'; tier = 'agy-high'; base_tip = 'oldtip'; tries = 1; verdict = 'fail' }
    $sri.intent = [pscustomobject]@{ action = 'spawn_review'; target = 'rev-code-ri'; tier = $null; base_tip = 'newtip'; at = [DateTime]::UtcNow.ToString('o') }
    Write-TaskState -Path (Join-Path $pState 'code-ri.json') -State $sri
    $mock.live.Clear(); $mock.live.Add([pscustomobject]@{ name = 'rev-code-ri'; address = 't90'; state = 'live' })
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sriRec = Read-TaskState -Path (Join-Path $pState 'code-ri.json')
    Assert-True ($sriRec.state -eq 'reviewing' -and $sriRec.review.base_tip -eq 'newtip' -and $sriRec.review.tries -eq 0) 'spawn_review recovery must replace stale review with new base_tip'

    $sriRec.review.tries = 1
    $sriRec.intent = [pscustomobject]@{ action = 'spawn_review'; target = 'rev-code-ri'; tier = $null; base_tip = 'newtip'; at = [DateTime]::UtcNow.ToString('o') }
    Write-TaskState -Path (Join-Path $pState 'code-ri.json') -State $sriRec
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sriVoidRec = Read-TaskState -Path (Join-Path $pState 'code-ri.json')
    Assert-True ($sriVoidRec.review.tries -eq 1) 'void review retry recovery with matching base_tip must preserve tries=1'
    $sriVoidRec.state = 'failed'; $sriVoidRec.approved_tip = 'stale'; $sriVoidRec.review = [pscustomobject]@{ name = 'rev-code-ri'; tier = 'agy-high'; base_tip = 'stale'; tries = 0; verdict = 'fail' }
    Write-TaskState -Path (Join-Path $pState 'code-ri.json') -State $sriVoidRec
    Invoke-Retry -Name 'code-ri' -RepoPath $pipeRepo
    $sriRetry = Read-TaskState -Path (Join-Path $pState 'code-ri.json')
    Assert-True ($sriRetry.state -eq 'todo' -and $null -eq $sriRetry.review -and $null -eq $sriRetry.approved_tip) 'Invoke-Retry must clear stale review and approved_tip'
    $sriRetry.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-ri.json') -State $sriRetry

    # 12g. Checking handles permanent review refusal (agy_missing -> failed no_tier) and quota wait (waiting{quota}).
    $wtNr = New-FakeWt 'code-nr'
    $snr = New-TaskState -Name 'code-nr' -Role 'coder' -Size 'large' -State 'checking' -Files @('nr.ps1')
    Write-TaskState -Path (Join-Path $pState 'code-nr.json') -State $snr
    Write-JsonAtomic -Path (Join-Path $pState 'code-nr/check.json') -Object @{ exit = 0 }
    try {
      function Invoke-Spawn {
        param([Parameter(Mandatory)][string[]]$ArgList, [Parameter(Mandatory)][string]$Repo)
        if ($ArgList -contains 'code-nr') { return [pscustomobject]@{ code = 1; out = ''; err = 'No agy tier eligible for large/security review (agy_missing).' } }
        & $origMockSpawn -ArgList $ArgList -Repo $Repo
      }
      $mock.live.Clear()
      $null = Invoke-AdvanceAll -RepoPath $pipeRepo
      $snrAfter = Read-TaskState -Path (Join-Path $pState 'code-nr.json')
      Assert-True ($snrAfter.state -eq 'failed' -and @($snrAfter.attempts)[-1].class -eq 'no_tier') "checking agy_missing refusal must fail as no_tier, got $($snrAfter.state)"
    } finally {
      Set-Item Function:\Invoke-Spawn -Value $origMockSpawn
      Remove-TaskWorktreeAndBranch -Repo $pipeRepo -TaskName 'code-nr'
    }
    $snrAfter.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-nr.json') -State $snrAfter

    $wtNq = New-FakeWt 'code-nq'
    $snq = New-TaskState -Name 'code-nq' -Role 'coder' -Size 'large' -State 'checking' -Files @('nq.ps1')
    Write-TaskState -Path (Join-Path $pState 'code-nq.json') -State $snq
    Write-JsonAtomic -Path (Join-Path $pState 'code-nq/check.json') -Object @{ exit = 0 }
    try {
      function Invoke-Spawn {
        param([Parameter(Mandatory)][string[]]$ArgList, [Parameter(Mandatory)][string]$Repo)
        if ($ArgList -contains 'code-nq') { return [pscustomobject]@{ code = 1; out = ''; err = 'No agy tier eligible for large/security review (quota until 2099-01-01T00:00:00Z).' } }
        & $origMockSpawn -ArgList $ArgList -Repo $Repo
      }
      $mock.live.Clear()
      $null = Invoke-AdvanceAll -RepoPath $pipeRepo
      $snqAfter = Read-TaskState -Path (Join-Path $pState 'code-nq.json')
      Assert-True ($snqAfter.state -eq 'waiting' -and $snqAfter.prev_state -eq 'checking' -and $snqAfter.waiting.on -eq 'quota') "checking review quota must enter waiting{quota}, got $($snqAfter.state)"
    } finally {
      Set-Item Function:\Invoke-Spawn -Value $origMockSpawn
      Remove-TaskWorktreeAndBranch -Repo $pipeRepo -TaskName 'code-nq'
    }
    $snqAfter.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-nq.json') -State $snqAfter

    # 12h. Queued/merging user-edits preserve timezone-offset timestamps across PS7 DateTime deserialization.
    $offsetSince = [DateTimeOffset]::UtcNow.AddMinutes(-35).ToOffset([TimeSpan]::FromHours(5.5)).ToString('o')
    $sqt = New-TaskState -Name 'code-qt' -Role 'coder' -Size 'small' -State 'queued' -Files @('qt.ps1')
    $sqt.queued = [pscustomobject]@{ reason = 'user-edits'; files = @('README.md'); since = $offsetSince; notified = $false }
    Write-TaskState -Path (Join-Path $pState 'code-qt.json') -State $sqt
    $mock.live.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sqtRev = Read-TaskState -Path (Join-Path $pState 'code-qt.json')
    Assert-True ($sqtRev.state -eq 'reviewed' -and $sqtRev.queued.notified -eq $true) 'queued with 35m-old offset timestamp must notify >30m in PS 5.1 and PS 7'
    $sqtRev.state = 'merging'; $sqtRev.pane = 'sh-mrg-code-qt'; $sqtRev.queued.notified = $false
    $sqtRev.queued.since = $offsetSince
    Write-TaskState -Path (Join-Path $pState 'code-qt.json') -State $sqtRev
    Write-JsonAtomic -Path (Join-Path $pState 'code-qt/merge.json') -Object @{ result = 'user-edits'; files = @('README.md') }
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sqtMrg = Read-TaskState -Path (Join-Path $pState 'code-qt.json')
    $sqtRaw = [IO.File]::ReadAllText((Join-Path $pState 'code-qt.json'))
    $expectedQtIso = ([DateTimeOffset]::Parse($offsetSince)).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ss')
    Assert-True ($sqtMrg.state -eq 'queued' -and $sqtMrg.queued.notified -eq $true -and $sqtRaw.Contains($expectedQtIso)) 'merging user-edits must preserve ISO UTC timestamp and notify >30m'
    $sqtMrg.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-qt.json') -State $sqtMrg

    # 12i. Step-TaskState recovers pending intent before Test-QuestionTrigger.
    $siq = New-TaskState -Name 'code-iq' -Role 'coder' -Size 'small' -State 'rework' -Files @('iq.ps1')
    $siq.intent = [pscustomobject]@{ action = 'spawn_rework'; target = 'code-iq-r2'; tier = 'agy-high'; base_tip = $null; at = [DateTime]::UtcNow.ToString('o') }
    Write-TaskState -Path (Join-Path $pState 'code-iq.json') -State $siq
    Write-JsonAtomic -Path (Join-Path $pState 'code-iq/question.json') -Object @{ question = 'Which?'; default = 'a'; at = [DateTime]::UtcNow.ToString('o') }
    $mock.live.Clear(); $mock.live.Add([pscustomobject]@{ name = 'code-iq-r2'; address = 't91'; state = 'live' })
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $siq1 = Read-TaskState -Path (Join-Path $pState 'code-iq.json')
    Assert-True ($siq1.state -eq 'spawned' -and $siq1.pane -eq 'code-iq-r2' -and $siq1.attempt -eq 2 -and $null -eq $siq1.intent) 'intent must recover before question trigger'
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $siq2 = Read-TaskState -Path (Join-Path $pState 'code-iq.json')
    Assert-True ($siq2.state -eq 'waiting' -and $siq2.prev_state -eq 'spawned' -and $siq2.pane -eq 'code-iq-r2') "question after intent recovery must set prev_state=spawned and keep pane=code-iq-r2, got $($siq2.prev_state)/$($siq2.pane)"
    $siq2.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-iq.json') -State $siq2

    # 12j. Read-TaskFile enforces spawn.ps1 category prefix and non-empty suffix.
    $badNameRepo = Join-Path $tmp 'badname-repo'
    $bnTasks = Join-Path $badNameRepo '.conductor/tasks'
    New-Item -ItemType Directory -Force -Path $bnTasks | Out-Null
    $gbn = Invoke-Native -Exe 'git' -Args @('init', '-q') -Cwd $badNameRepo
    Assert-True ($gbn.code -eq 0) 'badname git init failed'
    [IO.File]::WriteAllText((Join-Path $bnTasks 'feat-auth.md'), "# Meta role=coder size=small`n")
    [IO.File]::WriteAllText((Join-Path $bnTasks 'code-.md'), "# Meta role=coder size=small`n")
    [IO.File]::WriteAllText((Join-Path $bnTasks 'code.md'), "# Meta role=coder size=small`n")
    [IO.File]::WriteAllText((Join-Path $bnTasks 'sh-lint.md'), "# Meta role=chore size=small`n")
    $bnErr = $null
    try { Invoke-Plan -RepoPath $badNameRepo } catch { $bnErr = $_.Exception.Message }
    Assert-True ($null -ne $bnErr -and $bnErr -match 'feat-auth:' -and $bnErr -match 'code-:' -and $bnErr -match 'code:' -and $bnErr -notmatch 'sh-lint:') "bad category/suffix task names must fail -Plan while sh-lint passes: $bnErr"

    # 12k. Void review retry spawn failures roll review.tries back to 0 and classify quota/no_tier/transient.
    $wtRv = New-FakeWt 'code-rv'
    $tipRv = (Invoke-Native -Exe 'git' -Args @('rev-parse', 'HEAD') -Cwd $wtRv).out.Trim()
    $srv = New-TaskState -Name 'code-rv' -Role 'coder' -Size 'large' -State 'reviewing' -Files @('rv.ps1')
    $srv.pane = 'rev-code-rv'; $srv.tier = 'agy-high'
    $srv.review = [pscustomobject]@{ name = 'rev-code-rv'; tier = 'agy-high'; base_tip = $tipRv; tries = 0; verdict = $null }
    Write-TaskState -Path (Join-Path $pState 'code-rv.json') -State $srv
    try {
      function Invoke-Spawn {
        param([Parameter(Mandatory)][string[]]$ArgList, [Parameter(Mandatory)][string]$Repo)
        if ($ArgList -contains 'code-rv') { return [pscustomobject]@{ code = 1; out = ''; err = 'transient spawn error' } }
        & $origMockSpawn -ArgList $ArgList -Repo $Repo
      }
      $mock.live.Clear()
      $null = Invoke-AdvanceAll -RepoPath $pipeRepo
      $srv1 = Read-TaskState -Path (Join-Path $pState 'code-rv.json')
      Assert-True ($srv1.state -eq 'reviewing' -and $srv1.review.tries -eq 0) "void review transient spawn failure must keep reviewing with tries=0, got $($srv1.state)/$($srv1.review.tries)"
    } finally {
      Set-Item Function:\Invoke-Spawn -Value $origMockSpawn
    }
    try {
      function Invoke-Spawn {
        param([Parameter(Mandatory)][string[]]$ArgList, [Parameter(Mandatory)][string]$Repo)
        if ($ArgList -contains 'code-rv') { return [pscustomobject]@{ code = 1; out = ''; err = 'No agy tier eligible for large/security review (quota until 2099-01-01T00:00:00Z).' } }
        & $origMockSpawn -ArgList $ArgList -Repo $Repo
      }
      $null = Invoke-AdvanceAll -RepoPath $pipeRepo
      $srv2 = Read-TaskState -Path (Join-Path $pState 'code-rv.json')
      Assert-True ($srv2.state -eq 'waiting' -and $srv2.prev_state -eq 'reviewing' -and $srv2.waiting.on -eq 'quota' -and $srv2.review.tries -eq 0) "void review quota must enter waiting{quota} with tries=0, got $($srv2.state)/$($srv2.review.tries)"
    } finally {
      Set-Item Function:\Invoke-Spawn -Value $origMockSpawn
    }
    $srv2.waiting.until = [DateTime]::UtcNow.AddMinutes(-1).ToString('o')
    Write-TaskState -Path (Join-Path $pState 'code-rv.json') -State $srv2
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo # waiting{quota} -> reviewing
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo # reviewing -> void retry spawns cleanly with tries=1
    $srv3 = Read-TaskState -Path (Join-Path $pState 'code-rv.json')
    Assert-True ($srv3.state -eq 'reviewing' -and $srv3.review.tries -eq 1 -and (Find-LivePane (Get-LiveTerminals) 'rev-code-rv')) "void review after quota reset must respawn with tries=1, got $($srv3.state)/$($srv3.review.tries)"
    try {
      function Invoke-Spawn {
        param([Parameter(Mandatory)][string[]]$ArgList, [Parameter(Mandatory)][string]$Repo)
        if ($ArgList -contains 'code-rv') { return [pscustomobject]@{ code = 1; out = ''; err = 'No agy tier eligible for large/security review (agy_missing).' } }
        & $origMockSpawn -ArgList $ArgList -Repo $Repo
      }
      $srv3.review.tries = 0; Write-TaskState -Path (Join-Path $pState 'code-rv.json') -State $srv3
      $mock.live.Clear()
      $null = Invoke-AdvanceAll -RepoPath $pipeRepo
      $srv4 = Read-TaskState -Path (Join-Path $pState 'code-rv.json')
      Assert-True ($srv4.state -eq 'failed' -and @($srv4.attempts)[-1].class -eq 'no_tier' -and $srv4.review.tries -eq 0) "void review agy_missing must fail as no_tier with tries=0, got $($srv4.state)"
    } finally {
      Set-Item Function:\Invoke-Spawn -Value $origMockSpawn
      Remove-TaskWorktreeAndBranch -Repo $pipeRepo -TaskName 'code-rv'
    }
    $srv4.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-rv.json') -State $srv4

    # 12l. Check and merge pane respawn failures roll pane_tries back to 0 instead of failing infra on next tick.
    $sk2 = New-TaskState -Name 'code-k2' -Role 'coder' -Size 'small' -State 'checking' -Files @('k2.ps1')
    $sk2.pane = 'sh-chk-code-k2'; $sk2.tier = 'zen-deepseek'
    Write-TaskState -Path (Join-Path $pState 'code-k2.json') -State $sk2
    $sm2 = New-TaskState -Name 'code-m2' -Role 'coder' -Size 'small' -State 'merging' -Files @('m2.ps1')
    $sm2.pane = 'sh-mrg-code-m2'; $sm2.tier = 'zen-deepseek'
    Write-TaskState -Path (Join-Path $pState 'code-m2.json') -State $sm2
    try {
      function Invoke-Spawn {
        param([Parameter(Mandatory)][string[]]$ArgList, [Parameter(Mandatory)][string]$Repo)
        if (($ArgList -contains 'sh-chk-code-k2') -or ($ArgList -contains 'sh-mrg-code-m2')) {
          return [pscustomobject]@{ code = 1; out = ''; err = 'transient spawn error' }
        }
        & $origMockSpawn -ArgList $ArgList -Repo $Repo
      }
      $mock.live.Clear()
      $null = Invoke-AdvanceAll -RepoPath $pipeRepo
      $sk2a = Read-TaskState -Path (Join-Path $pState 'code-k2.json')
      $sm2a = Read-TaskState -Path (Join-Path $pState 'code-m2.json')
      Assert-True ($sk2a.state -eq 'checking' -and $sk2a.pane_tries -eq 0) "failed check respawn must roll pane_tries back to 0, got $($sk2a.state)/$($sk2a.pane_tries)"
      Assert-True ($sm2a.state -eq 'merging' -and $sm2a.pane_tries -eq 0) "failed merge respawn must roll pane_tries back to 0, got $($sm2a.state)/$($sm2a.pane_tries)"
    } finally {
      Set-Item Function:\Invoke-Spawn -Value $origMockSpawn
    }
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sk2b = Read-TaskState -Path (Join-Path $pState 'code-k2.json')
    $sm2b = Read-TaskState -Path (Join-Path $pState 'code-m2.json')
    Assert-True ($sk2b.state -eq 'checking' -and $sk2b.pane_tries -eq 1) "check respawn after rollback should set pane_tries=1, got $($sk2b.state)/$($sk2b.pane_tries)"
    Assert-True ($sm2b.state -eq 'merging' -and $sm2b.pane_tries -eq 1) "merge respawn after rollback should set pane_tries=1, got $($sm2b.state)/$($sm2b.pane_tries)"
    $sk2b.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-k2.json') -State $sk2b
    $sm2b.state = 'dropped'; Write-TaskState -Path (Join-Path $pState 'code-m2.json') -State $sm2b

    # 12m. Rework -r2 capping, attempt-2 failure reason (gate: FAIL), and failed-task idle summary.
    $sfCap = New-TaskState -Name 'code-cap' -Role 'coder' -Size 'small' -State 'rework' -Files @('cap.ps1')
    $sfCap.attempts = @([pscustomobject]@{ tier = 'zen-deepseek'; result = 'failed'; class = 'check_failed'; at = '2026-12-06T00:00:00Z' })
    [IO.File]::WriteAllText((Join-Path $pTasks 'code-cap.md'), "# Meta role=coder size=small`n")
    New-Item -ItemType Directory -Force -Path (Join-Path $pState 'code-cap') | Out-Null
    [IO.File]::WriteAllText((Join-Path $pState 'code-cap/check.log'), ((1..120 | ForEach-Object { "line-$_" }) -join "`n") + "`n")
    New-ReworkTaskFile -Root $pipeRepo -State $sfCap
    $capText = ([IO.File]::ReadAllText((Join-Path $pTasks 'code-cap-r2.md'))).TrimEnd()
    Assert-True ($capText -match 'Failure class: check_failed' -and $capText -match 'line-120' -and $capText -match 'line-81' -and $capText -notmatch '(?m)^line-80$') '-r2 file must keep header and last 40 lines'
    Assert-True ($capText.EndsWith('(full log: .conductor/state/code-cap/check.log)')) '-r2 file must end with full-log line'

    $sfCap.attempt = 2
    Write-TaskState -Path (Join-Path $pState 'code-cap.json') -State $sfCap
    [IO.File]::WriteAllText((Join-Path $pState 'code-cap/check.log'), "gate: FAIL`ntest-gate: hit on cap.ps1:3`n")
    Remove-Item -LiteralPath (Join-Path $cfgDir 'claude-status.json') -Force -ErrorAction SilentlyContinue
    $jCap = Read-Json -Path (Join-Path $pState 'job.json')
    Set-Prop $jCap 'opus' 't1'
    Set-Prop $jCap 'summary_sent_at' $null
    Write-JsonAtomic -Path (Join-Path $pState 'job.json') -Object $jCap
    $mock.sends.Clear(); $mock.live.Clear()
    $null = Invoke-AdvanceAll -RepoPath $pipeRepo
    $failMsg = @($mock.sends | Where-Object { $_.target -eq 't1' -and $_.text -match 'code-cap failed after attempt 2' })
    Assert-True ($failMsg.Count -eq 1 -and $failMsg[0].text -match 'test-gate: hit on cap\.ps1:3') "attempt-2 gate failure must include hit: $($failMsg | ConvertTo-Json -Compress)"
    $jCap = Read-Json -Path (Join-Path $pState 'job.json')
    Set-Prop $jCap 'summary_sent_at' $null
    Write-JsonAtomic -Path (Join-Path $pState 'job.json') -Object $jCap
    $mock.sends.Clear()
    $rcCap = Invoke-AdvanceAll -RepoPath $pipeRepo
    $sumFail = @($mock.sends | Where-Object { $_.target -eq 't1' -and $_.text -match '; failed: code-cap(;|$)' })
    Assert-True ($rcCap -eq 3 -and $sumFail.Count -eq 1) "idle summary must name failed task, got: $($mock.sends | ConvertTo-Json -Compress)"

    # 12o. A results file written to the main .conductor/results (path shortened by the model) is still found.
    $rfRoot = Join-Path $tmp 'results-fallback'
    $rfState = New-TaskState -Name 'code-rf' -Role 'coder' -Size 'small' -State 'spawned' -Files @('x.txt')
    $rfWt = Join-Path $rfRoot '.conductor/wt/code-rf/.conductor/results/code-rf.md'
    $rfMain = Join-Path $rfRoot '.conductor/results/code-rf.md'
    Assert-True ((Get-WorkerResultsPath -Root $rfRoot -State $rfState -PaneName 'code-rf') -eq $rfWt) 'missing results should point at the worktree path'
    New-Item -ItemType Directory -Force -Path (Split-Path $rfMain) | Out-Null
    [IO.File]::WriteAllText($rfMain, "STATUS: done`n")
    Assert-True ((Get-WorkerResultsPath -Root $rfRoot -State $rfState -PaneName 'code-rf') -eq $rfMain) 'results in the main folder should be found'
    New-Item -ItemType Directory -Force -Path (Split-Path $rfWt) | Out-Null
    [IO.File]::WriteAllText($rfWt, "STATUS: done`n")
    Assert-True ((Get-WorkerResultsPath -Root $rfRoot -State $rfState -PaneName 'code-rf') -eq $rfWt) 'the worktree results file should win'

    # 12n. Get-UnreadInboxCount skips answered questions; Add-TaskAttempt caps outcomes.jsonl at 1,000 lines.
    $inqState = Join-Path $tmp 'inbox-q-state'
    New-Item -ItemType Directory -Force -Path (Join-Path $inqState 'code-ans'), (Join-Path $inqState 'code-unans') | Out-Null
    $qBase = [DateTime]::UtcNow.AddMinutes(-5)
    $qAnsLine = (ConvertTo-Json -InputObject ([pscustomobject]@{ at = $qBase.ToString('o'); task = 'code-ans'; kind = 'question'; text = 'q1'; sent = $true }) -Compress)
    $qUnansLine = (ConvertTo-Json -InputObject ([pscustomobject]@{ at = $qBase.ToString('o'); task = 'code-unans'; kind = 'question'; text = 'q2'; sent = $true }) -Compress)
    [IO.File]::WriteAllText((Join-Path $inqState 'inbox.jsonl'), "$qAnsLine`n$qUnansLine`n", (New-Object Text.UTF8Encoding $false))
    Write-JsonAtomic -Path (Join-Path $inqState 'code-ans/answer.json') -Object @{ answer = 'yes'; at = $qBase.AddSeconds(10).ToString('o') }
    Assert-True ((Get-UnreadInboxCount -StateDir $inqState) -eq 1) 'Get-UnreadInboxCount must skip answered question and count unanswered question'

    $seedLines = (1..1004 | ForEach-Object { "{`"idx`":$_}" }) -join "`n"
    [IO.File]::WriteAllText($script:OutcomesPath, "$seedLines`n", (New-Object Text.UTF8Encoding $false))
    $sCapOut = New-TaskState -Name 'code-outcap' -Role 'coder' -Size 'small'
    Add-TaskAttempt -State $sCapOut -RepoName 'repo' -Tier 'zen-deepseek' -Result 'merged' -Class $null -Now ([DateTime]::UtcNow)
    $trimmedLines = @([IO.File]::ReadAllLines($script:OutcomesPath))
    Assert-True ($trimmedLines.Count -eq 1000) "outcomes.jsonl must be trimmed to 1000 lines, got $($trimmedLines.Count)"

    'selftest ok'
  } finally {
    $env:HC_TERMINAL_ID = $prevHc
    $env:CONDUCTOR_CONFIG_DIR = $prevCfg
    $script:OutcomesPath = $prevOutcomesPath
    if (Test-Path -LiteralPath $tmp) {
      Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}

if ($SelfTest) {
  $ErrorActionPreference = 'Stop'
  Invoke-AdvanceSelfTest
} elseif ($All) {
  $ErrorActionPreference = 'Stop'
  $code = Invoke-AdvanceAll -RepoPath $Repo -GapSec $Gap
  exit $code
} elseif ($Clock) {
  $ErrorActionPreference = 'Stop'
  Invoke-Clock -RepoPath $Repo
} elseif ($Retry) {
  $ErrorActionPreference = 'Stop'
  Invoke-Retry -Name $Retry -RepoPath $Repo
} elseif ($Drop) {
  $ErrorActionPreference = 'Stop'
  Invoke-Drop -Name $Drop -RepoPath $Repo
} elseif ($Plan) {
  $ErrorActionPreference = 'Stop'
  Invoke-Plan -RepoPath $Repo -AddMode:$Add
} elseif ($Resume) {
  $ErrorActionPreference = 'Stop'
  Invoke-Resume -RepoPath $Repo
} elseif ($Add) {
  throw '-Add requires -Plan.'
}
