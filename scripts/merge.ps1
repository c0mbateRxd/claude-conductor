# merge.ps1 -Name <task> [-Drop]         accept (via _integration) or reject a task worktree
# merge.ps1 -Rollback <task>              revert one merged task commit
# merge.ps1 -Rollback -Job [-Confirm]     preview or reset the user's branch to the job start tag
# merge.ps1 -SelfTest                     verify merge flows in a temporary git repository
# Runs on Windows PowerShell 5.1 and PowerShell 7 (Windows and Linux).
param(
  [Parameter(Position = 0)][string]$Name,
  [switch]$Drop,
  [switch]$Rollback,
  [switch]$Job,
  [switch]$Confirm,
  [switch]$SelfTest
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'platform.ps1')

function Test-IsWindowsHost {
  $PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows
}

function Get-GitIdArgs([string]$Cwd) {
  $uName = Invoke-Native -Exe 'git' -Args @('config', 'user.name') -Cwd $Cwd
  $uEmail = Invoke-Native -Exe 'git' -Args @('config', 'user.email') -Cwd $Cwd
  $id = @()
  if ($uName.code -ne 0 -or [string]::IsNullOrWhiteSpace($uName.out)) { $id += @('-c', 'user.name=conductor') }
  if ($uEmail.code -ne 0 -or [string]::IsNullOrWhiteSpace($uEmail.out)) { $id += @('-c', 'user.email=conductor@localhost') }
  return ,$id
}

function Remove-DepLinks([string]$Dir) {
  if (-not (Test-Path -LiteralPath $Dir)) { return }
  Get-ChildItem -LiteralPath $Dir -Force -ErrorAction SilentlyContinue |
    Where-Object { ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $_.Name -in @('node_modules', '.venv', 'venv') } |  # only the links spawn.ps1 makes; a repo's own symlinks stay
    ForEach-Object { Remove-DirLink -Path $_.FullName }
}

function Add-DepLinks([string]$Top, [string]$Dir) {
  foreach ($d in 'node_modules', '.venv', 'venv') {
    $src = Join-Path $Top $d
    $dst = Join-Path $Dir $d
    if ((Test-Path -LiteralPath $src -PathType Container) -and -not (Test-Path -LiteralPath $dst)) {
      New-DirLink -Path $dst -Target $src
    }
  }
}

function Close-TaskPanes([string[]]$PaneNames) {
  $hcCmd = Get-Command 'hc' -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $hcCmd) { return }
  foreach ($n in ($PaneNames | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)) {
    if ($hcCmd.CommandType -eq 'Application') {
      [void](Invoke-Native -Exe 'hc' -Args @('kill', $n))
      [void](Invoke-Native -Exe 'hc' -Args @('rm', $n))
    } else {
      $prev = $ErrorActionPreference
      try { $ErrorActionPreference = 'Continue'; & hc kill $n 2>&1 | Out-Null; & hc rm $n 2>&1 | Out-Null } catch {} finally { $ErrorActionPreference = $prev }
    }
  }
}

function Remove-TaskWorktree([string]$Top, [string]$Wt, [string]$Branch) {
  if (Test-Path -LiteralPath $Wt) {
    Remove-DepLinks $Wt
    # Windows can hold a directory handle briefly after a pane exits.
    for ($i = 0; $i -lt 10 -and (Test-Path -LiteralPath $Wt); $i++) {
      [void](Invoke-Native -Exe 'git' -Args @('worktree', 'remove', '--force', $Wt) -Cwd $Top)
      if (Test-Path -LiteralPath $Wt) { Start-Sleep -Seconds 1 }
    }
    if (Test-Path -LiteralPath $Wt) {
      Remove-Item -LiteralPath $Wt -Recurse -Force -ErrorAction SilentlyContinue
      [void](Invoke-Native -Exe 'git' -Args @('worktree', 'prune') -Cwd $Top)
    }
  }
  [void](Invoke-Native -Exe 'git' -Args @('branch', '-D', $Branch, '-q') -Cwd $Top)
  return (-not (Test-Path -LiteralPath $Wt))
}

function Test-GitWorktree([string]$Dir) {
  if (-not (Test-Path -LiteralPath (Join-Path $Dir '.git') -PathType Leaf)) { return $false }
  $r = Invoke-Native -Exe 'git' -Args @('rev-parse', '--git-dir') -Cwd $Dir
  return ($r.code -eq 0 -and $r.out.Trim() -match '[/\\]worktrees[/\\]')
}

function Reset-IntegrationWt([string]$IntWt) {
  if (-not (Test-GitWorktree $IntWt)) { return }
  Remove-DepLinks $IntWt
  [void](Invoke-Native -Exe 'git' -Args @('merge', '--abort') -Cwd $IntWt)
  [void](Invoke-Native -Exe 'git' -Args @('reset', '--hard', '-q') -Cwd $IntWt)
  [void](Invoke-Native -Exe 'git' -Args @('clean', '-fd', '-q') -Cwd $IntWt)
}

function Get-MdSectionFirstLine([string]$Path, [string]$Heading) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
  $inSection = $false
  $pattern = "^#+\s+$([regex]::Escape($Heading))\s*$"
  foreach ($line in [IO.File]::ReadAllLines($Path)) {
    if ($inSection) {
      if ($line -match '^#+\s') { break }
      $t = $line.Trim()
      if ($t -ne '') { return $t }
    } elseif ($line -match $pattern) {
      $inSection = $true
    }
  }
  return $null
}

function Find-TaskFile([string]$CondDir, [string]$Base, [string]$RawName, [string]$Wt) {
  $candidates = @(
    (Join-Path $CondDir (Join-Path 'tasks' "$Base.md")),
    (Join-Path $CondDir (Join-Path 'tasks' "$RawName.md")),
    (Join-Path $Wt (Join-Path '.conductor' (Join-Path 'tasks' "$Base.md"))),
    (Join-Path $Wt (Join-Path '.conductor' (Join-Path 'tasks' "$RawName.md")))
  )
  foreach ($p in $candidates) {
    if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) { return $p }
  }
  return $null
}

function Get-CheckCommand([string]$CondDir, [string]$TaskFile, [string]$IntWt) {
  foreach ($proj in @((Join-Path $CondDir 'project.md'), (Join-Path $IntWt (Join-Path '.conductor' 'project.md')))) {
    if (Test-Path -LiteralPath $proj -PathType Leaf) {
      foreach ($line in [IO.File]::ReadAllLines($proj)) {
        if ($line -match '^\s*check:\s*(.+)$') {
          $c = $Matches[1].Trim()
          if ($c -ne '') { return $c }
        }
      }
    }
  }
  if ($TaskFile) { return (Get-MdSectionFirstLine -Path $TaskFile -Heading 'Check') }
  return $null
}

function Invoke-CheckCommand([string]$Command, [string]$Cwd) {
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Command))
  $exe = Get-PwshExe
  $cmdArgs = if (Test-IsWindowsHost) {
    @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $enc)
  } else {
    @('-NoLogo', '-NoProfile', '-EncodedCommand', $enc)
  }
  Invoke-Native -Exe $exe -Args $cmdArgs -Cwd $Cwd -TimeoutSec 1200
}

