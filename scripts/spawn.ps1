# spawn.ps1 -Name code-auth -Tier agy-high [-Model openrouter/...:free]
# spawn.ps1 -Name sh-tests -Tier shell -Command "python -m pytest"
# Opus keeps its own tab to itself. The name's prefix is the worker's category and decides its tab (any number of tabs):
#   code-*                              -> "coders" tab, max 8 panes each; then "coders 2", "coders 3", ...
#   test- / dbg- / web- / sh- / misc-*  -> "support" tab, no cap
# Each pane is labelled "<name> - <tier>" by the conductor-pane header mod (see setup.ps1).
# Runs on the PowerShell built into Windows (5.1) and on PowerShell 7.
# Agent workers read .conductor/tasks/<Name>.md. spawn.ps1 -SelfTest checks the tiling math.
# In a git repo each agent worker gets its own worktree .conductor/wt/<task> (branch conductor/<task>);
# <task>-r2, -r3 reuse it. merge.ps1 merges or drops it. -NoWorktree: work in the main folder.
param([string]$Name, [string]$Tier, [string]$Model, [string]$Command, [switch]$NoWorktree, [switch]$SelfTest)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'platform.ps1')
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

if ($SelfTest) {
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
  foreach ($m in 'openrouter/nvidia/nemotron-3.5-lightning:free', 'opencode/deepseek-v4.1-flash-free') { if (-not (Test-FreeModel $m)) { throw "free refused: $m" } }
  foreach ($m in 'openrouter/anthropic/claude-opus', 'openrouter/~x:free', 'opencode/big-pickle', 'opencode/gpt-5', 'anthropic/x-free') { if (Test-FreeModel $m) { throw "paid allowed: $m" } }
  'selftest ok'; return
}

if (-not $Name -or -not $Tier) { throw 'Usage: spawn.ps1 -Name code-auth -Tier agy-high | -Name sh-x -Tier shell -Command "..."' }
if (-not $env:HC_TERMINAL_ID) { throw 'Not inside herdr (HC_TERMINAL_ID unset).' }
if ($Name -notmatch '^(code|test|dbg|web|sh|misc)-[a-z0-9_-]{1,26}$') { throw "Name must be <category>-<id>, category one of code test dbg web sh misc: $Name" }
$cwd = (Get-Location).Path
$task = Join-Path $cwd ".conductor/tasks/$Name.md"
if ($Tier -ne 'shell' -and -not (Test-Path $task)) { throw "Write the task first: $task" }
New-Item -ItemType Directory -Force (Join-Path $cwd '.conductor/results') | Out-Null
$results = Join-Path $cwd '.conductor/results'

