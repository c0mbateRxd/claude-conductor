# spawn.ps1 -Name t1 -Tier agy-high [-Main] [-Model openrouter/...:free]
#   -Main: tile next to Opus (max 3). Default: tile into the background "workers" tab.
# Starts a worker (a child of this hc terminal) and tiles it into the orchestrator's herdr tab.
# Its task is .conductor/tasks/<Name>.md.   spawn.ps1 -SelfTest checks the tiling math.
param([string]$Name, [string]$Tier, [string]$Model, [switch]$Main, [switch]$SelfTest)
$ErrorActionPreference = 'Stop'

# Tiling: the orchestrator keeps its pane; each new worker splits the biggest worker pane
# along its longer side, so workers form an even grid instead of ever-thinner slivers.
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
  $t = $c | Sort-Object { $_.w * $_.h } -Descending | Select-Object -First 1
  @{ pane = $t.id; dir = $(if ($t.w -ge $t.h) { 'right' } else { 'down' }) }
}

if ($SelfTest) {
  $tree = '{"type":"row","children":[{"type":"block","id":"me","size":{"weight":0.5}},{"type":"column","size":{"weight":0.5},"children":[{"type":"block","id":"a"},{"type":"block","id":"b"}]}]}' | ConvertFrom-Json
  $solo = '{"type":"row","children":[{"type":"block","id":"me"}]}' | ConvertFrom-Json
  $one = '{"type":"row","children":[{"type":"block","id":"me","size":{"weight":0.5}},{"type":"block","id":"a","size":{"weight":0.5}}]}' | ConvertFrom-Json
  $p = Get-Placement $solo 'me' 1.6; if ("$($p.pane) $($p.dir)" -ne 'me right') { throw "solo: $($p.pane) $($p.dir)" }
  $p = Get-Placement $one 'me' 1.6; if ("$($p.pane) $($p.dir)" -ne 'a down') { throw "one: $($p.pane) $($p.dir)" }
  $p = Get-Placement $tree 'me' 1.6; if ("$($p.pane) $($p.dir)" -ne 'a right') { throw "two: $($p.pane) $($p.dir)" }
  'selftest ok'; return
}

if (-not $Name -or -not $Tier) { throw 'Usage: spawn.ps1 -Name t1 -Tier agy-high [-Main] [-Model openrouter/...:free]' }
if (-not $env:HC_TERMINAL_ID) { throw 'Not inside herdr (HC_TERMINAL_ID unset).' }
if ($Name -notmatch '^[a-z][a-z0-9_-]{0,31}$') { throw "Name must match [a-z][a-z0-9_-]{0,31}: $Name" }
$cwd = (Get-Location).Path
$task = Join-Path $cwd ".conductor/tasks/$Name.md"
if (-not (Test-Path $task)) { throw "Write the task first: $task" }
New-Item -ItemType Directory -Force (Join-Path $cwd '.conductor/results') | Out-Null
Set-Content (Join-Path $cwd '.conductor/.gitignore') '*'

$msg = "You are worker '$Name'; the orchestrator's hc address is $env:HC_TERMINAL_ID. Read the rules in $(Join-Path $PSScriptRoot 'worker.md'), then do the task in $task."

# The tier table is the free-only allow-list: nothing outside it can start. Never add paid models.
function OC($m) {
  if ($m -notmatch '^openrouter/[^~\s]+:free$') { throw "Refused, not a free OpenRouter model: $m" }
  'opencode', 'mini', '-m', $m, '--prompt', $msg
}
$argv = switch -regex ($Tier) {
  '^agy-(low|medium|high|xhigh)$' { 'agy', '--model', "gemini-4-hydrogen-$($Matches[1])", '--dangerously-skip-permissions', '-i', $msg }
  '^claude-(sonnet|haiku)$' { 'claude', '--model', $Matches[1], '--dangerously-skip-permissions', $msg }
  '^oc-ultra$' { OC 'openrouter/nvidia/nemotron-3-ultra-550b-a55b:free' }
  '^oc-fast$' { OC 'openrouter/nvidia/nemotron-3.5-lightning:free' }
  '^oc-light$' { OC 'openrouter/baidu/ernie-5.5-flash-preview:free' }
  '^oc-vision$' { OC 'openrouter/nvidia/nemotron-3.5-super-vl:free' }
  '^oc$' { OC $Model }
  default { throw "Unknown tier '$Tier'. See routing.md." }
}