function Write-MergeResult([string]$Path, [string]$Result, $Sha, [string[]]$Files) {
  $obj = [ordered]@{
    result = $Result
    sha    = $Sha
    files  = @($Files)
    at     = [datetime]::UtcNow.ToString('o')
  }
  Write-JsonAtomic -Path $Path -Object $obj
}

function Parse-UserEdits([string]$Out, [string]$Err) {
  $combined = @($Err, $Out) -join "`n"
  if ($combined -notmatch 'would be overwritten|not uptodate|uncommitted changes|your index|not concluded|unmerged files') {
    return $null
  }
  $files = @()
  foreach ($stream in @($Err, $Out)) {
    if ([string]::IsNullOrEmpty($stream)) { continue }
    $collecting = $false
    foreach ($line in ($stream -split "\r?\n")) {
      if ($line -match 'would be overwritten') {
        $collecting = $true
        continue
      }
      if ($collecting) {
        if ($line -match "^\t(.+)$") {
          $f = $Matches[1].Trim()
          if ($f -ne '' -and $files -notcontains $f) { $files += $f }
        } elseif ($line -match '^(Please |Aborting|error:|fatal:)') {
          $collecting = $false
        }
      }
    }
    if ($files.Count -gt 0) { break }
  }
  if ($files.Count -eq 0 -and $combined -match "Entry '([^']+)' not uptodate") {
    $files += $Matches[1]
  }
  return ,$files
}

function Get-RepoBranch([string]$Top) {
  $r = Invoke-Native -Exe 'git' -Args @('symbolic-ref', '--short', 'HEAD') -Cwd $Top
  if ($r.code -ne 0 -or [string]::IsNullOrWhiteSpace($r.out)) { return $null }
  return $r.out.Trim()
}

function Ensure-JobTag([string]$Top, [string]$JobPath, $JobObj, [string]$TargetBranch) {
  if ($null -eq $JobObj) { return $null }
  $existing = if ($JobObj.PSObject.Properties['tag']) { [string]$JobObj.tag } else { '' }
  if (-not [string]::IsNullOrWhiteSpace($existing)) { return $existing }

  $rawJob = if ($JobObj.PSObject.Properties['job'] -and -not [string]::IsNullOrWhiteSpace([string]$JobObj.job)) {
    [string]$JobObj.job
  } else {
    Split-Path -Leaf $Top
  }
  $jobSlug = ($rawJob -replace '[^a-zA-Z0-9._-]+', '-').Trim('-')
  if ([string]::IsNullOrWhiteSpace($jobSlug)) { $jobSlug = 'job' }

  $tagName = "conductor/start-$jobSlug-$((Get-Date).ToString('yyyyMMddHHmm'))"
  $chk = Invoke-Native -Exe 'git' -Args @('rev-parse', '--verify', '-q', "refs/tags/$tagName") -Cwd $Top
  if ($chk.code -eq 0) {
    $tagName = "$tagName-$((Get-Date).ToString('ss'))"
  }

  $tagRes = Invoke-Native -Exe 'git' -Args @('tag', $tagName, "refs/heads/$TargetBranch") -Cwd $Top
  if ($tagRes.code -ne 0) { throw "Failed to create job tag ${tagName}: $($tagRes.err)" }

  $JobObj | Add-Member -NotePropertyName 'tag' -NotePropertyValue $tagName -Force
  Write-JsonAtomic -Path $JobPath -Object $JobObj
  return $tagName
}

function Invoke-TaskRollback([string]$Top, [string]$CondDir, [string]$StateDir, [string]$RawName) {
  $base = $RawName -replace '-r\d+$', ''
  $lockPath = Join-Path $StateDir 'merge.lock'
  $lock = Open-FileLock -Path $lockPath
  if ($null -eq $lock) {
    return @{ code = 1; msg = "busy rolling back $base (merge.lock held)" }
  }
  try {
    $sha = $null
    $taskState = Read-Json -Path (Join-Path $StateDir "$base.json")
    if ($null -ne $taskState -and $taskState.PSObject.Properties['merged_sha'] -and -not [string]::IsNullOrWhiteSpace([string]$taskState.merged_sha)) {
      $sha = [string]$taskState.merged_sha
    }
    $mergeRec = $null
    if (-not $sha) {
      $mergeRec = Read-Json -Path (Join-Path $StateDir (Join-Path $base 'merge.json'))
      if ($null -ne $mergeRec -and $mergeRec.result -eq 'merged' -and -not [string]::IsNullOrWhiteSpace([string]$mergeRec.sha)) {
        $sha = [string]$mergeRec.sha
      }
    }
    if (-not $sha -and $null -eq $taskState -and $null -eq $mergeRec) {
      $esc = [regex]::Escape($base)
      $logRes = Invoke-Native -Exe 'git' -Args @('log', '--extended-regexp', "--grep=^${esc}:", '--format=%H%x09%s') -Cwd $Top
      if ($logRes.code -eq 0 -and -not [string]::IsNullOrWhiteSpace($logRes.out)) {
        foreach ($line in ($logRes.out -split "\r?\n")) {
          if ($line -match '^([0-9a-fA-F]+)\t(.*)$') {
            if ($Matches[2].StartsWith("$base`:")) {
              $sha = $Matches[1]
              break
            }
          }
        }
      }
    }
    if (-not $sha) {
      return @{ code = 1; msg = "Nothing to rollback for $base (no merged SHA found)" }
    }

    $rh = Invoke-Native -Exe 'git' -Args @('rev-parse', '--git-path', 'REVERT_HEAD') -Cwd $Top
    $rhPath = if ($rh.code -eq 0 -and -not [string]::IsNullOrWhiteSpace($rh.out)) {
      $p = $rh.out.Trim()
      if ([IO.Path]::IsPathRooted($p)) { $p } else { Join-Path $Top $p }
    } else { $null }
    if ($rhPath -and (Test-Path -LiteralPath $rhPath)) {
      return @{ code = 1; msg = "Rollback failed for ${base}: revert already in progress" }
    }

    $parentsRes = Invoke-Native -Exe 'git' -Args @('rev-list', '--parents', '-n', '1', $sha) -Cwd $Top
    if ($parentsRes.code -ne 0) {
      return @{ code = 1; msg = "Rollback failed for ${base}: commit $sha not found" }
    }
    $parents = @($parentsRes.out.Trim() -split '\s+')
    $revArgs = (Get-GitIdArgs $Top) + @('revert', '--no-edit')
    if ($parents.Count -gt 2) { $revArgs += @('-m', '1') }
    $revArgs += $sha

    $rev = Invoke-Native -Exe 'git' -Args $revArgs -Cwd $Top
    if ($rev.code -ne 0) {
      if ($rhPath -and (Test-Path -LiteralPath $rhPath)) {
        [void](Invoke-Native -Exe 'git' -Args @('revert', '--abort') -Cwd $Top)
      }
      $rawErr = if ([string]::IsNullOrWhiteSpace($rev.err)) { $rev.out } else { $rev.err }
      $msg = ($rawErr -replace '\r?\n', ' ').Trim()
      return @{ code = 1; msg = "Rollback failed for $base ($($sha.Substring(0, [math]::Min(7, $sha.Length)))): $msg" }
    }

    $newSha = (Invoke-Native -Exe 'git' -Args @('rev-parse', '--short', 'HEAD') -Cwd $Top).out.Trim()
    return @{ code = 0; msg = "rolled back $base (reverted $($sha.Substring(0, [math]::Min(7, $sha.Length))) as $newSha)" }
  } finally {
    if ($lock) { $lock.Dispose() }
  }
}

