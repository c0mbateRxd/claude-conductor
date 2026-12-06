# advance.ps1 - task state schema-1 reader/writer, -Plan, -Resume, and -SelfTest.
# Dot-source to load Read-TaskState, Write-TaskState, New-TaskState, and Start-Clock.
param(
  [switch]$Plan,
  [switch]$Add,
  [switch]$Resume,
  [string]$Repo,
  [switch]$SelfTest
)

. (Join-Path $PSScriptRoot 'platform.ps1')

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
  $normalized = Format-TaskStateArrays $State
  Write-JsonAtomic -Path $Path -Object $normalized
}

function Start-Clock {
  param([string]$Repo)
  # STUB: starting the clock (sh-pipeline) is implemented in Slice 5.
  return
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
  $r = Invoke-Native -Exe 'git' -Args @('symbolic-ref', '--short', 'HEAD') -Cwd $RepoRoot
  if ($r.code -eq 0 -and -not [string]::IsNullOrWhiteSpace($r.out)) { return $r.out.Trim() }
  $r2 = Invoke-Native -Exe 'git' -Args @('rev-parse', '--abbrev-ref', 'HEAD') -Cwd $RepoRoot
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
  if ($name -notmatch '^[a-z0-9][a-z0-9_-]*$') {
    $errors.Add("${name}: invalid task name (use lowercase letters, digits, '-' or '_')")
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
      schema  = 1
      opus    = $env:HC_TERMINAL_ID
      branch  = $branch
      tag     = $null
      started = $now
    }
    Write-JsonAtomic -Path $jobPath -Object $job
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

function Invoke-AdvanceSelfTest {
  function Assert-True($cond, [string]$msg) { if (-not $cond) { throw "Assertion failed: $msg" } }
  $tmp = Join-Path ([IO.Path]::GetTempPath()) "conductor-advance-$([guid]::NewGuid().ToString('N'))"
  $prevHc = $env:HC_TERMINAL_ID
  try {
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
    $cycErr = $null
    try { Invoke-Plan -RepoPath $cycRepo } catch { $cycErr = $_.Exception.Message }
    Assert-True ($null -ne $cycErr -and $cycErr -match 'cycle' -and $cycErr -match 'exceeds 22' -and $cycErr -match 'missing-task') "cycle/validation error incomplete: $cycErr"
    Assert-True (-not (Test-Path -LiteralPath $cycState)) 'cycle rejection must write nothing'

    # 5. Round-trip the 4 example states and verify 1-item arrays stay arrays.
    $rtDir = Join-Path $tmp 'roundtrip'
    New-Item -ItemType Directory -Force -Path $rtDir | Out-Null

    # 5a. Plain todo (with 1-item files and 1-item depends_on).
    $sTodo = New-TaskState -Name 'code-plain' -Role 'coder' -Size 'small' -DependsOn @('code-db') -Files @('one.ps1')
    $pTodo = Join-Path $rtDir 'todo.json'
    Write-TaskState -Path $pTodo -State $sTodo
    $rTodo = Read-TaskState -Path $pTodo
    Assert-True ($rTodo.state -eq 'todo' -and $rTodo.depends_on -is [array] -and $rTodo.depends_on.Count -eq 1 -and $rTodo.files -is [array] -and $rTodo.files.Count -eq 1) 'roundtrip todo failed'

    # 5b. Reviewed with review{} and approved_tip.
    $sRev = New-TaskState -Name 'code-rev' -Role 'coder' -Size 'standard' -Files @('rev.ps1') -State 'reviewed'
    $sRev.approved_tip = 'deadbeef1234'
    $sRev.review = [pscustomobject]@{ name = 'rev-code-rev'; tier = 'agy-high'; base_tip = 'deadbeef1234'; tries = 0; verdict = 'pass' }
    $pRev = Join-Path $rtDir 'reviewed.json'
    Write-TaskState -Path $pRev -State $sRev
    $rRev = Read-TaskState -Path $pRev
    Assert-True ($rRev.state -eq 'reviewed' -and $rRev.approved_tip -eq 'deadbeef1234' -and $rRev.review.name -eq 'rev-code-rev' -and $rRev.review.verdict -eq 'pass') 'roundtrip reviewed failed'

    # 5c. Queued{user-edits, files:["a.txt"]}.
    $sQueued = New-TaskState -Name 'code-q' -Role 'coder' -Size 'small' -State 'queued'
    $sQueued.queued = [pscustomobject]@{ reason = 'user-edits'; files = @('a.txt') }
    $pQueued = Join-Path $rtDir 'queued.json'
    Write-TaskState -Path $pQueued -State $sQueued
    $rQueued = Read-TaskState -Path $pQueued
    Assert-True ($rQueued.state -eq 'queued' -and $rQueued.queued.reason -eq 'user-edits' -and $rQueued.queued.files -is [array] -and $rQueued.queued.files.Count -eq 1 -and $rQueued.queued.files[0] -eq 'a.txt') 'roundtrip queued 1-item array failed'

    # 5d. Rework with attempts[1 item].
    $sRework = New-TaskState -Name 'code-rw' -Role 'coder' -Size 'standard' -State 'rework'
    $sRework.attempts = @([pscustomobject]@{ tier = 'agy-medium'; result = 'failed'; class = 'check_failed'; at = '2026-12-06T00:00:00Z' })
    $pRework = Join-Path $rtDir 'rework.json'
    Write-TaskState -Path $pRework -State $sRework
    $rRework = Read-TaskState -Path $pRework
    Assert-True ($rRework.state -eq 'rework' -and $rRework.attempts -is [array] -and $rRework.attempts.Count -eq 1 -and $rRework.attempts[0].class -eq 'check_failed') 'roundtrip rework 1-item attempts failed'

    # 5e. Schema check on Write-TaskState.
    $badState = [pscustomobject]@{ schema = 2; name = 'x'; state = 'todo' }
    $badRejected = $false
    try { Write-TaskState -Path (Join-Path $rtDir 'bad.json') -State $badState } catch { $badRejected = $true }
    Assert-True $badRejected 'Write-TaskState must reject schema != 1'

    'selftest ok'
  } finally {
    $env:HC_TERMINAL_ID = $prevHc
    if (Test-Path -LiteralPath $tmp) {
      Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}

if ($SelfTest) {
  $ErrorActionPreference = 'Stop'
  Invoke-AdvanceSelfTest
} elseif ($Plan) {
  $ErrorActionPreference = 'Stop'
  Invoke-Plan -RepoPath $Repo -AddMode:$Add
} elseif ($Resume) {
  $ErrorActionPreference = 'Stop'
  Invoke-Resume -RepoPath $Repo
} elseif ($Add) {
  throw '-Add requires -Plan.'
}