# Opus's tab holds Opus plus at most 3 -Main workers; every other worker goes to a "workers" tab.
$ls = herdr-app ls | ConvertFrom-Json
$mine = $null; $mySpace = $null
foreach ($s in $ls.spaces) { foreach ($t in $s.tabs) { foreach ($x in $t.terminals) { if ($x.terminal -eq $env:HC_TERMINAL_ID) { $mySpace = $s; $mine = [pscustomobject]@{ space = $s.id; tab = $t.id; pane = $x.pane; n = @($t.terminals).Count } } } } }
if ($Main -and $mine -and $mine.n -ge 4) { throw 'Main tab already holds 3 workers. Spawn without -Main (workers tab), or close one first.' }

# Start hidden (no herdr labels) so herdr doesn't auto-place it; then give it a pane where the tiler says.
$w = hc run --bg --json --name $Name --cwd $cwd '--' @argv | ConvertFrom-Json
if (-not $w.address) { throw "hc run failed: $w" }
$docsPath = Join-Path $env:LOCALAPPDATA 'herdr-core/Default/docs.json'  # undocumented herdr-core file; fallback below
function Wait-Pane($id) { for ($i = 0; $i -lt 50 -and -not (Select-String -Path $docsPath -SimpleMatch "`"$id`"" -Quiet); $i++) { Start-Sleep -Milliseconds 100 } }

# terminal.keep splits the *focused* pane, so: wait until herdr knows the new terminal, focus the target,
# keep, wait for the pane to land (it grabs focus when it does), then hand focus back. For a target in
# another tab the person's view flips there for that moment.
function Set-Pane($target, $dir) {
  for ($i = 0; $i -lt 30 -and -not ((herdr-app ls | Out-String) -match "`"$($w.address)`""); $i++) { Start-Sleep -Milliseconds 100 }
  $back = (herdr-app status | ConvertFrom-Json).focused_pane
  herdr-app do pane.focus --pane $target | Out-Null
  for ($k = 0; $k -lt 30; $k++) {
    $r = herdr-app do terminal.keep --terminal $w.address --place $dir | ConvertFrom-Json
    if ($r.error -notmatch 'no running terminal') { break }
    Start-Sleep -Milliseconds 100
  }
  if (-not $r.error) { Wait-Pane $r.pane }
  if ($back) { herdr-app do pane.focus --pane $back | Out-Null }
  if ($r.error) { throw $r.error }
}

$where = 'main'
try {
  $tabs = (Get-Content $docsPath -Raw | ConvertFrom-Json).'herdr-app'.value.spaces.tabs
  $b = (Get-Content (Join-Path $HOME '.config/herdr-app/window.json') -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json).bounds
  $aspect = if ($b) { $b[2] / $b[3] } else { 16 / 9 }
  if ($Main) {
    $p = Get-Placement ($tabs | Where-Object id -eq $mine.tab).root $mine.pane $aspect
    Set-Pane $p.pane $p.dir
  } else {
    $where = 'workers'
    $wt = @($mySpace.tabs | Where-Object name -eq 'workers')[0]
    if (-not $wt) {
      # First background worker: an unknown tab id makes herdr create that tab without switching the view.
      $id = 'tb' + [guid]::NewGuid().ToString('N')
      hc label $w.address "herdr.space=$($mine.space)" "herdr.tab=$id" | Out-Null
      Wait-Pane $w.address
      herdr-app do tab.rename --id $id --name workers | Out-Null
    } else {
      $p = Get-Placement ($tabs | Where-Object id -eq $wt.id).root '' $aspect
      Set-Pane $p.pane $p.dir
    }
  }
} catch {
  # Fallback: let herdr place it in Opus's tab (it may get narrow, but stays visible).
  $where = "main (fallback: $($_.Exception.Message))"
  hc label $w.address "herdr.space=$($mine.space)" "herdr.tab=$($mine.tab)" | Out-Null
}
"spawned $Name ($Tier) as $($w.address) in $where"