function Invoke-JobRollback([string]$Top, [string]$StateDir, [bool]$DoConfirm) {
  $jobPath = Join-Path $StateDir 'job.json'
  $jobObj = Read-Json -Path $jobPath
  $tag = if ($null -ne $jobObj) {
    if ($jobObj.PSObject.Properties['tag'] -and -not [string]::IsNullOrWhiteSpace([string]$jobObj.tag)) {
      [string]$jobObj.tag
    } else { $null }
  } else {
    $tRes = Invoke-Native -Exe 'git' -Args @('tag', '--list', 'conductor/start-*', '--sort=-creatordate') -Cwd $Top
    if ($tRes.code -eq 0 -and -not [string]::IsNullOrWhiteSpace($tRes.out)) {
      ($tRes.out -split "\r?\n" | Where-Object { $_.Trim() -ne '' } | Select-Object -First 1).Trim()
    } else { $null }
  }
  if (-not $tag) {
    return @{ code = 1; msg = 'No job start tag found in job.json or git tags' }
  }
  $tagShaRes = Invoke-Native -Exe 'git' -Args @('rev-parse', '--verify', '-q', "refs/tags/$tag") -Cwd $Top
  if ($tagShaRes.code -ne 0) {
    return @{ code = 1; msg = "Job start tag not found: $tag" }
  }
  $tagSha = $tagShaRes.out.Trim()
  $shortTag = $tagSha.Substring(0, [math]::Min(7, $tagSha.Length))

  $headBranch = Get-RepoBranch $Top
  $targetBranch = if ($null -ne $jobObj -and $jobObj.PSObject.Properties['branch'] -and -not [string]::IsNullOrWhiteSpace([string]$jobObj.branch)) {
    [string]$jobObj.branch
  } else {
    $headBranch
  }
  if (-not $targetBranch -or $headBranch -ne $targetBranch) {
    return @{ code = 1; msg = "Cannot rollback job: main repo is on '$headBranch', expected '$targetBranch'" }
  }

  $logRes = Invoke-Native -Exe 'git' -Args @('log', '--oneline', "refs/tags/$tag..refs/heads/$targetBranch") -Cwd $Top
  $commits = @()
  if ($logRes.code -eq 0 -and -not [string]::IsNullOrWhiteSpace($logRes.out)) {
    $commits = @($logRes.out -split "\r?\n" | Where-Object { $_.Trim() -ne '' })
  }

  if (-not $DoConfirm) {
    $list = if ($commits.Count -eq 0) { '0 commits' } else { "$($commits.Count) commit(s): $($commits -join '; ')" }
    return @{ code = 0; msg = "Would reset $targetBranch to $tag ($shortTag) [$list]. Re-run with -Confirm to act." }
  }

  $lockPath = Join-Path $StateDir 'merge.lock'
  $lock = Open-FileLock -Path $lockPath
  if ($null -eq $lock) {
    return @{ code = 1; msg = 'busy rolling back job (merge.lock held)' }
  }
  try {
    $st = Invoke-Native -Exe 'git' -Args @('status', '--porcelain') -Cwd $Top
    if ($st.code -ne 0 -or -not [string]::IsNullOrWhiteSpace($st.out)) {
      return @{ code = 1; msg = 'Main working tree has uncommitted changes; commit or stash before -Rollback -Job -Confirm' }
    }
    $rst = Invoke-Native -Exe 'git' -Args @('reset', '--hard', "refs/tags/$tag") -Cwd $Top
    if ($rst.code -ne 0) {
      return @{ code = 1; msg = "Job rollback failed: $(($rst.err -replace '\r?\n', ' ').Trim())" }
    }
    return @{ code = 0; msg = "rolled back job to $tag ($shortTag) on $targetBranch" }
  } finally {
    if ($lock) { $lock.Dispose() }
  }
}

