# platform.ps1 - cross-platform helpers for conductor (PS 5.1 and PS 7). Dot-source only.

function Get-PwshExe {
  if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell' } else { 'pwsh' }
}

function New-DirLink {
  param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Target)
  $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
  $fullTarget = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Target)
  $type = if ($PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows) { 'Junction' } else { 'SymbolicLink' }
  New-Item -ItemType $type -Path $fullPath -Target $fullTarget | Out-Null
}

function Remove-DirLink {
  param([Parameter(Mandatory)][string]$Path)
  $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
  $item = Get-Item -LiteralPath $fullPath -Force -ErrorAction SilentlyContinue
  if (-not $item) { return }
  if (-not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Not a directory link: $Path" }
  if ($PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows) {
    [IO.Directory]::Delete($item.FullName)
  } else {
    try { [IO.File]::Delete($item.FullName) } catch { [IO.Directory]::Delete($item.FullName) }
  }
}

function Invoke-Native {
  param(
    [Parameter(Mandatory)][string]$Exe,
    [Alias('Args')][string[]]$ArgList = @(),
    [string]$Cwd,
    [int]$TimeoutSec = 0
  )
  $resolved = $Exe
  if ($Exe -notmatch '[/\\]') {
    $cmd = Get-Command $Exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $resolved = $cmd.Source }
  }
  $workDir = if ($Cwd) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Cwd) } else { (Get-Location).ProviderPath }

  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $resolved
  $psi.WorkingDirectory = $workDir
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
  $psi.StandardErrorEncoding = [Text.Encoding]::UTF8

  if ($PSVersionTable.PSVersion.Major -ge 6) {
    foreach ($a in $ArgList) { $psi.ArgumentList.Add([string]$a) }
  } else {
    $quoted = foreach ($a in $ArgList) {
      if ($null -eq $a -or $a -eq '') { '""' }
      elseif ($a -notmatch '[\s"]') { $a }
      else {
        $e = [regex]::Replace($a, '(\\*)"', '$1$1\"')
        $e = [regex]::Replace($e, '(\\+)$', '$1$1')
        '"' + $e + '"'
      }
    }
    $psi.Arguments = $quoted -join ' '
  }

  $p = [Diagnostics.Process]::Start($psi)
  try {
    $p.StandardInput.Close()
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()

    if ($TimeoutSec -gt 0 -and -not $p.WaitForExit($TimeoutSec * 1000)) {
      if ($PSVersionTable.PSEdition -ne 'Desktop') {
        try { $p.Kill($true) } catch {}
      } else {
        $prev = $ErrorActionPreference
        try { $ErrorActionPreference = 'Continue'; & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null } catch {} finally { $ErrorActionPreference = $prev }
        try { if (-not $p.HasExited) { $p.Kill() } } catch {}
      }
      try { $p.WaitForExit(2000) | Out-Null } catch {}
      try { [void][Threading.Tasks.Task]::WaitAll(@([Threading.Tasks.Task]$outTask, [Threading.Tasks.Task]$errTask), 1000) } catch {}
      return [pscustomobject]@{
        code = 124
        out  = if ($outTask.Status -eq 'RanToCompletion') { $outTask.Result } else { '' }
        err  = if ($errTask.Status -eq 'RanToCompletion') { $errTask.Result } else { '' }
      }
    }

    $p.WaitForExit()
    [void][Threading.Tasks.Task]::WaitAll(@([Threading.Tasks.Task]$outTask, [Threading.Tasks.Task]$errTask))
    return [pscustomobject]@{ code = $p.ExitCode; out = $outTask.Result; err = $errTask.Result }
  } finally {
    $p.Dispose()
  }
}

function Write-JsonAtomic {
  param([Parameter(Mandatory)][string]$Path, [AllowNull()][object]$Object)
  $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
  $dir = Split-Path -Parent $full
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $json = if ($null -eq $Object) { 'null' } else { ConvertTo-Json -InputObject $Object -Depth 10 }
  $tmp = "$full.tmp.$([guid]::NewGuid().ToString('N'))"
  $utf8 = New-Object Text.UTF8Encoding $false
  try {
    [IO.File]::WriteAllText($tmp, $json, $utf8)
    if (Test-Path -LiteralPath $full) { [IO.File]::Replace($tmp, $full, [NullString]::Value) }
    else { [IO.File]::Move($tmp, $full) }
  } catch {
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    throw
  }
}

function Read-Json {
  param([Parameter(Mandatory)][string]$Path)
  $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
  if (-not (Test-Path -LiteralPath $full)) { return $null }
  $raw = [IO.File]::ReadAllText($full)
  if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
  $res = if ($PSVersionTable.PSVersion.Major -ge 6) {
    ConvertFrom-Json -InputObject $raw -NoEnumerate
  } else {
    ConvertFrom-Json -InputObject $raw
  }
  if ($res -is [array]) { return ,$res }
  return $res
}

function Open-FileLock {
  param([Parameter(Mandatory)][string]$Path)
  $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
  $dir = Split-Path -Parent $full
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  try {
    return [IO.File]::Open($full, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
  } catch [IO.IOException] {
    return $null
  }
}

function Set-Tls12 {
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

function Get-RepoRoot {
  param([string]$Path = (Get-Location).ProviderPath)
  $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
  if (Test-Path -LiteralPath $full -PathType Leaf) { $full = Split-Path -Parent $full }
  $r = Invoke-Native -Exe 'git' -Args @('rev-parse', '--path-format=absolute', '--git-common-dir') -Cwd $full
  if ($r.code -ne 0 -or [string]::IsNullOrWhiteSpace($r.out)) { return $null }
  [IO.Path]::GetFullPath((Split-Path -Parent $r.out.Trim()))
}

function Get-ConfigDir {
  Join-Path (Join-Path $HOME '.config') 'conductor'
}
