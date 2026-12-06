# check.ps1 -Name code-auth [-Repo <main repo>] [-Timeout 1500]
# Runs the safety gate and the task's "# Check" command in its worktree, recording state/<base>/check.log then check.json.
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

function Invoke-SafetyGate {
  param([string]$Wt, [string]$JobBranch, [string]$TaskPath)
  if ([string]::IsNullOrWhiteSpace($Wt) -or [string]::IsNullOrWhiteSpace($JobBranch) -or -not (Test-Path -LiteralPath (Join-Path $Wt '.git'))) { return ,@() }
  $mb = Invoke-Native -Exe 'git' -Args @('merge-base', $JobBranch, 'HEAD') -Cwd $Wt
  if ($mb.code -ne 0 -or [string]::IsNullOrWhiteSpace($mb.out)) { return ,@() }
  $range = "$($mb.out.Trim())..HEAD"

  $exact = New-Object 'System.Collections.Generic.HashSet[string]'
  if ($TaskPath -and (Test-Path -LiteralPath $TaskPath -PathType Leaf)) {
    $inFiles = $false
    foreach ($line in [IO.File]::ReadAllLines($TaskPath)) {
      if (-not $inFiles) { if ($line -match '^#\s+Files\s*$') { $inFiles = $true }; continue }
      if ($line -match '^#') { break }
      $t = $line.Trim() -replace '\\', '/'
      if ($t -and $t -notmatch '[\*\?\[]') { [void]$exact.Add($t) }
    }
  }

  $hits = New-Object 'System.Collections.Generic.List[string]'
  $cfgGlobs = @('.eslintrc*','eslint.config.*','tsconfig*.json','pyproject.toml','ruff.toml','.flake8','.pylintrc','biome.json','.prettierrc*','jest.config.*','vitest.config.*','pytest.ini')
  $ns = Invoke-Native -Exe 'git' -Args @('-c', 'core.quotepath=false', 'diff', '--name-status', '--no-renames', $range) -Cwd $Wt
  if ($ns.code -ne 0) { return ,@() }
  $changed = New-Object 'System.Collections.Generic.List[string]'
  foreach ($line in ($ns.out -split "\r?\n")) {
    if (-not $line) { continue }
    $parts = $line -split "`t", 2
    if ($parts.Count -lt 2) { continue }
    $st = $parts[0]; $p = $parts[1]; $leaf = $p -replace '^.*/', ''
    if ($st -eq 'D' -and -not $exact.Contains($p) -and ($p -match '(^|/)(?:test|tests|__tests__)/' -or $leaf -like '*.test.*' -or $leaf -like '*_test.*' -or $leaf -like '*.spec.*')) {
      $hits.Add("deleted-test: $p")
    }
    if (($st -eq 'M' -or $st -eq 'D') -and -not $exact.Contains($p)) {
      foreach ($g in $cfgGlobs) { if ($leaf -like $g) { $hits.Add("test-config: $p"); break } }
    }
    if ($st -ne 'D') { $changed.Add($p) }
  }
  if ($changed.Count -eq 0) { return ,([string[]]$hits.ToArray()) }

  $ls = Invoke-Native -Exe 'git' -Args @('-c', 'core.quotepath=false', 'ls-files') -Cwd $Wt
  if ($ls.code -eq 0) {
    $byLower = @{}
    foreach ($t in ($ls.out -split "\r?\n")) {
      if (-not $t) { continue }
      $k = $t.ToLowerInvariant()
      if (-not $byLower.ContainsKey($k)) { $byLower[$k] = New-Object 'System.Collections.Generic.HashSet[string]' }
      [void]$byLower[$k].Add($t)
    }
    foreach ($p in $changed) {
      $set = $byLower[$p.ToLowerInvariant()]
      if ($set -and ($set.Count -gt 1 -or ($set.Count -eq 1 -and -not $set.Contains($p)))) { $hits.Add("case-clash: $p") }
    }
  }

  $secretRx = 'sk-(?:or|ant)-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{20,}|AIza[0-9A-Za-z_-]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----'
  $suppRx = 'eslint-disable|@ts-ignore|@ts-nocheck|# noqa|\.skip\(|pytest\.mark\.skip'
  $diff = Invoke-Native -Exe 'git' -Args @('-c', 'core.quotepath=false', 'diff', '--no-ext-diff', '--no-renames', '--src-prefix=a/', '--dst-prefix=b/', '-U0', $range) -Cwd $Wt
  if ($diff.code -eq 0 -and $diff.out) {
    $cur = $null; $ln = 0; $remOld = 0; $remNew = 0
    foreach ($line in ($diff.out -split "\r?\n")) {
      if ($remOld -gt 0 -or $remNew -gt 0) {
        if ($line.StartsWith('+')) {
          $txt = $line.Substring(1)
          if ($cur) {
            foreach ($m in ([regex]::Matches($txt, $secretRx))) { $hits.Add("secret: ${cur}:$ln ($($m.Value.Substring(0, 4))***)") }
            if (-not $exact.Contains($cur) -and $txt -cmatch $suppRx) { $hits.Add("suppression: ${cur}:$ln") }
          }
          $ln++; $remNew--
        } elseif ($line.StartsWith('-')) { $remOld-- }
        elseif ($line.StartsWith(' ')) { $ln++; $remNew--; $remOld-- }
        continue
      }
      if ($line -cmatch '^diff --git ') { $cur = $null }
      elseif ($line -cmatch '^\+\+\+ b/(.+?)\t?$') { $cur = $Matches[1] }
      elseif ($line -cmatch '^\+\+\+ /dev/null$') { $cur = $null }
      elseif ($line -cmatch '^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@') {
        $remOld = if ($Matches.ContainsKey(2)) { [int]$Matches[2] } else { 1 }
        $remNew = if ($Matches.ContainsKey(4)) { [int]$Matches[4] } else { 1 }
        $ln = [int]$Matches[3]
      }
    }
  }
  return ,([string[]]$hits.ToArray())
}