function Invoke-MergeOrDrop([string]$Top, [string]$RawName, [bool]$DoDrop) {
  $base = $RawName -replace '-r\d+$', ''
  $condDir = Join-Path $Top '.conductor'
  $stateDir = Join-Path $condDir 'state'
  $taskStatePath = Join-Path $stateDir "$base.json"
  $mergeJsonPath = Join-Path $stateDir (Join-Path $base 'merge.json')
  $lockPath = Join-Path $stateDir 'merge.lock'
  $jobPath = Join-Path $stateDir 'job.json'
  $wt = Join-Path $condDir (Join-Path 'wt' $base)
  $intWt = Join-Path $condDir (Join-Path 'wt' '_integration')
  $branch = "conductor/$base"

  if ($DoDrop) {
    $branchExists = ((Invoke-Native -Exe 'git' -Args @('rev-parse', '--verify', '-q', "refs/heads/$branch") -Cwd $Top).code -eq 0)
    if (-not (Test-Path -LiteralPath $wt) -and -not $branchExists) {
      return @{ code = 1; msg = "No worktree for $base at $wt" }
    }
    try { Remove-DepLinks $wt } catch {
      return @{ code = 1; msg = "Could not remove dependency links in ${wt}: $($_.Exception.Message). Nothing changed." }
    }
    Close-TaskPanes @($RawName, $base, "$base-r2", "sh-chk-$base", "rev-$base", "sh-mrg-$base")
    $gone = Remove-TaskWorktree $Top $wt $branch
    $msg = if ($gone) { "dropped $base" } else { "dropped $base; worktree folder still busy, delete .conductor/wt/$base later" }
    return @{ code = 0; msg = $msg }
  }

  $taskState = Read-Json -Path $taskStatePath
  $isV2 = ($null -ne $taskState)
  if ($isV2 -and $taskState.PSObject.Properties['branch'] -and -not [string]::IsNullOrWhiteSpace([string]$taskState.branch)) {
    $branch = [string]$taskState.branch
  }

  $lock = Open-FileLock -Path $lockPath
  if ($null -eq $lock) {
    Write-MergeResult -Path $mergeJsonPath -Result 'busy' -Sha $null -Files @()
    return @{ code = 1; msg = "busy merging $base (merge.lock held)" }
  }

  try {
    $branchRefRes = Invoke-Native -Exe 'git' -Args @('rev-parse', '--verify', '-q', "refs/heads/$branch") -Cwd $Top

    if (-not $isV2) {
      if (-not (Test-Path -LiteralPath $wt) -and $branchRefRes.code -ne 0) {
        return @{ code = 1; msg = "No worktree for $base at $wt" }
      }
      if (Test-Path -LiteralPath $wt) {
        if (-not (Test-GitWorktree $wt)) { return @{ code = 1; msg = "Invalid worktree for $base at $wt" } }
        if ((Get-RepoBranch $wt) -ne $branch) { return @{ code = 1; msg = "Worktree $wt is not on branch $branch" } }
        try { Remove-DepLinks $wt } catch {
          return @{ code = 1; msg = "Could not remove dependency links in ${wt}: $($_.Exception.Message). Nothing changed." }
        }
        $wtStatus = Invoke-Native -Exe 'git' -Args @('status', '--porcelain') -Cwd $wt
        if ($wtStatus.code -ne 0) { return @{ code = 1; msg = "git status failed in $wt" } }
        if (-not [string]::IsNullOrWhiteSpace($wtStatus.out)) {
          $addRes = Invoke-Native -Exe 'git' -Args @('add', '-A') -Cwd $wt
          if ($addRes.code -ne 0) { return @{ code = 1; msg = "git add failed in $wt" } }
          $idArgs = Get-GitIdArgs $wt
          $cmtRes = Invoke-Native -Exe 'git' -Args ($idArgs + @('commit', '-q', '-m', "$base (conductor worker)")) -Cwd $wt
          if ($cmtRes.code -ne 0) { return @{ code = 1; msg = "Commit failed in $wt" } }
        }
      }
      $branchRefRes = Invoke-Native -Exe 'git' -Args @('rev-parse', '--verify', '-q', "refs/heads/$branch") -Cwd $Top
      if ($branchRefRes.code -ne 0) { return @{ code = 1; msg = "Branch not found: $branch" } }
      $branchTip = $branchRefRes.out.Trim()
      $approvedTip = $branchTip
    } else {
      $taskSt = if ($taskState.PSObject.Properties['state']) { [string]$taskState.state } else { '' }
      if (-not [string]::IsNullOrWhiteSpace($taskSt) -and $taskSt -notin @('merging', 'reviewed', 'queued')) {
        return @{ code = 1; msg = "Task $base is in state '$taskSt', not approved for merge" }
      }
      $branchTip = if ($branchRefRes.code -eq 0) { $branchRefRes.out.Trim() } else { '' }
      $approvedTip = if ($taskState.PSObject.Properties['approved_tip']) { [string]$taskState.approved_tip } else { '' }
      if ([string]::IsNullOrWhiteSpace($approvedTip) -or $branchTip -ne $approvedTip) {
        Write-MergeResult -Path $mergeJsonPath -Result 'tip_moved' -Sha $null -Files @()
        return @{ code = 1; msg = "tip_moved for $base (branch tip does not match approved_tip)" }
      }
    }

    $jobObj = Read-Json -Path $jobPath
    $headBranch = Get-RepoBranch $Top
    $targetBranch = if ($null -ne $jobObj -and $jobObj.PSObject.Properties['branch'] -and -not [string]::IsNullOrWhiteSpace([string]$jobObj.branch)) {
      [string]$jobObj.branch
    } else {
      $headBranch
    }
    if (-not $targetBranch) {
      return @{ code = 1; msg = 'Main repo is in detached HEAD; cannot merge' }
    }
    if ($headBranch -ne $targetBranch) {
      Write-MergeResult -Path $mergeJsonPath -Result 'branch_moved' -Sha $null -Files @()
      return @{ code = 1; msg = "branch_moved for $base (main repo is on '$headBranch', expected '$targetBranch')" }
    }

    $countRes = Invoke-Native -Exe 'git' -Args @('rev-list', '--count', "refs/heads/$targetBranch..$approvedTip") -Cwd $Top
    if ($countRes.code -ne 0) { throw "git rev-list failed: $($countRes.err)" }
    if ([int]$countRes.out.Trim() -eq 0) {
      Write-MergeResult -Path $mergeJsonPath -Result 'merged' -Sha $null -Files @()
      Close-TaskPanes @($RawName, $base, "$base-r2", "sh-chk-$base", "rev-$base")
      $gone = Remove-TaskWorktree $Top $wt $branch
      $msg = "no changes in $base (nothing merged)"
      if (-not $gone) { $msg += "; worktree folder still busy, delete .conductor/wt/$base later" }
      return @{ code = 0; msg = $msg }
    }

    if ((Test-Path -LiteralPath $intWt) -and -not (Test-GitWorktree $intWt)) {
      try { Remove-DepLinks $intWt } catch {
        throw "Could not remove dependency links in broken ${intWt}: $($_.Exception.Message)"
      }
      Remove-Item -LiteralPath $intWt -Recurse -Force
    }
    if (-not (Test-Path -LiteralPath $intWt)) {
      [void](Invoke-Native -Exe 'git' -Args @('worktree', 'prune') -Cwd $Top)
      $wtAdd = Invoke-Native -Exe 'git' -Args @('worktree', 'add', '--detach', '-q', $intWt, "refs/heads/$targetBranch") -Cwd $Top
      if ($wtAdd.code -ne 0) { throw "Failed to create _integration worktree: $($wtAdd.err)" }
    }

    Reset-IntegrationWt $intWt
    $coRes = Invoke-Native -Exe 'git' -Args @('checkout', '-B', '_int', '-q', "refs/heads/$targetBranch") -Cwd $intWt
    if ($coRes.code -ne 0) { throw "git checkout -B _int failed: $($coRes.err)" }
    Add-DepLinks $Top $intWt

    $sqRes = Invoke-Native -Exe 'git' -Args @('merge', '--squash', $approvedTip) -Cwd $intWt
    if ($sqRes.code -ne 0) {
      Reset-IntegrationWt $intWt
      Write-MergeResult -Path $mergeJsonPath -Result 'conflict' -Sha $null -Files @()
      return @{ code = 1; msg = "CONFLICT merging $base into $targetBranch" }
    }

    $taskFile = Find-TaskFile $condDir $base $RawName $wt
    $checkCmd = Get-CheckCommand $condDir $taskFile $intWt
    if (-not [string]::IsNullOrWhiteSpace($checkCmd)) {
      $chkRes = Invoke-CheckCommand $checkCmd $intWt
      if ($chkRes.code -ne 0) {
        Reset-IntegrationWt $intWt
        Write-MergeResult -Path $mergeJsonPath -Result 'check_failed' -Sha $null -Files @()
        return @{ code = 1; msg = "check_failed for $base (exit $($chkRes.code))" }
      }
    }

    if ((Get-RepoBranch $Top) -ne $targetBranch) {
      Reset-IntegrationWt $intWt
      Write-MergeResult -Path $mergeJsonPath -Result 'branch_moved' -Sha $null -Files @()
      return @{ code = 1; msg = "branch_moved for $base (main repo moved off '$targetBranch')" }
    }

    $hasStaged = ((Invoke-Native -Exe 'git' -Args @('diff', '--cached', '--quiet') -Cwd $intWt).code -ne 0)
    $mergedSha = $null
    if ($hasStaged) {
      if ($jobObj) {
        [void](Ensure-JobTag $Top $jobPath $jobObj $targetBranch)
      }
      $goalLine = if ($taskFile) { Get-MdSectionFirstLine -Path $taskFile -Heading 'Goal' } else { $null }
      if ([string]::IsNullOrWhiteSpace($goalLine)) { $goalLine = 'merge' }
      $subject = "${base}: $goalLine"
      $cmtArgs = @('commit', '-q')
      if ($subject.Length -le 72) {
        $cmtArgs += @('-m', $subject)
      } else {
        $sp = $subject.Substring(0, 70).LastIndexOf(' ')
        $prefix = if ($sp -gt ($base.Length + 1)) { $subject.Substring(0, $sp).TrimEnd() } else { $subject.Substring(0, 69) }
        $cmtArgs += @('-m', ($prefix + '...'), '-m', $goalLine)
      }
      $idArgs = Get-GitIdArgs $intWt
      $cmt = Invoke-Native -Exe 'git' -Args ($idArgs + $cmtArgs) -Cwd $intWt
      if ($cmt.code -ne 0) {
        Reset-IntegrationWt $intWt
        throw "git commit in _integration failed: $($cmt.err)"
      }

      Remove-DepLinks $intWt
      $ff = Invoke-Native -Exe 'git' -Args @('merge', '--ff-only', 'refs/heads/_int') -Cwd $Top
      if ($ff.code -ne 0) {
        Reset-IntegrationWt $intWt
        $editFiles = Parse-UserEdits $ff.out $ff.err
        if ($null -ne $editFiles) {
          Write-MergeResult -Path $mergeJsonPath -Result 'user-edits' -Sha $null -Files $editFiles
          $listText = if ($editFiles.Count -gt 0) { $editFiles -join ', ' } else { 'unknown files' }
          return @{ code = 1; msg = "user-edits blocking $base ($listText)" }
        }
        Write-MergeResult -Path $mergeJsonPath -Result 'branch_moved' -Sha $null -Files @()
        return @{ code = 1; msg = "branch_moved for $base ($targetBranch moved before fast-forward)" }
      }
      $mergedSha = (Invoke-Native -Exe 'git' -Args @('rev-parse', 'HEAD') -Cwd $Top).out.Trim()
    } else {
      Remove-DepLinks $intWt
    }

    Write-MergeResult -Path $mergeJsonPath -Result 'merged' -Sha $mergedSha -Files @()

    Close-TaskPanes @($RawName, $base, "$base-r2", "sh-chk-$base", "rev-$base")
    try {
      $wtResDir = Join-Path $wt (Join-Path '.conductor' 'results')
      $taskStateDir = Join-Path $stateDir $base
      $resSrc = @("$base-r2.md", "$base.md") |
        ForEach-Object { Join-Path $wtResDir $_ } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
        ForEach-Object { Get-Item -LiteralPath $_ } |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1
      $revSrc = Join-Path $wtResDir "rev-$base.md"
      $copies = @()
      if ($resSrc) { $copies += @{ src = $resSrc.FullName; dst = 'result.md' } }
      if (Test-Path -LiteralPath $revSrc -PathType Leaf) { $copies += @{ src = $revSrc; dst = 'review.md' } }
      foreach ($c in $copies) {
        try {
          [void](New-Item -ItemType Directory -Force -Path $taskStateDir)
          Copy-Item -LiteralPath $c.src -Destination (Join-Path $taskStateDir $c.dst) -Force -ErrorAction Stop
        } catch { }
      }
    } catch { }
    $gone = Remove-TaskWorktree $Top $wt $branch
    $msg = if ($mergedSha) {
      $shortSha = $mergedSha.Substring(0, [math]::Min(7, $mergedSha.Length))
      "merged $base ($shortSha)"
    } else {
      "no changes in $base (nothing merged)"
    }
    if (-not $gone) { $msg += "; worktree folder still busy, delete .conductor/wt/$base later" }
    return @{ code = 0; msg = $msg }
  } finally {
    if ($lock) { $lock.Dispose() }
  }
}

