# selftest.ps1 - exercises scripts/platform.ps1 and scripts/spawn.ps1 -SelfTest.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'platform.ps1')

function Assert-True($cond, [string]$msg) {
  if (-not $cond) { throw "Assertion failed: $msg" }
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) "conductor-selftest-$([guid]::NewGuid().ToString('N'))"
$linkPath = $null
$lock1 = $null
$lock3 = $null

try {
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null

  # 1. Get-PwshExe and Get-ConfigDir and Set-Tls12
  $exe = Get-PwshExe
  $expectedExe = if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell' } else { 'pwsh' }
  Assert-True ($exe -eq $expectedExe) "Get-PwshExe returned '$exe', expected '$expectedExe'"
  $cfg = Get-ConfigDir
  Assert-True ($cfg -eq (Join-Path (Join-Path $HOME '.config') 'conductor')) "Get-ConfigDir mismatch: $cfg"
  Set-Tls12
  Assert-True (([Net.ServicePointManager]::SecurityProtocol -band [Net.SecurityProtocolType]::Tls12) -eq [Net.SecurityProtocolType]::Tls12) 'Set-Tls12 did not enable Tls12'

  # 2. New-DirLink / Remove-DirLink (target survives)
  $targetDir = Join-Path $tmp 'link-target'
  $linkPath = Join-Path $tmp 'link-dir'
  New-Item -ItemType Directory -Force -Path $targetDir | Out-Null
  $keepFile = Join-Path $targetDir 'keep.txt'
  [IO.File]::WriteAllText($keepFile, 'keep-me')
  New-DirLink -Path $linkPath -Target $targetDir
  Assert-True (Test-Path -LiteralPath (Join-Path $linkPath 'keep.txt')) 'linked file missing'
  Remove-DirLink -Path $linkPath
  Assert-True (-not (Test-Path -LiteralPath $linkPath)) 'link still exists after Remove-DirLink'
  Assert-True (Test-Path -LiteralPath $keepFile) 'target file deleted by Remove-DirLink'
  Assert-True (([IO.File]::ReadAllText($keepFile)) -eq 'keep-me') 'target file content changed'
  Remove-DirLink -Path $linkPath  # missing link is a no-op
  $threw = $false
  try { Remove-DirLink -Path $targetDir } catch { $threw = $true }
  Assert-True $threw 'Remove-DirLink must refuse a real directory'

  # 3. Write-JsonAtomic / Read-Json
  $missingJson = Join-Path $tmp 'missing.json'
  Assert-True ($null -eq (Read-Json -Path $missingJson)) 'missing JSON should return $null'

  $oneArrPath = Join-Path $tmp 'one.json'
  Write-JsonAtomic -Path $oneArrPath -Object @('only')
  $oneArr = Read-Json -Path $oneArrPath
  Assert-True ($oneArr -is [array]) 'one-item JSON did not round-trip as array'
  Assert-True ($oneArr.Count -eq 1 -and $oneArr[0] -eq 'only') 'one-item array value mismatch'
  $bytes = [IO.File]::ReadAllBytes($oneArrPath)
  Assert-True ($bytes.Length -ge 3 -and -not ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) 'UTF-8 BOM present'

  $emptyArrPath = Join-Path $tmp 'empty.json'
  Write-JsonAtomic -Path $emptyArrPath -Object @()
  $emptyArr = Read-Json -Path $emptyArrPath
  Assert-True ($null -ne $emptyArr -and $emptyArr -is [array] -and $emptyArr.Count -eq 0) 'empty array did not round-trip as @()'

  $deepObj = @{ a = @{ b = @{ c = @{ d = @('item') } } }; empty = @() }
  $deepPath = Join-Path (Join-Path $tmp 'sub') 'deep.json'
  Write-JsonAtomic -Path $deepPath -Object $deepObj
  Write-JsonAtomic -Path $deepPath -Object $deepObj  # overwrite existing atomically
  $deepBack = Read-Json -Path $deepPath
  Assert-True ($deepBack.a.b.c.d -is [array] -and $deepBack.a.b.c.d.Count -eq 1 -and $deepBack.a.b.c.d[0] -eq 'item') 'nested depth-5 one-item array mismatch'
  Assert-True ($deepBack.empty -is [array] -and $deepBack.empty.Count -eq 0) 'nested empty array mismatch'

  # 4. Open-FileLock
  $lockPath = Join-Path $tmp 'test.lock'
  $lock1 = Open-FileLock -Path $lockPath
  Assert-True ($null -ne $lock1) 'first Open-FileLock returned $null'
  $lock2 = Open-FileLock -Path $lockPath
  Assert-True ($null -eq $lock2) 'second Open-FileLock should return $null while held'
  $lock1.Dispose(); $lock1 = $null
  $lock3 = Open-FileLock -Path $lockPath
  Assert-True ($null -ne $lock3) 'Open-FileLock after Dispose returned $null'
  $lock3.Dispose(); $lock3 = $null

  # 5. Invoke-Native (stderr on exit 0, Cwd, arg quoting, timeout -> 124)
  $cwdSub = Join-Path $tmp 'cwd-sub'
  New-Item -ItemType Directory -Force -Path $cwdSub | Out-Null
  $res = Invoke-Native -Exe $exe -Args @('-NoProfile', '-Command', "[Console]::Out.Write((Get-Location).Path); [Console]::Error.Write('err-line'); exit 0") -Cwd $cwdSub
  Assert-True ($res.code -eq 0) "Invoke-Native exit code was $($res.code)"
  Assert-True ($res.out -eq $cwdSub) "Invoke-Native Cwd/out mismatch: '$($res.out)' vs '$cwdSub'"
  Assert-True ($res.err -eq 'err-line') "Invoke-Native err mismatch: '$($res.err)'"

  $argScript = Join-Path $tmp 'echo-arg.ps1'
  [IO.File]::WriteAllText($argScript, 'param($x); [Console]::Out.Write($x)')
  $argRes = Invoke-Native -Exe $exe -Args @('-NoProfile', '-File', $argScript, 'a "b" c')
  Assert-True ($argRes.code -eq 0 -and $argRes.out -eq 'a "b" c') "Invoke-Native arg quoting failed: '$($argRes.out)'"

  $toRes = Invoke-Native -Exe $exe -Args @('-NoProfile', '-Command', 'Start-Sleep -Seconds 10') -TimeoutSec 1
  Assert-True ($toRes.code -eq 124) "Invoke-Native timeout returned $($toRes.code), expected 124"

  # 6. Get-RepoRoot (main repo, worktree, subfolder, non-repo)
  $repo = Join-Path $tmp 'repo'
  $wt = Join-Path $tmp 'wt'
  New-Item -ItemType Directory -Force -Path $repo | Out-Null
  $g1 = Invoke-Native -Exe 'git' -Args @('init', '-q') -Cwd $repo
  Assert-True ($g1.code -eq 0) "git init failed: $($g1.err)"
  [IO.File]::WriteAllText((Join-Path $repo 'README.md'), 'init')
  $g2 = Invoke-Native -Exe 'git' -Args @('add', '-A') -Cwd $repo
  Assert-True ($g2.code -eq 0) "git add failed: $($g2.err)"
  $g3 = Invoke-Native -Exe 'git' -Args @('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-q', '-m', 'init') -Cwd $repo
  Assert-True ($g3.code -eq 0) "git commit failed: $($g3.err)"
  $g4 = Invoke-Native -Exe 'git' -Args @('worktree', 'add', '-q', '-b', 'feat', $wt) -Cwd $repo
  Assert-True ($g4.code -eq 0) "git worktree add failed: $($g4.err)"
  $wtSub = Join-Path $wt 'nested'
  New-Item -ItemType Directory -Force -Path $wtSub | Out-Null

  $expectedRoot = [IO.Path]::GetFullPath($repo)
  Assert-True ((Get-RepoRoot -Path $repo) -eq $expectedRoot) "Get-RepoRoot on main repo mismatch"
  Assert-True ((Get-RepoRoot -Path $wt) -eq $expectedRoot) "Get-RepoRoot on worktree mismatch"
  Assert-True ((Get-RepoRoot -Path $wtSub) -eq $expectedRoot) "Get-RepoRoot on worktree subdir mismatch"
  Assert-True ($null -eq (Get-RepoRoot -Path $tmp)) "Get-RepoRoot on non-repo should return `$null"

  # 7. spawn.ps1 -SelfTest
  $global:LASTEXITCODE = 0
  $spawnOut = & (Join-Path $PSScriptRoot 'spawn.ps1') -SelfTest
  Assert-True (-not $LASTEXITCODE -or $LASTEXITCODE -eq 0) "spawn.ps1 -SelfTest exited $LASTEXITCODE"
  Assert-True ((($spawnOut -join "`n").Trim()) -eq 'selftest ok') "spawn.ps1 -SelfTest output mismatch: $spawnOut"

  'selftest ok'
} catch {
  Write-Host "selftest failed: $($_.Exception.Message)"
  exit 1
} finally {
  if ($lock1) { $lock1.Dispose() }
  if ($lock3) { $lock3.Dispose() }
  if ($linkPath -and (Test-Path -LiteralPath $linkPath)) {
    try { Remove-DirLink -Path $linkPath } catch {}
  }
  if (Test-Path -LiteralPath $tmp) {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
}