function Invoke-TaskCheck {
  param([string]$Root, [string]$Base, [string]$TaskPath, [int]$TimeoutSec)
  $cond = Join-Path $Root '.conductor'
  $dir = Join-Path $cond "state/$Base"
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $wt = Join-Path $cond "wt/$Base"
  $job = Read-Json -Path (Join-Path $cond 'state/job.json')
  $jobBranch = if ($job -and $job.PSObject.Properties['branch']) { [string]$job.branch } else { '' }
  $hits = Invoke-SafetyGate -Wt $wt -JobBranch $jobBranch -TaskPath $TaskPath
  if ($hits.Count -gt 0) {
    $nl = [Environment]::NewLine
    [IO.File]::WriteAllText((Join-Path $dir 'check.log'), ((@('gate: FAIL') + @($hits)) -join $nl) + $nl, (New-Object Text.UTF8Encoding $false))
    Write-JsonAtomic -Path (Join-Path $dir 'check.json') -Object ([pscustomobject]@{
      exit = 1; at = [DateTime]::UtcNow.ToString('o'); timeout = $false; gate = @($hits)
    })
    return 1
  }
  $cmd = Get-CheckCommand -TaskPath $TaskPath
  if (-not $cmd) {
    Write-JsonAtomic -Path (Join-Path $dir 'check.json') -Object ([pscustomobject]@{ exit = 0; note = 'no check' })
    return 0
  }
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

    # 5. Safety gate tests in a git repo with main branch and .conductor/wt/<Base>.
    $gr = Join-Path $tmp 'grepo'; $gt = Join-Path $gr '.conductor/tasks'; $gs = Join-Path $gr '.conductor/state/g'; $gwt = Join-Path $gr '.conductor/wt/g'
    New-Item -ItemType Directory -Force -Path $gr, $gt, $gs | Out-Null
    function Run-Git([string]$d, [string[]]$a) { $res = Invoke-Native -Exe 'git' -Args $a -Cwd $d; Assert-True ($res.code -eq 0) "git $($a -join ' '): $($res.err)"; $res.out }
    function Write-GTask([string[]]$files, [string]$chk) {
      $nl = [Environment]::NewLine; $txt = "# Meta role=coder size=small$nl${nl}# Files$nl$($files -join $nl)$nl"
      if ($chk) { $txt += "${nl}# Check$nl$chk$nl" }
      [IO.File]::WriteAllText((Join-Path $gt 'g.md'), $txt)
    }
    function Commit-Wt([string]$msg) {
      [void](Run-Git $gwt @('add', '-A'))
      [void](Run-Git $gwt @('-c', 'user.name=t', '-c', 'user.email=t@example.invalid', 'commit', '-q', '-m', $msg))
    }
    [void](Run-Git $gr @('init', '-q')); [void](Run-Git $gr @('checkout', '-B', 'main', '-q'))
    New-Item -ItemType Directory -Force -Path (Join-Path $gr 'tests'), (Join-Path $gr 'src') | Out-Null
    [IO.File]::WriteAllText((Join-Path $gr 'README.md'), 'readme'); [IO.File]::WriteAllText((Join-Path $gr 'tsconfig.json'), '{}')
    [IO.File]::WriteAllText((Join-Path $gr 'tests/a.test.js'), 'ok'); [IO.File]::WriteAllText((Join-Path $gr 'src/app.ts'), "export const x = 1;`n")
    [void](Run-Git $gr @('add', '-A')); [void](Run-Git $gr @('-c', 'user.name=t', '-c', 'user.email=t@example.invalid', 'commit', '-q', '-m', 'init'))
    Write-JsonAtomic -Path (Join-Path $gr '.conductor/state/job.json') -Object ([pscustomobject]@{ branch = 'main' })
    [void](Run-Git $gr @('worktree', 'add', '-q', '-b', 'conductor/g', $gwt, 'main'))
    $gTask = Join-Path $gt 'g.md'; $gJson = Join-Path $gs 'check.json'; $gLog = Join-Path $gs 'check.log'

    # 5a. Clean change passes.
    [IO.File]::WriteAllText((Join-Path $gwt 'src/app.ts'), "export const x = 2;`n"); Commit-Wt 'clean'
    Write-GTask @('src/app.ts') 'Write-Output clean'
    $c = Invoke-TaskCheck -Root $gr -Base 'g' -TaskPath $gTask -TimeoutSec 60; $j = Read-Json -Path $gJson
    Assert-True ($c -eq 0 -and $j.exit -eq 0 -and ([IO.File]::ReadAllText($gLog) -match 'clean')) "gate clean failed: $c"

    # 5b. Secret fails and raw secret is absent from check.log and check.json.
    [void](Run-Git $gwt @('reset', '--hard', 'main', '-q'))
    $sec = 'sk-' + 'or-' + ('a' * 24)
    [IO.File]::WriteAllText((Join-Path $gwt 'src/app.ts'), "const k = '$sec';`n"); Commit-Wt 'secret'
    Write-GTask @('src/app.ts') 'Write-Output ran'
    $c = Invoke-TaskCheck -Root $gr -Base 'g' -TaskPath $gTask -TimeoutSec 60; $j = Read-Json -Path $gJson; $lt = [IO.File]::ReadAllText($gLog)
    Assert-True ($c -eq 1 -and $j.exit -eq 1 -and $j.timeout -eq $false -and $j.gate -is [array]) "gate secret json: $($j | ConvertTo-Json -Compress)"
    Assert-True ($lt -match '^gate: FAIL' -and $lt -match 'secret: src/app\.ts:1' -and $lt -match 'sk-o\*\*\*' -and -not $lt.Contains($sec) -and -not $lt.Contains('ran')) "gate secret log bad: $lt"
    Assert-True (-not ([IO.File]::ReadAllText($gJson)).Contains($sec)) 'raw secret leaked into check.json'

    # 5c. Deleted test fails, then passes when exact path is in # Files.
    [void](Run-Git $gwt @('reset', '--hard', 'main', '-q'))
    Remove-Item -LiteralPath (Join-Path $gwt 'tests/a.test.js'); Commit-Wt 'del-test'
    Write-GTask @('tests/*.test.js') 'Write-Output ok'
    $c = Invoke-TaskCheck -Root $gr -Base 'g' -TaskPath $gTask -TimeoutSec 60; $j = Read-Json -Path $gJson
    Assert-True ($c -eq 1 -and ($j.gate -join "`n") -match 'deleted-test: tests/a\.test\.js') "gate deleted-test should fail"
    Write-GTask @('tests/a.test.js') 'Write-Output ok'
    Assert-True ((Invoke-TaskCheck -Root $gr -Base 'g' -TaskPath $gTask -TimeoutSec 60) -eq 0) 'gate deleted-test exact path should pass'

    # 5d. tsconfig.json edit fails, then passes when exact-named.
    [void](Run-Git $gwt @('reset', '--hard', 'main', '-q'))
    [IO.File]::WriteAllText((Join-Path $gwt 'tsconfig.json'), '{"strict":false}'); Commit-Wt 'cfg'
    Write-GTask @('src/app.ts') 'Write-Output ok'
    $c = Invoke-TaskCheck -Root $gr -Base 'g' -TaskPath $gTask -TimeoutSec 60; $j = Read-Json -Path $gJson
    Assert-True ($c -eq 1 -and ($j.gate -join "`n") -match 'test-config: tsconfig\.json') 'gate test-config should fail'
    Write-GTask @('tsconfig.json') 'Write-Output ok'
    Assert-True ((Invoke-TaskCheck -Root $gr -Base 'g' -TaskPath $gTask -TimeoutSec 60) -eq 0) 'gate test-config exact path should pass'

    # 5e. Added @ts-ignore line fails.
    [void](Run-Git $gwt @('reset', '--hard', 'main', '-q'))
    [IO.File]::WriteAllText((Join-Path $gwt 'src/app.ts'), ("export const x = 1;`n// @ts-" + "ignore`n")); Commit-Wt 'supp'
    Write-GTask @('src/*.ts') 'Write-Output ok'
    $c = Invoke-TaskCheck -Root $gr -Base 'g' -TaskPath $gTask -TimeoutSec 60; $j = Read-Json -Path $gJson
    Assert-True ($c -eq 1 -and ($j.gate -join "`n") -match 'suppression: src/app\.ts:2') 'gate suppression should fail'

    # 5f. Case clash (Readme.md added next to tracked README.md) fails, and task with no # Check is still gated.
    [void](Run-Git $gwt @('reset', '--hard', 'main', '-q'))
    $sha = (Run-Git $gwt @('rev-parse', 'HEAD:README.md')).Trim()
    [void](Run-Git $gwt @('update-index', '--add', '--cacheinfo', "100644,$sha,Readme.md"))
    [void](Run-Git $gwt @('-c', 'user.name=t', '-c', 'user.email=t@example.invalid', 'commit', '-q', '-m', 'clash'))
    Write-GTask @('Readme.md') ''
    $c = Invoke-TaskCheck -Root $gr -Base 'g' -TaskPath $gTask -TimeoutSec 60; $j = Read-Json -Path $gJson
    Assert-True ($c -eq 1 -and $j.exit -eq 1 -and ($j.gate -join "`n") -match 'case-clash: Readme\.md') 'gate case-clash / no-check should fail'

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