function Invoke-MergeSelfTest {
  function Assert-True($Cond, [string]$Msg) {
    if (-not $Cond) { throw "Assertion failed: $Msg" }
  }
  function Run-Git([string]$Dir, [string[]]$GitArgs) {
    $r = Invoke-Native -Exe 'git' -Args $GitArgs -Cwd $Dir
    if ($r.code -ne 0) { throw "git $($GitArgs -join ' ') failed in ${Dir}: $($r.err) $($r.out)" }
    return $r.out.Trim()
  }
  function Run-SelfMerge([string]$Repo, [string[]]$MergeArgs) {
    $exe = Get-PwshExe
    $prefix = if (Test-IsWindowsHost) {
      @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath)
    } else {
      @('-NoProfile', '-File', $scriptPath)
    }
    Invoke-Native -Exe $exe -Args ($prefix + $MergeArgs) -Cwd $Repo
  }

  $scriptPath = $PSCommandPath
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ("merge-selftest-" + [guid]::NewGuid().ToString('N'))
  $runId = [guid]::NewGuid().ToString('N').Substring(0, 6)
  $t1 = "code-st1$runId"
  $t2 = "code-st2$runId"
  $t3 = "code-st3$runId"
  $t4 = "code-st4$runId"
  $id = @('-c', 'user.name=selftest', '-c', 'user.email=selftest@localhost')

  try {
    $repo = Join-Path $tmp 'repo'
    New-Item -ItemType Directory -Force -Path $repo | Out-Null
    [void](Run-Git $repo @('init', '-q', '-b', 'main'))
    $excludeDir = Join-Path $repo (Join-Path '.git' 'info')
    New-Item -ItemType Directory -Force -Path $excludeDir | Out-Null
    [IO.File]::WriteAllText((Join-Path $excludeDir 'exclude'), ".conductor/`n")
    [IO.File]::WriteAllText((Join-Path $repo '.gitignore'), "node_modules/`n")

    $baseLines = 1..10 | ForEach-Object { "line$_" }
    [IO.File]::WriteAllText((Join-Path $repo 'app.txt'), ($baseLines -join "`n") + "`n")
    [void](Run-Git $repo @('add', '-A'))
    [void](Run-Git $repo ($id + @('commit', '-q', '-m', 'init')))

    $nm = Join-Path $repo 'node_modules'
    New-Item -ItemType Directory -Force -Path $nm | Out-Null
    [IO.File]::WriteAllText((Join-Path $nm 'keep.txt'), 'dep-ok')

    $cond = Join-Path $repo '.conductor'
    $tasksDir = Join-Path $cond 'tasks'
    $stateDir = Join-Path $cond 'state'
    New-Item -ItemType Directory -Force -Path $tasksDir, $stateDir | Out-Null
    [IO.File]::WriteAllText((Join-Path $cond 'project.md'), "check: $(Get-PwshExe) -NoProfile -Command `"if (-not (Test-Path 'node_modules/keep.txt')) { exit 2 }`"`n")
    Write-JsonAtomic -Path (Join-Path $stateDir 'job.json') -Object ([ordered]@{
      schema  = 1
      opus    = 't0'
      branch  = 'main'
      tag     = $null
      started = [datetime]::UtcNow.ToString('o')
    })

    # Prepare 4 task worktrees branched from initial main.
    foreach ($t in @($t1, $t2, $t3, $t4)) {
      $wtPath = Join-Path $cond (Join-Path 'wt' $t)
      [void](Run-Git $repo @('worktree', 'add', '-q', '-b', "conductor/$t", $wtPath, 'main'))
      [IO.File]::WriteAllText((Join-Path $tasksDir "$t.md"), "# Goal`nUpdate for $t`n`n# Check`nexit 0`n")
    }

    $t2LongGoal = 'Update app.txt line 7 with a very long goal description that definitely exceeds seventy two characters in total length'
    [IO.File]::WriteAllText((Join-Path $tasksDir "$t2.md"), "# Goal`n$t2LongGoal`n`n# Check`nexit 0`n")

    # Task 1: edits line 2, committed + approved_tip in state/<t1>.json (v2 path).
    $wt1 = Join-Path $cond (Join-Path 'wt' $t1)
    $wt1Res = Join-Path $wt1 (Join-Path '.conductor' 'results')
    New-Item -ItemType Directory -Force -Path $wt1Res | Out-Null
    [IO.File]::WriteAllText((Join-Path $wt1Res "$t1.md"), "STATUS: done`n")
    $l1 = [string[]]$baseLines.Clone(); $l1[1] = 'line2-by-t1'
    [IO.File]::WriteAllText((Join-Path $wt1 'app.txt'), ($l1 -join "`n") + "`n")
    [void](Run-Git $wt1 @('add', '-A'))
    [void](Run-Git $wt1 ($id + @('commit', '-q', '-m', 'work t1')))
    $tip1 = Run-Git $wt1 @('rev-parse', 'HEAD')
    Write-JsonAtomic -Path (Join-Path $stateDir "$t1.json") -Object ([ordered]@{
      schema       = 1
      name         = $t1
      branch       = "conductor/$t1"
      approved_tip = $tip1
    })

    # Task 2: edits nearby line 7 with uncommitted worktree edit (v1-compatible path, no state file).
    $wt2 = Join-Path $cond (Join-Path 'wt' $t2)
    $l2 = [string[]]$baseLines.Clone(); $l2[6] = 'line7-by-t2'
    [IO.File]::WriteAllText((Join-Path $wt2 'app.txt'), ($l2 -join "`n") + "`n")

    # Task 3: edits line 2 (conflicts with t1).
    $wt3 = Join-Path $cond (Join-Path 'wt' $t3)
    $l3 = [string[]]$baseLines.Clone(); $l3[1] = 'line2-by-t3'
    [IO.File]::WriteAllText((Join-Path $wt3 'app.txt'), ($l3 -join "`n") + "`n")

    # Task 4: edits line 9 (for user-edits check).
    $wt4 = Join-Path $cond (Join-Path 'wt' $t4)
    $l4 = [string[]]$baseLines.Clone(); $l4[8] = 'line9-by-t4'
    [IO.File]::WriteAllText((Join-Path $wt4 'app.txt'), ($l4 -join "`n") + "`n")

    # 0a. Broken _integration dir must be repaired without resetting main repo user edits.
    $brokenInt = Join-Path $cond (Join-Path 'wt' '_integration')
    New-Item -ItemType Directory -Force -Path $brokenInt | Out-Null
    [IO.File]::WriteAllText((Join-Path $repo '.gitignore'), "node_modules/`n# keep-edit`n")

    # 0b. v1 worktree on detached HEAD must fail without losing worktree edits.
    $tDet = "code-stdet$runId"
    $wtDet = Join-Path $cond (Join-Path 'wt' $tDet)
    [void](Run-Git $repo @('worktree', 'add', '--detach', '-q', $wtDet, 'main'))
    [IO.File]::WriteAllText((Join-Path $wtDet 'det.txt'), 'detached-edit')
    $headBeforeDet = Run-Git $repo @('rev-parse', 'HEAD')
    $rDet = Run-SelfMerge $repo @('-Name', $tDet)
    Assert-True ($rDet.code -ne 0) "detached v1 worktree should fail"
    Assert-True ((Run-Git $repo @('rev-parse', 'HEAD')) -eq $headBeforeDet) "detached v1 worktree changed HEAD"
    Assert-True (Test-Path -LiteralPath (Join-Path $wtDet 'det.txt')) "detached v1 worktree lost edits"
    [void](Run-Git $repo @('worktree', 'remove', '--force', $wtDet))

    # 0c. v2 task in rework state with matching approved_tip must be refused.
    $tRew = "code-strew$runId"
    $wtRew = Join-Path $cond (Join-Path 'wt' $tRew)
    [void](Run-Git $repo @('worktree', 'add', '-q', '-b', "conductor/$tRew", $wtRew, 'main'))
    [IO.File]::WriteAllText((Join-Path $wtRew 'rew.txt'), 'rework')
    [void](Run-Git $wtRew @('add', '-A'))
    [void](Run-Git $wtRew ($id + @('commit', '-q', '-m', 'work rew')))
    $tipRew = Run-Git $wtRew @('rev-parse', 'HEAD')
    Write-JsonAtomic -Path (Join-Path $stateDir "$tRew.json") -Object ([ordered]@{
      schema       = 1
      name         = $tRew
      branch       = "conductor/$tRew"
      state        = 'rework'
      approved_tip = $tipRew
    })
    $rRew = Run-SelfMerge $repo @('-Name', $tRew)
    Assert-True ($rRew.code -ne 0) "rework state should refuse merge"
    Assert-True ((Run-Git $repo @('rev-parse', 'HEAD')) -eq $headBeforeDet) "rework merge changed HEAD"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $stateDir (Join-Path $tRew 'merge.json')))) "rework refuse wrote merge.json"
    [void](Run-Git $repo @('worktree', 'remove', '--force', $wtRew))
    [void](Run-Git $repo @('branch', '-D', "conductor/$tRew", '-q'))

    # 1. Merge t1 -> merged, job tag set, commit prefixed, dep link target intact.
    $r1 = Run-SelfMerge $repo @('-Name', $t1)
    Assert-True ($r1.code -eq 0) "t1 merge failed ($($r1.code)): $($r1.out) $($r1.err)"
    Assert-True ($r1.out.Trim() -match "^merged $t1 ") "t1 line unexpected: $($r1.out)"
    Assert-True (([IO.File]::ReadAllText((Join-Path $repo '.gitignore'))) -match '# keep-edit') "broken _integration wiped main edit"
    Assert-True ((Run-Git $repo @('symbolic-ref', '--short', 'HEAD')) -eq 'main') "broken _integration moved main branch"
    Assert-True (Test-Path -LiteralPath (Join-Path $brokenInt '.git') -PathType Leaf) "_integration worktree not repaired"
    [void](Run-Git $repo @('checkout', '--', '.gitignore'))
    $mj1 = Read-Json -Path (Join-Path $stateDir (Join-Path $t1 'merge.json'))
    Assert-True ($mj1.result -eq 'merged' -and -not [string]::IsNullOrWhiteSpace($mj1.sha)) "t1 merge.json unexpected"
    Assert-True (-not (Test-Path -LiteralPath $wt1)) "t1 worktree still exists"
    Assert-True (Test-Path -LiteralPath (Join-Path $stateDir (Join-Path $t1 'result.md'))) "t1 result.md not kept"
    Assert-True ((Run-Git $repo @('log', '-n', '1', '--format=%s')) -eq "${t1}: Update for $t1") "t1 commit subject unexpected"
    Assert-True ([string]::IsNullOrWhiteSpace((Run-Git $repo @('log', '-n', '1', '--format=%b')))) "t1 short goal should have empty body"
    $jobAfter = Read-Json -Path (Join-Path $stateDir 'job.json')
    Assert-True (-not [string]::IsNullOrWhiteSpace([string]$jobAfter.tag)) "job.json tag not set"
    Assert-True (([IO.File]::ReadAllText((Join-Path $nm 'keep.txt'))) -eq 'dep-ok') "node_modules target damaged"

    # 2. Merge t2 (nearby lines, v1 path) -> merged.
    $r2 = Run-SelfMerge $repo @('-Name', $t2)
    Assert-True ($r2.code -eq 0) "t2 merge failed ($($r2.code)): $($r2.out) $($r2.err)"
    Assert-True ($r2.out.Trim() -match "^merged $t2 ") "t2 line unexpected: $($r2.out)"
    $mj2 = Read-Json -Path (Join-Path $stateDir (Join-Path $t2 'merge.json'))
    Assert-True ($mj2.result -eq 'merged') "t2 merge.json result=$($mj2.result)"
    $t2Subj = Run-Git $repo @('log', '-n', '1', '--format=%s')
    $t2Body = Run-Git $repo @('log', '-n', '1', '--format=%b')
    Assert-True ($t2Subj.Length -le 72 -and $t2Subj.EndsWith('...')) "t2 long goal subject invalid: $t2Subj"
    Assert-True ($t2Body.Trim() -eq $t2LongGoal) "t2 body missing full goal: $t2Body"
    $mainContent = [IO.File]::ReadAllText((Join-Path $repo 'app.txt'))
    Assert-True ($mainContent -match 'line2-by-t1' -and $mainContent -match 'line7-by-t2') "merged file missing t1/t2 changes"

    # 2b. Net-zero-diff task records null sha and refuses -Rollback without reverting prior task.
    $tNop = "code-stnop$runId"
    $wtNop = Join-Path $cond (Join-Path 'wt' $tNop)
    [void](Run-Git $repo @('worktree', 'add', '-q', '-b', "conductor/$tNop", $wtNop, 'main'))
    [IO.File]::WriteAllText((Join-Path $wtNop 'nop.txt'), 'temp')
    [void](Run-Git $wtNop @('add', '-A'))
    [void](Run-Git $wtNop ($id + @('commit', '-q', '-m', 'add nop')))
    Remove-Item -LiteralPath (Join-Path $wtNop 'nop.txt') -Force
    [void](Run-Git $wtNop @('add', '-A'))
    [void](Run-Git $wtNop ($id + @('commit', '-q', '-m', 'rm nop')))
    $tipNop = Run-Git $wtNop @('rev-parse', 'HEAD')
    Write-JsonAtomic -Path (Join-Path $stateDir "$tNop.json") -Object ([ordered]@{
      schema       = 1
      name         = $tNop
      branch       = "conductor/$tNop"
      state        = 'merging'
      approved_tip = $tipNop
    })
    $headBeforeNop = Run-Git $repo @('rev-parse', 'HEAD')
    $rNop = Run-SelfMerge $repo @('-Name', $tNop)
    Assert-True ($rNop.code -eq 0) "nop merge failed: $($rNop.out) $($rNop.err)"
    $mjNop = Read-Json -Path (Join-Path $stateDir (Join-Path $tNop 'merge.json'))
    Assert-True ($mjNop.result -eq 'merged' -and $null -eq $mjNop.sha) "nop merge.json sha should be null"
    Assert-True ((Run-Git $repo @('rev-parse', 'HEAD')) -eq $headBeforeNop) "nop changed HEAD"
    $rbNop = Run-SelfMerge $repo @('-Rollback', $tNop)
    Assert-True ($rbNop.code -ne 0) "rollback of nop task should fail"
    Assert-True ((Run-Git $repo @('rev-parse', 'HEAD')) -eq $headBeforeNop) "rollback of nop task reverted prior commit"

    # 3. Merge conflicting t3 -> conflict, main tree stays clean, t3 worktree kept.
    $headBefore3 = Run-Git $repo @('rev-parse', 'HEAD')
    $r3 = Run-SelfMerge $repo @('-Name', $t3)
    Assert-True ($r3.code -ne 0) "t3 should fail on conflict"
    Assert-True ($r3.out.Trim() -match "^CONFLICT merging $t3 ") "t3 line unexpected: $($r3.out)"
    $mj3 = Read-Json -Path (Join-Path $stateDir (Join-Path $t3 'merge.json'))
    Assert-True ($mj3.result -eq 'conflict') "t3 expected conflict, got $($mj3.result)"
    Assert-True (Test-Path -LiteralPath $wt3) "t3 worktree should be kept on conflict"
    Assert-True ((Run-Git $repo @('rev-parse', 'HEAD')) -eq $headBefore3) "t3 changed main HEAD"
    Assert-True ([string]::IsNullOrWhiteSpace((Run-Git $repo @('status', '--porcelain')))) "t3 dirtied main working tree"

    # 4. Uncommitted user edit in app.txt -> user-edits with file list, edit preserved.
    [IO.File]::WriteAllText((Join-Path $repo 'app.txt'), ($mainContent + "user-local-edit`n"))
    $headBefore4 = Run-Git $repo @('rev-parse', 'HEAD')
    $r4 = Run-SelfMerge $repo @('-Name', $t4)
    Assert-True ($r4.code -ne 0) "t4 should fail on user-edits"
    Assert-True ($r4.out.Trim() -match "^user-edits blocking $t4 ") "t4 line unexpected: $($r4.out)"
    $mj4 = Read-Json -Path (Join-Path $stateDir (Join-Path $t4 'merge.json'))
    Assert-True ($mj4.result -eq 'user-edits') "t4 expected user-edits, got $($mj4.result)"
    Assert-True ($mj4.files -contains 'app.txt') "t4 user-edits files missing app.txt: $($mj4.files -join ',')"
    Assert-True ((Run-Git $repo @('rev-parse', 'HEAD')) -eq $headBefore4) "t4 changed main HEAD"
    Assert-True (([IO.File]::ReadAllText((Join-Path $repo 'app.txt'))) -match 'user-local-edit') "user edit lost on user-edits failure"

    # 5. Clean user edit; verify MERGE_HEAD -> user-edits and branch switch during check -> branch_moved.
    [void](Run-Git $repo @('checkout', '--', 'app.txt'))
    [void](Run-Git $repo @('checkout', '-q', '-b', 'side-mrg'))
    [IO.File]::WriteAllText((Join-Path $repo 'side.txt'), 'side')
    [void](Run-Git $repo @('add', '-A'))
    [void](Run-Git $repo ($id + @('commit', '-q', '-m', 'side')))
    [void](Run-Git $repo @('checkout', '-q', 'main'))
    [void](Run-Git $repo @('merge', '--no-commit', '--no-ff', 'side-mrg'))
    $r4m = Run-SelfMerge $repo @('-Name', $t4)
    Assert-True ($r4m.code -ne 0) "t4 should fail on active MERGE_HEAD"
    $mj4m = Read-Json -Path (Join-Path $stateDir (Join-Path $t4 'merge.json'))
    Assert-True ($mj4m.result -eq 'user-edits') "t4 expected user-edits for MERGE_HEAD, got $($mj4m.result)"
    [void](Run-Git $repo @('merge', '--abort'))
    [void](Run-Git $repo @('branch', '-D', 'side-mrg', '-q'))

    $ancSha = Run-Git $repo @('rev-parse', 'HEAD')
    [void](Run-Git $repo @('branch', 'anc', $ancSha))
    $projPath = Join-Path $cond 'project.md'
    $origProj = [IO.File]::ReadAllText($projPath)
    $repoEsc = $repo.Replace("'", "''")
    [IO.File]::WriteAllText($projPath, "check: git -C '$repoEsc' checkout -q anc`n")
    $r4b = Run-SelfMerge $repo @('-Name', $t4)
    [void](Run-Git $repo @('checkout', '-q', 'main'))
    [IO.File]::WriteAllText($projPath, $origProj)
    Assert-True ($r4b.code -ne 0) "t4 should fail when main branch moved during check"
    $mj4b = Read-Json -Path (Join-Path $stateDir (Join-Path $t4 'merge.json'))
    Assert-True ($mj4b.result -eq 'branch_moved') "t4 expected branch_moved, got $($mj4b.result)"
    Assert-True ((Run-Git $repo @('rev-parse', 'refs/heads/anc')) -eq $ancSha) "ancestor branch anc was fast-forwarded"
    Assert-True ((Run-Git $repo @('rev-parse', 'refs/heads/main')) -eq $ancSha) "main branch moved unexpectedly"
    [void](Run-Git $repo @('branch', '-D', 'anc', '-q'))

    # 6. Verify -Drop, -Rollback <name>, pre-existing REVERT_HEAD preservation, and -Rollback -Job [-Confirm].
    $rd = Run-SelfMerge $repo @('-Name', $t3, '-Drop')
    Assert-True ($rd.code -eq 0 -and -not (Test-Path -LiteralPath $wt3)) "drop t3 failed: $($rd.out)"

    $rb = Run-SelfMerge $repo @('-Rollback', $t2)
    Assert-True ($rb.code -eq 0) "rollback t2 failed ($($rb.code)): $($rb.out) $($rb.err)"
    $afterRb = [IO.File]::ReadAllText((Join-Path $repo 'app.txt'))
    Assert-True ($afterRb -match 'line2-by-t1' -and $afterRb -notmatch 'line7-by-t2') "rollback t2 did not revert line 7"

    [IO.File]::WriteAllText((Join-Path $repo 'rev.txt'), "v1`n")
    [void](Run-Git $repo @('add', '-A'))
    [void](Run-Git $repo ($id + @('commit', '-q', '-m', 'rev1')))
    $revC1 = Run-Git $repo @('rev-parse', 'HEAD')
    [IO.File]::WriteAllText((Join-Path $repo 'rev.txt'), "v2`n")
    [void](Run-Git $repo @('add', '-A'))
    [void](Run-Git $repo ($id + @('commit', '-q', '-m', 'rev2')))
    $null = Invoke-Native -Exe 'git' -Args ($id + @('revert', '--no-edit', $revC1)) -Cwd $repo
    $rhFile = Join-Path $repo (Join-Path '.git' 'REVERT_HEAD')
    Assert-True (Test-Path -LiteralPath $rhFile) "setup REVERT_HEAD failed"
    $rbBusy = Run-SelfMerge $repo @('-Rollback', $t1)
    Assert-True ($rbBusy.code -ne 0) "rollback should fail when REVERT_HEAD exists"
    Assert-True (Test-Path -LiteralPath $rhFile) "rollback aborted pre-existing REVERT_HEAD"
    [void](Run-Git $repo @('revert', '--abort'))

    $headBeforeJob = Run-Git $repo @('rev-parse', 'HEAD')
    $rjPreview = Run-SelfMerge $repo @('-Rollback', '-Job')
    Assert-True ($rjPreview.code -eq 0 -and $rjPreview.out -match 'Would reset main to') "job rollback preview failed: $($rjPreview.out)"
    Assert-True ((Run-Git $repo @('rev-parse', 'HEAD')) -eq $headBeforeJob) "job rollback preview modified HEAD"

    $rjAct = Run-SelfMerge $repo @('-Rollback', '-Job', '-Confirm')
    Assert-True ($rjAct.code -eq 0 -and $rjAct.out -match 'rolled back job to') "job rollback confirm failed: $($rjAct.out) $($rjAct.err)"
    $afterJobRb = [IO.File]::ReadAllText((Join-Path $repo 'app.txt'))
    Assert-True ($afterJobRb -notmatch 'line2-by-t1') "job rollback did not reset to start tag"

    # 7. New job with tag=null must not reset to a previous job's tag.
    [IO.File]::WriteAllText((Join-Path $repo 'post.txt'), 'new-user-work')
    [void](Run-Git $repo @('add', '-A'))
    [void](Run-Git $repo ($id + @('commit', '-q', '-m', 'post-job')))
    Write-JsonAtomic -Path (Join-Path $stateDir 'job.json') -Object ([ordered]@{
      schema  = 1
      opus    = 't0'
      branch  = 'main'
      tag     = $null
      started = [datetime]::UtcNow.ToString('o')
    })
    $rjOld = Run-SelfMerge $repo @('-Rollback', '-Job', '-Confirm')
    Assert-True ($rjOld.code -ne 0) "job rollback with null tag should refuse old job tag"
    Assert-True (Test-Path -LiteralPath (Join-Path $repo 'post.txt')) "job rollback with null tag reset to old job tag"

    return @{ code = 0; msg = 'selftest ok' }
  } finally {
    if (Test-Path -LiteralPath $tmp) {
      # Ensure no reparse points remain before recursive delete.
      $wtDir = Join-Path $tmp (Join-Path 'repo' (Join-Path '.conductor' 'wt'))
      if (Test-Path -LiteralPath $wtDir) {
        Get-ChildItem -LiteralPath $wtDir -Directory -ErrorAction SilentlyContinue | ForEach-Object { Remove-DepLinks $_.FullName }
      }
      Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}

if ($SelfTest) {
  $res = Invoke-MergeSelfTest
  if ($res.msg) { Write-Output $res.msg }
  exit $res.code
}

if ($Job -and -not $Rollback) {
  Write-Output '-Job requires -Rollback'
  exit 1
}
if ($Drop -and $Rollback) {
  Write-Output 'Cannot combine -Drop and -Rollback'
  exit 1
}
if (-not ($Rollback -and $Job) -and [string]::IsNullOrWhiteSpace($Name)) {
  Write-Output 'Usage: merge.ps1 -Name <task> [-Drop] | -Rollback <task> | -Rollback -Job [-Confirm] | -SelfTest'
  exit 1
}

$top = Get-RepoRoot
if (-not $top) {
  Write-Output 'Not inside a git repository'
  exit 1
}
$condDir = Join-Path $top '.conductor'
$stateDir = Join-Path $condDir 'state'

$res = if ($Rollback) {
  if ($Job) { Invoke-JobRollback $top $stateDir ([bool]$Confirm) }
  else { Invoke-TaskRollback $top $condDir $stateDir $Name }
} else {
  Invoke-MergeOrDrop $top $Name ([bool]$Drop)
}
if ($res.msg) { Write-Output $res.msg }
exit $res.code