# Worktree: the worker edits its own copy, so parallel workers never overwrite each other.
$workDir = $cwd; $newWt = $false; $wt = $null
$topRes = if ($Tier -ne 'shell' -and -not $NoWorktree) { Invoke-Native -Exe 'git' -Args @('rev-parse', '--show-toplevel') -Cwd $cwd }
$top = if ($topRes -and $topRes.code -eq 0 -and -not [string]::IsNullOrWhiteSpace($topRes.out)) { $topRes.out.Trim() } else { $null }
if ($top -and (Invoke-Native -Exe 'git' -Args @('rev-parse', '--verify', '-q', 'HEAD') -Cwd $cwd).code -eq 0) {
  $top = [IO.Path]::GetFullPath($top)
  $base = $Name -replace '-r\d+$', ''
  $wt = Join-Path $cwd ".conductor/wt/$base"
  $commonDir = (Invoke-Native -Exe 'git' -Args @('rev-parse', '--path-format=absolute', '--git-common-dir') -Cwd $top).out.Trim()
  $exclude = Join-Path $commonDir 'info/exclude'
  # Local-only ignores (never committed): conductor's own files and Python bytecode stay out of worker commits.
  if (-not ((Test-Path $exclude) -and (Select-String -Path $exclude -SimpleMatch '.conductor/' -Quiet))) { New-Item -ItemType Directory -Force (Split-Path $exclude) | Out-Null; Add-Content $exclude '.conductor/', '__pycache__/', '*.pyc' }
  if (-not (Test-Path $wt)) {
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
  $stRes = Invoke-Native -Exe 'git' -Args @('status', '--porcelain', '--untracked-files=no') -Cwd $top
  if (-not [string]::IsNullOrWhiteSpace($stRes.out)) { Write-Warning "Uncommitted changes in $top are not in the worker's copy. Commit before spawning." }
}

# Every project path the worker sees must be inside its own folder, or it may edit the main folder instead.
if ($wt) {
  $copy = Join-Path $workDir '.conductor/tasks'; New-Item -ItemType Directory -Force $copy | Out-Null
  Copy-Item $task $copy -Force; $task = Join-Path $copy "$Name.md"
  $results = Join-Path $workDir '.conductor/results'; New-Item -ItemType Directory -Force $results | Out-Null
}
$msg = "You are worker '$Name'; the orchestrator's hc address is $env:HC_TERMINAL_ID. Your working folder is ${workDir}: create and edit files only inside it. Read the rules in $(Join-Path (Join-Path (Split-Path $PSScriptRoot) 'reference') 'worker.md'), then do the task in $task. Write any results file to $results."

# The tier table is the free-only allow-list: nothing outside it can start. Never add paid models.
function OC($m) {
  if (-not (Test-FreeModel $m)) { throw "Refused, not a free model: $m" }
  'opencode', 'mini', '-m', $m, '--prompt', $msg
}
$argv = switch -regex ($Tier) {
  '^agy-(low|medium|high|xhigh)$' { 'agy', '--model', "gemini-4-hydrogen-$($Matches[1])", '--dangerously-skip-permissions', '-i', $msg }
  '^claude-(sonnet|haiku)$' { 'claude', '--mcp-config', (Join-Path $PSScriptRoot 'worker-mcp.json'), '--model', $Matches[1], '--dangerously-skip-permissions', $msg }  # Context7 for this worker only
  '^oc-ultra$' { OC 'openrouter/nvidia/nemotron-3-ultra-550b-a55b:free' }
  '^oc-fast$' { OC 'openrouter/nvidia/nemotron-3.5-lightning:free' }
  '^oc-light$' { OC 'openrouter/baidu/ernie-5.5-flash-preview:free' }
  '^oc-vision$' { OC 'openrouter/nvidia/nemotron-3.5-super-vl:free' }
  '^zen-deepseek$' { OC 'opencode/deepseek-v4.1-flash-free' }
  '^zen-mimo$' { OC 'opencode/mimo-v2.6-flash-free' }
  '^zen-hy$' { OC 'opencode/hy4-flash-free' }
  '^oc$' { OC $Model }
  '^shell$' { if (-not $Command) { throw '-Tier shell needs -Command' }; (Get-PwshExe), '-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Command)) }  # encoded: quotes survive; pane closes when it ends
  default { throw "Unknown tier '$Tier'. See reference/routing.md." }
}

# Pick the tab before starting anything, so a full tab refuses cleanly.
$ls = herdr-app ls | Out-String | ConvertFrom-Json
$mine = $null; $mySpace = $null
foreach ($s in $ls.spaces) { foreach ($t in $s.tabs) { foreach ($x in $t.terminals) { if ($x.terminal -eq $env:HC_TERMINAL_ID) { $mySpace = $s; $mine = [pscustomobject]@{ space = $s.id; tab = $t.id; pane = $x.pane; n = @($t.terminals).Count } } } } }
if (-not $mine) { throw 'Could not find this terminal in herdr-app ls.' }
$catTabs = @{}; $count = @{}
foreach ($t in $mySpace.tabs) { if ($t.name -match '^(coders( \d+)?|support)$' -and $t.id -ne $mine.tab) { $catTabs[$t.name] = $t; $count[$t.name] = @($t.terminals).Count } }
$tabName = Select-Tab $Name $count

# Start hidden (no herdr labels) so herdr doesn't auto-place it; then give it a pane where the tiler says.
$w = hc run --bg --json --name $Name --cwd $workDir --label "conductor.tier=$Tier" '--' @argv | ConvertFrom-Json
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
